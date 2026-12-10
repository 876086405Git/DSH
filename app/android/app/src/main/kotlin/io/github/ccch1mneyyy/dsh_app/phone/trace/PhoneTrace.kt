package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.PhoneCaller
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.ToolOutput
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.util.UUID
import java.util.WeakHashMap

/** Local counters only. The clock includes suspend; no arguments or returned text are retained. */
class PhoneTrace(
    private val clock: () -> Long,
    private val completed: (Map<String, Any?>) -> Unit,
    private val process: String = UUID.randomUUID().toString(),
) {
    /** The same incarnation prefixes every trace_id, including records retained after a restart. */
    val processId: String get() = process

    private class Task(val traceId: String, var taskId: Long?, val session: String?, val run: String?, var start: Long,
                       val waits: WaitState = WaitState()) {
        val calls = mutableListOf<Map<String, Any?>>()
        var callCount = 0L
        var inFlight = 0
        var ended: Long? = null
        var stopped = false
        var stepsLeft = MAX_STEPS_PER_TASK
        var executing: Invocation? = null
    }

    private class Wait(val start: Long, val kind: String, var end: Long? = null)
    private class WaitState {
        val intervals = mutableListOf<Wait>()
        var pause: Wait? = null
        var truncated = false
    }
    private class PendingPause(val taskId: Long, val lifecycle: Long, val waits: WaitState = WaitState()) {
        var stopped = false
    }
    private class Invocation(val tasks: PhoneTasks?, val caller: PhoneCaller?, val tool: String, val start: Long) {
        var task: Task? = null
        var stepLimit = MAX_STEPS_PER_TASK
        var denied = false
        var drainedAt: Long? = null
        var callRecord: MutableMap<String, Any?>? = null
    }
    private val lock = Any()
    private val active = mutableMapOf<PhoneTasks, Task>()
    private val pendingPauses = WeakHashMap<PhoneTasks, PendingPause>()
    private val draining = mutableSetOf<Task>()
    private val recent = ArrayDeque<Map<String, Any?>>()
    private val pendingCompleted = ArrayDeque<Map<String, Any?>>()
    private var publishing = false
    private val invoking = ThreadLocal<Invocation>()
    private var sequence = 0L

    /** Includes registry waits and the original worker's drain notification and synchronous cleanup. */
    fun call(tasks: PhoneTasks?, caller: PhoneCaller?, tool: String, startedAt: Long, block: () -> ToolOutput): ToolOutput {
        val previous = invoking.get()
        // Replay transforms the registry output. Keep its outer response, without a second call.
        if (previous != null && previous.tasks === tasks && previous.caller == caller && previous.tool == tool) return block()
        val invocation = Invocation(tasks, caller, tool, startedAt)
        invoking.set(invocation)
        var output: ToolOutput? = null
        try {
            return block().also { output = it }
        } finally {
            val now = clock()
            val after = tasks?.snapshot()
            val result = output?.nativePlanResult
            val stepCount = result?.steps?.size ?: 0
            val steps = readSteps(result, invocation.stepLimit)
            val snapshot = synchronized(lock) {
                val endedAt = maxOf(now, invocation.drainedAt ?: now)
                // A refusal before begin() has no admitted native owner.
                val record = invocation.task ?: newTask(invocation).also { it.ended = endedAt }
                if (after?.stopped == true && (record.taskId == null || after.id == record.taskId)) record.stopped = true
                if (record.calls.size < MAX_CALLS) {
                    val selected = steps.take(record.stepsLeft)
                    record.stepsLeft -= selected.size
                    val call = linkedMapOf(
                        "call_id" to caller?.callId,
                        "tool" to tool.takeIf { it in TOOLS }.orEmpty().ifEmpty { "unknown" },
                        "start_ms" to startedAt, "end_ms" to endedAt,
                        "user_wait_ms" to if (record.waits.truncated) null else overlap(record.waits.intervals, startedAt, endedAt),
                        "outcome" to when {
                            record.stopped || output?.nativePlanResult?.outcome == PlanOutcome.STOPPED -> "stopped"
                            invocation.denied || output?.nativePlanResult?.outcome == PlanOutcome.DENIED -> "denied"
                            output == null || output!!.isError -> "error"
                            output?.nativePlanResult?.outcome?.let { it != PlanOutcome.DONE } == true -> "error"
                            else -> "success"
                        },
                        "response_chars" to (output?.text?.length ?: 0),
                        "has_image" to (output?.image != null && output?.imageMime != null),
                        "steps" to selected,
                        "steps_truncated" to (selected.size < stepCount),
                    )
                    record.calls += call
                    invocation.callRecord = call
                }
                record.inFlight--
                if (record.executing === invocation) record.executing = null
                if (after?.active != true && record.ended == null) record.ended = endedAt
                if (record.ended != null) record.ended = maxOf(record.ended!!, endedAt)
                finish(tasks, record)
            }
            if (previous == null) invoking.remove() else invoking.set(previous)
            if (snapshot != null) publishCompleted()
        }
    }

    /** Bind the owner returned by begin(), after any idle rollover and before driver/gate work. */
    fun bind(owner: PhoneTasks.Owner) {
        val call = invoking.get() ?: return
        val tasks = call.tasks ?: return
        val state = tasks.snapshot()
        var retired: Map<String, Any?>? = null
        synchronized(lock) {
            var current = active[tasks]
            if (current != null && current.taskId != owner.taskId) {
                current.ended = clock()
                draining += current
                retired = finish(tasks, current)
                current = null
            }
            val observed = pendingPauses.remove(tasks)?.takeIf { it.taskId == owner.taskId }
            val pending = observed?.takeIf { it.lifecycle == owner.lifecycle }
            val record = current ?: Task("$process-${++sequence}", owner.taskId,
                call.caller?.takeIf { it.runLifecycle == 1 }?.sessionId,
                call.caller?.takeIf { it.runLifecycle == 1 }?.runId, call.start,
                pending?.waits ?: WaitState()).also { active[tasks] = it }
            record.stopped = record.stopped || observed?.stopped == true
            if (state.id == owner.taskId && state.lifecycle == owner.lifecycle && state.paused && record.waits.pause == null) {
                // The state is known, but its opening callback has not been observed.
                record.waits.truncated = true
                observePause(record.waits, true, clock())
            }
            record.start = minOf(record.start, call.start)
            record.callCount++
            record.inFlight++
            record.executing = call
            // The remaining budget can only shrink before this call returns.
            call.stepLimit = if (record.calls.size < MAX_CALLS) record.stepsLeft else 0
            call.task = record
        }
        if (retired != null) publishCompleted()
    }

    /** The registry reply and its original worker's drain each release one completion hold. */
    internal fun retainUntilDrained(): (() -> Unit)? {
        val invocation = invoking.get() ?: return null
        val record = synchronized(lock) { invocation.task?.also { it.inFlight++ } } ?: return null
        return {
            val at = clock()
            val snapshot = synchronized(lock) {
                invocation.drainedAt = at
                invocation.callRecord?.let { call ->
                    val end = maxOf(call["end_ms"] as Long, at)
                    call["end_ms"] = end
                    call["user_wait_ms"] = if (record.waits.truncated) null
                        else overlap(record.waits.intervals, invocation.start, end)
                }
                record.inFlight--
                if (record.ended != null) record.ended = maxOf(record.ended!!, at)
                finish(invocation.tasks, record)
            }
            if (snapshot != null) publishCompleted()
        }
    }

    private fun newTask(call: Invocation): Task = Task("$process-${++sequence}", null,
        call.caller?.takeIf { it.runLifecycle == 1 }?.sessionId,
        call.caller?.takeIf { it.runLifecycle == 1 }?.runId, call.start).also {
            it.callCount = 1; it.inFlight = 1
        }

    /** Called by the existing task-state listener, outside the task/registry locks. */
    fun state(tasks: PhoneTasks, state: PhoneTasks.Snapshot) {
        val snapshot = synchronized(lock) {
            val current = tasks.snapshot()
            val now = clock()
            // Listener delivery is outside PhoneTasks' lock and may arrive out of order.
            if (state.id != current.id || state.lifecycle != current.lifecycle) return
            val record = active[tasks]?.takeIf { it.taskId == state.id }
            if (record == null) {
                val previous = pendingPauses[tasks]?.takeIf { it.taskId == state.id }
                // End/stop advances lifecycle, but still closes this task's observed pause.
                if (!state.active) {
                    val terminal = previous ?: PendingPause(state.id, state.lifecycle).also { pendingPauses[tasks] = it }
                    observePause(terminal.waits, false, now)
                    terminal.stopped = terminal.stopped || state.stopped
                    return
                }
                var pending = previous?.takeIf { it.lifecycle == state.lifecycle }
                if (pending == null && (state.paused || state.paused != current.paused)) {
                    pending = PendingPause(state.id, state.lifecycle).also { pendingPauses[tasks] = it }
                }
                pending?.waits?.let {
                    if (state.paused != current.paused) it.truncated = true else observePause(it, state.paused, now)
                }
                return
            }
            if (state.paused != current.paused) {
                record.waits.truncated = true
                return
            }
            observePause(record.waits, state.paused, now)
            if (!state.active) {
                record.stopped = record.stopped || state.stopped
                record.ended = maxOf(record.ended ?: now, now)
            }
            finish(tasks, record)
        }
        if (snapshot != null) publishCompleted()
    }

    /** The delegated gate still owns the decision, presentation and cancellation. */
    fun <T> wait(tasks: PhoneTasks, kind: String, denied: (T) -> Boolean = { false }, block: () -> T): T {
        val start = clock()
        val (wait, invocation) = synchronized(lock) {
            val task = active[tasks]
            task?.let { addWait(it.waits, start, kind) } to task?.executing
        }
        try {
            return block().also { result -> synchronized(lock) { if (denied(result)) invocation?.denied = true } }
        } finally {
            synchronized(lock) { wait?.end = clock() }
        }
    }

    fun current(): List<Map<String, Any?>> = synchronized(lock) {
        val now = clock()
        recent.toList() + (active.values + draining).map { map(it, now, false) }
    }

    private fun addWait(waits: WaitState, now: Long, kind: String): Wait? {
        if (waits.intervals.size == MAX_WAITS) { waits.truncated = true; return null }
        return Wait(now, kind).also { waits.intervals += it }
    }

    private fun observePause(waits: WaitState, paused: Boolean, now: Long) {
        if (paused && waits.pause == null) waits.pause = addWait(waits, now, "pause")
        else if (!paused) { waits.pause?.end = now; waits.pause = null }
    }

    // lock held; returned snapshots are independent of the mutable record.
    private fun finish(tasks: PhoneTasks?, record: Task): Map<String, Any?>? {
        val end = record.ended ?: return null
        if (record.inFlight != 0) return null
        if (tasks != null && active[tasks] === record) active.remove(tasks)
        draining.remove(record)
        return map(record, end, true).also {
            recent.addLast(it)
            while (recent.size > PhoneTraceStore.MAX_TASKS) recent.removeFirst()
            pendingCompleted.addLast(it)
            while (pendingCompleted.size > PhoneTraceStore.MAX_TASKS) pendingCompleted.removeFirst()
        }
    }

    /** Keep sealing order while the callback remains outside the task-state lock. */
    private fun publishCompleted() {
        synchronized(lock) {
            if (publishing) return
            publishing = true
        }
        try {
            while (true) {
                val next = synchronized(lock) {
                    if (pendingCompleted.isEmpty()) { publishing = false; return }
                    pendingCompleted.removeFirst()
                }
                completed(next)
            }
        } catch (error: Throwable) {
            synchronized(lock) { publishing = false }
            throw error
        }
    }

    private fun map(task: Task, now: Long, done: Boolean): Map<String, Any?> = linkedMapOf(
        "schema_version" to 1, "source" to "runtime_counter", "clock" to "android_elapsed_realtime",
        "trace_id" to task.traceId, "task_id" to task.taskId,
        "session_id" to task.session, "run_id" to task.run,
        "start_ms" to task.start, "end_ms" to if (done) now else null, "completed" to done,
        "call_count" to task.callCount, "calls_truncated" to (task.callCount > task.calls.size),
        "waits_truncated" to task.waits.truncated,
        "user_wait_ms" to if (task.waits.truncated) null else overlap(task.waits.intervals, task.start, now),
        "user_waits" to task.waits.intervals.map { linkedMapOf("start_ms" to it.start, "end_ms" to (it.end ?: now), "kind" to it.kind) },
        "calls" to task.calls.sortedWith(compareBy({ it["start_ms"] as Long }, { it["end_ms"] as Long })).map { call ->
            if (task.waits.truncated) call + ("user_wait_ms" to null) else call.toMap()
        },
    )

    companion object {
        const val MAX_CALLS = 1000
        const val MAX_WAITS = 2000
        const val MAX_STEPS_PER_TASK = 2000
        private val TOOLS = setOf("apps", "open", "intent", "calendar_list", "notify", "clipboard", "screen", "collect",
            "tap", "type", "scroll", "key", "tap_xy", "handoff", "android_shell", "diagnostics", "replay", "run", "task")
        /** Native producer metadata only; model-facing text and selectors are never parsed. */
        private fun readSteps(result: PhonePlanResult?, limit: Int): List<Map<String, Any?>> =
            result?.steps?.take(limit)?.map { step -> linkedMapOf(
                "index" to (step.step - 1), "resolve_ms" to step.resolveMs,
                "act_ms" to step.actMs, "wait_ms" to step.waitMs, "waited_for" to step.waitedFor.wire,
                "completed" to step.completed, "wait_event_count" to step.waitEventCount,
                "tree_node_visits" to step.treeNodeVisits,
            ) } ?: emptyList()

        private fun overlap(waits: List<Wait>, start: Long, end: Long): Long {
            var cursor = start
            var total = 0L
            for (wait in waits.sortedBy { it.start }) {
                val a = maxOf(start, cursor, wait.start)
                val b = minOf(end, wait.end ?: end)
                if (b > a) { total += b - a; cursor = b }
            }
            return total
        }
    }
}
