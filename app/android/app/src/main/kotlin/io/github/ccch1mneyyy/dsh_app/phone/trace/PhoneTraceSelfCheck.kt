package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.*
import java.util.UUID

/** Three local reads under one real diagnostic lease; no model task or synthetic plan result. */
internal class PhoneTraceSelfCheck(
    private val sessions: PhoneTaskSessions,
    private val worker: SerialWorker,
    private val clock: () -> Long,
    private val execute: (() -> Unit) -> Unit,
    private val persist: (Map<String, Any?>, (Boolean) -> Unit) -> Unit,
    private val readSaved: () -> List<Map<String, Any?>>,
    private val changed: () -> Unit = {},
) {
    private class Run(val client: Any, val lease: PhoneTaskSessions.SelfCheckLease,
        val startedAt: Long) {
        val handle = UUID.randomUUID().toString()
        val traceIds = mutableListOf<String>()
        val committed = mutableSetOf<String>()
        var readCount = 0
        var cancelled = false
        var reply: String? = null
        var endedAt: Long? = null
        var pendingWrites = 0
        val active: Boolean get() = reply == null || endedAt == null || pendingWrites != 0
    }
    private class Unavailable : RuntimeException()
    private val lock = Any()
    private var latest: Run? = null
    val needsReceiver: Boolean get() = synchronized(lock) { latest?.active == true }

    fun start(client: Any, live: () -> Boolean, driver: PhoneDriver, current: () -> Boolean): Map<String, Any?> {
        if (!live() || !current()) return refused("unavailable")
        val startedAt = clock()
        val lease = sessions.tryReserveSelfCheck() ?: return refused("busy")
        val run = synchronized(lock) {
            if (latest?.active == true) null
            else Run(client, lease, startedAt).also { latest = it }
        }
        if (run == null) { sessions.releaseSelfCheck(lease); return refused("busy") }
        try { execute { run(run, live, driver, current) } }
        catch (_: RuntimeException) {
            sessions.releaseSelfCheck(lease)
            synchronized(lock) { run.reply = "failed"; run.endedAt = clock() }
            return refused("unavailable")
        }
        changed()
        return mapOf("v" to 1, "accepted" to true, "run_handle" to run.handle)
    }

    fun cancel(client: Any, handle: String): Boolean {
        val run = synchronized(lock) { latest?.takeIf { it.client === client && it.handle == handle } } ?: return false
        stopRun(run)
        return true
    }

    fun stop(client: Any? = null) {
        synchronized(lock) { latest?.takeIf { client == null || it.client === client } }?.let(::stopRun)
    }

    private fun stopRun(run: Run) {
        val active = synchronized(lock) { run.active.also {
            if (it) { run.cancelled = true; if (run.reply != null) run.reply = "cancelled" }
        } }
        if (active) { sessions.sealSelfCheck(run.lease); worker.interruptCurrent(run.lease) }
    }

    private fun run(run: Run, live: () -> Boolean, driver: PhoneDriver, current: () -> Boolean) {
        val trace = PhoneTrace(clock, { record ->
            val id = record["trace_id"] as String
            synchronized(lock) { run.traceIds += id; run.pendingWrites++ }
            val written: (Boolean) -> Unit = { ok ->
                synchronized(lock) { if (ok) run.committed += id; run.pendingWrites-- }
                changed()
            }
            try { persist(record, written) } catch (_: RuntimeException) { written(false) }
        })
        fun check(guard: () -> Unit) {
            guard()
            if (!live() || !current() || synchronized(lock) { run.cancelled }) throw InterruptedException()
        }
        val outcome = sessions.readReservedForSelfCheck(run.lease, worker, 8_000, 15_000,
            onDrained = { at -> synchronized(lock) { run.endedAt = at }; changed() }) { guard ->
            repeat(READS) {
                check(guard)
                trace.call(null, null, "screen", clock()) {
                    check(guard)
                    if (!driver.availability().ok) throw Unavailable()
                    check(guard)
                    val screen = driver.observe(detail = false, image = false)
                    val frame = driver.runtimeFrame(screen.id) ?: throw Unavailable()
                    // A failed/partial empty capture is not a successful read. Complete canvases
                    // (including OCR-only content) and readable partial trees remain valid.
                    if ((!frame.complete || screen.secure || screen.hidden) && frame.formatted.elements.isEmpty()) throw Unavailable()
                    synchronized(lock) { run.readCount++ }
                    check(guard)
                    ToolOutput(screen.text)
                }
            }
        }
        val state = when (outcome) {
            is SerialWorker.Outcome.Done -> "done"
            is SerialWorker.Outcome.TimedOut -> "timed_out"
            SerialWorker.Outcome.Interrupted -> "cancelled"
            is SerialWorker.Outcome.Failed -> when (outcome.error) {
                is PhoneTaskSessions.SelfCheckReadExpired -> "timed_out"
                is Unavailable -> "unavailable"
                else -> "failed"
            }
        }
        synchronized(lock) { run.reply = if (run.cancelled) "cancelled" else state }
        changed()
    }

    /** Called on the trace IO lane. readSaved must deserialize storage, not return writer cache. */
    fun read(handle: String): Map<String, Any?>? {
        val snapshot = synchronized(lock) {
            val run = latest?.takeIf { it.handle == handle } ?: return null
            Snapshot(run.handle, run.startedAt, run.endedAt, run.traceIds.toList(), run.committed.toSet(), run.readCount,
                when {
                    run.endedAt == null && (run.reply != null || run.cancelled) -> "draining"
                    run.reply != null && run.endedAt != null && run.pendingWrites != 0 -> "persisting"
                    else -> run.reply ?: "running"
                }, run.reply, run.cancelled || run.reply == "cancelled", run.active)
        }
        var storageError = false
        val saved = try { readSaved() } catch (_: Exception) { storageError = true; emptyList() }
        val rows = List(READS) { index ->
            val id = snapshot.ids.getOrNull(index)
            val record = id?.let { key -> saved.singleOrNull { it["trace_id"] == key } }
            @Suppress("UNCHECKED_CAST")
            val call = (record?.get("calls") as? List<Map<String, Any?>>)?.singleOrNull()
            val valid = id in snapshot.committed && record?.get("completed") == true && record["calls_truncated"] == false &&
                record["waits_truncated"] == false && record["task_id"] == null &&
                call?.get("tool") == "screen" && call["steps_truncated"] == false
            val start = if (valid) call?.get("start_ms") as? Long else null
            val end = if (valid) call?.get("end_ms") as? Long else null
            linkedMapOf<String, Any?>("index" to index, "persisted" to valid,
                "start_ms" to start, "end_ms" to end, "duration_ms" to if (start != null && end != null) end - start else null,
                "outcome" to if (valid) call?.get("outcome") else null)
        }
        val end = snapshot.end
        val elapsed = end?.let { it - snapshot.start }
        val complete = snapshot.state == "done" && snapshot.reads == READS && snapshot.ids.size == READS &&
            end != null && rows.all { it["persisted"] == true && it["outcome"] == "success" && it["duration_ms"] != null }
        val sum = if (complete) rows.sumOf { it["duration_ms"] as Long } else null
        val remainder = if (sum != null && elapsed != null) elapsed - sum else null
        var cursor = snapshot.start
        val consistent = if (complete) rows.all { row ->
            val a = row["start_ms"] as Long
            val b = row["end_ms"] as Long
            (a >= cursor && b >= a && b <= end!!).also { cursor = b }
        } && remainder!! >= 0 else null
        return linkedMapOf("v" to 1, "kind" to "local_read_trace", "run_handle" to snapshot.handle,
            "clock" to "android_elapsed_realtime", "state" to snapshot.state, "active" to snapshot.active,
            "reason" to when {
                snapshot.cancelled -> "cancelled"
                snapshot.reply == "timed_out" -> "timeout"
                snapshot.reply in setOf("unavailable", "failed") -> "unavailable"
                storageError || !snapshot.active && rows.any { it["persisted"] != true } -> "invalid"
                else -> null
            }, "completed_reads" to snapshot.reads, "start_ms" to snapshot.start, "end_ms" to end,
            "elapsed_ms" to elapsed, "reads" to rows, "sum_ms" to sum, "remainder_ms" to remainder,
            "timing_consistent" to consistent,
            "all_positive" to if (consistent == true) rows.all { (it["duration_ms"] as Long) > 0 } else null)
    }

    private data class Snapshot(val handle: String, val start: Long, val end: Long?, val ids: List<String>, val committed: Set<String>,
        val reads: Int, val state: String, val reply: String?, val cancelled: Boolean, val active: Boolean)

    companion object {
        const val READS = 3
        fun refused(reason: String): Map<String, Any?> = mapOf("v" to 1, "accepted" to false, "reason" to reason)
    }
}
