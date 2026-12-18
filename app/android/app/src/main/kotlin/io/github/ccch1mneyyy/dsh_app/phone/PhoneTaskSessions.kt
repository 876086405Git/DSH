package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.background.Reasons
import io.github.ccch1mneyyy.dsh_app.phone.runtime.name
import io.github.ccch1mneyyy.dsh_app.phone.runtime.planWarningText
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillReplaySelections
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillOutcomes
import io.github.ccch1mneyyy.dsh_app.phone.trace.PhoneTrace
import java.util.concurrent.atomic.AtomicReference

/**
 * Per-launch session admission. The registry lock protects attribution, pending calls and screen/App
 * leases only. It is never held across driver work, UI waits, listeners or a worker join.
 * Lease waits happen before the selected screen worker, so a holder can continue and release.
 */
class PhoneTaskSessions(
    private val clock: () -> Long,
    private val idSource: () -> Long,
    private val create: (PhoneTasks, String?) -> PhoneCore,
    legacyTasks: PhoneTasks,
    legacyCore: PhoneCore,
    private val changed: () -> Unit = {},
    private val onSettled: (Task) -> Unit = {},
    private val maxRuns: Int = MAX_RUNS_PER_LAUNCH,
    private val settleResources: (Long) -> Unit = {},
    private val dispatchCleanup: (() -> Unit) -> Unit = { it() },
    // These leaf callbacks perform bounded trace/draft memory work only; never emit UI or perform IO.
    private val startSkillScope: (PhoneTasks.Owner, String?, String?) -> Long? = { _, _, _ -> null },
    private val completeSkillScope: (PhoneTasks.Owner, Long, String) -> Boolean = { _, _, _ -> false },
    // Runs outside registry/Tasks locks while this record cannot start or resume another scope.
    private val cancelScope: (Task, PhoneTasks.Snapshot) -> Unit = { task, state ->
        if (state.stopped) task.activeWorker?.interruptCurrent(task.tasks)
    },
    private val journal: PhoneTaskJournal? = null,
    private val createBackgroundWorker: () -> SerialWorker = { SerialWorker("dsh-phone-background") },
    // Pure in-memory capability/setting snapshot. Never probe a peer or read preferences here.
    private val backgroundCapacity: () -> Int = { 1 },
    private val recoveryReady: () -> Boolean = { false },
    // Connection preparation precedes any new screen lease and runs outside registry/Tasks locks.
    private val prepareBackground: (Task, PhoneTasks.Owner) -> String? = { _, _ -> null },
    private val trace: PhoneTrace? = null,
    // Checks and clears the retired driver's local observations. Never performs platform I/O.
    private val parkScreen: ((Long) -> Boolean)? = null,
    private val parkedCleanupChanged: () -> Unit = {},
) {
    internal class SkillScope(val owner: PhoneTasks.Owner, val draftEpoch: Long, val launchEpoch: Long) {
        var endOwner: PhoneTasks.Owner? = null
        var userStopped = false
        var cancelled = false
        var settled = false
    }
    internal class CompanionDomain { internal var closed = false }
    class Task internal constructor(val sessionId: String?, val runId: String?, val tasks: PhoneTasks, val core: PhoneCore) {
        internal var takeoverGeneration = 0L
        internal var takeover: Admission? = null
        internal var pending = 0
        internal var running = false
        internal var runningAdmission: Admission? = null
        @Volatile internal var activeWorker: SerialWorker? = null
        internal var backgroundWorker: SerialWorker? = null
        internal var closing = false
        internal var stopped = false
        internal var cancelling = false
        internal var cancelledLifecycle: Long? = null
        @Volatile internal var retired: PhoneTasks.Snapshot? = null
        @Volatile internal var resourcesReleased = true
        @Volatile internal var resourceTaskId = 0L
        internal var cleanupFailed = false
        internal var cleanupRetryTaskId: Long? = null
        // Full requested set while waiting; holders can change before this waiter wakes.
        internal var waitingScreens: List<PhoneScreen> = emptyList()
        internal var waitingApps: Set<PhoneAppIdentity> = emptySet()
        internal var waitingUnknownApp = false
        internal var waitingSince: Long? = null
        internal var waitingOwner: PhoneTasks.Owner? = null
        internal val heldApps = linkedSetOf<PhoneAppIdentity>()
        internal var holdsUnknownApp = false
        internal var parkEpoch: Long? = null
        internal var sessionClosed = false
        internal var companionDomain: CompanionDomain? = null
        internal var endRequested = false
        internal var ending = false
        internal var endSettled = false
        internal var finished: PhoneTasks.Owner? = null
        internal var pendingFinish: PhoneTasks.Owner? = null
        internal var returnClaimed = false
        internal var skillScope: SkillScope? = null
        internal var journalRecord: PhoneTaskJournal.Record? = null
        internal var journalEnded = false
        internal var journalFailed = false
        var completion: String = "unknown"
            internal set
    }
    class Admission internal constructor(internal val task: Task?, internal val epoch: Long, internal val refusal: String? = null,
        internal val scopeEpoch: Long? = task?.tasks?.admissionEpoch(), internal val startedAt: Long,
        internal val caller: PhoneCaller? = null, internal val parentDeadlineMs: Long? = null) {
        internal var takeoverGeneration = task?.takeoverGeneration
        internal var takeoverOwner: PhoneTasks.Owner? = null
        internal var moveForUser: (() -> String)? = null
        @Volatile internal var expired = false
        // Capture the first expiry's clock fact before interrupting its runner.
        @Volatile internal var expiredAt: Long? = null
        // Ready-plan diagnostics only, published once under this monitor before expiry.
        // They live with this admission and never change a receipt or a later call.
        @Volatile internal var planWarnings: List<String> = emptyList()
        // Set only by the operator before dispatch. Publish the original receipt before cleanup observers run.
        internal var operatorReceipt: AtomicReference<ToolOutput>? = null
        internal var operatorWriteRetry: OperatorWriteRetry? = null
        internal var operatorObservationOnly = false
        internal var takeoverCancelled = false // Protected by this admission.
        internal var runner: Thread? = null // Protected by this Admission, including interrupt and detach.
    }

    internal fun deadlineMs(a: Admission): Long = minOf(a.startedAt + PhoneCore.MAX_TOTAL_MS, a.parentDeadlineMs ?: Long.MAX_VALUE)

    internal fun remainingMs(a: Admission): Long = if (a.expired) 0L else
        (deadlineMs(a) - maxOf(clock(), a.startedAt)).coerceAtLeast(0)

    internal fun expire(a: Admission): ToolOutput {
        synchronized(a) {
            if (!a.expired) {
                a.expiredAt = clock()
                a.expired = true
            }
            // Do not take a Thread out of this lock: it could return to the pool before interrupt.
            a.runner?.interrupt()
        }
        return deadlineOutput(a)
    }

    private fun deadlineOutput(admission: Admission? = null) = refusalOutput(
        "本次手机调用总期限已到，可能执行了也可能没有。不要自动重试同一个动作；待原操作结束后先查看屏幕。", // l10n:keep agent deadline result
        admission,
    )

    private fun refusalOutput(message: String, admission: Admission? = null): ToolOutput {
        val warning = planWarningText(admission?.planWarnings.orEmpty())
        return ToolOutput(if (warning.isEmpty()) message else "$message\n$warning", isError = true)
    }
    private val mainWorker = legacyCore.worker
    private val lock = Object()
    private var epoch = 0L
    private var callerLaunch = 0L
    private var modernCallerSeen = false

    /** Only the real runtime launch entry resets capability, never bridge retirement. */
    fun beginCallerLaunch() = synchronized(lock) {
        callerLaunch++
        modernCallerSeen = false
    }

    fun callerCapability(): Map<String, Any> = synchronized(lock) {
        mapOf("launch" to callerLaunch, "modernSeen" to modernCallerSeen)
    }

    private var resetting = false
    private val retiring = linkedSetOf<Task>()
    private data class Key(val sessionId: String?, val runId: String?)
    private var legacy = Task(null, null, legacyTasks, legacyCore)
    private val entries = linkedMapOf(Key(null, null) to legacy)
    private val stoppedSessions = HashSet<String?>()
    // Ambient stops can recover into a new run; an explicit user stop revokes that option.
    private val recoverableStoppedSessions = HashSet<String>()
    private val endedRuns = HashMap<Key, String>()
    private val retainedRuns = HashSet<Key>()
    private val lastAdmitted = mutableMapOf<String?, Task>()
    private var mainHolder: Task? = null
    // Retired/paused/draining holders remain here until their original cleanup succeeds.
    private val backgroundHolders = linkedSetOf<Task>()

    private class Parked(val launch: Long, val domain: CompanionDomain?, val session: String, val taskId: Long, var lastRun: String, var idleSince: Long) {
        var releasing = false
        var closeRequested = false
        var cleanupFailed = false
    }
    // The only physical identifier here is the retired task ID, used for cleanup. No driver or grant.
    private val parked = linkedMapOf<Long, Parked>()
    // Only session IDs already occupying this launch's bounded run registry are retained here.
    private val removedHostSessions = hashSetOf<String>()
    private fun heldSlotCount() = backgroundHolders.size + parked.size
    fun backgroundHeldSlots(): Int = synchronized(lock) { heldSlotCount() }

    /** Setter barrier: old acquisitions finish before it returns; waiters re-read the new limit. */
    fun backgroundCapacityChanged() {
        synchronized(lock) { lock.notifyAll() }
        changed()
    }
    // Includes retired records until their original physical cleanup succeeds.
    private val appHolders = linkedSetOf<Task>()
    class SelfCheckLease internal constructor(internal val epoch: Long) {
        internal var sealed = false
    }
    private var selfCheck: SelfCheckLease? = null

    /** Local diagnostic reservation, never a synthetic task or skill scope. */
    fun tryReserveSelfCheck(): SelfCheckLease? = synchronized(lock) {
        if (resetting || selfCheck != null || mainHolder != null || heldSlotCount() != 0 || appHolders.isNotEmpty() || retiring.isNotEmpty()) return null
        if (entries.values.any { it.pending > 0 || it.running || it.closing || it.cancelling ||
                it.cleanupFailed || it.ending || it.endRequested && !it.endSettled || it.tasks.isActive }) return null
        SelfCheckLease(epoch).also { selfCheck = it }
    }

    fun selfCheckCurrent(lease: SelfCheckLease): Boolean = synchronized(lock) {
        selfCheck === lease && !lease.sealed && lease.epoch == epoch && !resetting
    }

    fun sealSelfCheck(lease: SelfCheckLease) = synchronized(lock) {
        if (selfCheck === lease) lease.sealed = true
    }

    /** The original diagnostic owner returns this only after its physical work has drained/released. */
    fun releaseSelfCheck(lease: SelfCheckLease): Boolean = synchronized(lock) {
        if (selfCheck !== lease) false
        else { selfCheck = null; lock.notifyAll(); true }
    }

    /** Local on-device read, without a model task. Null means an existing owner is busy. */
    fun <T> readForSelfCheck(worker: SerialWorker, budgetMs: Long, maxTotalMs: Long, read: () -> T): SerialWorker.Outcome<T>? {
        val lease = tryReserveSelfCheck() ?: return null
        return readReservedForSelfCheck(lease, worker, budgetMs, maxTotalMs) { read() }
    }

    internal class SelfCheckReadExpired : RuntimeException()

    /** The same local lease, with a per-read guard and the original physical drain callback. */
    internal fun <T> readReservedForSelfCheck(lease: SelfCheckLease, worker: SerialWorker,
        budgetMs: Long, maxTotalMs: Long, onDrained: (Long) -> Unit = {},
        read: (() -> Unit) -> T): SerialWorker.Outcome<T> {
        val accepting = java.util.concurrent.atomic.AtomicBoolean(true)
        val submittedAt = clock()
        var bodyStartedAt = submittedAt
        fun checkCurrent() {
            if (!accepting.get() || !selfCheckCurrent(lease) || Thread.currentThread().isInterrupted)
                throw InterruptedException()
            val now = clock()
            if (now - submittedAt > maxTotalMs || now - bodyStartedAt > budgetMs) throw SelfCheckReadExpired()
        }
        try {
            val result = worker.run(budgetMs, maxTotalMs, owner = lease) {
                bodyStartedAt = clock()
                if (!selfCheckCurrent(lease) || Thread.currentThread().isInterrupted) throw InterruptedException()
                read(::checkCurrent)
            }
            return if (selfCheckCurrent(lease)) result else SerialWorker.Outcome.Interrupted
        } finally {
            accepting.set(false)
            // Timeout/cancel may return before the original system read. Never release its
            // reservation until that exact body's finally has run, including across retire.
            worker.afterDrained(lease) {
                val endedAt = clock()
                try { releaseSelfCheck(lease) } finally { onDrained(endedAt) }
            }
        }
    }

    /** Called while PhoneBridge still holds its launch lock, before dispatch enters its pool. */
    fun admit(attribution: PhoneCaller?, parentDeadlineMs: Long? = null) = admitFrom(attribution, parentDeadlineMs, null)

    internal fun admitFrom(attribution: PhoneCaller?, parentDeadlineMs: Long? = null, companionDomain: CompanionDomain?): Admission {
        val startedAt = clock()
        // Only ambient recovery needs platform state. Bind the out-of-lock read to its stop epoch.
        val readinessEpoch = synchronized(lock) {
            epoch.takeIf { attribution?.runLifecycle == 1 && attribution.sessionId in recoverableStoppedSessions }
        }
        val ambientReady = readinessEpoch != null && recoveryReady()
        return synchronized(lock) {
            if (attribution?.runLifecycle == 1) modernCallerSeen = true
            // l10n:keep agent resource admission
            if (selfCheck != null) return Admission(null, epoch, "本地自检正在占用手机，请稍后重试。", startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
            // Runtime reset / an old task still winding down refuses this one call only.
            if (resetting || retiring.any { it.cancelling })
                return Admission(null, epoch, "手机操控正在重置，这一条没有执行；稍后再试。", startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs) // l10n:keep agent reset result
            // B1 attribution alone does not prove the client can deliver an exact run end.
            val caller = attribution?.takeIf { it.runLifecycle == 1 }
            val key = Key(caller?.sessionId, caller?.runId)
            if (caller != null) {
                if (companionDomain?.closed == true || companionDomain == null && caller.sessionId in removedHostSessions)
                    return Admission(null, epoch, PhoneTasks.RUN_ENDED_MESSAGE, startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
                if (key in endedRuns) return Admission(null, epoch, PhoneTasks.RUN_ENDED_MESSAGE, startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
                if (entries[key]?.stopped == true) return Admission(null, epoch, PhoneTasks.STOPPED_MESSAGE, startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
                if (caller.sessionId in stoppedSessions && !recoverAmbientStop(key, ambientReady && readinessEpoch == epoch))
                    return Admission(null, epoch, PhoneTasks.STOPPED_MESSAGE, startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
                if (!reserve(key)) return Admission(null, epoch, CAPACITY_MESSAGE, startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
            }
            val task = entries.getOrPut(key) {
                val tasks = PhoneTasks(clock = clock, idleMs = Long.MAX_VALUE, idSource = idSource)
                Task(caller!!.sessionId, caller.runId, tasks, create(tasks, caller.sessionId)).also { it.companionDomain = companionDomain }
            }
            if (task.companionDomain !== companionDomain || task.sessionClosed)
                return Admission(null, epoch, PhoneTasks.RUN_ENDED_MESSAGE, startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
            if (task.takeover != null) return Admission(null, epoch, "用户正在接手，请等待交还结束。", // l10n:keep agent handoff result
                startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
            if (!blocked(task) && !task.closing) {
                lastAdmitted[task.sessionId] = task
                if (caller != null) for (screen in parked.values) {
                    if (screen.canRenew(caller.sessionId, companionDomain, startedAt) && screen.lastRun != caller.runId) {
                        screen.lastRun = caller.runId
                        screen.idleSince = startedAt
                    }
                }
            }
            task.pending++
            Admission(task, epoch, startedAt = startedAt, caller = attribution, parentDeadlineMs = parentDeadlineMs)
        }
    }

    // Registry lock held. Never clear a stopped Task or its old admission/owner fence.
    private fun recoverAmbientStop(key: Key, ambientReady: Boolean): Boolean {
        val sessionId = key.sessionId ?: return false
        if (key in entries || sessionId !in recoverableStoppedSessions || !ambientReady) return false
        val records = (entries.values + retiring).filter { it.sessionId == sessionId }
        if (records.any { it.pending > 0 || it.running || it.closing || it.cancelling || it.cleanupFailed ||
                it.journalFailed || !it.resourcesReleased || it.skillScope?.settled == false ||
                it.journalRecord != null || it.ending || it.endRequested && !it.endSettled || it.tasks.isActive }) return false
        // Cold/queued records from before the stop are old runs too.
        records.forEach { it.stopped = true }
        stoppedSessions -= sessionId
        recoverableStoppedSessions -= sessionId
        return true
    }

    /** Join the card's existing admission; queued calls may not resume after the user takes over. */
    internal fun joinTakeover(task: Task, owner: PhoneTasks.Owner): Boolean = synchronized(lock) {
        val running = task.runningAdmission ?: return false
        if (!registered(task) || blocked(task) || task.closing || mainHolder !== task ||
            task !in backgroundHolders || !task.tasks.isCurrent(owner)) return false
        if (task.takeover != null) return task.takeover === running
        task.takeover = running
        running.takeoverGeneration = ++task.takeoverGeneration
        lock.notifyAll()
        true
    }

    internal fun takeoverPending(task: Task): Boolean = synchronized(lock) { task.takeover != null }

    /** Local user control only. Invalidate already queued work; the ordinary registry lane
     * drains any committed action before acquiring MAIN and the existing background lease. */
    internal fun admitTakeover(task: Task, owner: PhoneTasks.Owner, transfer: () -> String): Admission? = synchronized(lock) {
        if (!registered(task) || blocked(task) || task.closing || task.takeover != null ||
            task !in backgroundHolders || !task.tasks.isCurrent(owner)) return null
        task.takeoverGeneration++
        val admission = Admission(task, epoch, startedAt = clock()).also {
            it.takeoverOwner = owner
            it.moveForUser = transfer
        }
        task.takeover = admission
        task.pending++
        task.runningAdmission?.let { old ->
            synchronized(old) { old.takeoverCancelled = true; old.runner?.interrupt() }
        }
        task.activeWorker?.interruptCurrent(task.tasks)
        lock.notifyAll()
        admission
    }

    internal fun runReplay(admission: Admission, selection: PhoneSkillReplaySelections.Selection,
        selections: PhoneSkillReplaySelections, outcomes: PhoneSkillOutcomes): ToolOutput =
        run(admission, PhoneCore.REPLAY, emptyMap(), selection, selections, outcomes)

    internal fun nativeToolWork(call: McpServer.Dispatch.Call, exactPackage: Boolean = false,
                               onEncoded: ((String, ToolOutput) -> Unit)? = null): PhoneCallWork {
        val admission = admit(call.caller)
        if (onEncoded != null) admission.task?.takeIf { it.sessionId != null && it.runId != null }?.core?.debugProbeDiagnostics = true
        val commit = PhoneReplyCommit()
        return PhoneCallWork(
            invoke = {
                var output: ToolOutput? = null
                val line = call.runWithCommit(commit) { name, args, _ ->
                    run(admission, name, args, exactPackage).also { if (onEncoded != null) output = it }
                }
                output?.let { onEncoded?.invoke(line, it) }
                line
            },
            remainingMs = { remainingMs(admission) },
            expiredReply = { call.run { _, _, _ -> expire(admission) } },
            nativeReplyCommit = commit,
        )
    }

    fun run(admission: Admission, name: String, args: Map<String, Any?>, exactOpenPackage: Boolean = false): ToolOutput =
        run(admission, name, args, null, null, null, exactOpenPackage)

    private fun run(admission: Admission, name: String, args: Map<String, Any?>,
        replay: PhoneSkillReplaySelections.Selection?, selections: PhoneSkillReplaySelections?,
        outcomes: PhoneSkillOutcomes?, exactOpenPackage: Boolean = false): ToolOutput {
        synchronized(admission) { admission.runner = Thread.currentThread() }
        try {
            return if (trace == null) runAdmitted(admission, name, args, replay, selections, outcomes, exactOpenPackage)
            else trace.call(admission.task?.tasks, admission.caller, name, admission.startedAt) {
                runAdmitted(admission, name, args, replay, selections, outcomes, exactOpenPackage)
            }
        } finally {
            synchronized(admission) {
                admission.runner = null
                if (admission.expired || admission.takeoverCancelled) Thread.interrupted()
            }
        }
    }

    private fun runAdmitted(admission: Admission, name: String, args: Map<String, Any?>,
        replay: PhoneSkillReplaySelections.Selection?, selections: PhoneSkillReplaySelections?,
        outcomes: PhoneSkillOutcomes?, exactOpenPackage: Boolean): ToolOutput {
        val task = admission.task ?: return ToolOutput(checkNotNull(admission.refusal), isError = true)
        var owner: PhoneTasks.Owner? = null
        var prepared: PhoneCore.PreparedCall? = null
        var running = false
        var executionWorker: SerialWorker? = null
        task.tasks.callStarted()
        try {
            if (replay != null && (task.sessionId != replay.request.session || task.runId != replay.run))
                return ToolOutput("路线调用身份与原准备不匹配，未执行。", isError = true) // l10n:keep replay result
            if (remainingMs(admission) <= 0) return deadlineOutput()
            val callJournal = if (name == PhoneToolCatalog.APPS) null else journal
            callJournal?.refusal()?.let { return ToolOutput(it, isError = true) }
            if (replay == null) task.core.rejection(name)?.let { return it }
            synchronized(lock) {
                while (task.running && live(admission) && !blocked(task) && !task.closing) {
                    val left = remainingMs(admission)
                    if (left <= 0) return deadlineOutput()
                    lock.wait(minOf(left, 1_000))
                }
                if (remainingMs(admission) <= 0) return deadlineOutput()
                if (!live(admission) || blocked(task) || task.closing) return stopped()
                task.running = true
                task.runningAdmission = admission
                running = true
            }
            // Legacy can start another logical task in this same record. Clean the prior
            // scope before beginning it, while this call exclusively owns the execution slot.
            if (task.sessionId == null && !task.tasks.isActive && !task.resourcesReleased) {
                try { releasePhysical(task, task.resourceTaskId) } catch (_: Exception) {
                    synchronized(lock) { task.cleanupFailed = true }
                    return stopped()
                }
            }
            if (remainingMs(admission) <= 0) return deadlineOutput()
            val userOwner = admission.takeoverOwner
            owner = if (userOwner != null) {
                if (!task.tasks.isCurrent(userOwner)) return stopped()
                userOwner
            } else when (val b = task.tasks.begin(admission.scopeEpoch)) {
                is PhoneTasks.Begin.Go -> {
                    trace?.bind(b.owner)
                    if (b.newTask) {
                        // A legacy idle rollover can create a scope before its old inactive
                        // listener settles. Do not overwrite that old trace/resource identity.
                        val previous = synchronized(lock) { task.skillScope?.takeUnless { it.settled } }
                        if (previous != null) {
                            try {
                                if (!task.resourcesReleased) releasePhysical(task, task.resourceTaskId)
                                synchronized(lock) { settleSkill(task, null) }
                            } catch (_: Exception) {
                                synchronized(lock) { task.cleanupFailed = true }
                                task.tasks.stop("旧任务清理尚未确认", PhoneTasks.StopSource.ENVIRONMENT) // l10n:keep agent lifecycle result
                                return stopped()
                            }
                        }
                        synchronized(lock) {
                            if (live(admission) && !blocked(task)) task.tasks.runIfCurrent(b.owner) {
                                startSkillScope(b.owner, task.sessionId, task.runId)?.let { draftEpoch ->
                                    task.skillScope = SkillScope(b.owner, draftEpoch, admission.epoch)
                                }
                            }
                        }
                    }
                    b.owner
                }
                is PhoneTasks.Begin.Refused -> return ToolOutput(b.message, isError = true)
            }
            if (callJournal != null) {
                val previous = synchronized(lock) { task.journalRecord }
                if (previous != null && (previous.taskId != owner.taskId || previous.lifecycle != owner.lifecycle)) {
                    // A real owner replacement (including clearStop) cannot overwrite an old token.
                    try { if (!task.resourcesReleased) releasePhysical(task, task.resourceTaskId) }
                    catch (_: Exception) { synchronized(lock) { task.cleanupFailed = true }; return stopped() }
                    synchronized(lock) {
                        task.skillScope?.takeIf { it.owner.taskId == previous.taskId && it.owner.lifecycle == previous.lifecycle }
                            ?.let { settleSkill(task, null) }
                        task.journalEnded = true
                    }
                    if (!clearJournal(task)) return ToolOutput(PhoneTaskJournal.STORAGE_MESSAGE, isError = true)
                }
                val record = synchronized(lock) { task.journalRecord } ?: callJournal.record(owner)
                synchronized(lock) {
                    if (!live(admission) || blocked(task) || !task.tasks.isCurrent(owner)) return stopped()
                    task.journalRecord = record
                }
                if (!callJournal.mark(record, name, PhoneTaskJournal.detail(args)))
                    return ToolOutput(PhoneTaskJournal.STORAGE_MESSAGE, isError = true)
                synchronized(lock) {
                    if (!live(admission) || blocked(task) || !task.tasks.isCurrent(owner)) return stopped()
                }
            }
            if (remainingMs(admission) <= 0) return deadlineOutput()
            if (task.tasks.isPaused && userOwner == null) {
                val resumed = task.tasks.awaitResumeForCall(minOf(PhoneCore.PAUSE_WAIT_MS, remainingMs(admission)))
                synchronized(lock) {
                    val expiredAt = admission.expiredAt
                    if ((expiredAt ?: clock()) >= deadlineMs(admission)) return deadlineOutput()
                    val admitted = expiredAt == null && live(admission) && !blocked(task) && !task.closing
                    task.tasks.pauseWaitRefusal(owner, resumed, admitted)?.let { return refusalOutput(it.first) }
                }
            }
            if (remainingMs(admission) <= 0) return deadlineOutput()
            val preparation = if (userOwner != null) {
                check(name == PhoneToolCatalog.HANDOFF)
                Either.Right(PhoneCore.PreparedCall(name, Args(args), owner, listOf(PhoneScreen.MAIN, PhoneScreen.BACKGROUND))
                    .also { it.userTakeover = admission.moveForUser })
            } else if (replay == null)
                task.core.prepareCall(name, args, owner, exactOpenPackage = exactOpenPackage) { remainingMs(admission) }
                else task.core.prepareReplayCall(replay, checkNotNull(selections), checkNotNull(outcomes), owner)
            val call = when (val result = preparation) {
                is Either.Left -> return result.value
                is Either.Right -> result.value
            }
            val directRetry = if (admission.operatorWriteRetry == null &&
                (name == PhoneToolCatalog.TAP || name == PhoneToolCatalog.TYPE || name == PhoneToolCatalog.RUN)) task.tasks.operatorRetry(owner, existingOnly = true)
                else null
            call.operatorWriteRetry = admission.operatorWriteRetry ?: directRetry
            call.operatorObservationOnly = admission.operatorObservationOnly
            prepared = call
            synchronized(admission) {
                if (!admission.expired) admission.planWarnings = call.runtimePlan?.warnings.orEmpty()
            }
            if (remainingMs(admission) <= 0) return deadlineOutput(admission)
            // Replay already froze an existing ready driver before acquiring its leases.
            // The ordinary path may bootstrap; replay must never restore/connect/open here.
            if (PhoneScreen.BACKGROUND in call.screens && replay == null && userOwner == null) {
                // Retire only this session's sealed screens and failed prior holders. Never transfer an old driver or grant.
                val (previous, failedHolders) = synchronized(lock) {
                    if (!live(admission) || blocked(task) || !task.tasks.isCurrent(owner)) return stopped(admission)
                    if (task in backgroundHolders) emptyList<Parked>() to emptyList<Long>()
                    else {
                        val screens = parked.values.filter { it.belongsTo(task) }
                        screens.filter { it.releasing }.forEach { it.closeRequested = true }
                        val holders = if (task.sessionId == null) emptyList() else backgroundHolders.filter { other ->
                            other !== task && other.sessionId == task.sessionId &&
                                other.companionDomain === task.companionDomain &&
                                !other.resourcesReleased && other.cleanupFailed &&
                                !other.closing && !other.running && other.pending == 0 && !other.cancelling && !other.ending
                        }.map { (it.retired ?: it.tasks.snapshot()).id }
                        screens.filter { !it.releasing } to holders
                    }
                }
                for (screen in previous) {
                    releaseParked(screen) // May wait on the original peer; never hold the registry lock.
                    if (remainingMs(admission) <= 0) return deadlineOutput(admission)
                }
                for (oldTaskId in failedHolders) {
                    retryCleanup(oldTaskId)
                    if (remainingMs(admission) <= 0) return deadlineOutput(admission)
                }
                synchronized(lock) {
                    while (live(admission) && !blocked(task) && task.tasks.isCurrent(owner) &&
                        needsBackgroundSlot(task, call.screens) &&
                        (parked.values.any { it.belongsTo(task) && it.releasing } || hasClosingSessionBackgroundHolder(task))) {
                        val left = remainingMs(admission)
                        if (left <= 0) return deadlineOutput(admission)
                        lock.wait(minOf(left, 1_000))
                    }
                    if (remainingMs(admission) <= 0) return deadlineOutput(admission)
                    if (!live(admission) || blocked(task) || !task.tasks.isCurrent(owner)) return stopped(admission)
                    if (needsBackgroundSlot(task, call.screens) && (hasParkedScreen(task) || hasFailedSessionBackgroundHolder(task)))
                        return refusalOutput(PARKED_MESSAGE, admission)
                }
                prepareBackground(task, owner)?.let { return refusalOutput(it, admission) }
                if (remainingMs(admission) <= 0) return deadlineOutput(admission)
            }
            val failure = awaitResources(admission, call)
            if (failure != null) return refusalOutput(failure, admission)
            val selected = synchronized(lock) {
                if (remainingMs(admission) <= 0) return deadlineOutput(admission)
                if (!live(admission) || blocked(task) || !task.tasks.isCurrent(owner)) return stopped(admission)
                val lane = if (PhoneScreen.BACKGROUND in call.screens) {
                    check(task in backgroundHolders)
                    task.backgroundWorker ?: createBackgroundWorker().also { task.backgroundWorker = it }
                } else mainWorker
                task.activeWorker = lane
                executionWorker = lane
                lane
            }
            return task.core.call(call, selected, { remainingMs(admission) },
                deadlineReached = { admission.expiredAt?.let { it >= deadlineMs(admission) } },
                deadlineElapsedMs = deadlineMs(admission))
                .also { result ->
                    directRetry?.let {
                        val action = call.runtimePlan?.steps?.singleOrNull()?.action?.name
                            ?.takeIf { step -> step == PhoneToolCatalog.TAP || step == PhoneToolCatalog.TYPE } ?: name
                        PhoneOperatorBridge.settleWrite(it, result, action, PhoneScreen.BACKGROUND in call.screens, reportPreflight = false)
                    }
                    admission.operatorReceipt?.set(result)
                }
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return stopped(admission)
        } finally {
            // Core closes dispatched calls; admission failures still own the same prepared skill.
            prepared?.closePlan(if (remainingMs(admission) <= 0) io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome.TIMEOUT
                else io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome.STOPPED, warnings = admission.planWarnings)
            task.tasks.callEnded(owner)
            synchronized(lock) { task.pending--; lock.notifyAll() }
            if (running) {
                // A timed-out Future can return before its device body. Keep the task's
                // execution slot and screen leases until that exact owner physically drains.
                val completedCall = prepared
                val original = executionWorker
                val traceDrained = if (original == null) null else trace?.retainUntilDrained()
                val drained = {
                    try {
                        synchronized(lock) {
                            if (completedCall != null && completedCall.borrowedMainForBackgroundOpen &&
                                (completedCall.backgroundOpenConfirmed || completedCall.planPreflightRejected) &&
                                live(admission) && !blocked(task) &&
                                !task.closing && mainHolder === task) {
                                task.tasks.runIfCurrent(completedCall.owner) { mainHolder = null }
                            }
                            // Keep this execution slot until the exact original MAIN decision is committed.
                            if (task.takeover === admission) task.takeover = null
                            task.activeWorker = null
                            task.running = false
                            task.runningAdmission = null
                            clearWaiting(task)
                            lock.notifyAll()
                        }
                        settled(task)
                    } finally {
                        traceDrained?.invoke()
                    }
                }
                // A later same-task capture must not replace the one awaiting its reply decision.
                val release = PhoneCallWork.holdUntilReply(drained)
                if (original == null) release() else original.afterDrained(task.tasks, release)
            } else {
                synchronized(lock) { if (task.takeover === admission) task.takeover = null }
                settled(task)
            }
            changed()
        }
    }

    private fun settled(task: Task) {
        settleInactive(task)
        onSettled(task)
        changed()
    }

    private fun live(a: Admission) = a.epoch == epoch && a.task?.let { entries[Key(it.sessionId, it.runId)] === it && a.takeoverGeneration == it.takeoverGeneration } == true
    private fun blocked(task: Task) = task.sessionClosed || task.journalFailed || task.cancelling || task.retired != null || task.cleanupFailed || task.endRequested || task.sessionId != null && (task.stopped || task.sessionId in stoppedSessions)
    private fun stopped(admission: Admission? = null) = refusalOutput(PhoneTasks.STOPPED_MESSAGE + "。", admission)

    private fun appBlockers(task: Task, known: Set<PhoneAppIdentity>, unknown: Boolean): List<Task> =
        appHolders.filter { holder -> holder !== task && (unknown ||
            known.isNotEmpty() && (holder.holdsUnknownApp || holder.heldApps.any { held ->
                known.any { it.packageName == held.packageName || it.uid == held.uid }
            })) }

    private fun mandatoryBlockers(task: Task, needed: List<PhoneScreen>, known: Set<PhoneAppIdentity>, unknown: Boolean): Set<Task> =
        (listOfNotNull(mainHolder?.takeIf { PhoneScreen.MAIN in needed && it !== task }) +
            appBlockers(task, known, unknown)).toSet()

    private fun Parked.belongsTo(task: Task): Boolean =
        launch == callerLaunch && domain === task.companionDomain && session == task.sessionId

    private fun hasParkedScreen(task: Task): Boolean = parked.values.any { it.belongsTo(task) }

    private fun hasClosingSessionBackgroundHolder(task: Task): Boolean = task.sessionId != null &&
        backgroundHolders.any { other ->
            other !== task && other.sessionId == task.sessionId &&
                other.companionDomain === task.companionDomain &&
                !other.resourcesReleased && other.closing && !other.running && other.pending == 0 && !other.cancelling && !other.ending
        }

    private fun hasFailedSessionBackgroundHolder(task: Task): Boolean = task.sessionId != null &&
        backgroundHolders.any { other ->
            other !== task && other.sessionId == task.sessionId &&
                other.companionDomain === task.companionDomain &&
                !other.resourcesReleased && other.cleanupFailed && !other.closing && !other.running && other.pending == 0 && !other.cancelling && !other.ending
        }

    private fun needsBackgroundSlot(task: Task, needed: List<PhoneScreen>): Boolean =
        PhoneScreen.BACKGROUND in needed && task !in backgroundHolders

    /** MAIN/App are mandatory; BG needs any one slot, not every current holder's release. Lock held. */
    private fun closedWaitSetContains(task: Task, limit: Int): Boolean {
        val remaining = entries.values.filterTo(linkedSetOf()) { candidate ->
            val owner = candidate.waitingOwner
            owner != null && candidate.waitingSince != null && candidate.running &&
                registered(candidate) && !blocked(candidate) && !candidate.closing && !candidate.ending &&
                (limit > 0 || !needsBackgroundSlot(candidate, candidate.waitingScreens)) &&
                candidate.tasks.isCurrent(owner)
        }
        while (remaining.isNotEmpty()) {
            val retainedBackground = backgroundHolders.count { it in remaining }
            val removable = remaining.filter { candidate ->
                mandatoryBlockers(candidate, candidate.waitingScreens, candidate.waitingApps,
                    candidate.waitingUnknownApp).none { it in remaining } &&
                    (!needsBackgroundSlot(candidate, candidate.waitingScreens) || limit > 0 && retainedBackground < limit)
            }
            if (removable.isEmpty()) break
            remaining.removeAll(removable.toSet())
        }
        return task in remaining
    }

    private fun clearWaiting(task: Task) {
        task.waitingScreens = emptyList()
        task.waitingApps = emptySet()
        task.waitingUnknownApp = false
        task.waitingSince = null
        task.waitingOwner = null
    }

    private fun awaitResources(a: Admission, call: PhoneCore.PreparedCall): String? {
        val needed = call.screens
        val known = call.knownApps
        val unknown = call.unknownApp
        if (needed.isEmpty() && known.isEmpty() && !unknown) return null
        val started = clock()
        val until = started + 30_000
        val task = checkNotNull(a.task)
        fun current() = live(a) && !blocked(task) && task.tasks.isCurrent(call.owner)
        // Registry -> Admission; expiry never acquires registry. Claim and expiry are ordered
        // without holding either monitor across platform work.
        fun acquire(): String? = synchronized(a) {
            if (remainingMs(a) <= 0) return@synchronized deadlineOutput().text
            call.borrowedMainForBackgroundOpen = call.borrowsMainForBackgroundOpen &&
                PhoneScreen.MAIN in needed && mainHolder == null
            if (PhoneScreen.MAIN in needed) mainHolder = task
            if (PhoneScreen.BACKGROUND in needed) backgroundHolders += task
            task.heldApps += known
            if (unknown) task.holdsUnknownApp = true
            if (known.isNotEmpty() || unknown) appHolders += task
            task.resourcesReleased = false
            task.resourceTaskId = call.owner.taskId
            null
        }
        synchronized(lock) {
            if (remainingMs(a) <= 0) return deadlineOutput().text
            if (!current()) return PhoneTasks.STOPPED_MESSAGE
            if (needsBackgroundSlot(task, needed) && hasParkedScreen(task)) return PARKED_MESSAGE
            if ((task.heldApps + known).size > MAX_APPS_PER_SCOPE)
                return "本任务最多可保留 16 个应用身份，请结束并清理本任务后再打开其他应用。" // l10n:keep agent resource result
            val limit = backgroundCapacity()
            if (needsBackgroundSlot(task, needed) && limit == 0) return BACKGROUND_UNAVAILABLE
            if (mandatoryBlockers(task, needed, known, unknown).isEmpty() &&
                (!needsBackgroundSlot(task, needed) || heldSlotCount() < limit)) return acquire()
            // Whole request, not the first blocker: another holder can appear before wakeup.
            task.waitingScreens = needed
            task.waitingApps = known
            task.waitingUnknownApp = unknown
            task.waitingSince = started
            task.waitingOwner = call.owner
        }
        changed()
        try {
            synchronized(lock) {
                while (true) {
                    if (remainingMs(a) <= 0) return deadlineOutput().text
                    if (!current()) return PhoneTasks.STOPPED_MESSAGE
                    val limit = backgroundCapacity()
                    if (needsBackgroundSlot(task, needed) && limit == 0) return BACKGROUND_UNAVAILABLE
                    if (needsBackgroundSlot(task, needed) && hasParkedScreen(task)) return PARKED_MESSAGE
                    if (mandatoryBlockers(task, needed, known, unknown).isEmpty() &&
                        (!needsBackgroundSlot(task, needed) || heldSlotCount() < limit)) return acquire()
                    // Zero means unavailable for new slots, never a zero-threshold waiting cycle.
                    if (closedWaitSetContains(task, limit))
                        return "屏幕或应用资源形成等待环，本次没有操作。请结束或交还另一任务占用的资源后重试。" // l10n:keep agent resource result
                    val left = until - clock()
                    if (left <= 0) return "屏幕或应用资源正被另一个对话使用，已等待 30 秒，本次没有操作。请稍后再试或结束占用任务。" // l10n:keep agent resource result
                    lock.wait(minOf(left, remainingMs(a), 1_000).coerceAtLeast(1))
                }
            }
        } finally {
            synchronized(lock) { clearWaiting(task) }
            changed()
        }
    }

    fun task(taskId: Long): Task? = all().firstOrNull { it.tasks.snapshot().id == taskId }
    fun all(): List<Task> = synchronized(lock) { entries.values.toList() }
    fun isBusy(task: Task): Boolean = synchronized(lock) { task.pending > 0 || task.running || task.closing || task.cancelling || task.cleanupFailed }

    /** Policy validation and in-memory publication share admission's linearization point.
     * Callbacks must only read/publish memory; persistence and notifications belong outside. */
    fun updatePolicies(map: Map<*, *>?, current: () -> PhonePolicies, publish: (PhonePolicies) -> Unit): PhonePolicies? = synchronized(lock) {
        val next = PhonePolicies.update(map, current(), ::anyActive) ?: return@synchronized null
        publish(next)
        next
    }

    /** Any record, selected or not, that may still act: active, an admitted call, or a draining body. */
    fun anyActive(): Boolean = synchronized(lock) {
        (entries.values + retiring).any { it.pending > 0 || it.running || it.retired == null && it.tasks.snapshot().active }
    }

    /** End/stop/idle/retirement all keep physical leases until body AND resource cleanup drain. */
    fun settleInactive(task: Task) { settle(task, explicitFinish = false) }

    private fun settle(task: Task, explicitFinish: Boolean, retryTaskId: Long? = null, expected: PhoneTasks.Snapshot? = null): PhoneTasks.Owner? {
        val retry = retryTaskId != null
        val state: PhoneTasks.Snapshot
        val shouldFinish: Boolean
        val drainWorker: SerialWorker
        synchronized(lock) {
            if (retryTaskId != null) {
                if ((task.retired ?: task.tasks.snapshot()).id != retryTaskId) return null
                if (task.closing) {
                    // Journal-only closing has already released physical resources.
                    if (!task.resourcesReleased) task.cleanupRetryTaskId = retryTaskId
                    return null
                }
            }
            if (task.pending > 0 || task.running || task.closing || task.cancelling || task.ending || task.cleanupFailed && !retry || task.journalFailed) return null
            // Capture only after excluding a new registry run, in registry -> Tasks lock order.
            state = task.retired ?: task.tasks.snapshot()
            if (expected != null && (!registered(task) || state.id != expected.id || state.lifecycle != expected.lifecycle)) return null
            if (retry && !task.cleanupFailed) return null
            shouldFinish = task.retired == null && (explicitFinish || task.endRequested && !task.endSettled)
            if (!shouldFinish && task.retired == null && state.active) return null
            if (!shouldFinish && task.resourcesReleased && task.skillScope?.settled != false && task.journalRecord == null) { retiring.remove(task); return null }
            task.closing = true
            task.cleanupFailed = false
            drainWorker = task.activeWorker ?: task.backgroundWorker ?: mainWorker
        }
        changed()
        var result: PhoneTasks.Owner? = null
        drainWorker.afterDrained(task.tasks) {
            dispatchCleanup {
                try {
                    // finishScope fires listeners. closing prevents their reentrant cleanup/admission.
                    val ended = if (shouldFinish && task.retired == null) task.pendingFinish ?: task.tasks.finishScope(state.id) else null
                    synchronized(lock) { task.pendingFinish = ended }
                    if (!task.resourcesReleased) releasePhysical(task, task.resourceTaskId,
                        tryPark = ended != null && shouldFinish && !state.stopped)
                    synchronized(lock) { task.journalEnded = true }
                    if (!clearJournal(task)) return@dispatchCleanup
                    synchronized(lock) {
                        task.resourcesReleased = true
                        if (task.endRequested) task.endSettled = true
                        // A concurrent old-scope cancellation may still be outside the lock.
                        // Its launch fence survives successful physical cleanup until it returns.
                        if (!task.cancelling) retiring.remove(task)
                        settleSkill(task, ended)
                        // A successful cleanup consumes this retry token; legacy reuses the Task record.
                        task.pendingFinish = null
                        if (task.retired == null && ended != null && task.tasks.isCurrent(ended)) {
                            task.finished = ended
                            if (task.sessionId == null) task.stopped = false
                            result = ended
                        }
                        lock.notifyAll()
                    }
                } catch (_: Exception) {
                    // A failed release does not prove the display/body is gone. Keep its physical fence.
                    synchronized(lock) { task.cleanupFailed = true }
                } finally {
                    val retryTaskId = synchronized(lock) {
                        task.closing = false
                        val requested = task.cleanupRetryTaskId
                        task.cleanupRetryTaskId = null
                        lock.notifyAll()
                        requested?.takeIf { task.cleanupFailed }
                    }
                    // Consume this explicit request once, before optional status observers.
                    // The original settle eligibility still protects an active failed handoff.
                    if (retryTaskId != null) retryCleanup(retryTaskId)
                    onSettled(task)
                    changed()
                }
            }
        }
        return result
    }
    private fun clearJournal(task: Task): Boolean {
        val record = synchronized(lock) { task.journalRecord } ?: return true
        val ok = checkNotNull(journal).clear(record) // Never called under registry/Tasks locks.
        synchronized(lock) {
            if (ok) { task.journalRecord = null; task.journalEnded = false }
            task.journalFailed = !ok
        }
        return ok
    }

    /** Plugin I/O consumer: only exact tokens whose body/physical cleanup already finished. */
    fun retryJournalStorage(): Boolean {
        val store = journal ?: return true
        if (!store.retryStorage()) { changed(); return false }
        val failed = synchronized(lock) { (entries.values + retiring).distinct().filter { it.journalFailed } }
        var ok = true
        for (task in failed) {
            val claimed = synchronized(lock) {
                if (!task.journalEnded || task.running || task.pending > 0 || task.closing || task.cancelling) false
                else { task.closing = true; true }
            }
            if (!claimed) { ok = false; continue }
            try { if (!clearJournal(task)) ok = false }
            finally { synchronized(lock) { task.closing = false; lock.notifyAll() } }
            settleInactive(task)
        }
        changed()
        return ok
    }

    /** Registry lock held; invoked only after the old body AND its resource cleanup completed. */
    private fun settleSkill(task: Task, finished: PhoneTasks.Owner?) {
        val skill = task.skillScope?.takeUnless { it.settled } ?: return
        val originalEnd = skill.endOwner
        val eligible = task.sessionId != null && task.endRequested && task.completion == "completed" &&
            !skill.cancelled && task.retired == null && skill.launchEpoch == epoch &&
            originalEnd != null && originalEnd.taskId == skill.owner.taskId && originalEnd.lifecycle == skill.owner.lifecycle
        if (eligible && finished != null && task.tasks.runIfCurrent(finished) {
                completeSkillScope(skill.owner, skill.draftEpoch, "completed")
                skill.settled = true
            }) return
        val completion = when {
            skill.userStopped -> "user-stop"
            task.completion == "completed" -> "other"
            else -> task.completion
        }
        completeSkillScope(skill.owner, skill.draftEpoch, completion)
        skill.settled = true
    }

    internal fun backgroundPeerDied(owner: PhoneTasks.Owner) {
        val record = task(owner.taskId)
        if (record != null && stopCommitted(record) {
                record.tasks.stopForOwner(owner, Reasons.of("deviceUnavailable"), PhoneTasks.StopSource.ENVIRONMENT)
            }) return
        if (!stopParked(owner.taskId, peerGone = true)) retryCleanup(owner.taskId)
    }

    /** A user retry only repeats cleanup for the original physical task; it never resumes work. */
    fun retryCleanup(taskId: Long): Boolean {
        val pending = synchronized(lock) { parked[taskId]?.takeIf { it.cleanupFailed } }
        if (pending != null) return releaseParked(pending)
        val task = synchronized(lock) {
            (entries.values + retiring).firstOrNull {
                (it.cleanupFailed || it.closing && !it.resourcesReleased) &&
                    (it.retired ?: it.tasks.snapshot()).id == taskId
            }
        } ?: return false
        settle(task, explicitFinish = false, retryTaskId = taskId)
        return synchronized(lock) { task.resourcesReleased && !task.cleanupFailed && !task.closing }
    }

    private fun releasePhysical(task: Task, taskId: Long, tryPark: Boolean = false) {
        val session = task.sessionId
        val run = task.runId
        // Concurrent runs can already own separate slots. Retire each screen under its physical task ID.
        fun eligible() = task in backgroundHolders && registered(task) && task.parkEpoch == epoch && !task.sessionClosed
        val retained = if (tryPark && session != null && run != null && parkScreen != null &&
            synchronized(lock) { eligible() } && parkScreen.invoke(taskId)) {
            synchronized(lock) {
                // A real delete, stop or retirement may have arrived while the original resource was sealing.
                if (!eligible()) false else {
                    parked[taskId] = Parked(callerLaunch, task.companionDomain, session, taskId, run, clock())
                    backgroundHolders.remove(task)
                    true
                }
            }
        } else false
        if (!retained) settleResources(taskId) // Original owner only; may block in platform IPC.
        val retiredWorker = synchronized(lock) {
            task.resourcesReleased = true
            if (mainHolder === task) mainHolder = null
            backgroundHolders.remove(task)
            appHolders.remove(task)
            task.heldApps.clear()
            task.holdsUnknownApp = false
            val lane = task.backgroundWorker
            task.backgroundWorker = null
            lock.notifyAll()
            lane
        }
        // Both normal settlement and legacy scope rollover reach this successful cleanup.
        retiredWorker?.shutdown()
    }

    /** Only passive metadata leaves the registry, including after an old run has retired. */
    private fun Parked.status(): Map<String, Any?> = mapOf("taskId" to taskId, "sessionId" to session,
        "launch" to launch, "source" to if (domain == null) "engine" else "companion",
        "cleanupFailed" to cleanupFailed, "releasing" to releasing)

    fun parkedDisplay(taskId: Long): Map<String, Any?>? = synchronized(lock) { parked[taskId]?.status() }

    fun parkedDisplays(): List<Map<String, Any?>> = synchronized(lock) { parked.values.map { it.status() } }

    /** Actual local host deletion. A stale host generation cannot close a later session. */
    fun sessionRemoved(launch: Long, session: String): Boolean {
        val (tasks, screens) = synchronized(lock) {
            if (launch != callerLaunch) return false
            val current = entries.values.filter { it.sessionId == session && it.companionDomain == null }
            if (current.isNotEmpty()) removedHostSessions += session
            current.forEach { it.sessionClosed = true }
            current to parked.values.filter { it.launch == launch && it.domain == null && it.session == session }
        }
        tasks.forEach { task -> task.tasks.closeAdmissions()?.let { stop(task, it, PhoneTasks.STOPPED_MESSAGE) } }
        screens.forEach(::releaseParked)
        return true
    }

    internal fun closeCompanionDisplays(domain: CompanionDomain) {
        val screens = synchronized(lock) {
            domain.closed = true
            entries.values.filter { it.companionDomain === domain }.forEach { it.sessionClosed = true }
            parked.values.filter { it.domain === domain }
        }
        screens.forEach(::releaseParked)
    }

    private fun Parked.canRenew(sessionId: String, source: CompanionDomain?, now: Long) =
        launch == callerLaunch && domain === source && session == sessionId &&
            !releasing && !cleanupFailed && now - idleSince < PARK_IDLE_MS

    /** One receipt for the start of a local host turn, including a text-only turn. */
    fun localTurnStarted(launch: Long, session: String): Boolean = synchronized(lock) {
        if (launch != callerLaunch) return false
        val now = clock()
        var renewed = false
        for (screen in parked.values) if (screen.canRenew(session, null, now)) {
            screen.idleSince = now
            renewed = true
        }
        renewed
    }

    fun expireParkedDisplays(dispatch: (() -> Unit) -> Unit = { it() }) {
        val due = synchronized(lock) {
            val now = clock()
            parked.values.filter { !it.releasing && now - it.idleSince >= PARK_IDLE_MS }
        }
        due.forEach { releaseParked(it, idleOnly = true, dispatch = dispatch) }
    }

    internal fun stopParked(taskId: Long): Boolean = stopParked(taskId, peerGone = false)

    private fun stopParked(taskId: Long, peerGone: Boolean): Boolean {
        val screen = synchronized(lock) {
            // The closing owner can have sealed its driver without publishing its parked record yet.
            if (peerGone) backgroundHolders.firstOrNull { it.resourceTaskId == taskId }?.parkEpoch = null
            parked[taskId]
        } ?: return false
        releaseParked(screen)
        return true
    }

    private fun releaseParked(screen: Parked, idleOnly: Boolean = false, dispatch: (() -> Unit) -> Unit = dispatchCleanup): Boolean {
        synchronized(lock) {
            if (parked[screen.taskId] !== screen ||
                idleOnly && clock() - screen.idleSince < PARK_IDLE_MS) return false
            if (screen.releasing) {
                if (!idleOnly) screen.closeRequested = true
                return false
            }
            screen.releasing = true
        }
        dispatch {
            var idleAttempt = idleOnly
            do {
                val confirmed = try { settleResources(screen.taskId); true } catch (_: Exception) { false }
                val retry = synchronized(lock) {
                    val requested = idleAttempt && !confirmed && screen.closeRequested
                    screen.closeRequested = false
                    if (!requested && parked[screen.taskId] === screen) {
                        if (confirmed) parked.remove(screen.taskId) else {
                            screen.cleanupFailed = true
                            // An occupied display may empty later. Retry on the idle interval, not every tick.
                            screen.idleSince = clock()
                        }
                        screen.releasing = false
                        lock.notifyAll()
                    }
                    requested
                }
                idleAttempt = false
            } while (retry)
            parkedCleanupChanged()
            changed()
        }
        return synchronized(lock) { parked[screen.taskId] !== screen }
    }

    fun snapshot(): List<Map<String, Any?>> = synchronized(lock) { (entries.values + retiring).distinct() }.map { task ->
        val state = task.retired ?: task.tasks.snapshot()
        val at = clock()
        val extra = synchronized(lock) {
            val waitingApp = if (task.waitingSince == null || appBlockers(task, task.waitingApps, task.waitingUnknownApp).isEmpty()) null
                else if (task.waitingUnknownApp) mapOf("kind" to "unknown")
                else task.waitingApps.firstOrNull { appBlockers(task, setOf(it), false).isNotEmpty() }
                    ?.let { mapOf("kind" to "known", "packageName" to it.packageName) }
            mapOf("sessionId" to task.sessionId, "runId" to task.runId,
            "identity" to if (task.sessionId == null) "legacy" else "session",
            "backgroundSlot" to (task in backgroundHolders || parked.containsKey(state.id)),
            "parkedDisplay" to parked[state.id]?.status(),
            "waitingForScreen" to task.waitingScreens.firstOrNull { screen ->
                when (screen) {
                    PhoneScreen.MAIN -> mainHolder != null && mainHolder !== task
                    PhoneScreen.BACKGROUND -> needsBackgroundSlot(task, task.waitingScreens) &&
                        heldSlotCount() >= backgroundCapacity()
                }
            }?.name?.lowercase(), "waitingForApp" to waitingApp,
            "waitingForMs" to task.waitingSince?.let { (at - it).coerceAtLeast(0L) }, "pendingCalls" to task.pending,
            "retiring" to (task.retired != null), "settling" to task.closing, "cleanupFailed" to (task.cleanupFailed || parked[state.id]?.cleanupFailed == true),
            "finishing" to (task.closing || task.cleanupFailed || task.retired != null || task.endRequested && !task.endSettled), "draining" to (task.running && task.pending == 0),
            "stopped" to (task.retired != null || task.stopped || state.stopped || task.sessionId in stoppedSessions), "generation" to state.lifecycle,
            "completion" to task.completion, "endedRunId" to task.finished?.let { task.runId }, "endedGeneration" to task.finished?.lifecycle) }
        state.toMap() + extra + if (task.retired != null) mapOf("active" to false) else emptyMap()
    }

    /** Short registry -> Tasks commit; callbacks cannot cancel a successor in this record. */
    fun stop(task: Task, owner: PhoneTasks.Owner, reason: String): Boolean =
        stopCommitted(task) { task.tasks.stopForOwner(owner, reason) }

    fun stop(task: Task, expected: PhoneTasks.Snapshot, reason: String): Boolean =
        stopCommitted(task) { task.tasks.stopForSnapshot(expected, reason) }

    fun stop(task: Task, reason: String): Boolean = stop(task, task.tasks.snapshot(), reason)

    private fun stopCommitted(task: Task, commit: () -> PhoneTasks.Change?): Boolean {
        val (change, oldScreens) = synchronized(lock) {
            if (!registered(task) || task.cancelling) return false
            val committed = commit() ?: return false
            task.parkEpoch = null
            claimCancellation(task, committed.snapshot)
            committed to parked.values.filter { it.launch == callerLaunch && it.domain === task.companionDomain && it.session == task.sessionId }
        }
        try {
            cancelScope(task, change.snapshot)
            oldScreens.forEach(::releaseParked)
        } finally {
            try { task.tasks.publish(change) } finally { cancellationFinished(task) }
        }
        return true
    }

    /** An old listener snapshot may never interrupt or dismiss work in a later scope. */
    fun onInactive(task: Task, state: PhoneTasks.Snapshot): Boolean {
        if (state.active) return false
        val claimed = synchronized(lock) {
            if (!registered(task) || task.cancelling || task.cancelledLifecycle == state.lifecycle) return false
            // A registry run may already own the slot but not yet have called begin().
            // Non-stop idle/end notices cannot cancel that successor reservation. A real
            // stop advances admissionEpoch, so the reserved old call cannot begin afterward.
            if (!state.stopped && task.running) return false
            task.tasks.runIfInactive(state) { claimCancellation(task, state) }
        }
        if (!claimed) return false
        try { cancelScope(task, state) } finally { cancellationFinished(task) }
        return true
    }

    private fun registered(task: Task) = entries[Key(task.sessionId, task.runId)] === task && task.retired == null

    // Registry is held after an exact Tasks stop commit (epoch advanced) or inside its inactive guard. Memory only.
    private fun claimCancellation(task: Task, state: PhoneTasks.Snapshot) {
        task.cancelling = true
        task.cancelledLifecycle = state.lifecycle
        if (state.stopped) {
            task.skillScope?.let {
                it.cancelled = true
                if (state.stopSource == PhoneTasks.StopSource.USER) it.userStopped = true
            }
            // An accepted run end already fences this run; cleanup must not stop its successor.
            if (task.sessionId != null && !task.endRequested) {
                if (state.stopSource == PhoneTasks.StopSource.USER) recoverableStoppedSessions -= task.sessionId
                else if (task.sessionId !in stoppedSessions) recoverableStoppedSessions += task.sessionId
                task.stopped = true
                stoppedSessions += task.sessionId
            }
        }
        lock.notifyAll()
    }

    private fun cancellationFinished(task: Task) {
        synchronized(lock) { task.cancelling = false; lock.notifyAll() }
        settleInactive(task)
        changed()
    }

    fun resume(task: Task, expected: PhoneTasks.Snapshot = task.tasks.snapshot()): Boolean {
        val changes = synchronized(lock) {
            if (!registered(task) || retiring.any { it.cancelling }) return false
            val current = task.tasks.snapshot()
            if (current.id != expected.id || current.lifecycle != expected.lifecycle) return false
            val records = entries.values.filter { it.sessionId == task.sessionId }
            if (records.any { it.pending > 0 || it.running || it.closing || it.cancelling || it.cleanupFailed || !it.resourcesReleased || it.skillScope?.settled == false || it.journalRecord != null && !it.tasks.isActive }) return false
            // Commit clearStop/unpause while admission is still fenced. Publication is lock-free.
            val committed = records.map { record ->
                val expected = record.tasks.snapshot()
                val change = record.tasks.resumeForSnapshot(expected) ?: return false
                record to change
            }
            task.sessionId?.let { recoverableStoppedSessions -= it }
            stoppedSessions -= task.sessionId
            records.forEach { it.stopped = false }
            committed
        }
        changes.forEach { (record, change) -> record.tasks.publish(change) }
        changed()
        return true
    }
    fun finish(task: Task, expected: PhoneTasks.Snapshot = task.tasks.snapshot()): PhoneTasks.Owner? {
        if (task.sessionId != null) return null // Modern completion only accepts exact host run-end.
        val until = System.nanoTime() + 3_000_000_000L
        synchronized(lock) {
            while (task.closing) {
                val left = (until - System.nanoTime()) / 1_000_000
                if (left <= 0) return null
                lock.wait(minOf(left, 100))
            }
        }
        return settle(task, explicitFinish = true, expected = expected)
    }
    /** Learning observes all engine turns; only a real phone admission consumes a registry end slot. */
    internal fun admitSkillEnd(sessionId: String, runId: String, completion: String, current: () -> Boolean): Task? = synchronized(lock) {
        if (!current()) return null
        if (!entries.containsKey(Key(sessionId, runId))) null else admitEnd(sessionId, runId, completion)
    }

    /** Actual host turn/end, not an inferred idle edge. Keep intent until native calls drain. */
    fun admitEnd(sessionId: String, runId: String, completion: String = "unknown"): Task? = admitEndFrom(sessionId, runId, completion, null)

    internal fun admitEndFrom(sessionId: String, runId: String, completion: String = "unknown",
                              companionDomain: CompanionDomain?): Task? = synchronized(lock) {
        val key = Key(sessionId, runId)
        if (entries[key]?.let { it.companionDomain !== companionDomain } == true) return null
        if (!reserve(key)) throw CapacityExceeded()
        if (endedRuns.putIfAbsent(key, completion) != null) return null // First accepted classification is immutable.
        // Only this run's end can release its stop. A late or repeated end cannot resume a successor.
        val task = entries[key] ?: return null
        task.parkEpoch = epoch.takeUnless { task.stopped || task.tasks.snapshot().stopped || task.sessionClosed }
        task.stopped = false
        if (entries.values.none { it.sessionId == sessionId && it.stopped }) {
            stoppedSessions -= sessionId
            recoverableStoppedSessions -= sessionId
        }
        if (task.endRequested) return null
        task.skillScope?.let { skill ->
            skill.endOwner = task.tasks.activeOwner()?.takeIf {
                it.taskId == skill.owner.taskId && it.lifecycle == skill.owner.lifecycle
            }
        }
        task.endRequested = true
        task.completion = completion
        task.ending = true
        lock.notifyAll()
        task
    }

    fun settleEnd(task: Task) {
        task.tasks.cancelPending()
        val original = synchronized(lock) { task.activeWorker }
        original?.interruptCurrent(task.tasks)
        val retryTaskId = synchronized(lock) {
            task.ending = false
            if (!task.resourcesReleased && (task.cleanupFailed || task.closing)) {
                (task.retired ?: task.tasks.snapshot()).id
            } else null
        }
        completeEnd(task, retryTaskId)
        changed()
    }

    private fun completeEnd(task: Task, retryTaskId: Long? = null) {
        settle(task, explicitFinish = false, retryTaskId = retryTaskId)
    }

    fun completed(taskId: Long, runId: String, generation: Long): PhoneTasks.Owner? {
        val task = task(taskId) ?: return null
        return synchronized(lock) {
            val owner = task.finished?.takeIf { task.runId == runId && it.lifecycle == generation } ?: return null
            if (task.returnClaimed || lastAdmitted[task.sessionId] !== task || !task.tasks.isCurrent(owner)) return null
            task.returnClaimed = true
            owner
        }
    }

    fun ownerCurrent(taskId: Long, owner: PhoneTasks.Owner): Boolean {
        val task = task(taskId) ?: return false
        return synchronized(lock) { lastAdmitted[task.sessionId] === task } && task.tasks.isCurrent(owner)
    }

    fun stopAll(reason: String, source: PhoneTasks.StopSource = PhoneTasks.StopSource.ENVIRONMENT) {
        data class PendingStop(val task: Task, val change: PhoneTasks.Change, val ownsCancellation: Boolean)
        val oldScreens: List<Parked>
        val pending = synchronized(lock) {
            oldScreens = parked.values.toList()
            epoch++
            selfCheck?.sealed = true
            entries.values.map { task ->
                // A prior cancellation keeps responsibility for its external work. Still
                // invalidate this lifetime now. An idle record must not gain a stop hold or
                // a session fence merely because the screen/service disappeared.
                val ownsCancellation = !task.cancelling
                val change = task.tasks.stopActiveDeferred(reason, source)
                claimCancellation(task, change.snapshot)
                PendingStop(task, change, ownsCancellation)
            }
        }
        // Every pre-existing owner/admission is invalid before the first external callback.
        // A new record admitted after the batch unlocks is a separate, later admission.
        var failure: Throwable? = null
        for ((task, change, ownsCancellation) in pending) {
            try {
                if (ownsCancellation) {
                    try { cancelScope(task, change.snapshot) }
                    finally {
                        try { task.tasks.publish(change) }
                        finally { cancellationFinished(task) }
                    }
                } else {
                    task.tasks.publish(change)
                }
            } catch (error: Throwable) {
                // One callback must not strand the other already-claimed cancellations.
                if (failure == null) failure = error
            }
        }
        oldScreens.forEach(::releaseParked)
        failure?.let { throw it }
    }
    fun retire() {
        val workers: List<SerialWorker>
        val oldScreens: List<Parked>
        val old = synchronized(lock) {
            oldScreens = parked.values.toList()
            resetting = true
            selfCheck?.sealed = true
            epoch++
            workers = ((entries.values + retiring).mapNotNull { it.backgroundWorker } + mainWorker).distinct()
            entries.values.toList().also { records ->
                for (task in records) {
                    task.skillScope?.cancelled = true
                    task.retired = task.tasks.snapshot()
                    if (!task.resourcesReleased || task.pending > 0 || task.running || task.closing || task.cancelling || task.journalRecord != null) retiring += task
                }
                entries.clear()
                endedRuns.clear()
                retainedRuns.clear()
                removedHostSessions.clear()
                stoppedSessions.clear()
                recoverableStoppedSessions.clear()
                lastAdmitted.clear()
                lock.notifyAll()
            }
        }
        // Never reset the shared legacy lifecycle after exposing its next launch's admission.
        old.forEach { it.tasks.invalidateOwners(); it.tasks.endTask() }
        workers.forEach { it.retire() }
        synchronized(lock) {
            legacy = Task(null, null, legacy.tasks, legacy.core)
            entries[Key(null, null)] = legacy
            resetting = false
            lock.notifyAll()
        }
        // Holders still point to old records. Their callbacks only remove their own leases.
        old.forEach(::settleInactive)
        oldScreens.forEach(::releaseParked)
        changed()
    }
    /** The union of active records and ended-before-call fences shares one budget. Lock held. */
    private fun reserve(key: Key): Boolean {
        if (key in retainedRuns) return true
        if (retainedRuns.size >= maxRuns) return false
        retainedRuns += key
        return true
    }

    class CapacityExceeded : IllegalStateException(CAPACITY_MESSAGE)

    companion object {
        // l10n:keep agent resource admission
        private const val BACKGROUND_UNAVAILABLE = "后台屏当前无法接纳新任务，本次没有操作。请检查后台通道状态后重试。"
        private const val PARKED_MESSAGE = "旧后台屏尚未确认释放，本次没有操作。下次后台请求会自动重试清理，不会重放旧动作。" // l10n:keep agent resource result
        internal const val PARK_IDLE_MS = 10 * 60 * 1000L
        private const val MAX_APPS_PER_SCOPE = 16
        // An implementation memory bound, not a measured throughput limit. Never evict a fence.
        const val MAX_RUNS_PER_LAUNCH = 256
        // l10n:keep agent lifecycle capacity result
        const val CAPACITY_MESSAGE = "本次引擎保留的手机任务生命周期已达上限，不能安全接收新任务。请重启本地引擎后重试；已有任务仍可结束。"
    }

}
