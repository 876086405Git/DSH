package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.background.Reasons
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneTaskTrace
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillReplaySelections
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillOutcomes
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.DispatchTargetMatch
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.time.ZoneId
import java.time.LocalDate
import java.time.format.DateTimeParseException
import java.time.temporal.ChronoUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

enum class A11yState { CONNECTED, ENABLED_NOT_CONNECTED, DISABLED }

/** What the core needs from the device; [PhoneControl] on Android, a fake in the JVM tests. */
interface PhoneEnv {
    val installedPackage: String get() = SafetyRules.OWN_PACKAGE
    /** The master switch. */
    fun enabled(): Boolean
    fun policies(): PhonePolicies
    fun isLocked(): Boolean
    fun gate(): UserGate?
    fun driver(screen: PhoneScreen): PhoneDriver?
    fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner): PhoneDriver? = driver(screen)
    /** Original managed task resource only; must not connect, create or open. */
    fun existingReplayDriver(owner: PhoneTasks.Owner, app: PhoneAppIdentity): PhoneDriver? = null
    fun a11yState(): A11yState
    /** Why the background display can't be used, as a sentence for the model. */
    fun backgroundUnavailable(): String
    fun system(): SystemApi
    fun androidShell(): PhoneShellExecutor? = null
    fun uiText(): PhoneUiText = PhoneUiText.DEFAULT
    fun zone(): ZoneId
    /** Tells the person what to fix (accessibility off, …); at most once per task and kind. */
    fun notifyFix(kind: String)
    /** New native task only, under its current-owner check; no rendering or IO. */
    fun onTaskStarted(owner: PhoneTasks.Owner) {}
    /**
     * Before `handoff`, strictly release only this call's original background resource.
     * Cleanup may outlive the active Owner; it must never adopt a successor's resource.
     */
    fun beforeHandoff(screen: PhoneScreen, owner: PhoneTasks.Owner): String? = null
    fun sleep(ms: Long) = Thread.sleep(ms)
    fun nowMs(): Long = SerialWorker.now()
    /** Pure native skill lookup/substitution; returned plans use the ordinary runtime. */
    fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner): Either<String, PhonePlan> =
        Either.Left("当前技能没有可执行脚本，或技能计划接口尚未提供。") // l10n:keep
    /** Same lookup, with a call-local memory callback even if preparation finishes after interruption. */
    fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner,
                         onPrepared: (PhonePlan) -> Unit): Either<String, PhonePlan> =
        resolvePlanSkill(name, params, owner).also { if (it is Either.Right) onPrepared(it.value) }
    /** Current run memory only; observing a repair candidate never changes action admission. */
    fun skillRepairTarget(owner: PhoneTasks.Owner): PlanAction.Tap? = null
    /** Synchronous projection only: the original plan is transient and must not be retained. */
    fun recordPlanRun(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult,
                      traceStart: Int?, traceEnd: Int?) {}
}

/**
 * Runs the fixed tool set: argument checks, screen-id routing (`s` main / `b` background,
 * never falling back across screens), the safety rules, the selected serial worker with per-call budgets,
 * the post-action screen, and the action log. [call] is what the MCP server invokes.
 */
class PhoneCore(
    private val env: PhoneEnv,
    val tasks: PhoneTasks,
    val log: ActionLog,
    val worker: SerialWorker = SerialWorker("dsh-phone"),
    val skillTrace: PhoneTaskTrace = PhoneTaskTrace(),
    private val onExecution: (PhoneTasks.Owner) -> (((() -> Unit) -> Boolean)?) = { owner ->
        { update -> tasks.runIfCurrent(owner, update) }
    },
) {
    /** Enabled only on a private, receiver-owned Core, never on a transport-shared legacy task. */
    @Volatile internal var debugProbeDiagnostics = false

    private val ui: PhoneUiText get() = env.uiText()
    val safety = SafetyGate(env::policies, tasks, env::gate, uiText = env.uiText(), installedPackage = env.installedPackage)

    // An abandoned body may overlap a later execution of the same Owner. Keep its display
    // serial with that body, not a mutable Core-wide field or a fresh lookup when say runs.
    private val executionStatus = ThreadLocal<((() -> Unit) -> Boolean)>()

    /** The overlay's status line; 免确认 stays visible the whole time nothing is asked. */
    private fun say(owner: PhoneTasks.Owner, text: String) {
        if (!current(owner)) return
        val guard = executionStatus.get() ?: return
        env.gate()?.status(if (safety.waived()) ui.get("phone_waived_status", "免确认 · %1\$s", text) else text, guard) // l10n:keep test default
    }

    /** The screen of the last screen-based call, for `handoff`. */
    @Volatile private var lastScreen: PhoneScreen = PhoneScreen.MAIN
    private val handoffLock = Any()
    private class HandoffWait(val owner: PhoneTasks.Owner, val takeover: HandoffTakeover?, var userTookOver: Boolean = false)
    private var handoffWait: HandoffWait? = null

    internal fun mayTakeOver(owner: PhoneTasks.Owner): Boolean =
        current(owner) && env.enabled() && !env.isLocked()

    /** A click while the card is open joins its existing MAIN lease. A concurrent Continue
     * cannot take its main-screen observation until this transfer has returned. */
    internal fun duringHandoff(owner: PhoneTasks.Owner, takeover: HandoffTakeover? = null, transfer: () -> Boolean): Boolean = synchronized(handoffLock) {
        val waiting = handoffWait ?: return false
        if (takeover != null && waiting.takeover !== takeover) return false
        if (waiting.owner.taskId != owner.taskId || waiting.owner.lifecycle != owner.lifecycle || !tasks.isCurrent(owner)) return false
        if (transfer()) waiting.userTookOver = true
        true
    }

    private fun awaitHandoff(owner: PhoneTasks.Owner, background: Boolean, ask: (HandoffTakeover?) -> HandoffResult): Pair<HandoffResult, Boolean> {
        val wait = HandoffWait(owner, if (background) HandoffTakeover(owner) else null)
        synchronized(handoffLock) { handoffWait = wait }
        val result = try { ask(wait.takeover) } finally {
            synchronized(handoffLock) { if (handoffWait === wait) handoffWait = null }
        }
        return result to wait.userTookOver
    }

    private data class SeenFrame(val owner: PhoneTasks.Owner, val driver: PhoneDriver, val id: String,
                            val frame: RuntimeFrame?, val previous: RuntimeFrame? = null, val context: Any? = null) {
        fun belongsTo(value: PhoneTasks.Owner) = owner.taskId == value.taskId && owner.lifecycle == value.lifecycle
        fun frames() = listOfNotNull(frame, previous)
        fun contains(value: String) = id == value || previous?.snapshot?.id == value
    }
    // Working captures may remain private to an invocation. Only output advances the public window.
    private val runtimeFrames = mutableMapOf<PhoneScreen, SeenFrame>()
    private val publishedFrames = mutableMapOf<PhoneScreen, SeenFrame>()
    @Volatile private var observedScreen: Pair<PhoneTasks.Owner, PhoneScreen>? = null

    /** The current task's last returned screen; a task without an observation starts on MAIN. */
    fun lastObservedScreen(): PhoneScreen {
        val owner = tasks.activeOwner() ?: return PhoneScreen.MAIN
        return observedScreen?.takeIf { it.first.taskId == owner.taskId && it.first.lifecycle == owner.lifecycle }
            ?.second ?: PhoneScreen.MAIN
    }

    /**
     * The task's last hard refusal (密码框, 系统设置, 不碰名单), for the `handoff` that usually
     * follows it: the card says which rule it was. Cleared by a write that went through, a new
     * task, or the handoff it named.
     */
    @Volatile private var refusal: Pair<PhoneTasks.Owner, HandoffCause>? = null

    private data class Out(
        val text: String,
        val error: Boolean = false,
        val screen: ScreenSnapshot? = null,
        val app: String? = null,
        val summary: String? = null,
        val decision: String? = null,
        val planResult: PhonePlanResult? = null,
        val openedPackage: String? = null,
        /** All sources represented in the body, including capture-based target diagnostics. */
        val readSources: Set<String> = emptySet(),
        val targetSensitive: Boolean? = null,
        val inputLabel: String? = null,
        val inputPackage: String? = null,
        val acknowledgementSources: Set<String>? = null,
        val targetPackage: String? = null,
        val traceIndex: Int? = null,
        /** One collection batch and its attached screen were authorized together. */
        val readPolicy: PhonePolicies? = null,
        val sensitiveWriteAcknowledged: Boolean = false,
        /** Native TYPE accepted on this route, independent of submit or page completion. */
        val acknowledgedInputOn: PhoneScreen? = null,
        val candidates: List<PlanCandidate> = emptyList(),
        /** RUN serializes screen text through planResult; retain typed delivery metadata separately. */
        val returnedObservation: ScreenSnapshot? = null,
        val probeCollection: PhoneProbeCollection? = null,
    )

    /** One invocation's plan; MAIN system launches are refreshed after resource admission. */
    internal class PreparedCall(
        val name: String, val args: Args, val owner: PhoneTasks.Owner,
        val screens: List<PhoneScreen>, val launch: SystemLaunch? = null,
        val requestedApp: AppEntry? = null,
        internal val replay: PhoneSkillReplaySelections.Selection? = null,
        internal val replaySelections: PhoneSkillReplaySelections? = null,
        internal val replayOutcomes: PhoneSkillOutcomes? = null,
        internal val replayDriver: PhoneDriver? = null,
        private val replayApp: PhoneAppIdentity? = null,
        private val plannedApps: Set<PhoneAppIdentity> = emptySet(),
        private val backgroundPlanOpen: Boolean = false,
        internal val runtimePlan: PhonePlan? = null,
        internal val runtimeOpens: Map<PlanAction.Open, Either<RuntimeDispatch, PreparedCall>> = emptyMap(),
        internal val planCompletion: PlanCallCompletion? = null,
    ) {
        // Only Sessions reads/writes acquisition under its registry lock; never a Core-wide grant.
        // Set only by a local user takeover, after binding the exact active Tasks owner.
        internal var userTakeover: (() -> String)? = null
        internal var borrowedMainForBackgroundOpen = false
        internal var operatorWriteRetry: OperatorWriteRetry? = null
        internal var operatorObservationOnly = false
        @Volatile internal var backgroundOpenConfirmed = false
        // The new plan approval exited before any interpreter step could dispatch.
        @Volatile internal var planPreflightRejected = false
        val knownApp: PhoneAppIdentity? get() = (launch?.target as? SystemTarget.Known)?.app?.identity ?: replayApp
        val knownApps: Set<PhoneAppIdentity> get() = plannedApps + listOfNotNull(knownApp)
        val borrowsMainForBackgroundOpen: Boolean get() =
            (name == PhoneToolCatalog.OPEN && args.bool("background") == true) || backgroundPlanOpen
        // A MAIN observation has no trustworthy window UID. BG open only queries the
        // selected package on MAIN before moving it; its actual target is checked by T1a.
        val unknownApp: Boolean get() = PhoneScreen.MAIN in screens && !borrowsMainForBackgroundOpen
        internal fun closePlan(outcome: PlanOutcome = PlanOutcome.STOPPED, warnings: List<String> = runtimePlan?.warnings.orEmpty()) {
            planCompletion?.closeOnce(PhonePlanResult(outcome, stoppedAt = 1, warnings = warnings))
        }
    }

    /** Only a first claimed native Selection reaches this path; public args never construct it. */
    internal fun prepareReplayCall(selection: PhoneSkillReplaySelections.Selection,
        selections: PhoneSkillReplaySelections, outcomes: PhoneSkillOutcomes,
        owner: PhoneTasks.Owner): Either<ToolOutput, PreparedCall> {
        if (!env.enabled() || !selection.sourceCurrent() || !selections.current(selection))
            return Either.Left(ToolOutput("原手机路线来源已失效，未执行。", isError = true)) // l10n:keep replay result
        val screen = SkillReplaySupport.screen(selection.bundle.route)
            ?: return Either.Left(ToolOutput("当前执行器不支持这条完整路线，未执行。", isError = true)) // l10n:keep replay result
        val app = PhoneAppIdentity(selection.app.packageName, selection.app.uid)
        val originalDriver = if (screen == PhoneScreen.BACKGROUND) {
            env.existingReplayDriver(owner, app)?.takeIf { it.screen == PhoneScreen.BACKGROUND }
                ?: return Either.Left(ToolOutput("原任务没有已就绪的目标后台屏，未执行；不会连接或另开应用。", isError = true)) // l10n:keep replay result
        } else null
        val key = PhoneSkillOutcomes.Key(selection.request.name, selection.request.revision, selection.bundle.routeSha256)
        if (outcomes.begin(selection.invocation, key) !in setOf(PhoneSkillOutcomes.Result.SAVED, PhoneSkillOutcomes.Result.UNCHANGED))
            return Either.Left(ToolOutput("路线结果记录不可用，未执行。", isError = true)) // l10n:keep replay result
        return Either.Right(PreparedCall(REPLAY, Args(emptyMap()), owner, listOf(screen),
            replay = selection, replaySelections = selections, replayOutcomes = outcomes,
            replayDriver = originalDriver, replayApp = app.takeIf { screen == PhoneScreen.BACKGROUND }))
    }

    private fun replay(call: PreparedCall, scope: SerialWorker.Scope, owner: PhoneTasks.Owner): Out {
        val selection = checkNotNull(call.replay)
        val selections = checkNotNull(call.replaySelections)
        val outcomes = checkNotNull(call.replayOutcomes)
        fun live() = current(owner) && !tasks.isPaused && !env.isLocked() && env.enabled() &&
            selection.sourceCurrent() && selections.current(selection)
        fun stop(reason: String): Out = Out(reason + " 已停止路线，不会自动重试；请交回用户或模型。", // l10n:keep replay result
            error = true, summary = REPLAY, decision = "handed_back")
        if (!live()) return stop("原任务或路线已不可继续。") // l10n:keep replay result
        val screen = call.screens.single()
        val driver = if (screen == PhoneScreen.BACKGROUND) {
            call.replayDriver ?: return stop("原后台屏已不可用。") // l10n:keep replay result
        } else when (val result = driverFor(screen, owner)) {
            is Either.Left -> return stop(result.value)
            is Either.Right -> result.value
        }
        for (step in selection.bundle.route.steps) {
            if (!live()) return stop("原任务或路线已不可继续。") // l10n:keep replay result
            val plan = when (val result = driver.prepareSkillReplayStep(SkillReplayStep(selection.app, step))) {
                is Either.Left -> return stop(result.value)
                is Either.Right -> result.value
            }
            plan.use {
                val packages = plan.before.readPackages + selection.app.packageName
                safety.checkReadSources(env.policies(), packages)?.let { return stop(it.message) }
                val target = plan.target
                var confirmed = false
                val refusal = AtomicReference<SafetyGate.Result.No?>(null)
                fun writeVerdict() = safety.checkWrite(WriteKind.TAP, target, selection.app.packageName,
                    target?.appLabel, null, false, null, null, screen, null)
                if (!plan.alreadySatisfied) {
                    if (target == null) return stop("当前页面没有唯一可操作目标。") // l10n:keep replay result
                    val verdict = writeVerdict()
                    when (val result = safety.resolve(verdict, scope, owner)) {
                        is SafetyGate.Result.No -> return stop(result.message)
                        is SafetyGate.Result.Go -> confirmed = verdict is SafetyGate.Verdict.Confirm
                    }
                }
                fun allowed(): Boolean {
                    if (!live() || refusal.get() != null) return false
                    val read = safety.checkReadSources(env.policies(), packages)
                    if (read != null) refusal.compareAndSet(null, SafetyGate.Result.No(read.message, "refused:${read.rule}"))
                    if (!plan.alreadySatisfied && refusal.get() == null) {
                        val denied = when (val verdict = writeVerdict()) {
                            is SafetyGate.Verdict.Refuse -> SafetyGate.Result.No(verdict.message, "refused:${verdict.rule}")
                            is SafetyGate.Verdict.Confirm -> if (confirmed) null else SafetyGate.Result.No(
                                "策略已变化，原确认不足。", "refused:policy-changed") // l10n:keep replay result
                            SafetyGate.Verdict.Allow -> null
                        }
                        if (denied != null) refusal.compareAndSet(null, denied)
                    }
                    return refusal.get() == null
                }
                if (!allowed()) return stop(refusal.get()?.message ?: "原任务或路线已不可继续。") // l10n:keep replay result
                // Durable uncertainty marker precedes a possible click, outside all driver/Tasks locks.
                // It is NOT evidence that dispatch happened. A known no-attempt result stays not_started.
                if (!plan.alreadySatisfied && outcomes.markDispatch(selection.invocation) !in
                    setOf(PhoneSkillOutcomes.Result.SAVED, PhoneSkillOutcomes.Result.UNCHANGED))
                    return stop("路线结果记录暂不可写，未开始下一动作。") // l10n:keep replay result
                if (!plan.alreadySatisfied) skillTrace.markIncomplete(owner, PhoneTaskTrace.Gap.UNSUPPORTED_EFFECT)
                // Replay accounting owns this typed route; do not silently omit it from an otherwise
                // complete Phase1 recording and later certify that shortened recording as reusable.
                try {
                    val result = plan.perform(::allowed)
                    if (plan.attempted) selections.dispatched(selection)
                    else if (plan.dispatchUncertain) {
                        selections.dispatchUncertain(selection)
                        return stop("写请求回执不完整，无法排除已有作用；请核对，不要重新执行。") // l10n:keep replay result
                    }
                    if (!live()) return stop("任务或来源在步骤期间失效，结果未获完整核对。") // l10n:keep replay result
                    refusal.get()?.let { return stop(it.message) }
                    val witness = result.navigationWitness
                    if (!result.ok || plan.post != SkillReplayPost.SATISFIED || witness == null ||
                        witness.uid != selection.app.uid || witness.version != selection.app.version ||
                        witness.updated != selection.app.updated || witness.signingDigest != selection.app.signers) {
                        if (result.ok && plan.post == SkillReplayPost.DIFFERENT) selections.failedPost(selection)
                        return stop("步骤预期状态未获同次真实后读证明；已开始的动作可能已有部分效果。") // l10n:keep replay result
                    }
                    val snapshot = result.screen ?: return stop("步骤缺少同次后读。") // l10n:keep replay result
                    val policy = env.policies()
                    safety.checkReadSources(policy, snapshot.readPackages + selection.app.packageName)?.let { return stop(it.message) }
                    if (snapshot.hidden) return stop("当前后读不可公开。") // l10n:keep replay result
                } finally {
                    if (plan.attempted) selections.dispatched(selection)
                    else if (plan.dispatchUncertain) selections.dispatchUncertain(selection)
                }
                if (!live() || !selections.completed(selection)) return stop("步骤核对后任务已失效。") // l10n:keep replay result
            }
        }
        if (!live()) return stop("路线完成前原任务已失效。") // l10n:keep replay result
        selections.verified(selection)
        return Out("路线各步骤均取得当前页面预期状态的有限核对；这不证明应用外部业务完成。", // l10n:keep replay result
            summary = REPLAY, decision = "ok")
    }

    /** Sessions owns begin/callStarted; initial PM preparation runs before resource admission. */
    internal fun prepareCall(name: String, args: Map<String, Any?>, owner: PhoneTasks.Owner,
                             exactOpenPackage: Boolean = false, remainingMs: () -> Long = { MAX_TOTAL_MS }): Either<ToolOutput, PreparedCall> {
        val completion = planCompletion(name)
        val result = try { ownedPlanPreparation(name, owner) {
            prepare(name, Args(args.toMap()), owner, completion = completion, exactOpenPackage = exactOpenPackage)
        } }
        catch (_: InterruptedException) { Thread.currentThread().interrupt(); Either.Left(stoppedOut(name)) }
        catch (e: Exception) { Either.Left(failedOut(name, e)) }
        return when (result) {
            is Either.Left -> {
                val terminal = if (completion != null && remainingMs() <= 0) {
                    val message = "本次手机调用总期限已到，计划尚未开始执行。" // l10n:keep agent deadline result
                    Out("", error = true, summary = name, decision = "timeout",
                        planResult = PhonePlanResult(PlanOutcome.TIMEOUT, stoppedAt = 1, message = message))
                } else result.value
                val visible = withPlanWarnings(terminal, completion)
                completion?.closeOnce(visible.planResult ?: PhonePlanResult(runtimeOutcome(terminal), stoppedAt = 1))
                tasks.touch(owner)
                Either.Left(output(name, owner, visible))
            }
            is Either.Right -> result
        }
    }

    /** Skill IO waits before a screen worker exists. Stop the exact waiting call, without
     * retaining a pool thread or interrupting its successor after preparation detaches. */
    private fun <T> ownedPlanPreparation(name: String, owner: PhoneTasks.Owner, block: () -> T): T {
        if (name != PhoneToolCatalog.RUN) return block()
        val lock = Any()
        var runner: Thread? = Thread.currentThread()
        val changed: (PhoneTasks.Snapshot) -> Unit = {
            if (!tasks.isCurrent(owner)) synchronized(lock) { runner?.interrupt() }
        }
        tasks.addListener(changed)
        try {
            if (!tasks.isCurrent(owner)) throw InterruptedException()
            return block()
        } finally {
            synchronized(lock) { runner = null }
            tasks.removeListener(changed)
        }
    }

    /** Null means no admission cancellation has been recorded. */
    internal fun call(prepared: PreparedCall, executionWorker: SerialWorker, remainingMs: () -> Long = { MAX_TOTAL_MS },
                      deadlineReached: () -> Boolean? = { null }, deadlineElapsedMs: Long? = null): ToolOutput =
        runCall(prepared.name, prepared.args, AtomicReference<PhoneTasks.Owner?>(prepared.owner), prepared, executionWorker,
            remainingMs, deadlineReached, deadlineElapsedMs)

    fun call(name: String, args: Map<String, Any?>, admittedOwner: PhoneTasks.Owner? = null): ToolOutput {
        // In flight from here until the result goes back: no turn ends while a call runs (PhoneTasks.finish).
        val owner = AtomicReference(admittedOwner)
        if (admittedOwner == null) tasks.callStarted()
        try {
            return runCall(name, Args(args), owner)
        } finally {
            if (admittedOwner == null) tasks.callEnded(owner.get())
        }
    }

    /** Cheap refusals must not start a native task or acquire a screen lease. */
    internal fun rejection(name: String): ToolOutput? {
        if (name !in PhoneToolCatalog.names && name != FOCUS_TEXT) {
            // l10n:keep agent tool result
            return ToolOutput("没有这个手机工具：$name。可用：${PhoneToolCatalog.names.joinToString("、")}", isError = true)
        }
        if (!env.enabled()) {
            // l10n:keep agent tool result
            return ToolOutput("手机操控已在 DSH 设置里关闭。请用户在 设置 → 手机操控 里打开后重启引擎。", isError = true)
        }
        return null
    }

    private class DeadlineBeforeDispatch : Exception()

    private class DispatchDeadline(val remainingMs: () -> Long, private val admissionDeadlineReached: () -> Boolean?) {
        val reached = AtomicBoolean(false)
        val cancelled = AtomicBoolean(false)
        fun wasCancelled() = cancelled.get() || admissionDeadlineReached() == false
        fun allowed(): Boolean {
            if (reached.get() || cancelled.get()) return false
            if (remainingMs() > 0) return true
            val cause = admissionDeadlineReached()
            if (cause == false || Thread.currentThread().isInterrupted && cause != true) cancelled.set(true)
            else reached.set(true)
            return false
        }
    }

    private fun dispatchRefusal(deadline: DispatchDeadline, summary: String): ActionResult {
        val timedOut = !deadline.wasCancelled() && deadline.reached.get()
        val out = if (timedOut) deadlineOut(summary) else stoppedOut(summary)
        return ActionResult(false, out.text, deadlineReached = timedOut)
    }

    private fun deadlineOut(summary: String) = Out(
        "本次手机调用总期限已到，已停止继续操作；已开始的步骤可能已有部分效果，请先核对，不要自动重试。", // l10n:keep
        error = true, summary = summary, decision = "timeout")

    private data class WorkerCheckpoint(val progress: RuntimeProgress, val inputReceipt: String? = null)

    private data class InputReceipt(val step: Int, val prepared: Boolean = false,
                                    val textApplied: Boolean = false, val completed: Boolean = false) {
        fun message(includeApplied: Boolean = true) = listOfNotNull(
            "输入前的点击已获系统确认。".takeIf { prepared }, // l10n:keep
            when {
                completed -> "输入操作已获系统确认。" // l10n:keep
                textApplied && includeApplied -> "文字输入阶段已获系统确认。" // l10n:keep
                else -> null
            },
        ).joinToString("\n")
    }

    private fun runCall(name: String, args: Args, callOwner: AtomicReference<PhoneTasks.Owner?>, prepared: PreparedCall? = null,
                        executionWorker: SerialWorker = worker, remainingMs: () -> Long = { MAX_TOTAL_MS },
                        deadlineReached: () -> Boolean? = { null }, deadlineElapsedMs: Long? = null): ToolOutput {
        val completion = prepared?.planCompletion ?: planCompletion(name)
        if (prepared?.replay == null) rejection(name)?.let {
            val warnings = completion?.warnings.orEmpty()
            val stopped = PhonePlanResult(PlanOutcome.STOPPED, stoppedAt = 1,
                message = it.text.takeIf { warnings.isNotEmpty() }, warnings = warnings)
            completion?.closeOnce(stopped)
            return if (warnings.isEmpty()) it else ToolOutput(modelPlanText(stopped, emptyList()), it.isError)
                .also { reply -> reply.nativePlanResult = stopped }
        }
        val progress = AtomicReference<WorkerCheckpoint?>(
            if (name == PhoneToolCatalog.RUN) WorkerCheckpoint(RuntimeProgress(1, null, emptyList())) else null)
        val systemReceipt = AtomicReference<Out?>(null)
        val remaining = remainingMs()
        val workerOutcome = if (remaining <= 0) {
            val deadline = deadlineReached()
            if (deadline == false || Thread.currentThread().isInterrupted && deadline != true) SerialWorker.Outcome.Interrupted
            else SerialWorker.Outcome.TimedOut(queued = true)
        } else executionWorker.run(budgetMs(name), remaining, owner = tasks,
            callerDeadlineReached = { deadlineReached() == true }) { scope ->
            if (remainingMs() <= 0) {
                val deadline = deadlineReached()
                if (deadline == false || Thread.currentThread().isInterrupted && deadline != true) throw InterruptedException()
                throw DeadlineBeforeDispatch()
            }
            execute(name, args, scope, callOwner, prepared, progress = progress::set,
                systemReceipt = systemReceipt::set, completion = completion,
                deadline = DispatchDeadline(remainingMs, deadlineReached), deadlineElapsedMs = deadlineElapsedMs)
        }
        // Worker interruption causes are already captured; only the local guard needs decoding.
        val deadlineBeforeDispatch = workerOutcome is SerialWorker.Outcome.Failed && workerOutcome.error is DeadlineBeforeDispatch
        val outcome = if (deadlineBeforeDispatch) SerialWorker.Outcome.TimedOut(queued = false) else workerOutcome
        val owner = callOwner.get()
        if (owner != null && name in TRACE_ACTIONS && outcome !is SerialWorker.Outcome.Done) {
            skillTrace.markIncomplete(owner, PhoneTaskTrace.Gap.UNCERTAIN_RESULT)
        }
        tasks.touch(owner)
        val completed = when (outcome) {
            is SerialWorker.Outcome.Done -> outcome.value
            is SerialWorker.Outcome.TimedOut -> {
                val text = if (deadlineBeforeDispatch) {
                    // l10n:keep agent tool result
                    "这一步尚未开始执行就已超时。"
                } else if (outcome.queued) {
                    // l10n:keep agent tool result
                    "前面的手机操作还没结束，这一步没有执行。稍后再试。"
                } else {
                    // l10n:keep agent tool result
                    "这一步超时了，可能执行了也可能没有。不要自动重试同一个动作：先用 screen 看看现在的屏幕。"
                }
                Out(text, error = true, summary = name, decision = "timeout")
            }
            SerialWorker.Outcome.Interrupted -> if (Thread.currentThread().isInterrupted) callerInterruptedOut(name, owner)
                else stoppedOut(name)
            is SerialWorker.Outcome.Failed -> failedOut(name, outcome.error)
        }
        // A later owner check can reject delivery after the system already returned a receipt.
        // Keep only that text and its audit identity, never a retired owner's screen or numbers.
        val checkpoint = if (outcome is SerialWorker.Outcome.Done) null else progress.get()
        val out = if (outcome is SerialWorker.Outcome.Done) completed else (
            checkpoint?.inputReceipt?.let { Out(it, summary = PhoneToolCatalog.TYPE) } ?: systemReceipt.get()
        )?.let { receipt ->
            completed.copy(text = listOf(completed.text, receipt.text).filter { it.isNotEmpty() }.joinToString("\n"),
                app = receipt.app, summary = receipt.summary)
        } ?: completed
        val interrupted = checkpoint?.progress?.let {
            val result = PhonePlanResult(if (out.decision == "timeout") PlanOutcome.TIMEOUT else PlanOutcome.STOPPED,
                it.currentStep, steps = it.steps.map { step -> step.copy(resolved = null, output = null, satisfiedExpect = null, inputLabel = null, satisfiedUntil = null,
                    expectMetAtDispatch = null, repairRegionAtDispatch = null, observedPostconditions = emptyList(), repairRegionFacts = emptySet(), postconditionClippedSources = emptyList(), projectionConflicts = emptyList(), clippedSources = emptyList(), inputLabelSources = emptyList(), localActions = step.localActions.map { action -> action.copy(resolved = null) }) },
                message = out.text, sourceReadDenied = completion?.sourceReadDenied == true)
            val local = localActionSummary(result.steps.flatMap { step -> step.localActions })
            out.copy(text = if (name == PhoneToolCatalog.RUN) "" else
                listOf(out.text, local).filter { it.isNotEmpty() }.joinToString("\n"), planResult = result)
        }
        val terminal = (interrupted ?: out).let { value ->
            if (owner != null && !current(owner) && value.planResult != null) value.copy(planResult = value.planResult.copy(
                recoveryExpectMetAtDispatch = null, recoveryDispatchPackage = null, steps = value.planResult.steps.map { step -> step.copy(observedPostconditions = emptyList(), repairRegionFacts = emptySet(), postconditionClippedSources = emptyList(),
                    projectionConflicts = emptyList(), clippedSources = emptyList(), inputLabelSources = emptyList(), repairRegionAtDispatch = null,
                    localActions = step.localActions.map { action -> action.copy(resolved = null) }) })) else value
        }.let { withPlanWarnings(it, completion) }
        var reply: ToolOutput? = null
        return try { output(name, owner, terminal).also { reply = it } } finally {
            val completed = completion?.closeOnce(reply?.nativePlanResult ?: terminal.planResult ?:
                PhonePlanResult(runtimeOutcome(terminal), stoppedAt = 1))
            if (completed != null && terminal.planResult != null) reply?.nativePlanResult = completed
        }
    }

    private fun withPlanWarnings(out: Out, completion: PlanCallCompletion?): Out {
        val warnings = completion?.warnings.orEmpty()
        if (warnings.isEmpty()) return out
        val result = out.planResult ?: PhonePlanResult(runtimeOutcome(out), stoppedAt = 1, message = out.text)
        return if (result.warnings == warnings && out.planResult != null) out
            else out.copy(planResult = result.copy(warnings = warnings))
    }

    private fun planCompletion(name: String): PlanCallCompletion? = if (name != PhoneToolCatalog.RUN) null else
        PlanCallCompletion(skillTrace::actionCount, env::recordPlanRun)

    private fun failedOut(name: String, error: Throwable) = Out(
        // l10n:keep agent tool result
        "手机操作出错：${error.javaClass.simpleName}${error.message?.let { "：$it" } ?: ""}",
        error = true, summary = name, decision = "error",
    )

    private fun output(name: String, owner: PhoneTasks.Owner?, out: Out): ToolOutput {
        out.summary?.let { log.add(name, out.app, it, out.decision ?: if (out.error) "error" else "ok") }
        var interjections = emptyList<String>()
        val ownerCurrent = owner == null || tasks.runIfCurrent(owner) {
            if (out.decision == "denied" || out.decision == "refused:no-gate") skillTrace.confirmationUnresolved(owner)
            noteRefusal(name, out.decision, owner)
            interjections = tasks.drainInterjections()
        }
        val visible = if (ownerCurrent) out else {
            val bodies = out.planResult?.steps.orEmpty().mapNotNull { it.output }.filter { it.isNotEmpty() }
            fun withoutCollections(text: String?): String? {
                if (text == null || bodies.isEmpty()) return text
                // The interpreter also keeps the last collection body in its message. Auxiliary
                // refusal messages can append a receipt to it; remove only the known bodies.
                // Mark matches in the original text so a shorter body cannot hide a longer one.
                val hidden = BooleanArray(text.length)
                var changed = false
                for (body in bodies) {
                    var start = text.indexOf(body)
                    while (start >= 0) {
                        java.util.Arrays.fill(hidden, start, start + body.length, true)
                        changed = true
                        start = text.indexOf(body, start + 1)
                    }
                }
                return if (!changed) text else text.filterIndexed { index, _ -> !hidden[index] }.trim().takeIf { it.isNotEmpty() }
            }
            out.copy(text = withoutCollections(out.text).orEmpty(), screen = null, returnedObservation = null, openedPackage = null,
                planResult = out.planResult?.let { result -> result.copy(screen = null, candidates = emptyList(), recoveryExpectMetAtDispatch = null, recoveryDispatchPackage = null,
                    message = withoutCollections(result.message), steps = result.steps.map { step -> step.copy(
                        resolved = null, output = null, satisfiedExpect = null, inputLabel = null, satisfiedUntil = null, expectMetAtDispatch = null, repairRegionAtDispatch = null, observedPostconditions = emptyList(), repairRegionFacts = emptySet(), postconditionClippedSources = emptyList(), projectionConflicts = emptyList(), clippedSources = emptyList(), inputLabelSources = emptyList(),
                        localActions = step.localActions.map { action -> action.copy(resolved = null) }) }) })
        }
        val text = if (name == PhoneToolCatalog.RUN && visible.planResult != null) modelPlanText(visible.planResult, interjections) else buildString {
            // l10n:keep agent tool result
            for (line in interjections) append("用户插话：「").append(line).append("」\n\n")
            append(visible.text)
            visible.screen?.let { if (visible.text.isNotEmpty()) append("\n\n"); append(it.text) }
        }
        val image = visible.screen?.image
        return ToolOutput(text, visible.error, image, if (image != null) visible.screen.imageMime else null).also {
            if (debugProbeDiagnostics && !visible.error && owner != null && ownerCurrent) visible.screen?.takeUnless { shown -> shown.hidden }?.let { shown ->
                if (safety.checkReadSources(env.policies(), shown.readPackages + listOfNotNull(shown.packageName)) == null)
                    it.probeFacts = PhoneProbeFacts(shown.id, shown.packageName, shown.secure, shown.poorTree, shown.text, shown.ocrPublication != null, visible.probeCollection)
            }
            it.nativePlanResult = visible.planResult
            it.sensitiveWriteAcknowledged = owner != null && ownerCurrent && visible.sensitiveWriteAcknowledged
            if (name == PhoneToolCatalog.RUN && owner != null && ownerCurrent && visible.error)
                it.partialInputAcknowledgedOn = visible.acknowledgedInputOn
            it.nativeInterjections = interjections
            if (name == PhoneToolCatalog.OPEN) it.openedPackage = visible.openedPackage
            if (!visible.error && owner != null && current(owner)) it.focusObservation = visible.screen?.focus
            if (owner != null && ownerCurrent) (visible.returnedObservation ?: visible.screen)?.let { shown ->
                registerReturnedObservation(it, owner, shown, visible.readPolicy)
            }
        }
    }

    // l10n:keep agent tool result
    private fun modelPlanText(result: PhonePlanResult, interjections: List<String>): String {
        val collected = result.steps.mapNotNull { it.output }
        val message = buildString {
            for (line in interjections) append("用户插话：「").append(line).append("」\n")
            for (body in collected) append(body).append("\n\n")
            if (result.outcome != PlanOutcome.DONE && result.message !in collected) append(result.message.orEmpty())
            if (result.steps.any { it.completed && it.waitedFor == WaitedFor.TIMEOUT && it.step != result.stoppedAt }) {
                if (isNotEmpty() && last() != '\n') append('\n')
                append("有步骤返回时屏幕还在变化。")
            }
            val local = localActionSummary(result.steps.flatMap { it.localActions })
            if (local.isNotEmpty()) { if (isNotEmpty() && last() != '\n') append('\n'); append(local) }
            if (result.warnings.isNotEmpty()) {
                if (isNotEmpty() && last() != '\n') append('\n')
                append(planWarningText(result.warnings))
            }
        }.trimEnd()
        if (result.outcome == PlanOutcome.DONE) return buildString {
            append("完成 ${result.steps.size} 步")
            if (message.isNotEmpty()) append('\n').append(message)
            result.screen?.let { append("\n\n").append(it) }
        }
        val payload = linkedMapOf<String, Any?>("outcome" to result.outcome.wire, "stopped_at" to result.stoppedAt,
            "message" to message, "screen" to result.screen)
        if (result.outcome == PlanOutcome.AMBIGUOUS) payload["candidates"] = result.candidates.map { it.toJson() }
        val stopped = result.steps.lastOrNull { it.step == result.stoppedAt }
        if (stopped != null) payload["step"] = "第${stopped.step}步 ${stopped.action}：" +
            if (stopped.completed) result.outcome.wire else "已开始但未获回执，可能已有部分效果，不要自动重试"
        else result.stoppedAt?.let { payload["step"] = "第${it}步：尚未取得执行结果" }
        return Json.write(payload)
    }

    // l10n:keep agent tool result
    private fun localActionSummary(actions: List<LocalActionResult>): String = actions.groupBy { it.label }
        .entries.joinToString("；") { (label, attempts) ->
            val count = if (attempts.size == 1) "" else "（${attempts.size}次）"
            when {
                attempts.all { it.closed == true } -> "本机关了「$label」$count"
                attempts.any { it.outcome == null } -> "本机尝试点选「$label」$count，未获完整回执"
                attempts.any { it.outcome != PlanOutcome.DONE } -> "本机处理「$label」$count 已停止"
                else -> "本机已提交「$label」$count 的关闭点击，尚未确认消失"
            }
        }

    private fun noteRefusal(tool: String, decision: String?, owner: PhoneTasks.Owner) {
        val cause = HandoffCause.ofDecision(decision)
        if (cause != null) {
            refusal = owner to cause
        } else if (tool in WRITES && decision in DONE) {
            refusal = null
        }
    }

    private fun execute(name: String, a: Args, scope: SerialWorker.Scope, callOwner: AtomicReference<PhoneTasks.Owner?>,
                        prepared: PreparedCall?, progress: ((WorkerCheckpoint) -> Unit)? = null,
                        systemReceipt: ((Out) -> Unit)? = null,
                        completion: PlanCallCompletion? = null, deadline: DispatchDeadline, deadlineElapsedMs: Long?): Out {
        val admitted = callOwner.get()
        val owner = admitted ?: when (val b = tasks.begin()) {
            is PhoneTasks.Begin.Refused -> return Out(b.message + "。", error = true, summary = name, decision = "stopped")
            is PhoneTasks.Begin.Go -> b.owner.also {
                callOwner.set(it)
                if (b.newTask) tasks.runIfCurrent(it) {
                    skillTrace.start(it)
                    env.onTaskStarted(it)
                }
            }
        }
        if (!current(owner)) return stoppedOut(name)
        val displayGuard = onExecution(owner) ?: return stoppedOut(name)
        executionStatus.set(displayGuard)
        try {
            if (tasks.isPaused && prepared?.userTakeover == null) {
                if (admitted != null) return Out("用户已暂停本任务，没有执行。请等待用户恢复。", error = true, summary = name, decision = "paused") // l10n:keep agent pause result
                val go = scope.userWait { tasks.awaitResumeForCall(PAUSE_WAIT_MS) }
                tasks.pauseWaitRefusal(owner, go)?.let { (message, decision) ->
                    return Out(message, error = true, summary = name, decision = decision)
                }
            }
            if (!current(owner)) return stoppedOut(name)
            // MAIN already excludes other app holders. Resolve again after waiting for it,
            // keeping the originally selected package if its label or launcher has changed.
            val refreshMain = name == PhoneToolCatalog.INTENT ||
                (name == PhoneToolCatalog.OPEN && a.bool("background") != true)
            val call = if (prepared != null && !refreshMain) prepared else when (
                val result = prepare(name, a, owner, prepared?.requestedApp, completion)
            ) {
                is Either.Left -> return result.value
                is Either.Right -> result.value
            }
            if (!current(owner)) return stoppedOut(name)
            if (call.replay != null) return replay(call, scope, owner)
            return when (name) {
                PhoneToolCatalog.ANDROID_SHELL -> androidShell(a, scope, owner)
                PhoneToolCatalog.APPS -> apps(a, owner)
                PhoneToolCatalog.OPEN -> if (call.runtimePlan != null)
                    runPlan(call, scope, owner, deadline, deadlineElapsedMs, legacy = true, progress = progress, systemReceipt = systemReceipt)
                    else open(call, scope, owner, systemReceipt = systemReceipt, deadline = deadline)
                PhoneToolCatalog.INTENT -> intent(call, scope, owner, deadline)
                PhoneToolCatalog.CALENDAR_LIST -> calendarList(a, owner)
                PhoneToolCatalog.NOTIFY -> notify(a, owner)
                PhoneToolCatalog.CLIPBOARD -> clipboard(a, owner)
                PhoneToolCatalog.SCREEN -> screen(a, owner)
                PhoneToolCatalog.COLLECT -> if (call.runtimePlan != null) runPlan(call, scope, owner, deadline, deadlineElapsedMs, legacy = true, progress = progress) else collect(a, owner, deadline = deadline)
                FOCUS_TEXT -> focusText(a, scope, owner)
                PhoneToolCatalog.RUN -> runPlan(call, scope, owner, deadline, deadlineElapsedMs, progress = progress, systemReceipt = systemReceipt)
                PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE, PhoneToolCatalog.SCROLL ->
                    if (call.runtimePlan != null) runPlan(call, scope, owner, deadline, deadlineElapsedMs, legacy = !a.provided(literalParameter(name)), progress = progress, systemReceipt = systemReceipt) else act(name, a, scope, owner, deadline = deadline, operatorWriteRetry = call.operatorWriteRetry)
                PhoneToolCatalog.TAP_XY -> act(name, a, scope, owner, deadline = deadline)
                PhoneToolCatalog.KEY -> if (call.runtimePlan != null) runPlan(call, scope, owner, deadline, deadlineElapsedMs, legacy = true, progress = progress) else key(a, owner, deadline = deadline)
                PhoneToolCatalog.HANDOFF -> handoff(a, scope, owner, call.userTakeover)
                // l10n:keep agent tool result
                else -> Out("没有这个手机工具：$name", error = true)
            }
        } finally {
            executionStatus.remove()
        }
    }

    private fun current(owner: PhoneTasks.Owner): Boolean =
        tasks.isCurrent(owner) && !Thread.currentThread().isInterrupted

    private fun literalParameter(name: String) = if (name == PhoneToolCatalog.TYPE) "target_text" else "text"

    private fun parseRuntimePlan(name: String, a: Args, owner: PhoneTasks.Owner? = null,
                                 completion: PlanCallCompletion? = null): PhonePlan {
        if (name == PhoneToolCatalog.RUN) {
            if (!a.provided("skill")) return PhonePlanParser.parse(a.map)
            if (!a.onlyKeys("skill", "params")) throw PlanParseException("run", "skill/params与普通计划字段不能同时使用") // l10n:keep
            val skill = a.strictText("skill")?.takeIf { it.isNotBlank() }
                ?: throw PlanParseException("skill", "需要技能名字") // l10n:keep
            val raw = if (a.provided("params")) a.map["params"] as? Map<*, *>
                ?: throw PlanParseException("params", "需要对象") else emptyMap<String, Any?>() // l10n:keep
            if (raw.keys.any { it !is String }) throw PlanParseException("params", "参数名需要字符串") // l10n:keep
            val active = owner ?: tasks.activeOwner() ?: throw PlanParseException("skill", "当前任务未开始") // l10n:keep
            return when (val resolved = env.resolvePlanSkill(skill, raw.entries.associate { it.key as String to it.value }, active) {
                completion?.bind(active, it)
            }) {
                is Either.Left -> throw PlanParseException("skill", resolved.value)
                is Either.Right -> resolved.value
            }
        }
        val parameter = literalParameter(name)
        val allowed = when (name) {
            PhoneToolCatalog.TAP -> arrayOf("screen", "id", "text", "long")
            PhoneToolCatalog.TYPE -> arrayOf("screen", "id", "text", "target_text", "submit")
            else -> arrayOf("screen", "id", "text", "direction")
        }
        if (!a.onlyKeys(*allowed)) throw PlanParseException(name, "单步文字定位包含未知字段；完整计划请使用run") // l10n:keep
        if (a.provided("id")) throw PlanParseException(parameter, "文字定位不能与id同时使用") // l10n:keep
        val text = a.strictText(parameter) ?: throw PlanParseException(parameter, "需要目标文字字符串") // l10n:keep
        val which = if (!a.provided("screen")) lastObservedScreen() else when (val route = routeScreenId(a.str("screen"))) {
            is Either.Left -> throw PlanParseException("screen", route.value)
            is Either.Right -> route.value
        }
        val step = a.map.filterKeys { it != "screen" && it != parameter }.toMutableMap()
        step["do"] = name
        step["on"] = mapOf("text" to text)
        if (name == PhoneToolCatalog.SCROLL && step.containsKey("direction")) step["dir"] = step.remove("direction")
        return PhonePlanParser.parse(mapOf("screen" to if (which == PhoneScreen.BACKGROUND) "background" else "main",
            "steps" to listOf(step)))
    }

    /** Existing coercions and error messages remain at the old single-action boundary. */
    private fun legacyPlan(name: String, a: Args): PhonePlan? {
        if (name == PhoneToolCatalog.OPEN) {
            val target = a.str("url")?.let { OpenTarget.Url(it) } ?: a.str("app")?.let { OpenTarget.App(it) } ?: return null
            return PhonePlan(listOf(PlanStep(PlanAction.Open(target))),
                if (target is OpenTarget.Url || a.bool("background") != true) PhoneScreen.MAIN else PhoneScreen.BACKGROUND)
        }
        if (name !in LITERAL_TOOLS && name != PhoneToolCatalog.KEY && name != PhoneToolCatalog.COLLECT) return null
        val sid = a.str("screen")
        val which = if (name == PhoneToolCatalog.KEY && sid == null) PhoneScreen.MAIN
            else PhoneScreen.ofScreenId(sid ?: return null) ?: return null
        val id = a.int("id")
        val action = when (name) {
            PhoneToolCatalog.TAP -> PlanAction.Tap(PlanSelector.Id(sid!!, id ?: return null), a.bool("long") == true)
            PhoneToolCatalog.TYPE -> PlanAction.Type(a.text("text") ?: return null,
                PlanSelector.Id(sid!!, id ?: return null), a.bool("submit") == true)
            PhoneToolCatalog.SCROLL -> {
                val direction = PhoneAction.Direction.entries.firstOrNull { it.name.equals(a.str("direction"), ignoreCase = true) } ?: return null
                PlanAction.Scroll(direction, id?.let { PlanSelector.Id(sid!!, it) })
            }
            PhoneToolCatalog.COLLECT -> PlanAction.Collect(PlanSelector.Id(sid!!, a.int("list") ?: return null),
                (a.int("max_pages") ?: 10).coerceIn(1, 30))
            else -> PlanAction.Key(PhoneAction.GlobalKey.entries.firstOrNull { it.name.equals(a.str("key"), ignoreCase = true) } ?: return null)
        }
        return PhonePlan(listOf(PlanStep(action)), which)
    }

    private fun planScreens(plan: PhonePlan): List<PhoneScreen> =
        if (plan.screen == PhoneScreen.BACKGROUND && plan.steps.any { it.action is PlanAction.Open })
            listOf(PhoneScreen.MAIN, PhoneScreen.BACKGROUND) else listOf(plan.screen)

    private fun openArgs(action: PlanAction.Open, screen: PhoneScreen): Args = Args(buildMap {
        when (val target = action.target) {
            is OpenTarget.App -> put("app", target.app)
            is OpenTarget.Url -> put("url", target.url)
        }
        put("background", screen == PhoneScreen.BACKGROUND)
    })

    private fun runtimeOutcome(out: Out): PlanOutcome = when {
        out.screen?.hidden == true -> PlanOutcome.SENSITIVE
        !out.error -> PlanOutcome.DONE
        out.decision == "denied" -> PlanOutcome.DENIED
        out.decision in setOf("refused:secret-field", "refused:system-page", "refused:secure") -> PlanOutcome.SENSITIVE
        out.decision?.startsWith("refused:") == true && out.decision != "refused:locked" -> PlanOutcome.DENIED
        out.decision == "stale" -> PlanOutcome.NOT_FOUND
        out.decision == "ambiguous" -> PlanOutcome.AMBIGUOUS
        out.decision == "timeout" -> PlanOutcome.TIMEOUT
        else -> PlanOutcome.STOPPED
    }

    private fun cachedFrame(owner: PhoneTasks.Owner, id: String): RuntimeFrame? = synchronized(runtimeFrames) {
        runtimeFrames[PhoneScreen.ofScreenId(id)]?.takeIf { it.belongsTo(owner) }?.frames()
            ?.firstOrNull { it.snapshot.id == id }
    }

    private fun forgetFrames(owner: PhoneTasks.Owner, screen: PhoneScreen, sourceId: String? = null,
                             driver: PhoneDriver? = null) {
        val remembered = linkedSetOf<PhoneDriver>()
        tasks.runIfCurrent(owner) {
            synchronized(runtimeFrames) {
                val working = runtimeFrames[screen]?.takeIf { it.belongsTo(owner) }
                val published = publishedFrames[screen]?.takeIf { it.belongsTo(owner) }
                if (sourceId == null || working?.contains(sourceId) == true || published?.contains(sourceId) == true) {
                    working?.let { remembered += it.driver; runtimeFrames.remove(screen) }
                    published?.let { remembered += it.driver; publishedFrames.remove(screen) }
                }
            }
        }
        // A refused private capture revokes the same public context; never enter the ledger under the cache lock.
        driver?.let(remembered::add)
        remembered.forEach { it.forgetObservations() }
    }

    private fun runPlan(call: PreparedCall, scope: SerialWorker.Scope, owner: PhoneTasks.Owner,
                        deadline: DispatchDeadline, deadlineElapsedMs: Long?, legacy: Boolean = false,
                        progress: ((WorkerCheckpoint) -> Unit)? = null, systemReceipt: ((Out) -> Unit)? = null): Out {
        if (call.planCompletion?.begin() == false) return stoppedOut(PhoneToolCatalog.RUN)
        val plan = checkNotNull(call.runtimePlan)
        val started = env.nowMs()
        val waitedBefore = scope.waited.get()
        fun remaining() = minOf(deadline.remainingMs(), budgetMs(call.name) - scope.charged(started, env.nowMs()) - waitedBefore)
        var lastOut: Out? = null
        var latestShown: ScreenSnapshot? = null
        var latestProgress: RuntimeProgress? = null
        var inputReceipt: InputReceipt? = null
        fun receiptFor(step: Int) = inputReceipt?.takeIf { it.step == step } ?: InputReceipt(step)
        val localHistory = mutableMapOf<Int, List<LocalActionResult>>()
        val localReceipts = mutableMapOf<Int, PlanStepResult>()
        fun localSteps(steps: List<PlanStepResult>) = steps.map { step ->
            val received = if (!step.completed) localReceipts[step.step] ?: step else step
            localHistory[step.step]?.let { received.copy(localActions = it) } ?: received
        }
        fun updateProgress(state: RuntimeProgress) {
            latestProgress = state
            val receipt = inputReceipt?.takeIf { it.step == state.currentStep }?.message()
            // The caller can return while the worker is still alive. Publish acknowledgement and
            // completed-row status together, and retire this receipt when the interpreter advances.
            progress?.invoke(WorkerCheckpoint(state.copy(steps = localSteps(state.steps)), receipt))
        }
        fun localCheckpoint(actions: List<LocalActionResult>, receipt: RuntimeDispatch? = null) {
            val state = latestProgress ?: return
            // The parent already returned, even if the auxiliary action later loses its receipt.
            // Unknown total timings/counts and unchecked postconditions remain unknown.
            if (receipt?.outcome == PlanOutcome.DONE && state.currentStep !in localReceipts) {
                state.steps.lastOrNull { it.step == state.currentStep && !it.completed }?.let { step ->
                    // The primary action returned DONE before the auxiliary dismissal starts.
                    if (step.action == PhoneToolCatalog.TYPE)
                        inputReceipt = receiptFor(step.step).copy(completed = true)
                    val recordable = step.targetRecordable && receipt.targetRecordable
                    localReceipts[state.currentStep] = step.copy(completed = true, output = receipt.output,
                        targetSensitive = receipt.targetSensitive, inputLabel = receipt.inputLabel,
                        targetRecordable = recordable, resolved = step.resolved.takeIf { recordable })
                }
            }
            localHistory[state.currentStep] = actions.toList()
            updateProgress(state)
        }
        val collectedSources = mutableSetOf<String>()
        val inputSources = mutableSetOf<String>()
        val inputLabelReadSources = mutableSetOf<String>()
        val dispatchReadSources = mutableSetOf<String>()
        val postconditionSources = mutableSetOf<String>()
        val localSources = mutableSetOf<String>()
        data class ReceiptPart(val text: String, val sources: Set<String>? = null, val fallback: String = "")
        val receiptParts = mutableMapOf<String, List<ReceiptPart>>()
        fun joinReceipts(parts: List<String>): String {
            val message = parts.joinToString("\n")
            val sourced = parts.flatMap { receiptParts[it] ?: listOf(ReceiptPart(it)) }
            if (sourced.any { it.sources != null }) receiptParts[message] = sourced
            return message
        }
        fun filteredReceipt(message: String?, policy: PhonePolicies, screenReadable: Boolean): String? {
            val parts = message?.let { receiptParts[it] } ?: return message
            val filtered = parts.map { part ->
                val sources = part.sources
                if (sources != null && (!screenReadable || sources.isEmpty() ||
                        safety.checkReadSources(policy, sources) != null)) {
                    part.fallback
                } else part.text
            }
            return if (filtered == parts.map { it.text }) message else filtered.distinct().joinToString("\n")
        }
        fun rememberReceipt(out: Out, input: Boolean = false) {
            val observedSources = out.acknowledgementSources ?: return
            if (out.text.isEmpty()) return
            val sources = receiptParts[out.text].orEmpty().flatMap { it.sources.orEmpty() }.toSet() + observedSources
            val fallback = when {
                input && !out.error -> "输入操作已获系统确认。" // l10n:keep
                input -> "输入步骤已停止；可能已有部分效果，请先核对，不要自动重试。" // l10n:keep
                !out.error -> "本步动作已获系统确认。" // l10n:keep
                else -> "本步动作已停止；可能已有部分效果，请先核对，不要自动重试。" // l10n:keep
            }
            receiptParts[out.text] = listOf(ReceiptPart(out.text, sources, fallback))
        }
        fun keepReceipt(out: Out, stop: RuntimeStop?): Boolean = when (stop?.outcome) {
            PlanOutcome.TIMEOUT -> !out.error || out.decision == "timeout"
            PlanOutcome.STOPPED -> out.acknowledgementSources != null
            else -> false
        }
        var returnedCollectionPolicy: PhonePolicies? = null
        var candidateReadSources: Set<String>? = null
        var finalSourceRefusal: SafetyGate.Verdict.Refuse? = null
        var opened = false
        var allOpensConfirmed = true
        val returnedFrames = synchronized(runtimeFrames) { publishedFrames.values.filter { it.belongsTo(owner) }.toList() }
        val references = returnedFrames.flatMap { it.frames() }.associateBy { it.snapshot.id }
        val latestReferences = returnedFrames.mapNotNull { it.frame }.associateBy { it.snapshot.id }
        val referenceDrivers = returnedFrames.flatMap { entry -> entry.frames().map { it.snapshot.id to entry.driver } }.toMap()
        val referencesOpen = java.util.concurrent.atomic.AtomicBoolean(true)
        fun interrupted(): RuntimeStop? = when {
            !current(owner) || !env.enabled() -> RuntimeStop(PlanOutcome.STOPPED, PhoneTasks.STOPPED_MESSAGE)
            tasks.isPaused -> RuntimeStop(PlanOutcome.STOPPED, "用户已暂停本任务，没有继续执行。") // l10n:keep
            !legacy && env.isLocked() -> RuntimeStop(PlanOutcome.STOPPED, locked("run").text)
            remaining() <= 0 -> if (deadline.wasCancelled()) RuntimeStop(PlanOutcome.STOPPED, PhoneTasks.STOPPED_MESSAGE)
                else RuntimeStop(PlanOutcome.TIMEOUT, "计划时间预算已用完；请核对当前屏幕，不要自动重试。") // l10n:keep
            else -> null
        }
        if (call.name == PhoneToolCatalog.RUN) {
            val apps = linkedMapOf<String, String?>()
            for (prepared in call.runtimeOpens.values) {
                val target = (prepared as? Either.Right)?.value?.launch?.target as? SystemTarget.Known ?: continue
                apps[target.app.packageName] = target.app.label
            }
            for (step in plan.steps) {
                val selector = when (val action = step.action) {
                    is PlanAction.Tap -> action.on
                    is PlanAction.Type -> action.on
                    else -> null
                } as? PlanSelector.Id ?: continue
                val frame = references[selector.screen] ?: continue
                val target = frame.formatted.element(selector.id) ?: continue
                if (target.password && !env.policies().unlocks.secretFields) continue
                val pkg = target.packageName ?: continue
                apps.putIfAbsent(pkg, frame.snapshot.appLabel.takeIf { pkg == frame.snapshot.packageName })
            }
            if (apps.isNotEmpty()) {
                interrupted()?.let { stop ->
                    call.planPreflightRejected = true
                    return Out("", error = true, decision = stop.outcome.wire,
                        planResult = PhonePlanResult(stop.outcome, stoppedAt = 1, message = stop.message))
                }
                val approval = safety.resolve(safety.checkPlanApps(apps), scope, owner)
                if (approval is SafetyGate.Result.No) {
                    call.planPreflightRejected = true
                    val out = Out(approval.message, error = true, summary = PhoneToolCatalog.RUN, decision = approval.decision)
                    return out.copy(planResult = PhonePlanResult(runtimeOutcome(out), stoppedAt = 1, message = approval.message))
                }
            }
        }
        fun finalFrame(snapshot: ScreenSnapshot?, policy: PhonePolicies): RuntimeFrame? {
            val source = snapshot ?: latestShown ?: return null
            val shown = safety.filterScreen(source, policy)
            if (shown !== source) {
                val affected = synchronized(runtimeFrames) {
                    listOf(runtimeFrames, publishedFrames).mapNotNull { cache ->
                        cache[plan.screen]?.takeIf { it.belongsTo(owner) && it.id == source.id }?.let { cache to it }
                    }
                }
                // Revoke through the original owner-bound driver outside the cache lock.
                affected.map { it.second.driver }.distinct().forEach { it.rejectVisualObservation(source.id) }
                synchronized(runtimeFrames) {
                    for ((cache, entry) in affected) if (cache[plan.screen] === entry) {
                        cache[plan.screen] = entry.copy(frame = entry.frame?.withoutOcrTargets(shown))
                    }
                }
            }
            latestShown = shown
            if (source.hidden || safety.checkReadSources(policy, source.readPackages + listOfNotNull(source.packageName)) != null) {
                forgetFrames(owner, plan.screen, source.id)
                return null
            }
            postconditionSources += source.readPackages + listOfNotNull(source.packageName)
            return snapshot?.let { cachedFrame(owner, it.id)?.copy(snapshot = shown) }
        }
        fun readRefusal(snapshot: ScreenSnapshot?, policy: PhonePolicies) = snapshot?.let {
            safety.checkReadSources(policy, it.readPackages + listOfNotNull(it.packageName))
        }
        fun outFrame(out: Out): RuntimeFrame? = finalFrame(out.screen, env.policies())
        fun rememberStep(action: PlanAction, out: Out) {
            out.summary?.let { log.add(action.name, out.app, it, out.decision ?: if (out.error) "error" else "ok") }
            tasks.runIfCurrent(owner) {
                noteRefusal(action.name, out.decision, owner)
                if (out.decision == "denied" || out.decision == "refused:no-gate") skillTrace.confirmationUnresolved(owner)
            }
        }
        fun readFailure(out: Out): RuntimeDispatch = RuntimeDispatch(runtimeOutcome(out), outFrame(out), out.text)
        val host = object : RuntimeHost {
            override fun nowMs() = env.nowMs() - (scope.waited.get() - waitedBefore)
            override fun check() = interrupted()
            override fun reference(screenId: String): RuntimeFrame? = references[screenId]
            override fun latestReference(screenId: String): RuntimeFrame? = latestReferences[screenId]
            override fun nativeReference(screenId: String): NativeReference? = referenceDrivers[screenId]
                ?.nativeReference(screenId) { referencesOpen.get() && interrupted() == null }
            override fun observe(): RuntimeDispatch {
                val driver = env.driver(plan.screen, owner) ?: env.driver(plan.screen, owner)
                fun read() = screen(Args(mapOf("background" to (plan.screen == PhoneScreen.BACKGROUND),
                    "detail" to (plan.screen == PhoneScreen.BACKGROUND), "image" to false)), owner, selectedDriver = { driver })
                val observation = if (driver == null) RuntimeDriverResult(read())
                    else driver.withRuntimeWait(RuntimeWait(::remaining), ::read)
                val out = observation.value
                val policy = env.policies()
                val observed = finalFrame(out.screen, policy)
                val refusal = readRefusal(out.screen, policy)
                return when {
                    refusal != null -> RuntimeDispatch(PlanOutcome.DENIED, message = refusal.message)
                    out.error || out.screen?.hidden == true -> readFailure(out)
                    observed != null -> interrupted()?.let { RuntimeDispatch(it.outcome, observed, it.message) }
                        ?: RuntimeDispatch(frame = observed)
                    else -> RuntimeDispatch(PlanOutcome.STOPPED,
                        message = "当前驱动未提供可定位的页面观察，请使用单步工具或交回用户。") // l10n:keep
                }.copy(waitEventCount = observation.waitEventCount, treeNodeVisits = observation.treeNodeVisits)
            }

            private fun guarded(wait: RuntimeWait, refused: AtomicReference<RuntimeStop?>,
                                candidateSources: AtomicReference<Set<String>?>,
                                inputLabelSource: Boolean = false): RuntimeWait = wait.copy(
                remainingMs = { if (interrupted() == null) wait.remainingMs() else 0L },
                stopOnSensitive = call.name == PhoneToolCatalog.RUN,
                // Initial reads and earlier steps are private; only this call's final screen is returned.
                fullResultScreen = true,
                // Original plan ids were already bound from publishedFrames; literal/prepared targets are local.
                allowPrivateTargets = !legacy,
                condition = wait.condition?.let { condition -> { current: RuntimeFrame ->
                    val snap = current.snapshot
                    val blocked = when {
                        snap.hidden -> RuntimeStop(PlanOutcome.SENSITIVE, "当前应用隐藏了无障碍内容，请交回用户。") // l10n:keep
                        else -> safety.checkReadSources(env.policies(), snap.readPackages + listOfNotNull(snap.packageName))
                            ?.let { RuntimeStop(PlanOutcome.DENIED, it.message) }
                    }
                    if (blocked != null) { refused.compareAndSet(null, blocked); ConditionCheck.Met }
                    else condition(current).also { checked ->
                        if (checked is ConditionCheck.Ambiguous) candidateSources.set(buildSet {
                            addAll(snap.readPackages)
                            snap.packageName?.let(::add)
                        })
                    }
                } },
                onBeforeDispatch = wait.onBeforeDispatch?.let { accept -> { frame: RuntimeFrame? ->
                    val policy = env.policies()
                    val observed = frame?.takeIf { !it.snapshot.hidden && readRefusal(it.snapshot, policy) == null }
                    observed?.snapshot?.let { postconditionSources += it.readPackages + listOfNotNull(it.packageName) }
                    accept(observed)
                } },
                onExistingDispatchCapture = wait.onExistingDispatchCapture?.let { accept -> { frame: RuntimeFrame? ->
                    val observed = frame?.takeIf { current(owner) && !it.snapshot.hidden &&
                        readRefusal(it.snapshot, env.policies()) == null }
                    observed?.snapshot?.let {
                        val sources = it.readPackages + listOfNotNull(it.packageName)
                        postconditionSources += sources
                        if (inputLabelSource) inputLabelReadSources += sources
                    }
                    accept(observed)
                } },
                onDispatchTargetObserved = wait.onDispatchTargetObserved?.let { accept -> { actual: TargetInfo ->
                    val readable = safety.checkReadSources(env.policies(), actual.selectorReadPackages) == null
                    accept(if (readable) actual else actual.copy(selectorResolvedRecordable = false))
                } },
                onDispatchObservation = wait.onDispatchObservation?.let { accept -> { frame: RuntimeFrame? ->
                    val observed = frame?.takeIf { current(owner) && !it.snapshot.hidden &&
                        readRefusal(it.snapshot, env.policies()) == null }
                    observed?.snapshot?.let {
                        dispatchReadSources += it.readPackages
                        it.packageName?.let(dispatchReadSources::add)
                    }
                    accept(observed)
                } },
            )

            private fun localKey(element: ScreenElement): List<String?> = listOf(element.packageName,
                element.windowId.toString(), element.viewId, element.role, element.label)

            // A recreated window does not establish that the same visible prompt disappeared.
            private fun sameLocalControl(first: ScreenElement, second: ScreenElement): Boolean =
                first.packageName == second.packageName && !first.viewId.isNullOrBlank() &&
                    first.viewId == second.viewId && first.role == second.role

            // Collection bodies are published once from steps.output, separately from the action receipt.
            private fun preserveReceipt(out: Out, initial: RuntimeDispatch, completed: RuntimeDispatch,
                                        input: Boolean, mainOpenReceipt: Boolean): RuntimeDispatch {
                if (initial.outcome != PlanOutcome.DONE || completed.outcome == PlanOutcome.DONE) return completed
                val stopped = completed.outcome == PlanOutcome.TIMEOUT ||
                    completed.outcome == PlanOutcome.STOPPED && out.acknowledgementSources != null
                if (!stopped && completed.localActions.isEmpty() &&
                    !(mainOpenReceipt && completed.outcome == PlanOutcome.STOPPED)) return completed
                if (stopped) rememberReceipt(out, input)
                return completed.copy(message = joinReceipts(listOfNotNull(initial.message.takeUnless {
                    call.name == PhoneToolCatalog.RUN && initial.output != null
                }, completed.message).distinct()))
            }

            private fun localWait(wait: RuntimeWait, attempted: Set<List<String?>>): RuntimeWait = wait.copy(
                deadlineElapsedMs = deadlineElapsedMs,
                onLocalAction = if (call.operatorObservationOnly) null else { frame ->
                    val candidate = LocalDismissCandidates.find(frame)
                    if (candidate == null || localKey(candidate) in attempted || attempted.size >= 3 || interrupted() != null) false
                    else env.policies().let { policy -> policy.autoDismissEnabled && readRefusal(frame.snapshot, policy) == null }
                },
            )

            private fun localResult(observed: RuntimeDriverResult<Out>, refused: AtomicReference<RuntimeStop?>): RuntimeDispatch {
                val out = observed.value
                val policy = env.policies()
                val actual = finalFrame(out.screen, policy)
                val readRefused = readRefusal(out.screen, policy) ?: safety.checkReadSources(policy, collectedSources)
                val stop = interrupted() ?: observed.stop ?: refused.get()
                if (keepReceipt(out, stop)) rememberReceipt(out)
                return RuntimeDispatch(stop?.outcome ?: when {
                    readRefused != null -> PlanOutcome.DENIED
                    out.screen?.hidden == true -> PlanOutcome.SENSITIVE
                    observed.candidates.isNotEmpty() || out.candidates.isNotEmpty() -> PlanOutcome.AMBIGUOUS
                    else -> runtimeOutcome(out)
                }, actual, if (keepReceipt(out, stop))
                    joinReceipts(listOfNotNull(out.text, stop?.message).filter { it.isNotEmpty() }.distinct())
                    else stop?.message ?: readRefused?.message ?: out.text, observed.waitMs, observed.waitedFor,
                    candidates = if (readRefused == null) observed.candidates else emptyList(),
                    waitEventCount = observed.waitEventCount, treeNodeVisits = observed.treeNodeVisits,
                    yieldedForLocalAction = observed.yieldedForLocalAction,
                    localDecision = out.decision.takeIf { out.error })
            }

            private fun waitResult(driver: PhoneDriver, result: RuntimeDispatch,
                                   refused: AtomicReference<RuntimeStop?>): RuntimeDispatch {
                val shown = result.frame?.snapshot?.let { returnedScreen(driver, it, owner) }
                val policy = env.policies()
                val actual = finalFrame(shown, policy)
                (readRefusal(shown, policy) ?: safety.checkReadSources(policy, collectedSources))?.let {
                    candidateReadSources = null
                    return result.copy(outcome = PlanOutcome.DENIED, frame = null, message = it.message,
                        output = null, candidates = emptyList())
                }
                val stop = interrupted() ?: refused.get()
                if (stop != null) return result.copy(outcome = stop.outcome, frame = actual, message = stop.message)
                if (shown?.hidden == true) return result.copy(outcome = PlanOutcome.SENSITIVE, frame = actual)
                if (shown != null && actual == null) return result.copy(outcome = PlanOutcome.STOPPED, frame = null, message = shown.text)
                return result.copy(frame = actual)
            }

            private fun completeLocalWait(driver: PhoneDriver?, initial: RuntimeDispatch, wait: RuntimeWait,
                                          attempted: MutableSet<List<String?>>, refused: AtomicReference<RuntimeStop?>,
                                          acknowledgedAction: Boolean = false): RuntimeDispatch {
                if (driver == null || initial.outcome != PlanOutcome.DONE) return initial
                var result = initial
                val actions = mutableListOf<LocalActionResult>()
                var allowMore = true
                fun add(first: Long?, second: Long?) = if (first == null || second == null) null else first + second
                fun accept(next: RuntimeDispatch) {
                    result = next.copy(waitMs = result.waitMs + next.waitMs,
                        message = if (next.outcome == PlanOutcome.DONE) initial.message else next.message,
                        output = initial.output,
                        waitEventCount = add(result.waitEventCount, next.waitEventCount),
                        treeNodeVisits = add(result.treeNodeVisits, next.treeNodeVisits), localActions = actions.toList(),
                        targetSensitive = initial.targetSensitive, inputLabel = initial.inputLabel,
                        targetRecordable = result.targetRecordable && next.targetRecordable,
                        localDecision = next.localDecision ?: result.localDecision)
                }
                fun remainingWait(): Long? {
                    val limit = wait.timeoutMs
                        ?: RuntimeDriverWait.DEFAULT_CONDITION_MS.takeIf { wait.condition != null } ?: return null
                    return (limit - result.waitMs).coerceAtLeast(0)
                }
                fun nextWait(automatic: Boolean) = wait.copy(timeoutMs = remainingWait(), onBeforeDispatch = null,
                    allowPrivateTargets = true,
                    onDispatchObservation = null, onExistingDispatchCapture = null, dispatchSelector = null, nativeReference = null, onNativeTargetMissing = null, onDispatchTarget = null, dispatchTargetAuthorization = null, onDispatchTargetObserved = null,
                    onLocalAction = wait.onLocalAction.takeIf { automatic })
                while (result.outcome == PlanOutcome.DONE) {
                    interrupted()?.let { return result.copy(outcome = it.outcome, message = it.message, localActions = actions.toList()) }
                    val frame = result.frame ?: break
                    // The driver measured this read finishing after its deadline. Do not re-evaluate
                    // its late frame as a newly satisfied condition in another clock domain.
                    if (result.waitedFor == WaitedFor.TIMEOUT) return result.copy(
                        yieldedForLocalAction = false, localActions = actions.toList())
                    val check = wait.condition?.invoke(frame)
                    refused.get()?.let { return result.copy(outcome = it.outcome, message = it.message, localActions = actions.toList()) }
                    if (check != null && check != ConditionCheck.Pending) return result.copy(
                        waitedFor = WaitedFor.EXPECT, yieldedForLocalAction = false, localActions = actions.toList(),
                        candidates = (check as? ConditionCheck.Ambiguous)?.candidates.orEmpty())
                    if (remainingWait() == 0L) return result.copy(
                        waitedFor = WaitedFor.TIMEOUT, yieldedForLocalAction = false, localActions = actions.toList())
                    val candidate = if (!call.operatorObservationOnly && allowMore && attempted.size < 3 && returnedCollectionPolicy?.autoDismissEnabled != false)
                        LocalDismissCandidates.find(frame) else null
                    val target = candidate?.takeIf { localKey(it) !in attempted }?.takeIf {
                        val policy = env.policies()
                        if (returnedCollectionPolicy != null) returnedCollectionPolicy = policy
                        (readRefusal(frame.snapshot, policy) ?: safety.checkReadSources(policy, collectedSources))?.let { refusal ->
                            return result.copy(outcome = PlanOutcome.DENIED, frame = finalFrame(frame.snapshot, policy),
                                message = refusal.message, output = null, candidates = emptyList(), localActions = actions.toList())
                        }
                        policy.autoDismissEnabled
                    }
                    if (target == null) {
                        if (!result.yieldedForLocalAction) break
                        // A private candidate can disappear before publication. Finish the original wait.
                        returnedCollectionPolicy = null
                        val resumed = driver.awaitRuntime(nextWait(automatic = false)) ?: return result.copy(
                            outcome = PlanOutcome.STOPPED, message = "当前驱动无法恢复等待，请核对屏幕后继续。", // l10n:keep
                            localActions = actions.toList())
                        accept(waitResult(driver, resumed, refused))
                        continue
                    }
                    val key = localKey(target)
                    attempted += key
                    actions += LocalActionResult(target.label)
                    localCheckpoint(actions, initial.takeIf { acknowledgedAction })
                    val child = nextWait(automatic = true).copy(stopOnSensitive = true,
                        fullResultScreen = true, localDismissAction = true)
                    returnedCollectionPolicy = null
                    val observed = driver.withRuntimeWait(child) {
                        act(PhoneToolCatalog.TAP, Args(mapOf("screen" to frame.snapshot.id, "id" to target.id)), scope, owner,
                            localDismiss = true, deadline = deadline, selectedDriver = { driver })
                    }
                    val dispatched = localResult(observed, refused)
                    val after = dispatched.frame
                    val closed = if (dispatched.outcome != PlanOutcome.DONE || after == null ||
                        target.packageName.isNullOrBlank() || target.viewId.isNullOrBlank()) null
                        else if (after.formatted.elements.any { sameLocalControl(it, target) }) false
                        else if (after.complete && after.formatted.hidden == 0 &&
                            after.snapshot.packageName == frame.snapshot.packageName) true else null
                    if (closed == true) {
                        localSources += frame.snapshot.readPackages
                        frame.snapshot.packageName?.let(localSources::add)
                        observed.value.targetPackage?.let(localSources::add)
                    }
                    actions[actions.lastIndex] = LocalActionResult(target.label, dispatched.outcome, closed,
                        resolved = if (closed == true) PhoneSelector.bind(PlanSelector.Id(frame.snapshot.id, target.id),
                            frame.snapshot.id, frame.formatted)?.publicLiteral() else null,
                        packageName = observed.value.targetPackage.takeIf { closed == true },
                        traceIndex = observed.value.traceIndex.takeIf { closed == true })
                    localCheckpoint(actions)
                    log.add("local-dismiss", observed.value.app, localActionSummary(listOf(actions.last())),
                        observed.value.decision ?: dispatched.outcome.wire)
                    allowMore = closed == true
                    accept(dispatched)
                }
                return result.copy(localActions = actions.toList(), yieldedForLocalAction = false)
            }

            override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
                candidateReadSources = null
                val driver = when (val d = driverFor(plan.screen, owner)) {
                    is Either.Left -> return RuntimeDispatch(PlanOutcome.STOPPED, frame, d.value)
                    is Either.Right -> d.value
                }
                val refused = AtomicReference<RuntimeStop?>(null)
                val attempted = mutableSetOf<List<String?>>()
                val candidateSources = AtomicReference<Set<String>?>(null)
                val request = guarded(localWait(wait, attempted), refused, candidateSources)
                val result = driver.awaitRuntime(request) ?: return RuntimeDispatch(
                    PlanOutcome.STOPPED, frame, "当前驱动不支持条件等待，请交回模型核对。") // l10n:keep
                val completed = completeLocalWait(driver, waitResult(driver, result, refused), request, attempted, refused)
                candidateReadSources = candidateSources.get().takeIf { completed.candidates.isNotEmpty() }
                return completed
            }

            override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
                candidateReadSources = null
                val refused = AtomicReference<RuntimeStop?>(null)
                val candidateSources = AtomicReference<Set<String>?>(null)
                // Numbered actions bind an owned screen. A key has no such reference requirement.
                val attempted = mutableSetOf<List<String?>>()
                var targetAdmission: ((TargetInfo) -> DispatchTargetAdmission)? = null
                var targetAuthorization: (() -> DispatchTargetAuthorization?)? = null
                var targetObserved: ((TargetInfo) -> Unit)? = null
                val repair = if (!legacy && action is PlanAction.Tap) env.skillRepairTarget(owner)
                    ?.takeIf { it.long == action.long } else null
                val originalRegion = (repair?.on as? PlanSelector.Literal)?.within as? PlanSelector.Literal
                val boundRegion = ((action as? PlanAction.Tap)?.on as? PlanSelector.Literal)?.within as? PlanSelector.Literal
                var repairRegionAtDispatch: PlanSelector.Literal? = null
                val observedWait = if (originalRegion == null || boundRegion == null) wait else wait.copy(
                    onDispatchObservation = { fresh ->
                        wait.onDispatchObservation?.invoke(fresh)
                        repairRegionAtDispatch = fresh?.takeIf { it.complete && it.formatted.hidden == 0 }?.let {
                            val declared = PhoneSelector.resolve(originalRegion, it.formatted, complete = it.targetComplete) as? SelectorResolution.Found
                            val bound = PhoneSelector.resolve(boundRegion, it.formatted, complete = it.targetComplete) as? SelectorResolution.Found
                            val actual = PhoneSelector.resolve((action as PlanAction.Tap).on,
                                it.formatted, complete = it.targetComplete) as? SelectorResolution.Found
                            originalRegion.takeIf { declared != null && bound != null && actual != null && target != null &&
                                declared.element.coordinate == null && bound.element.coordinate == null &&
                                actual.element.coordinate == null && target.coordinate == null &&
                                declared.element.id == bound.element.id && sameRepairDispatchTarget(plan.screen, target, actual.element) }
                        }
                    })
                val detected = localWait(observedWait, attempted).let { current ->
                    if (action !is PlanAction.Tap && action !is PlanAction.Type && action !is PlanAction.Scroll) current else current.copy(onDispatchTarget = { actual ->
                        targetAdmission?.invoke(actual) ?: DispatchTargetAdmission.ALLOW
                    }, dispatchTargetAuthorization = { targetAuthorization?.invoke() },
                        onDispatchTargetObserved = { actual ->
                            targetObserved?.invoke(actual)
                            current.onDispatchTargetObserved?.invoke(actual)
                        })
                }
                val request = if (legacy) detected.copy(fullResultScreen = call.name == PhoneToolCatalog.KEY)
                    else guarded(detected, refused, candidateSources, inputLabelSource = action is PlanAction.Type)
                // Preserve the existing recovery lookup, then use that exact driver for the whole dispatch.
                val driver = env.driver(plan.screen, owner) ?: env.driver(plan.screen, owner)
                var inputTargetRecordable = true
                var completionWait = request
                fun type(args: Args): Out {
                    fun send(args: Args, requiresPreparedFocus: Boolean = false, refusal: Pair<ActionResult, Set<String>>? = null) =
                        act(PhoneToolCatalog.TYPE, args, scope, owner, initialTargetRefusal = refusal, operatorWriteRetry = call.operatorWriteRetry,
                            deadline = deadline, selectedDriver = { driver }, requiresPreparedFocus = requiresPreparedFocus,
                            nativeReference = request.nativeReference.takeUnless { requiresPreparedFocus },
                            onPendingInputApplied = {
                                latestProgress?.let { state ->
                                    inputReceipt = receiptFor(state.currentStep).copy(textApplied = true)
                                    updateProgress(state)
                                }
                            },
                            dispatchTargetAdmission = { targetAdmission = it }, dispatchTargetAuthorization = { targetAuthorization = it },
                            dispatchTargetObserved = { targetObserved = it })
                    val sid = args.str("screen") ?: return send(args)
                    val id = args.int("id") ?: return send(args)
                    // Published input fields need no preparation; act still revalidates before the effect.
                    val original = driver?.runtimeFrame(sid) ?: return send(args)
                    val published = original.formatted.element(id) ?: return send(args)
                    if (published.editable || published.coordinate != null) return send(args)
                    val initial = when (val resolved = driver.resolveTarget(sid, id)) {
                        is Either.Left -> {
                            inputTargetRecordable = false
                            // Missing and ambiguous diagnostics may quote a label from the original frame.
                            val sources = original.snapshot.readPackages + listOfNotNull(original.snapshot.packageName)
                            return send(args, refusal = resolved.value to sources)
                        }
                        is Either.Right -> resolved.value
                    }
                    // A refreshed recognized target must not turn this input into a coordinate tap.
                    if (initial.isEditable || initial.coordinate != null) return send(args)
                    inputTargetRecordable = false
                    // RUN binds numbered selectors before the first fresh read. Keep the named frame's evidence.
                    val step = plan.steps[checkNotNull(latestProgress).currentStep - 1].action as PlanAction.Type
                    val numbered = step.on as? PlanSelector.Id
                    val uniqueWhenNamed = legacy || numbered == null || references[numbered.screen]?.let { named ->
                        completeInputFrame(named) && named.formatted.element(numbered.id)?.dispatchIdentityCount == 1
                    } == true
                    if (!uniqueWhenNamed || !completeInputFrame(original) || published.dispatchIdentityCount != 1) {
                        // A direct multi-step run can share a tracker with an earlier write.
                        if (plan.steps.size == 1) call.operatorWriteRetry?.noWrite()
                        val refusal = ActionResult(false, "原屏上的输入目标不唯一或页面不完整，未点击，未输入。", // l10n:keep
                            screen = original.snapshot, targetMatchRefused = true, targetMatchAmbiguous = true)
                        return send(args, refusal = refusal to original.snapshot.readPackages)
                    }
                    val waitBudget = request.timeoutMs ?: if (request.condition != null) RuntimeDriverWait.DEFAULT_CONDITION_MS else null
                    completionWait = request.copy(timeoutMs = waitBudget)
                    var beforeTap: RuntimeFrame? = null
                    val tapped = driver.withRuntimeWait(request.copy(timeoutMs = waitBudget, condition = null, onBeforeDispatch = null,
                        onDispatchObservation = { captured ->
                            beforeTap = captured?.takeIf { current(owner) && !it.snapshot.hidden &&
                                readRefusal(it.snapshot, env.policies()) == null }
                        }, onExistingDispatchCapture = null,
                        onLocalAction = null, fullResultScreen = true, preparingInput = true)) {
                        act(PhoneToolCatalog.TAP, Args(mapOf("screen" to sid, "id" to id)), scope, owner,
                            deadline = deadline, selectedDriver = { driver }, nativeReference = request.nativeReference, operatorWriteRetry = call.operatorWriteRetry,
                            dispatchTargetAdmission = { targetAdmission = it }, dispatchTargetAuthorization = { targetAuthorization = it },
                            dispatchTargetObserved = { targetObserved = it })
                    }
                    rememberStep(PlanAction.Tap(PlanSelector.Id(sid, id)), tapped.value)
                    rememberReceipt(tapped.value)
                    var prepared = tapped.value
                    fun stopped(reason: String) = prepared.copy(
                        text = joinReceipts(listOf(tapped.value.text, reason)), error = true,
                        decision = prepared.decision.takeIf { prepared.error } ?: "failed")
                    if (tapped.value.error)
                        return stopped("输入前的点击未完成，没有继续输入；请核对新屏幕。") // l10n:keep
                    // Preserve a confirmed preparation if the following input loses its receipt.
                    val state = checkNotNull(latestProgress)
                    inputReceipt = receiptFor(state.currentStep).copy(prepared = true)
                    updateProgress(state)
                    var fresh = outFrame(tapped.value)
                        ?: return stopped("点击后没有取得可定位的新屏幕，没有输入；请先看新屏幕。") // l10n:keep
                    if (!fresh.complete || !fresh.targetComplete || fresh.formatted.hidden != 0) {
                        val observed = observe()
                        prepared = prepared.copy(screen = latestShown)
                        if (observed.outcome != PlanOutcome.DONE) return stopped(observed.message.orEmpty()).copy(
                            decision = observed.outcome.wire)
                        fresh = observed.frame
                            ?: return stopped("补读后没有取得可定位的新屏幕，没有输入；请先看新屏幕。") // l10n:keep
                        if (!fresh.complete || !fresh.targetComplete || fresh.formatted.hidden != 0)
                            return stopped("点击后补读的屏幕仍不完整，无法确定焦点输入框，没有输入；请核对新屏幕。") // l10n:keep
                    }
                    val focused = fresh.formatted.elements.filter { it.kind == ElementKind.INPUT && it.focused }
                    if (focused.size != 1)
                        return stopped("点击后没有唯一的焦点输入框，没有输入；请核对新屏幕后指定输入框。") // l10n:keep
                    val focus = focused.single()
                    if (!preparedInputFocus(original, beforeTap, fresh, published, focus))
                        return stopped("点击后没有出现可确定属于本次点击的焦点输入框，没有输入；请核对新屏幕后指定输入框。") // l10n:keep
                    val next = Args(mapOf("screen" to fresh.snapshot.id, "id" to focus.id,
                        "text" to args.text("text"), "submit" to (args.bool("submit") == true)))
                    val typed = driver.withRuntimeWait(request.copy(
                        timeoutMs = waitBudget?.let { (it - tapped.waitMs).coerceAtLeast(0) },
                        onDispatchObservation = null, onExistingDispatchCapture = null, dispatchSelector = null,
                        fullResultScreen = true, allowPrivateTargets = true, nativeReference = null,
                        onNativeTargetMissing = null, onDispatchTargetObserved = { targetObserved?.invoke(it) })) { send(next, requiresPreparedFocus = true) }.value
                    return typed.copy(text = joinReceipts(listOf(tapped.value.text, typed.text)),
                        acknowledgementSources = typed.acknowledgementSources?.plus(tapped.value.acknowledgementSources.orEmpty())
                            ?: tapped.value.acknowledgementSources)
                }
                fun invoke(): Out {
                    if (legacy) return when (call.name) {
                        PhoneToolCatalog.OPEN -> open(call, scope, owner, systemReceipt = systemReceipt, deadline = deadline, selectedDriver = { driver })
                        PhoneToolCatalog.COLLECT -> collect(call.args, owner, deadline = deadline, selectedDriver = { driver })
                        PhoneToolCatalog.KEY -> key(call.args, owner, deadline = deadline, selectedDriver = { driver })
                        PhoneToolCatalog.TYPE -> type(call.args)
                        else -> act(call.name, call.args, scope, owner, deadline = deadline, selectedDriver = { driver },
                            operatorWriteRetry = call.operatorWriteRetry,
                            dispatchTargetAdmission = { targetAdmission = it }, dispatchTargetAuthorization = { targetAuthorization = it },
                            dispatchTargetObserved = { targetObserved = it })
                    }
                    val sid = frame?.snapshot?.id ?: "${plan.screen.prefix}0"
                    val args = mutableMapOf<String, Any?>("screen" to sid)
                    target?.let { args["id"] = it.id }
                    fun actOnTarget(tool: String, retry: OperatorWriteRetry? = null) = act(tool, Args(args), scope, owner, deadline = deadline,
                        selectedDriver = { driver }, nativeReference = request.nativeReference, operatorWriteRetry = retry,
                        dispatchTargetAdmission = { targetAdmission = it }, dispatchTargetAuthorization = { targetAuthorization = it },
                        dispatchTargetObserved = { targetObserved = it })
                    return when (action) {
                        is PlanAction.Open -> {
                            val original = checkNotNull(call.runtimeOpens[action])
                            val prepared = when (original) {
                                is Either.Left -> return Out(original.value.message.orEmpty(), error = true,
                                    decision = when (original.value.outcome) {
                                        PlanOutcome.SENSITIVE -> "refused:secure"
                                        PlanOutcome.DENIED -> "denied"
                                        PlanOutcome.TIMEOUT -> "timeout"
                                        else -> "failed"
                                    })
                                is Either.Right -> original.value
                            }
                            val ready = if (plan.screen == PhoneScreen.MAIN) when (val refreshed = prepare(
                                PhoneToolCatalog.OPEN, prepared.args, owner, prepared.requestedApp)) {
                                is Either.Left -> return refreshed.value
                                is Either.Right -> refreshed.value
                            } else prepared
                            if (plan.screen == PhoneScreen.BACKGROUND) {
                                opened = true
                                call.backgroundOpenConfirmed = false
                                ready.backgroundOpenConfirmed = false
                            }
                            val out = open(ready, scope, owner, deadline = deadline, selectedDriver = { driver }, beforeDispatch = if (plan.screen == PhoneScreen.MAIN)
                                request.onBeforeDispatch?.let { accept -> {
                                    val fresh = driver?.runtimeBaseline()
                                    accept(fresh)
                                    if (env.isLocked()) locked("open")
                                    else if (request.stopOnSensitive && fresh?.snapshot?.hidden == true) {
                                        val shown = screen(Args(mapOf("background" to false, "image" to false)), owner,
                                            selectedDriver = { driver }).screen
                                        Out("当前应用隐藏了无障碍内容，请交回用户完成后再继续计划。", // l10n:keep
                                            error = true, screen = shown, decision = "refused:secure")
                                    } else null
                                } } else null)
                            if (plan.screen == PhoneScreen.BACKGROUND) {
                                allOpensConfirmed = allOpensConfirmed && ready.backgroundOpenConfirmed
                                call.backgroundOpenConfirmed = opened && allOpensConfirmed
                            }
                            out
                        }
                        is PlanAction.Tap -> { args["long"] = action.long; actOnTarget(PhoneToolCatalog.TAP, call.operatorWriteRetry) }
                        is PlanAction.Type -> { args["text"] = action.text; args["submit"] = action.submit; type(Args(args)) }
                        is PlanAction.Scroll -> { args["direction"] = action.direction.name.lowercase(); actOnTarget(PhoneToolCatalog.SCROLL, call.operatorWriteRetry) }
                        is PlanAction.Key -> { args["key"] = action.key.name.lowercase(); key(Args(args), owner, deadline = deadline, selectedDriver = { driver }) }
                        is PlanAction.Collect -> {
                            args["list"] = checkNotNull(target).id
                            args["max_pages"] = action.maxPages
                            action.until?.let { args["until"] = it }
                            collect(Args(args), owner, runtime = true, deadline = deadline, selectedDriver = { driver })
                        }
                        else -> error("read and wait are handled by the interpreter")
                    }
                }
                val observed = if (driver == null) RuntimeDriverResult(invoke()) else driver.withRuntimeWait(request, ::invoke)
                // A trailing partial read may still need the write receipt this collection replaces.
                if (!legacy && action is PlanAction.Collect)
                    lastOut?.let { rememberReceipt(it, input = it.inputPackage != null) }
                val out = observed.value.also { lastOut = it }
                if (out.candidates.isNotEmpty()) candidateSources.set(out.readSources)
                // MAIN open returns success only after the system has returned its launch receipt.
                val mainOpenReceipt = action is PlanAction.Open && plan.screen == PhoneScreen.MAIN && !out.error
                collectedSources += out.readSources
                out.inputPackage?.let(inputSources::add)
                if (action is PlanAction.Type || out.decision == "timeout" || out.decision == "stopped")
                    rememberReceipt(out, input = action is PlanAction.Type)
                returnedCollectionPolicy = out.readPolicy.takeIf { legacy && action is PlanAction.Collect }
                val policy = returnedCollectionPolicy ?: env.policies()
                val actual = finalFrame(out.screen, policy)
                val readRefused = readRefusal(out.screen, policy) ?: safety.checkReadSources(policy, collectedSources)
                val inputReadable = safety.checkReadSources(policy, inputSources) == null
                if (legacy) {
                    val shown = out.copy(screen = latestShown)
                    lastOut = if (readRefused == null || call.name == PhoneToolCatalog.OPEN) shown else shown.copy(text = if (out.error) out.text else readRefused.message,
                        error = true, decision = "refused:${readRefused.rule}")
                    val initial = RuntimeDispatch(if (readRefused == null) runtimeOutcome(out) else PlanOutcome.DENIED,
                        actual, readRefused?.message ?: out.text, observed.waitMs, observed.waitedFor,
                        output = out.text.takeIf { action is PlanAction.Collect && !out.error && readRefused == null },
                        waitEventCount = observed.waitEventCount, treeNodeVisits = observed.treeNodeVisits,
                        targetSensitive = out.targetSensitive, inputLabel = out.inputLabel.takeIf { readRefused == null && inputReadable },
                        yieldedForLocalAction = observed.yieldedForLocalAction, targetRecordable = inputTargetRecordable)
                    val completed = preserveReceipt(out, initial, completeLocalWait(driver, initial, completionWait, attempted, refused,
                        acknowledgedAction = true), input = action is PlanAction.Type, mainOpenReceipt = mainOpenReceipt)
                    candidateReadSources = candidateSources.get().takeIf { completed.candidates.isNotEmpty() }
                    if (completed.localActions.isNotEmpty() || completed.outcome != initial.outcome) lastOut = checkNotNull(lastOut).copy(
                        text = joinReceipts(listOf(completed.message ?: out.text,
                            localActionSummary(completed.localActions)).filter { it.isNotEmpty() }),
                        error = completed.outcome != PlanOutcome.DONE, screen = latestShown,
                        decision = if (completed.outcome == PlanOutcome.DONE) out.decision else completed.localDecision ?: completed.outcome.wire,
                        openedPackage = out.openedPackage?.takeIf { it == latestShown?.packageName })
                    return completed
                }
                rememberStep(action, out)
                val stop = interrupted() ?: observed.stop ?: refused.get()
                val retainReceipt = keepReceipt(out, stop) && action !is PlanAction.Collect
                if (retainReceipt) rememberReceipt(out, input = action is PlanAction.Type)
                val sensitiveResult = out.screen?.hidden == true || stop?.outcome == PlanOutcome.SENSITIVE
                val candidates = if (readRefused == null && !sensitiveResult)
                    out.candidates.ifEmpty { observed.candidates } else emptyList()
                val message = if (retainReceipt || mainOpenReceipt && stop?.outcome == PlanOutcome.STOPPED)
                    joinReceipts(listOfNotNull(out.text, stop?.message).filter { it.isNotEmpty() }.distinct())
                else stop?.message ?: readRefused?.message ?: out.text
                val outcome = stop?.outcome ?: when {
                    readRefused != null -> PlanOutcome.DENIED
                    observed.candidates.isNotEmpty() -> PlanOutcome.AMBIGUOUS
                    sensitiveResult -> PlanOutcome.SENSITIVE
                    else -> runtimeOutcome(out)
                }
                val initial = RuntimeDispatch(outcome, actual, message, observed.waitMs, observed.waitedFor,
                    if (action is PlanAction.Collect && readRefused == null && !sensitiveResult &&
                        (!out.error || out.decision == "timeout" && outcome == PlanOutcome.TIMEOUT)) out.text else null,
                    candidates,
                    observed.waitEventCount, observed.treeNodeVisits,
                    targetSensitive = out.targetSensitive, inputLabel = out.inputLabel.takeIf { readRefused == null && inputReadable && !sensitiveResult },
                    yieldedForLocalAction = observed.yieldedForLocalAction, targetRecordable = inputTargetRecordable)
                val completed = preserveReceipt(out, initial, completeLocalWait(driver, initial, completionWait, attempted, refused,
                    acknowledgedAction = true), input = action is PlanAction.Type, mainOpenReceipt = mainOpenReceipt)
                // Auxiliary waits can produce candidates after the parent action returned.
                // Bind the final candidates to their private observation, even if publication failed.
                candidateReadSources = candidateSources.get().takeIf { completed.candidates.isNotEmpty() }
                if (call.name != PhoneToolCatalog.RUN && completed.localActions.isNotEmpty()) {
                    lastOut = out.copy(text = joinReceipts(listOf(completed.message ?: out.text, localActionSummary(completed.localActions))),
                        error = completed.outcome != PlanOutcome.DONE, screen = latestShown,
                        decision = if (completed.outcome == PlanOutcome.DONE) out.decision else completed.localDecision ?: completed.outcome.wire)
                }
                return completed.copy(repairRegionAtDispatch = repairRegionAtDispatch.takeIf {
                    completed.outcome == PlanOutcome.DONE && !out.error && readRefused == null && !sensitiveResult
                })
            }
        }
        var partialInputOn: PhoneScreen? = null
        val completedPlan = try {
            PhoneInterpreter(host, ::updateProgress) { parts ->
                lastOut?.takeIf { it.text.isNotEmpty() && it.text in parts }?.let { out ->
                    rememberReceipt(out, input = out.inputPackage != null)
                    if (!out.error && out.inputPackage != null && out.acknowledgementSources != null)
                        partialInputOn = out.acknowledgedInputOn
                }
                joinReceipts(parts)
            }.run(plan, ::remaining, legacy, verificationOnly = call.operatorObservationOnly)
        } finally { referencesOpen.set(false) }
        val result = completedPlan.let { raw ->
            val policy = returnedCollectionPolicy ?: env.policies()
            val screenReadable = latestShown?.hidden != true && readRefusal(latestShown, policy) == null
            val candidatesReadable = candidateReadSources?.let { safety.checkReadSources(policy, it) == null } ?: screenReadable
            val inputReadable = screenReadable && safety.checkReadSources(policy, inputSources) == null
            val inputLabelsReadable = inputReadable && safety.checkReadSources(policy, inputLabelReadSources) == null
            val dispatchReadable = screenReadable && safety.checkReadSources(policy, dispatchReadSources) == null
            val postconditionsReadable = dispatchReadable && safety.checkReadSources(policy, postconditionSources) == null
            val localReadable = current(owner) && latestShown?.hidden != true && readRefusal(latestShown, policy) == null &&
                safety.checkReadSources(policy, localSources) == null
            val checkedPublication = latestShown?.ocrPublication
            finalFrame(null, policy)
            val verificationWithheld = call.operatorObservationOnly && (!postconditionsReadable || raw.screen == null ||
                raw.screen != latestShown?.text || checkedPublication !== latestShown?.ocrPublication)
            finalSourceRefusal = safety.checkReadSources(policy, collectedSources)
            if (finalSourceRefusal != null) call.planCompletion?.markSourceReadDenied()
            val traced = raw.copy(steps = localSteps(raw.steps).map { original ->
                // A new public projection cannot attest the condition checked on the previous one.
                val step = if (verificationWithheld) original.copy(packageAfter = null) else original
                val public = if (step.resolvedReadPackages != null && (!screenReadable ||
                    safety.checkReadSources(policy, step.resolvedReadPackages) != null))
                    step.copy(resolved = null, targetRecordable = false) else step
                if (localReadable) public else public.copy(localActions = public.localActions.map { it.copy(resolved = null) })
            })
            lastOut = lastOut?.let { it.copy(text = filteredReceipt(it.text, policy, screenReadable).orEmpty(),
                readPolicy = returnedCollectionPolicy) }
            val readable = traced.copy(message = filteredReceipt(traced.message, policy, screenReadable),
                recoveryExpectMetAtDispatch = traced.recoveryExpectMetAtDispatch.takeIf { dispatchReadable },
                recoveryDispatchPackage = traced.recoveryDispatchPackage.takeIf { dispatchReadable && traced.recoveryExpectMetAtDispatch == false },
                candidates = if (candidatesReadable) traced.candidates else emptyList(),
                steps = if (inputLabelsReadable && dispatchReadable && postconditionsReadable) traced.steps else traced.steps.map {
                    it.copy(inputLabel = it.inputLabel.takeIf { inputReadable },
                        expectMetAtDispatch = it.expectMetAtDispatch.takeIf { dispatchReadable },
                        observedPostconditions = it.observedPostconditions.takeIf { postconditionsReadable }.orEmpty(),
                        repairRegionFacts = it.repairRegionFacts.takeIf { postconditionsReadable }.orEmpty(),
                        postconditionClippedSources = it.postconditionClippedSources.takeIf { postconditionsReadable }.orEmpty(),
                        projectionConflicts = it.projectionConflicts.takeIf { dispatchReadable }.orEmpty(),
                        clippedSources = it.clippedSources.takeIf { dispatchReadable }.orEmpty(),
                        repairRegionAtDispatch = it.repairRegionAtDispatch.takeIf { dispatchReadable },
                        inputLabelSources = it.inputLabelSources.takeIf { inputLabelsReadable && dispatchReadable }.orEmpty())
                })
            val it = if (finalSourceRefusal == null) readable else readable.copy(
                outcome = if (raw.outcome == PlanOutcome.DONE) PlanOutcome.DENIED else raw.outcome,
                message = finalSourceRefusal!!.message,
                sourceReadDenied = true, recoveryExpectMetAtDispatch = null, recoveryDispatchPackage = null,
                steps = readable.steps.map { step -> step.copy(output = null, inputLabel = null, expectMetAtDispatch = null, repairRegionAtDispatch = null, observedPostconditions = emptyList(), repairRegionFacts = emptySet(), postconditionClippedSources = emptyList(), projectionConflicts = emptyList(), clippedSources = emptyList(), inputLabelSources = emptyList()) })
            val final = when {
                !legacy && !current(owner) -> it.copy(outcome = if (it.outcome == PlanOutcome.TIMEOUT) PlanOutcome.TIMEOUT else PlanOutcome.STOPPED,
                    stoppedAt = it.stoppedAt ?: latestProgress?.currentStep, screen = null, candidates = emptyList(),
                    recoveryExpectMetAtDispatch = null, recoveryDispatchPackage = null,
                    steps = it.steps.map { step -> step.copy(resolved = null, output = null, satisfiedExpect = null, inputLabel = null, satisfiedUntil = null, expectMetAtDispatch = null, repairRegionAtDispatch = null, observedPostconditions = emptyList(), repairRegionFacts = emptySet(), postconditionClippedSources = emptyList(), projectionConflicts = emptyList(), clippedSources = emptyList(), inputLabelSources = emptyList()) }, message = PhoneTasks.STOPPED_MESSAGE)
                latestShown != null -> it.copy(screen = latestShown!!.text)
                else -> it
            }
            val interruptedInput = inputReceipt?.takeIf { receipt ->
                raw.stoppedAt == receipt.step && raw.steps.lastOrNull { it.step == receipt.step }?.completed == false
            }?.message(includeApplied = final.outcome == PlanOutcome.STOPPED || final.outcome == PlanOutcome.TIMEOUT)
                ?.takeIf { it.isNotEmpty() }
            if (interruptedInput == null) final else final.copy(
                message = joinReceipts(listOfNotNull(final.message, interruptedInput).distinct()))
        }
        if (call.name != PhoneToolCatalog.RUN && !current(owner) && (!legacy || inputReceipt?.textApplied == true)) {
            val stopped = stoppedOut(call.name)
            val receipt = inputReceipt?.takeIf { call.name == PhoneToolCatalog.TYPE && it.step == result.stoppedAt }
                ?: return stopped
            val row = result.steps.singleOrNull()?.takeIf { it.step == receipt.step && it.action == PhoneToolCatalog.TYPE }
                ?: return stopped
            // A worker can return normally with its interrupt flag set. Only publish the operation
            // acknowledgements here, even if the owner retired after the final policy check.
            val message = "${stopped.text}\n${receipt.message()}"
            val safe = PhonePlanResult(PlanOutcome.STOPPED, stoppedAt = row.step, message = message,
                steps = listOf(PlanStepResult(row.step, row.action, completed = row.completed,
                    actMs = null, waitMs = null, targetRecordable = false)), sourceReadDenied = result.sourceReadDenied)
            return stopped.copy(text = message, planResult = safe)
        }
        if (legacy) {
            val out = lastOut ?: stoppedOut(call.name)
            return if (finalSourceRefusal == null) out.copy(screen = latestShown ?: out.screen, planResult = result)
            else out.copy(text = finalSourceRefusal!!.message, error = true,
                screen = latestShown, decision = "refused:${finalSourceRefusal!!.rule}", planResult = result)
        }
        if (call.name != PhoneToolCatalog.RUN) {
            lastOut?.let { if (runtimeOutcome(it) == result.outcome) return it.copy(screen = it.screen?.let { shown -> latestShown ?: shown }, planResult = result) }
            val reason = result.message?.takeIf { it.isNotEmpty() } ?: when (result.outcome) {
                PlanOutcome.NOT_FOUND -> "没有找到匹配的目标，请核对当前屏幕。" // l10n:keep
                PlanOutcome.AMBIGUOUS -> "多个目标匹配，请补充选择器：" + result.candidates.joinToString("；") { "${it.id} ${it.role} ${it.text}" } // l10n:keep
                else -> "本步已停止，请核对当前屏幕后再决定下一步。" // l10n:keep
            }
            val local = localActionSummary(result.steps.flatMap { it.localActions })
            return Out(listOf(reason, local).filter { it.isNotEmpty() }.joinToString("\n"),
                error = result.outcome != PlanOutcome.DONE, screen = latestShown, decision = result.outcome.wire, planResult = result)
        }
        // An observed or resolved step need never have dispatched. Only the returned primary write
        // can attest its own acknowledgement; no effect or postcondition is implied.
        val single = plan.steps.singleOrNull()?.action
        val row = result.steps.singleOrNull()
        val confirmed = result.outcome == PlanOutcome.SENSITIVE && !result.sourceReadDenied &&
            result.stoppedAt == 1 && row != null && row.step == 1 && row.completed && !row.skipped &&
            row.action == single?.name && lastOut?.error == false &&
            (single is PlanAction.Key || single is PlanAction.Tap || single is PlanAction.Type ||
                single is PlanAction.Scroll || single is PlanAction.Open)
        val partialInput = partialInputOn?.takeIf { route ->
            single is PlanAction.Type && route == plan.screen && current(owner) && !result.sourceReadDenied &&
                result.outcome == PlanOutcome.STOPPED && result.stoppedAt == 1 &&
                row?.step == 1 && row.action == "type" && row.completed && !row.skipped && !row.stoppedBeforeDispatch
        }
        return Out("", error = result.outcome != PlanOutcome.DONE, sensitiveWriteAcknowledged = confirmed, acknowledgedInputOn = partialInput,
            returnedObservation = latestShown?.takeIf { result.screen == it.text },
            summary = "本地计划（${result.steps.size} 步）", decision = result.outcome.wire, planResult = result) // l10n:keep
    }

    private fun androidShell(a: Args, scope: SerialWorker.Scope, owner: PhoneTasks.Owner): Out {
        val request = PhoneAndroidShell.parse(a) ?: return Out(
            Json.write(PhoneAndroidShell.failure("invalidArguments")), error = true)
        // Arbitrary system effects cannot become an implicitly verified UI replay route.
        skillTrace.markIncomplete(owner, PhoneTaskTrace.Gap.UNCERTAIN_RESULT)
        val result = PhoneAndroidShell.run(request, owner, tasks, scope, env.androidShell(),
            env::enabled, env::isLocked, env::gate, ui)
        val successfulExit = when (val code = result["exitCode"]) {
            is Int -> code == 0
            is Long -> code == 0L
            else -> false
        }
        val failed = result["started"] != true || result["errorCode"] != null ||
            !successfulExit || result["timedOut"] == true || result["cancelled"] == true
        return Out(Json.write(result), error = failed, summary = "Android Shell",
            decision = (result["errorCode"] as? String) ?: if (failed) "failed" else "ok")
    }

    // ── System actions ──────────────────────────────────────────────────────────────

    private fun apps(a: Args, owner: PhoneTasks.Owner): Out {
        if (!current(owner)) return stoppedOut("apps")
        val q = a.str("query")
        val listed = env.system().apps()
        if (!current(owner)) return stoppedOut("apps")
        val all = listed.filter { it.packageName != SafetyRules.OWN_PACKAGE }.sortedBy { it.label }
        val hits = AppMatch.filter(all, q)
        if (hits.isEmpty()) return Out(if (q == null) "没读到应用列表。" else "没有找到名称或包名含「$q」的应用。", summary = ui.get("phone_log_apps", "列出应用")) // l10n:keep test default
        val shown = hits.take(MAX_APPS)
        val text = buildString {
            // l10n:keep agent tool result
            append(if (q == null) "共 ${hits.size} 个应用" else "匹配「$q」的应用 ${hits.size} 个").append("（名称 · 包名）：\n")
            shown.forEach { append(it.label).append(" · ").append(it.packageName).append('\n') }
            // l10n:keep agent tool result
            if (hits.size > shown.size) append("…另有 ${hits.size - shown.size} 个，用 query 缩小范围\n")
        }.trimEnd()
        return Out(text, summary = if (q == null) ui.get("phone_log_apps", "列出应用") else ui.get("phone_log_apps_filtered", "列出应用（筛选）")) // l10n:keep test default
    }

    private fun resolveApp(query: String, exactPackage: Boolean = false, notificationSubject: Boolean = false): Either<String, AppEntry> {
        val system = env.system()
        val apps = system.apps()
        val matched = when {
            exactPackage -> apps.firstOrNull { it.packageName == query }?.let { AppMatch.Result.Found(it) } ?: AppMatch.Result.NotFound
            notificationSubject -> AppMatch.notificationSubject(apps, query, system::notificationSettingsPackage)
            else -> AppMatch.resolve(apps, query)
        }
        return when (val r = matched) {
            is AppMatch.Result.Found -> Either.Right(r.app)
            is AppMatch.Result.Ambiguous -> Either.Left(
                // l10n:keep agent tool result
                "「$query」对应多个应用，请用包名指定：" + r.candidates.joinToString("；") { "${it.label} · ${it.packageName}" },
            )
            // l10n:keep agent tool result
            AppMatch.Result.NotFound -> Either.Left("没找到应用「$query」。用 apps 查一下名称或包名。")
        }
    }

    private fun prepare(name: String, a: Args, owner: PhoneTasks.Owner,
                        selectedApp: AppEntry? = null, completion: PlanCallCompletion? = null,
                        exactOpenPackage: Boolean = false): Either<Out, PreparedCall> {
        if (!current(owner)) return Either.Left(stoppedOut(name))
        if (name == PhoneToolCatalog.RUN || name in LITERAL_TOOLS && a.provided(literalParameter(name))) {
            val plan = try { parseRuntimePlan(name, a, owner, completion) } catch (e: PlanParseException) {
                return Either.Left(Out(e.message ?: "计划参数不正确。", error = true, decision = "refused:arguments")) // l10n:keep
            }
            if (!a.provided("skill")) completion?.bind(owner, plan)
            val opens = plan.steps.map { it.action }.filterIsInstance<PlanAction.Open>().associateWith { action ->
                when (val prepared = prepare(PhoneToolCatalog.OPEN, openArgs(action, plan.screen), owner)) {
                    is Either.Left -> Either.Left(RuntimeDispatch(outcome = runtimeOutcome(prepared.value), message = prepared.value.text))
                    is Either.Right -> prepared
                }
            }
            val apps = opens.values.mapNotNull { (it as? Either.Right)?.value?.knownApp }.toSet()
            return Either.Right(PreparedCall(name, a, owner, planScreens(plan), plannedApps = apps,
                backgroundPlanOpen = plan.screen == PhoneScreen.BACKGROUND && opens.isNotEmpty(),
                runtimePlan = plan, runtimeOpens = opens, planCompletion = completion))
        }
        val screens = when (val route = requiredScreens(name, a)) {
            is Either.Left -> return Either.Left(Out(route.value, error = true))
            is Either.Right -> route.value
        }
        var launch: SystemLaunch? = null
        var requestedApp = selectedApp
        when (name) {
            PhoneToolCatalog.ANDROID_SHELL -> {
                if (PhoneAndroidShell.parse(a) == null) return Either.Left(Out(
                    Json.write(PhoneAndroidShell.failure("invalidArguments")), error = true))
                if (env.isLocked()) return Either.Left(Out(
                    Json.write(PhoneAndroidShell.failure("locked")), error = true))
            }
            PhoneToolCatalog.OPEN -> {
                val appQ = a.str("app")
                val url = a.str("url")
                // l10n:keep agent tool result
                if ((appQ == null) == (url == null)) return Either.Left(Out("open 需要 app 或 url，二选一。", error = true))
                if (env.isLocked()) return Either.Left(locked("open"))
                if (url != null) {
                    // l10n:keep agent tool result
                    if (a.bool("background") == true) return Either.Left(Out("后台屏只能用 app 打开应用，不支持链接。", error = true))
                    UrlPolicy.check(url)?.let {
                        return Either.Left(Out(it, error = true, summary = ui.get("phone_log_open_url", "打开链接"), decision = "refused:url")) // l10n:keep test default
                    }
                    launch = when (val result = env.system().prepareUrl(url)) {
                        is Either.Left -> return Either.Left(Out(result.value, error = true, decision = "refused:url"))
                        is Either.Right -> result.value
                    }
                } else {
                    val selected = selectedApp ?: when (val result = resolveApp(checkNotNull(appQ), exactPackage = exactOpenPackage)) {
                        is Either.Left -> return Either.Left(Out(result.value, error = true))
                        is Either.Right -> result.value
                    }
                    requestedApp = selected
                    launch = when (val result = env.system().prepareLaunch(selected)) {
                        is Either.Left -> return Either.Left(Out(result.value, error = true))
                        is Either.Right -> result.value
                    }
                    if (a.bool("background") == true && launch.target !is SystemTarget.Known)
                        return Either.Left(Out(Reasons.of("targetIdentityUnavailable"), error = true))
                }
            }
            PhoneToolCatalog.INTENT -> {
                val spec = when (val parsed = IntentSpec.parse(a, env.zone())) {
                    is Either.Left -> return Either.Left(Out(parsed.value, error = true))
                    is Either.Right -> parsed.value
                }
                val kind = a.str("kind") ?: ""
                if (env.isLocked()) return Either.Left(locked("intent $kind"))
                val appQuery = when (spec) {
                    is IntentSpec.Share -> spec.app
                    is IntentSpec.Settings -> spec.app
                    else -> null
                }
                val selected = selectedApp ?: appQuery?.let { query ->
                    val notificationSubject = spec is IntentSpec.Settings && spec.page == "app_notifications"
                    when (val result = resolveApp(query, notificationSubject = notificationSubject)) {
                        is Either.Left -> return Either.Left(Out(result.value, error = true))
                        is Either.Right -> result.value
                    }
                }
                requestedApp = selected
                launch = when (val result = env.system().prepareIntent(spec, selected)) {
                    is Either.Left -> return Either.Left(Out(result.value, error = true, summary = "intent $kind", decision = "failed"))
                    is Either.Right -> result.value
                }
            }
        }
        if (!current(owner)) return Either.Left(stoppedOut(name))
        return Either.Right(PreparedCall(name, a, owner, screens, launch, requestedApp, runtimePlan = legacyPlan(name, a)))
    }

    private fun open(call: PreparedCall, scope: SerialWorker.Scope, owner: PhoneTasks.Owner,
                     beforeDispatch: (() -> Out?)? = null, systemReceipt: ((Out) -> Unit)? = null,
                     deadline: DispatchDeadline? = null, selectedDriver: (() -> PhoneDriver?)? = null): Out {
        if (!current(owner)) return stoppedOut("open")
        val a = call.args
        val url = a.str("url")
        val background = a.bool("background") == true
        if (env.isLocked()) return locked("open")
        val plan = checkNotNull(call.launch)
        if (url != null) {
            val summary = ui.get("phone_log_open_url_scheme", "打开链接 %1\$s:", url.substringBefore(':')) // l10n:keep test default
            val target = (plan.target as? SystemTarget.Known)?.app
            target?.let { handler ->
                safety.checkOpen(handler.packageName, handler.label)?.let { refusal ->
                    return Out(refusal.message, error = true, app = handler.label, summary = summary, decision = "refused:${refusal.rule}")
                }
            }
            if (!current(owner)) return stoppedOut("open")
            confirmSystem(plan, scope, owner, summary)?.let { return it }
            skillTrace.markIncomplete(owner)
            beforeDispatch?.invoke()?.let { return it }
            val r = launchSystem(plan, owner, deadline = deadline)
            if (!r.ok && deadline?.reached?.get() == true) return deadlineOut(summary)
            systemReceipt?.invoke(stoppedAfterSystem(r, summary).copy(text = r.message))
            return afterSystem(owner, scope, r, summary)
        }
        // An explicit package is still subject to app rules even when its handler UID is unknown.
        val app = (plan.target as? SystemTarget.Known)?.app
            ?: checkNotNull(call.requestedApp)
        safety.checkOpen(app.packageName, app.label)?.let {
            return Out(it.message, error = true, app = app.label, summary = ui.get("phone_log_open_app", "打开 %1\$s", app.packageName), decision = "refused:${it.rule}") // l10n:keep test default
        }
        if (!background) {
            if (!tasks.isCurrent(owner) || Thread.currentThread().isInterrupted) return stoppedOut("open")
            val summary = ui.get("phone_log_open_app", "打开 %1\$s", app.packageName) // l10n:keep test default
            confirmSystem(plan, scope, owner, summary)?.let { return it }
            beforeDispatch?.invoke()?.let { return it }
            val ticket = skillTrace.beginOpen(owner, PhoneScreen.MAIN, app.packageName)
            val result = try {
                launchSystem(plan, owner, call.requestedApp, deadline).also {
                    skillTrace.finish(ticket, it.ok, false, false)
                }
            } catch (e: Throwable) { skillTrace.fail(ticket); throw e }
            if (!result.ok && deadline?.reached?.get() == true) return deadlineOut(summary)
            systemReceipt?.invoke(stoppedAfterSystem(result, summary).copy(text = result.message))
            return afterSystem(owner, scope, result, summary)
        }
        val driver = (selectedDriver ?: { env.driver(PhoneScreen.BACKGROUND, owner) }).invoke()
            ?: return Out(env.backgroundUnavailable(), error = true, app = app.label, summary = ui.get("phone_log_open_background", "后台屏打开 %1\$s", app.packageName), decision = "unavailable") // l10n:keep test default
        driver.availability().let { if (!it.ok) return Out(it.reason ?: "后台屏现在不可用。", error = true, summary = ui.get("phone_log_open_background", "后台屏打开 %1\$s", app.packageName), decision = "unavailable") } // l10n:keep test default
        val mainFront = runCatching { env.driver(PhoneScreen.MAIN, owner)?.foregroundPackage() }.getOrNull()
        var decision = "allowed"
        if (mainFront == app.packageName) {
            val v = safety.confirmation(ui.get("phone_move_background", "这会把「%1\$s」从你的屏幕挪到后台屏，让 DSH 在那里操作。", app.label), app.packageName, app.label, "move-to-background") // l10n:keep test default
            when (val r = safety.resolve(v, scope, owner)) {
                is SafetyGate.Result.No -> return Out(r.message, error = true, app = app.label, summary = ui.get("phone_log_open_background", "后台屏打开 %1\$s", app.packageName), decision = r.decision) // l10n:keep test default
                is SafetyGate.Result.Go -> decision = r.decision
            }
        }
        if (!tasks.isCurrent(owner) || Thread.currentThread().isInterrupted) return stoppedOut("open")
        lastScreen = PhoneScreen.BACKGROUND
        say(owner, ui.get("phone_opening_background", "DSH 正在后台屏打开「%1\$s」", app.label)) // l10n:keep test default
        if (!current(owner)) return stoppedOut("open")
        // The user may tighten the app list while the original move confirmation is waiting.
        safety.checkOpen(app.packageName, app.label)?.let {
            return Out(it.message, error = true, app = app.label,
                summary = ui.get("phone_log_open_background", "后台屏打开 %1\$s", app.packageName), decision = "refused:${it.rule}") // l10n:keep test default
        }
        val openRefusal = AtomicReference<SafetyGate.Verdict.Refuse?>(null)
        val ticket = skillTrace.beginOpen(owner, PhoneScreen.BACKGROUND, app.packageName)
        val res = traceResult(ticket) {
            driver.open(app.identity) {
                if (!current(owner) || openRefusal.get() != null || deadline?.reached?.get() == true || deadline?.cancelled?.get() == true) false else {
                    safety.checkOpen(app.packageName, app.label)?.let { openRefusal.compareAndSet(null, it) }
                    openRefusal.get() == null && deadline?.allowed() != false
                }
            }
        }
        openRefusal.get()?.let { refused ->
            if (!current(owner)) return stoppedOut("open")
            return Out(refused.message, error = true, app = app.label,
                summary = ui.get("phone_log_open_background", "后台屏打开 %1\$s", app.packageName),
                decision = "refused:${refused.rule}") // l10n:keep test default
        }
        call.backgroundOpenConfirmed = res.backgroundOpenConfirmed
        if (!current(owner) || !tasks.setAppIfCurrent(owner, app.label)) return stoppedOut("open")
        if (!current(owner)) return stoppedOut("open")
        return Out(res.message, error = !res.ok, screen = res.screen?.let { returnedScreen(driver, it, owner) }, app = app.label,
            summary = ui.get("phone_log_open_background", "后台屏打开 %1\$s", app.packageName), decision = if (res.ok) decision else if (deadline?.wasCancelled() == true) "stopped"
                else if (res.deadlineReached || deadline?.reached?.get() == true) "timeout" else "failed",
            openedPackage = res.screen?.packageName.takeIf { res.ok && res.backgroundOpenConfirmed }) // l10n:keep test default
    }

    /** The handler is a dispatch fact. Only the following read describes the actual foreground UI. */
    private fun afterSystem(owner: PhoneTasks.Owner, scope: SerialWorker.Scope, r: SysResult, summary: String): Out {
        if (!current(owner)) return stoppedAfterSystem(r, summary)
        if (r.ok && !tasks.setAppIfCurrent(owner, r.appLabel)) return stoppedAfterSystem(r, summary)
        var reviewNote = ""
        var userTookOver = false
        if (r.requiresReview) {
            skillTrace.markIncomplete(owner)
            val unavailable = ui.get("phone_system_review_unavailable", "无法提供人工核对入口。原请求已尝试，不会重复派发；请直接查看目标界面。") // l10n:keep test default
            val gate = env.gate() ?: return Out(r.message + "\n" + unavailable,
                error = true, app = r.appLabel, summary = summary, decision = "review-unavailable")
            val result = try {
                val screen = lastScreen
                val note = env.beforeHandoff(screen, owner)
                if (!current(owner)) return stoppedAfterSystem(r, summary)
                val reason = r.message + "\n" + (note?.let { "$it\n" } ?: "") + ui.get("phone_system_review_notice",
                    "请先核对原操作是否已完成；如未完成，请自行完成后点「继续」。DSH 不会再次发送原请求。") // l10n:keep test default
                scope.userWait { awaitHandoff(owner, screen == PhoneScreen.BACKGROUND) { gate.handoff(reason, HANDOFF_MS, null, owner, it) } }
                    .let { (choice, moved) -> userTookOver = moved; choice }
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return stoppedAfterSystem(r, summary)
            } catch (_: IllegalStateException) {
                // The original background resource can disappear before a review is offered.
                return Out(r.message + "\n" + unavailable,
                    error = true, app = r.appLabel, summary = summary, decision = "review-unavailable")
            }
            if (!current(owner)) return stoppedAfterSystem(r, summary)
            if (userTookOver && result != HandoffResult.CONTINUE && result != HandoffResult.STOP)
                tasks.setPausedIfCurrent(owner, true)
            when (result) {
                HandoffResult.CONTINUE -> {
                    lastScreen = PhoneScreen.MAIN
                    reviewNote = "\n" + ui.get("phone_system_review_continued", "用户已点「继续」；后续以当前读屏为准，未重复派发原请求。") // l10n:keep test default
                }
                HandoffResult.STOP -> {
                    tasks.stopIfCurrent(owner, "用户在启动核对时选择了停止") // l10n:keep agent stop reason
                    return stoppedAfterSystem(r, summary)
                }
                HandoffResult.DISMISSED -> return Out(r.message + "\n" +
                    "人工核对请求已关闭，原操作仍未核对。请等待用户回应，不要重复派发。", // l10n:keep agent tool result
                    error = true, app = r.appLabel, summary = summary, decision = "review-dismissed")
                HandoffResult.UNAVAILABLE -> return Out(r.message + "\n" + unavailable,
                    error = true, app = r.appLabel, summary = summary, decision = "review-unavailable")
                HandoffResult.TIMEOUT -> return Out(r.message + "\n" + ui.get("phone_system_review_timeout",
                    "等待核对超时，原操作的实际结果仍未知；请先人工核对，不要重复派发。"), // l10n:keep test default
                    error = true, app = r.appLabel, summary = summary, decision = "review-timeout")
            }
        }
        val screen = try {
            if (r.ok) {
                if (!current(owner)) return stoppedAfterSystem(r, summary)
                say(owner, ui.get("phone_reading_screen", "DSH 正在看屏幕")) // l10n:keep test default
                mainScreenAfter(owner, waitForStable = true)
            } else null
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return stoppedAfterSystem(r, summary)
        }
        if (!current(owner)) return stoppedAfterSystem(r, summary)
        if (userTookOver && (screen == null || screen.hidden || screen.secure)) {
            tasks.setPausedIfCurrent(owner, true)
            return Out(r.message + "\n用户已点「继续」，主屏尚未读到，请核对当前页面。", error = true,
                app = r.appLabel, summary = summary, decision = "review-unconfirmed") // l10n:keep agent handoff result
        }
        val expected = (r.target as? SystemTarget.Known)?.app
        val observation = if (r.ok && expected != null && screen?.packageName != expected.packageName)
            ui.get("phone_system_handler_unconfirmed", "后续读屏未确认原处理应用位于前台；不会重复启动。") // l10n:keep test default
        else ""
        return Out(r.message + reviewNote + if (observation.isEmpty()) "" else "\n$observation", error = !r.ok,
            screen = screen, app = screen?.appLabel ?: r.appLabel, summary = summary, decision = if (r.ok) "ok" else "failed",
            openedPackage = screen?.packageName.takeIf { r.ok })
    }

    /** A later stop does not retract the platform call or replace its attempted target. */
    private fun stoppedAfterSystem(r: SysResult, summary: String): Out = Out(
        PhoneTasks.STOPPED_MESSAGE + "。\n" + r.message, // l10n:keep agent tool result
        error = true, app = r.appLabel,
        summary = if (r.target != null) ui.get("phone_system_attempt_stopped", "%1\$s（已尝试；后续停止）", summary) // l10n:keep test default
            else summary,
        decision = "stopped",
    )

    private fun mainScreenAfter(owner: PhoneTasks.Owner, waitForStable: Boolean = false): ScreenSnapshot? {
        if (!current(owner)) return null
        val d = env.driver(PhoneScreen.MAIN, owner) ?: return null
        if (!d.availability().ok) return null
        return try {
            if (!current(owner)) return null
            val settled = if (waitForStable) d.awaitRuntime(RuntimeWait(remainingMs = { 3000L }, timeoutMs = 3000L)) else null
            if (!current(owner)) return null
            val snap = settled?.frame?.snapshot ?: d.observe(detail = false, image = false)
            if (!current(owner)) return null
            returnedScreen(d, snap, owner)
        } catch (e: InterruptedException) {
            throw e
        } catch (_: Exception) {
            null
        }
    }

    private fun intent(call: PreparedCall, scope: SerialWorker.Scope, owner: PhoneTasks.Owner,
                       deadline: DispatchDeadline): Out {
        if (!current(owner)) return stoppedOut("intent")
        val kind = call.args.str("kind") ?: ""
        if (env.isLocked()) return locked("intent $kind")
        val subject = call.requestedApp.takeIf { kind == "share" }
        subject?.let { subject ->
            safety.checkOpen(subject.packageName, subject.label)?.let {
                return Out(it.message, error = true, app = subject.label, summary = "intent $kind", decision = "refused:${it.rule}")
            }
        }
        val plan = checkNotNull(call.launch)
        (plan.target as? SystemTarget.Known)?.app?.let { handler ->
            safety.checkOpen(handler.packageName, handler.label)?.let {
                return Out(it.message, error = true, app = handler.label, summary = "intent $kind", decision = "refused:${it.rule}")
            }
        }
        if (!current(owner)) return stoppedOut("intent $kind")
        confirmSystem(plan, scope, owner, "intent $kind")?.let { return it }
        skillTrace.markIncomplete(owner)
        val r = launchSystem(plan, owner, subject, deadline)
        if (!r.ok && deadline.reached.get()) return deadlineOut("intent $kind")
        return afterSystem(owner, scope, r, "intent $kind")
    }

    private fun confirmSystem(plan: SystemLaunch, scope: SerialWorker.Scope,
                              owner: PhoneTasks.Owner, summary: String): Out? {
        // A chooser is already the user's own pick; only an unnamed handler needs a confirmation.
        if (plan.target !is SystemTarget.Unknown) return null
        plan.packageName?.let { pkg ->
            safety.checkOpen(pkg, null)?.let {
                return Out(it.message, error = true, summary = summary, decision = "refused:${it.rule}")
            }
        }
        val label = ui.get("phone_system_unknown_app", "未知应用") // l10n:keep test default
        val verdict = safety.confirmation(ui.get("phone_system_confirm_unknown",
            "处理应用未知，要执行（%1\$s）吗？", summary), null, label, "unknown-app") // l10n:keep test default
        when (val result = safety.resolve(verdict, scope, owner)) {
            is SafetyGate.Result.No -> return Out(result.message, error = true, app = label,
                summary = summary, decision = result.decision)
            is SafetyGate.Result.Go -> Unit
        }
        if (!current(owner)) return stoppedOut(summary)
        return if (env.isLocked()) locked(summary) else null
    }

    /** Consent may wait; recheck the fixed request's app rules at start admission. */
    private fun launchSystem(plan: SystemLaunch, owner: PhoneTasks.Owner, subject: AppEntry? = null,
                             deadline: DispatchDeadline? = null): SysResult {
        val handler = (plan.target as? SystemTarget.Known)?.app
        val denied = AtomicReference<SafetyGate.Verdict.Refuse?>(null)
        val dispatch = tasks.systemDispatch(owner) {
            val refusal = subject?.let { safety.checkOpen(it.packageName, it.label) }
                ?: handler?.let { safety.checkOpen(it.packageName, it.label) }
                ?: if (handler == null) plan.packageName?.let { safety.checkOpen(it, null) } else null
            if (refusal != null) denied.compareAndSet(null, refusal)
            denied.get() == null && deadline?.allowed() != false
        }
        return try {
            env.system().launch(plan, dispatch)
        } catch (e: InterruptedException) {
            // These refusals were recorded at the uncommitted start gate. Owner cancellation
            // keeps its original exception; an already committed start is not recalled.
            val refusal = denied.get() ?: if (deadline?.reached?.get() == true) return SysResult(false, deadlineOut("open").text) else throw e
            tasks.runIfCurrent(owner) {
                this.refusal = HandoffCause.ofDecision("refused:${refusal.rule}")?.let { owner to it }
            }
            SysResult(false, refusal.message)
        }
    }

    private fun notify(a: Args, owner: PhoneTasks.Owner): Out {
        if (!current(owner)) return stoppedOut("notify")
        // l10n:keep agent tool result
        val title = a.str("title") ?: return Out("notify 需要 title 和 text。", error = true)
        // l10n:keep agent tool result
        val text = a.str("text") ?: return Out("notify 需要 title 和 text。", error = true)
        skillTrace.markIncomplete(owner)
        val r = env.system().notify(title, text)
        return Out(r.message, error = !r.ok, summary = ui.get("phone_log_notify", "通知"), decision = if (r.ok) "ok" else "failed") // l10n:keep test default
    }

    private fun calendarList(a: Args, owner: PhoneTasks.Owner): Out {
        val summary = PhoneToolCatalog.CALENDAR_LIST
        if (env.isLocked()) return locked(summary)
        val invalid = Out("INVALID_DATE_RANGE：提供 YYYY-MM-DD 格式的 start_date 和 end_date；结束日期不包含在内，范围为 1–31 天。",
            error = true, summary = summary) // l10n:keep agent tool result
        val start: LocalDate
        val end: LocalDate
        try {
            start = LocalDate.parse(a.str("start_date") ?: return invalid)
            end = LocalDate.parse(a.str("end_date") ?: return invalid)
        } catch (_: DateTimeParseException) {
            return invalid
        }
        if (start.year !in 1..9999 || end.year !in 1..9999 || ChronoUnit.DAYS.between(start, end) !in 1L..31L) return invalid
        val result = env.system().calendarList(start, end, env.zone())
        if (!current(owner)) return stoppedOut(summary)
        return Out(result.message, error = !result.ok, summary = summary, decision = if (result.ok) "ok" else "failed")
    }

    private fun clipboard(a: Args, owner: PhoneTasks.Owner): Out {
        if (!current(owner)) return stoppedOut("clipboard")
        val set = a.text("set")
        val get = a.bool("get") == true
        // l10n:keep agent tool result
        if (set != null && get) return Out("clipboard 的 set 和 get 一次只能用一个。", error = true)
        if (set != null) {
            skillTrace.markIncomplete(owner)
            val r = env.system().clipboardSet(set)
            return Out(r.message, error = !r.ok, summary = ui.get("phone_log_clipboard_write", "写剪贴板（%1\$d 字）", set.length), decision = if (r.ok) "ok" else "failed") // l10n:keep test default
        }
        // l10n:keep agent tool result
        if (!get) return Out("clipboard 需要 set（写入文字）或 get:true（读取）。", error = true)
        val r = env.system().clipboardGet()
        return Out(r.message, error = !r.ok, summary = ui.get("phone_log_clipboard_read", "读剪贴板"), decision = if (r.ok) "ok" else "failed") // l10n:keep test default
    }

    // ── Screens ─────────────────────────────────────────────────────────────────────

    private fun unavailable(screen: PhoneScreen): String = when (screen) {
        PhoneScreen.BACKGROUND -> env.backgroundUnavailable()
        PhoneScreen.MAIN -> when (env.a11yState()) {
            A11yState.ENABLED_NOT_CONNECTED -> {
                env.notifyFix("a11y")
                // l10n:keep agent tool result
                "无障碍服务没连上（被系统关了或还在启动）：已通知用户到系统设置重新打开。仍可调用 apps / open / intent / notify / clipboard / calendar_list。"
            }
            else -> {
                env.notifyFix("a11y")
                // l10n:keep agent tool result
                "无障碍没开，暂时看不了屏幕：已请用户在 系统设置 → 无障碍 里打开「DSH 手机操控」，打开后再读屏就行。仍可调用 apps / open / intent / notify / clipboard / calendar_list。"
            }
        }
    }

    /** The driver for [screen], or the sentence explaining why there is none. */
    private fun driverFor(screen: PhoneScreen, owner: PhoneTasks.Owner,
                          selectedDriver: (() -> PhoneDriver?)? = null): Either<String, PhoneDriver> {
        val d = (selectedDriver ?: { env.driver(screen, owner) }).invoke() ?: return Either.Left(unavailable(screen))
        val av = try {
            d.availability()
        } catch (e: Exception) {
            Availability(false, null)
        }
        if (!av.ok) {
            if (screen == PhoneScreen.MAIN) env.notifyFix("a11y")
            return Either.Left(av.reason ?: unavailable(screen))
        }
        return Either.Right(d)
    }

    private fun actionScreenParameter(name: String?) = if (name == PhoneToolCatalog.TAP_XY || name == FOCUS_TEXT) "observation" else "screen"

    /** Admission uses the same argument coercion and routing as the actual tool body. */
    fun requiredScreens(name: String, args: Map<String, Any?>): Either<String, List<PhoneScreen>> {
        return requiredScreens(name, Args(args))
    }

    private fun requiredScreens(name: String, a: Args): Either<String, List<PhoneScreen>> {
        if (name == PhoneToolCatalog.RUN || name in LITERAL_TOOLS && a.provided(literalParameter(name))) return try {
            Either.Right(planScreens(parseRuntimePlan(name, a)))
        } catch (e: PlanParseException) { Either.Left(e.message ?: "计划参数不正确。") } // l10n:keep
        return when (name) {
            PhoneToolCatalog.APPS, PhoneToolCatalog.NOTIFY, PhoneToolCatalog.CLIPBOARD,
            PhoneToolCatalog.CALENDAR_LIST -> Either.Right(emptyList())
            PhoneToolCatalog.OPEN -> Either.Right(if (a.bool("background") == true)
                listOf(PhoneScreen.MAIN, PhoneScreen.BACKGROUND) else listOf(PhoneScreen.MAIN))
            PhoneToolCatalog.SCREEN -> Either.Right(listOf(if (a.bool("background") == true) PhoneScreen.BACKGROUND else PhoneScreen.MAIN))
            // Arbitrary system commands take the main/global unknown-app lease, without reading a screen.
            PhoneToolCatalog.INTENT, PhoneToolCatalog.ANDROID_SHELL -> Either.Right(listOf(PhoneScreen.MAIN))
            PhoneToolCatalog.HANDOFF -> Either.Right(if (lastScreen == PhoneScreen.BACKGROUND)
                listOf(PhoneScreen.MAIN, PhoneScreen.BACKGROUND) else listOf(PhoneScreen.MAIN))
            PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE, PhoneToolCatalog.SCROLL, PhoneToolCatalog.TAP_XY,
            PhoneToolCatalog.COLLECT, PhoneToolCatalog.KEY, FOCUS_TEXT -> {
                val parameter = actionScreenParameter(name)
                val id = a.str(parameter)
                if (name == PhoneToolCatalog.KEY && id == null) Either.Right(listOf(PhoneScreen.MAIN))
                else when (val route = routeScreenId(id, name)) {
                    is Either.Left -> route
                    is Either.Right -> Either.Right(listOf(route.value))
                }
            }
            else -> Either.Right(emptyList()) // Core reports unknown tools without touching a screen.
        }
    }

    private fun routeScreenId(id: String?, tool: String? = null): Either<String, PhoneScreen> {
        if (id != null) PhoneScreen.ofScreenId(id)?.let { return Either.Right(it) }
        val hint = if (tool == PhoneToolCatalog.TAP_XY) {
            // l10n:keep agent tool result
            "先核对本任务最近一次实际返回的截图编号。需要新图时，主屏用 screen(image:true)，后台用 screen(image:true, background:true)。"
        } else "先调用 screen 拿到屏幕号。" // l10n:keep agent tool result
        // l10n:keep agent tool result
        if (id == null) return Either.Left("缺少 ${actionScreenParameter(tool)}（屏幕号，如 s7）。$hint")
        // l10n:keep agent tool result
        return Either.Left("屏幕号「$id」不对：主屏以 s 开头（如 s7），后台屏以 b 开头（如 b3）。$hint")
    }

    private fun locked(summary: String) =
        // l10n:keep agent tool result
        Out("手机锁着屏，DSH 不在锁屏状态下操作。请用户解锁后再说一声。", error = true, summary = summary, decision = "refused:locked")

    /** Filter an observation for this invocation. The final tool output separately commits its public id. */
    private fun returnedScreen(driver: PhoneDriver, snapshot: ScreenSnapshot, owner: PhoneTasks.Owner,
                               policy: PhonePolicies = env.policies()): ScreenSnapshot {
        val readable = !snapshot.hidden && safety.checkReadSources(policy,
            snapshot.readPackages + listOfNotNull(snapshot.packageName)) == null
        val frame = if (readable) driver.runtimeFrame(snapshot.id) else null
        return publishReturnedScreen(driver, snapshot, owner, policy, frame)
    }

    private fun publishReturnedScreen(driver: PhoneDriver, snapshot: ScreenSnapshot, owner: PhoneTasks.Owner,
                                     policy: PhonePolicies, frame: RuntimeFrame?): ScreenSnapshot {
        val shown = safety.filterScreen(snapshot, policy)
        if (!current(owner)) throw InterruptedException()
        if (shown === snapshot) driver.acceptVisualObservation(shown.id)
        else driver.rejectVisualObservation(snapshot.id)
        val readable = !snapshot.hidden && safety.checkReadSources(policy,
            snapshot.readPackages + listOfNotNull(snapshot.packageName)) == null
        if (!readable) {
            forgetFrames(owner, driver.screen, driver = driver)
        } else {
            val published = synchronized(runtimeFrames) {
                publishedFrames[driver.screen]?.takeIf { it.belongsTo(owner) }
            }
            val previousId = published?.let { if (it.id == snapshot.id) it.previous?.snapshot?.id else it.id }
            // A returned frame can lack native storage. Retain its evidence only in the same live
            // owner/driver context; a replacement with a reused id must never borrow these facts.
            val sameContext = previousId != null && published?.context != null &&
                driver.returnedObservationContext(previousId) === published.context
            val previous = previousId?.takeIf { sameContext }?.let { id ->
                val returned = published?.frames()?.firstOrNull { it.snapshot.id == id }
                // Without the originally displayed frame, a later native lookup cannot prove which OCR ids were issued.
                driver.runtimeFrame(id)?.let { nativeReferenceFrame(it, keepNativeRead = true)
                    .copy(lastReturnedElementId = returned?.lastReturnedElementId ?: Int.MAX_VALUE) }
                    ?: returned?.let { nativeReferenceFrame(it) }
            }
            val previousReadable = previous == null || !previous.snapshot.hidden && safety.checkReadSources(policy,
                previous.snapshot.readPackages + listOfNotNull(previous.snapshot.packageName)) == null
            val retainedPrevious = previous?.takeIf { previousReadable }
            if (previousReadable || published?.context?.let { driver.replaceObservationContext(snapshot.id, it) } == true) {
                if (!tasks.runIfCurrent(owner) {
                    synchronized(runtimeFrames) {
                        // The old source was revoked, but this already captured readable screen still awaits delivery.
                        if (!previousReadable) publishedFrames.remove(driver.screen)
                        val currentFrame = if (shown === snapshot) frame?.copy(snapshot = shown) else frame?.withoutOcrTargets(shown)
                        runtimeFrames[driver.screen] = SeenFrame(owner, driver, snapshot.id, currentFrame, retainedPrevious)
                    }
                }) throw InterruptedException()
            } else forgetFrames(owner, driver.screen, driver = driver)
        }
        return shown
    }

    /** Metadata fallback for a delivered native id: no OCR, image, coordinate or focus capability. */
    private fun nativeReferenceFrame(frame: RuntimeFrame, keepNativeRead: Boolean = false): RuntimeFrame {
        val visual = frame.formatted.elements.filter { it.coordinate != null || it.ocrText != null }
        val native = frame.formatted.elements - visual.toSet()
        val visualKeys = visual.map { it.key }.toSet()
        val visualObservations = visual.map { it.observationKey }.toSet()
        return frame.copy(snapshot = frame.snapshot.copy(text = "", image = null, imageMime = null,
            focus = null, imageReadPackages = emptySet(), ocrPublication = null),
            unpublishedOcrTexts = emptySet(),
            formatted = io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen("", native,
                frame.formatted.textNodes, frame.formatted.poorTree, frame.formatted.keys - visualKeys,
                frame.formatted.hidden, nativeRead = frame.formatted.nativeRead.takeIf { keepNativeRead }),
            observationKeys = frame.observationKeys.filterNot { it in visualObservations })
    }

    /** Read a displayed MAIN row while its original owner, source and observation context still hold. Never acquire an observation. */
    internal fun debugTargetRow(facts: PhoneProbeFacts, id: Int): String? {
        val sid = facts.id
        if (!debugProbeDiagnostics) return null
        val owner = tasks.activeOwner() ?: return null
        if (!current(owner) || tasks.isPaused || env.isLocked() || !env.enabled()) return null
        val seen = synchronized(runtimeFrames) { publishedFrames[PhoneScreen.MAIN] } ?: return null
        if (!seen.belongsTo(owner) || !seen.contains(sid) || seen.context == null ||
            seen.driver.returnedObservationContext(sid) !== seen.context) return null
        val frame = seen.frames().singleOrNull { it.snapshot.id == sid } ?: return null
        if (id > frame.lastReturnedElementId) return null
        val element = frame.formatted.element(id) ?: return null
        val policy = env.policies()
        val snapshot = frame.snapshot
        if (snapshot.hidden || safety.checkReadSources(policy, snapshot.readPackages + listOfNotNull(snapshot.packageName, element.packageName)) != null) return null
        val shown = safety.filterScreen(snapshot, policy)
        if (shown !== snapshot && (element.coordinate != null || element.ocrText != null)) return null
        // Historical frames retain native evidence only; the old filtered receipt is the source of its displayed row.
        val old = sid != seen.id
        if (old && (facts.hadOcr || element.coordinate != null || element.ocrText != null)) return null
        val row = ProbeDisplayedRow.find(facts.screenText, id) ?: return null
        if (!old && ProbeDisplayedRow.find(shown.text, id) != row) return null
        return row.takeIf { current(owner) && synchronized(runtimeFrames) { publishedFrames[PhoneScreen.MAIN] === seen } }
    }

    /** Only the exact final visible capture can advance the caller's two-screen native window. */
    private fun registerReturnedObservation(out: ToolOutput, owner: PhoneTasks.Owner, snapshot: ScreenSnapshot,
                                            outputPolicy: PhonePolicies?) {
        if (snapshot.hidden) return
        val screen = PhoneScreen.ofScreenId(snapshot.id) ?: return
        val entry = synchronized(runtimeFrames) {
            runtimeFrames[screen]?.takeIf { it.belongsTo(owner) && it.id == snapshot.id }
        } ?: return
        PhoneCallWork.registerReturned(out) { deferred ->
            if (!current(owner) || synchronized(runtimeFrames) { runtimeFrames[screen] !== entry }) return@registerReturned
            // A transport can select the encoded reply after read access changes.
            val policy = if (deferred || outputPolicy == null) env.policies() else outputPolicy
            if (safety.checkReadSources(policy, snapshot.readPackages + listOfNotNull(snapshot.packageName)) != null) {
                forgetFrames(owner, screen, snapshot.id, entry.driver)
                return@registerReturned
            }
            val shown = safety.filterScreen(snapshot, policy)
            if (shown !== snapshot) entry.driver.rejectVisualObservation(snapshot.id)
            // Driver locks must not be entered under Tasks or the Core cache lock.
            entry.driver.commitReturnedObservation(snapshot.id)
            val context = entry.driver.returnedObservationContext(snapshot.id)
            tasks.runIfCurrent(owner) {
                synchronized(runtimeFrames) {
                    if (runtimeFrames[screen] === entry) {
                        val frame = entry.frame?.let { captured ->
                            val retained = if (shown === snapshot) captured.copy(snapshot = shown) else captured.withoutOcrTargets(shown)
                            retained.copy(lastReturnedElementId = maxOf(captured.lastReturnedElementId,
                                captured.formatted.elements.maxOfOrNull { it.id } ?: 0))
                        }
                        publishedFrames[screen] = SeenFrame(owner, entry.driver, snapshot.id, frame, entry.previous, context)
                        observedScreen = owner to screen
                    }
                }
            }
        }
    }

    private fun screen(a: Args, owner: PhoneTasks.Owner, selectedDriver: (() -> PhoneDriver?)? = null): Out {
        if (!current(owner)) return stoppedOut("screen")
        val which = if (a.bool("background") == true) PhoneScreen.BACKGROUND else PhoneScreen.MAIN
        val summary = if (which == PhoneScreen.BACKGROUND) ui.get("phone_log_background_read", "读后台屏") else ui.get("phone_log_screen_read", "读屏") // l10n:keep test default
        val driver = when (val d = driverFor(which, owner, selectedDriver)) {
            is Either.Left -> return Out(d.value, error = true, summary = summary, decision = "unavailable")
            is Either.Right -> d.value
        }
        if (env.isLocked()) return locked(summary)
        lastScreen = which
        say(owner, if (which == PhoneScreen.BACKGROUND) ui.get("phone_reading_background", "DSH 正在看后台屏") else ui.get("phone_reading_screen", "DSH 正在看屏幕")) // l10n:keep test default
        if (!current(owner)) return stoppedOut(summary)
        val snap = driver.observe(detail = a.bool("detail") == true, image = a.strictBool("image") == true,
            automaticImage = !a.provided("image"))
        if (!current(owner) || !tasks.setAppIfCurrent(owner, snap.appLabel)) return stoppedOut(summary)
        val policy = env.policies()
        val shown = returnedScreen(driver, snap, owner, policy)
        val refused = snap.hidden || safety.checkReadSources(policy,
            snap.readPackages + listOfNotNull(snap.packageName)) != null
        return Out(
            // l10n:keep agent tool result
            if (refused) "没有读取这个屏幕的内容。" else "",
            error = refused,
            screen = shown,
            app = snap.appLabel ?: snap.packageName,
            summary = "$summary ${snap.id}",
            decision = if (refused) "refused:read" else "ok",
        )
    }

    private fun collect(a: Args, owner: PhoneTasks.Owner, runtime: Boolean = false,
                        deadline: DispatchDeadline? = null, selectedDriver: (() -> PhoneDriver?)? = null): Out {
        if (!current(owner)) return stoppedOut("collect")
        val sid = a.str("screen")
        val which = when (val r = routeScreenId(sid)) {
            is Either.Left -> return Out(r.value, error = true)
            is Either.Right -> r.value
        }
        // l10n:keep agent tool result
        val list = a.int("list") ?: return Out("collect 需要 list（列表编号）。", error = true)
        val pages = (a.int("max_pages") ?: 10).coerceIn(1, 30)
        val summary = ui.get("phone_log_collect", "收集 %1\$s#%2\$d", sid.toString(), list) // l10n:keep test default
        val driver = when (val d = driverFor(which, owner, selectedDriver)) {
            is Either.Left -> return Out(d.value, error = true, summary = summary, decision = "unavailable")
            is Either.Right -> d.value
        }
        if (env.isLocked()) return locked(summary)
        lastScreen = which
        val pkg = driver.foregroundPackage()
        safety.checkRead(pkg, null)?.let {
            forgetFrames(owner, which, driver = driver)
            return Out(it.message, error = true, app = pkg, summary = summary, decision = "refused:${it.rule}")
        }
        if (driver.runtimeFrame(sid!!)?.formatted?.element(list)?.coordinate != null)
            return Out("文字区域只支持 tap 或长按，不能用于输入、滚动或收集。", error = true, summary = summary) // l10n:keep
        say(owner, ui.get("phone_reading_list", "DSH 正在滚动读取列表")) // l10n:keep test default
        if (!current(owner)) return stoppedOut(summary)
        // The driver's paging is not a replay route, but ordinary paging needn't discard
        // the rest of an otherwise useful text draft.
        skillTrace.markIncomplete(owner, PhoneTaskTrace.Gap.LIST_COLLECTION)
        val readRefusal = AtomicReference<SafetyGate.Verdict.Refuse?>(null)
        fun canRead(source: String?): Boolean {
            safety.checkRead(source, null)?.let { readRefusal.compareAndSet(null, it) }
            return readRefusal.get() == null
        }
        fun readAllowed(): Boolean = deadline?.reached?.get() != true && deadline?.cancelled?.get() != true && canRead(pkg) && deadline?.allowed() != false
        fun scrollSourcesAllowed(sources: Set<String>): Boolean {
            if (readRefusal.get() != null) return false
            val packages = buildSet { pkg?.let(::add); addAll(sources) }
            safety.checkReadSources(env.policies(), packages)?.let { readRefusal.compareAndSet(null, it) }
            return readRefusal.get() == null
        }
        val r = driver.collect(sid!!, list, pages, a.str("until"), ::readAllowed, ::canRead, ::scrollSourcesAllowed)
        if (!current(owner) || deadline?.wasCancelled() == true) {
            skillTrace.markIncomplete(owner, PhoneTaskTrace.Gap.UNCERTAIN_RESULT)
            return stoppedOut(summary)
        }
        val collectedScreen = r.screen
        if (collectedScreen?.secure == true || r.rejection == CollectRejection.READ_REFUSED) skillTrace.markIncomplete(owner)
        val sources = buildSet<String?> {
            add(pkg)
            addAll(r.readPackages)
            collectedScreen?.let { snap ->
                add(snap.packageName)
                addAll(snap.readPackages)
            }
        }
        // Finish metadata access before freezing the one policy used for this whole batch.
        // A final page alone cannot authorize the earlier pages represented in its body.
        val collectedFrame = collectedScreen?.let { driver.runtimeFrame(it.id) }
        val readPolicy = env.policies()
        fun publish(snapshot: ScreenSnapshot) = publishReturnedScreen(driver, snapshot, owner, readPolicy, collectedFrame)
        safety.checkReadSources(readPolicy, sources)?.let { readRefusal.compareAndSet(null, it) }
        readRefusal.get()?.let {
            skillTrace.markIncomplete(owner)
            forgetFrames(owner, which, driver = driver)
            // A safe final page may still be shown, but the refused batch grants no usable ids.
            return Out(it.message, error = true, app = pkg, summary = summary, decision = "refused:${it.rule}",
                screen = if (runtime) collectedScreen?.let { safety.filterScreen(it, readPolicy) } else null, readPolicy = readPolicy)
        }
        if (collectedScreen?.hidden == true) {
            skillTrace.markIncomplete(owner)
            forgetFrames(owner, which, driver = driver)
            val shown = safety.filterScreen(collectedScreen, readPolicy)
            return Out(shown.text, error = true, app = pkg, summary = summary,
                decision = if (runtime) "refused:secure" else "refused:read", screen = shown.takeIf { runtime }, readPolicy = readPolicy)
        }
        r.rejection?.let { rejection ->
            return Out(r.stopReason, error = true,
                screen = collectedScreen?.let(::publish),
                app = pkg, summary = summary,
                decision = when (rejection) {
                    CollectRejection.UNAVAILABLE -> "unavailable"
                    CollectRejection.TARGET_NOT_FOUND -> "stale"
                    CollectRejection.TARGET_AMBIGUOUS -> "ambiguous"
                    else -> "refused:collect"
                }, readSources = sources.filterNotNull().toSet(), readPolicy = readPolicy)
        }
        val finalScreen = collectedScreen?.let(::publish)
        val timedOut = r.deadlineReached || deadline?.reached?.get() == true
        if (timedOut) skillTrace.markIncomplete(owner, PhoneTaskTrace.Gap.UNCERTAIN_RESULT)
        val stopReason = if (timedOut) "本次手机调用总期限已到" else r.stopReason // l10n:keep
        val text = buildString {
            // l10n:keep agent tool result
            append("收集到 ${r.items.size} 条（读取 ${r.pages} 页，停下原因：$stopReason）：\n")
            var size = 0
            for ((i, item) in r.items.withIndex()) {
                val line = "${i + 1}. $item\n"
                size += line.length
                if (size > MAX_COLLECT_CHARS) {
                    // l10n:keep agent tool result
                    append("…其余 ${r.items.size - i} 条超出长度上限，没有列出\n")
                    break
                }
                append(line)
            }
        }.trimEnd()
        return Out(text, error = timedOut, screen = finalScreen, app = finalScreen?.appLabel ?: pkg, summary = summary,
            decision = if (timedOut) "timeout" else "ok",
            probeCollection = if (debugProbeDiagnostics) PhoneProbeCollection(r.pages, stopReason, r.items.size) else null,
            readSources = sources.filterNotNull().toSet(), readPolicy = readPolicy)
    }

    /** Selection insertion is distinct from type's whole-field replacement and never submits. */
    private fun focusText(a: Args, scope: SerialWorker.Scope, owner: PhoneTasks.Owner): Out {
        val summary = "焦点输入（内容不记录）" // l10n:keep agent focus result
        val text = a.strictText("text")
        if (!a.onlyKeys("observation", "text") || text == null || text.isEmpty() || text.length > 500 ||
            text.any { it < ' ' || it == '\u007f' || it == '\u2028' || it == '\u2029' } ||
            text.indices.any { i -> Character.isHighSurrogate(text[i]) &&
                (i + 1 == text.length || !Character.isLowSurrogate(text[i + 1])) ||
                Character.isLowSurrogate(text[i]) && (i == 0 || !Character.isHighSurrogate(text[i - 1])) }) {
            return Out("focus_text 只接受 observation 和非空、最多 500 个 UTF-16 单元的单行 text 字符串；不支持提交。", // l10n:keep agent focus result
                error = true, summary = summary, decision = "refused:arguments")
        }
        val sid = a.strictText("observation")
        val which = when (val route = routeScreenId(sid, FOCUS_TEXT)) {
            is Either.Left -> return Out(route.value, error = true, summary = summary, decision = "refused:arguments")
            is Either.Right -> route.value
        }
        if (!current(owner)) return stoppedOut(summary)
        if (env.isLocked()) return locked(summary)
        val driver = when (val d = driverFor(which, owner)) {
            is Either.Left -> return Out(d.value, error = true, summary = summary, decision = "unavailable")
            is Either.Right -> d.value
        }
        // No background-to-main substitution. Each driver must prove its own original editor.
        val input = when (val prepared = driver.prepareFocusInput(sid!!)) {
            is Either.Left -> return Out(prepared.value, error = true, summary = summary, decision = "unavailable")
            is Either.Right -> prepared.value
        }
        input.use { plan ->
            val target = plan.target
            val pkg = target.packageName
            val app = target.appLabel ?: pkg
            if (!current(owner)) return stoppedOut(summary)
            if (target.screenId != sid || !target.isEditable || SafetyRules.isSecretTarget(target))
                return Out("原焦点不是可用的普通输入框，未输入。密码、验证码及支付框请用户填写。", // l10n:keep agent focus result
                    error = true, app = app, summary = summary, decision = "refused:secret-field")
            fun verdict() = safety.checkWrite(WriteKind.TYPE, target, pkg, target.appLabel,
                typed = text, submit = false, screen = which)
            (verdict() as? SafetyGate.Verdict.Refuse)?.let {
                return Out(it.message, error = true, app = app, summary = summary, decision = "refused:${it.rule}")
            }
            val actionApp = app ?: ui.get("phone_current_app", "当前应用") // l10n:keep test default
            val sentence = if (plan.method == FocusInput.Method.CLIPBOARD)
                ui.get("phone_confirm_focus_clipboard", "将覆盖系统剪贴板，并在「%1\$s」的原焦点选择区粘贴一次。旧剪贴板不备份、不恢复；输入可能触发应用行为，不会请求提交。是否允许？", actionApp) // l10n:keep test default
            else ui.get("phone_confirm_focus_insert", "将在「%1\$s」的原焦点选择区插入一次文本，可能结束输入法组合状态；输入可能触发应用行为，不会请求提交。是否允许？", actionApp) // l10n:keep test default
            val confirmation = safety.confirmation(sentence, pkg, target.appLabel, "focus_text", acceptAppGrant = true)
            val confirmed = confirmation is SafetyGate.Verdict.Confirm
            val decision = when (val consent = safety.resolve(confirmation, scope, owner)) {
                is SafetyGate.Result.No -> return Out(consent.message, error = true, app = app,
                    summary = summary, decision = consent.decision)
                is SafetyGate.Result.Go -> consent.decision
            }
            val failure = AtomicReference<SafetyGate.Verdict.Refuse?>(null)
            fun allowed(): Boolean {
                if (!current(owner) || tasks.isPaused || env.isLocked()) return false
                if (failure.get() != null) return false
                val latest = verdict()
                if (latest is SafetyGate.Verdict.Refuse) failure.compareAndSet(null, latest)
                else if (latest is SafetyGate.Verdict.Confirm && !confirmed) failure.compareAndSet(null,
                    SafetyGate.Verdict.Refuse("手机操作策略已变化，本次原授权不足。请重新观察并征得用户确认，不要自动重试。", "policy-changed")) // l10n:keep agent safety result
                return failure.get() == null
            }
            if (!allowed()) {
                failure.get()?.let { return Out(it.message, error = true, app = app,
                    summary = summary, decision = "refused:${it.rule}") }
                return stoppedOut(summary)
            }
            if (!tasks.setAppIfCurrent(owner, app)) return stoppedOut(summary)
            // Selection insertion has no verified Phase1 action/parameter witness.
            skillTrace.markIncomplete(owner)
            val result = plan.perform(text, ::allowed)
            if (!current(owner)) return stoppedOut(summary)
            val denied = failure.get()
            return Out(if (denied == null) result.message else
                "策略已变化，停止继续输入；已开始的步骤可能产生效果，请核对后再决定，不要自动重试。\n${denied.message}", // l10n:keep agent focus result
                error = denied != null || !result.ok,
                screen = result.screen?.let { returnedScreen(driver, it, owner) }, app = app, summary = summary,
                decision = if (denied != null) "refused:${denied.rule}" else if (result.ok) decision else "failed")
        }
    }

    /** tap / type / scroll / tap_xy: route, resolve, gate, perform. */
    private fun act(name: String, a: Args, scope: SerialWorker.Scope, owner: PhoneTasks.Owner, localDismiss: Boolean = false,
                    deadline: DispatchDeadline? = null, selectedDriver: (() -> PhoneDriver?)? = null,
                    dispatchTargetAdmission: (((TargetInfo) -> DispatchTargetAdmission) -> Unit)? = null,
                    dispatchTargetAuthorization: ((() -> DispatchTargetAuthorization?) -> Unit)? = null,
                    dispatchTargetObserved: (((TargetInfo) -> Unit) -> Unit)? = null,
                    nativeReference: NativeReference? = null,
                    operatorWriteRetry: OperatorWriteRetry? = null,
                    requiresPreparedFocus: Boolean = false, initialTargetRefusal: Pair<ActionResult, Set<String>>? = null,
                    onPendingInputApplied: (() -> Unit)? = null): Out {
        if (!current(owner)) return stoppedOut(name)
        if (localDismiss && !env.policies().autoDismissEnabled)
            return Out("本机自动关闭已停用，没有继续点击。", error = true, decision = "refused:auto-dismiss-disabled") // l10n:keep
        val screenParameter = actionScreenParameter(name)
        val sid = a.str(screenParameter)
        val which = when (val r = routeScreenId(sid, name)) {
            is Either.Left -> return Out(r.value, error = true)
            is Either.Right -> r.value
        }
        sid!!
        val id = a.int("id")
        val requestedAction: PhoneAction
        val requestedKind: WriteKind
        var typed: String? = null
        var submit = false
        var point: Pair<Int, Int>? = null
        var summary: String
        when (name) {
            PhoneToolCatalog.TAP -> {
                // l10n:keep agent tool result
                id ?: return Out("tap 需要 id（元素编号）。", error = true)
                val long = a.bool("long") == true
                requestedAction = PhoneAction.Tap(sid, id, long)
                requestedKind = if (long) WriteKind.LONG_TAP else WriteKind.TAP
                summary = if (long) ui.get("phone_log_long_tap", "长按 %1\$s#%2\$d", sid.toString(), id) else ui.get("phone_log_tap", "点 %1\$s#%2\$d", sid.toString(), id) // l10n:keep test default
            }
            PhoneToolCatalog.TYPE -> {
                // l10n:keep agent tool result
                id ?: return Out("type 需要 id（输入框编号）。", error = true)
                // l10n:keep agent tool result
                typed = a.text("text") ?: return Out("type 需要 text。", error = true)
                submit = a.bool("submit") == true
                requestedAction = PhoneAction.Type(sid, id, typed, submit, requiresPreparedFocus = requiresPreparedFocus)
                requestedKind = WriteKind.TYPE
                // Masked until the input is known not to be a password or code field.
                summary = secretSummary(sid, id, submit)
            }
            PhoneToolCatalog.SCROLL -> {
                val dir = when (a.str("direction")?.lowercase()) {
                    "up" -> PhoneAction.Direction.UP
                    "down" -> PhoneAction.Direction.DOWN
                    "left" -> PhoneAction.Direction.LEFT
                    "right" -> PhoneAction.Direction.RIGHT
                    // l10n:keep agent tool result
                    else -> return Out("scroll 需要 direction：up / down / left / right。", error = true)
                }
                requestedAction = PhoneAction.Scroll(sid, id, dir)
                requestedKind = WriteKind.SCROLL
                summary = ui.get("phone_log_scroll", "滚动 %1\$s %2\$s", sid.toString(), dir.name.lowercase()) // l10n:keep test default
            }
            else -> {
                val x = a.int("x")
                val y = a.int("y")
                // l10n:keep agent tool result
                if (x == null || y == null || x < 0 || y < 0) return Out("tap_xy 需要非负整数 x 和 y。", error = true)
                point = x to y
                val gesture = when (a.str("action") ?: if (a.has("action")) "" else "tap") {
                    "tap" -> PhoneAction.CoordinateGesture.TAP
                    "long" -> PhoneAction.CoordinateGesture.LONG
                    "swipe" -> PhoneAction.CoordinateGesture.SWIPE
                    else -> return Out("tap_xy 的 action 需要 tap / long / swipe。", error = true) // l10n:keep
                }
                val duration = if (a.has("duration_ms")) a.int("duration_ms") else 400
                val x2 = a.int("x2"); val y2 = a.int("y2")
                if (gesture == PhoneAction.CoordinateGesture.SWIPE &&
                    (x2 == null || y2 == null || x2 < 0 || y2 < 0 || duration == null || duration !in 100..2000))
                    return Out("swipe 需要非负终点 x2/y2，duration_ms 为 100–2000。", error = true) // l10n:keep
                if (gesture != PhoneAction.CoordinateGesture.SWIPE && (a.has("x2") || a.has("y2") || a.has("duration_ms")))
                    return Out("终点与 duration_ms 只用于 swipe。", error = true) // l10n:keep
                requestedAction = PhoneAction.TapXY(sid, x, y, gesture, x2, y2, (duration ?: 400).toLong())
                requestedKind = WriteKind.TAP_XY
                summary = ui.get("phone_log_coordinate", "坐标手势 %1\$s · %2\$s", gesture.name.lowercase(), sid) // l10n:keep test default
            }
        }
        val driver = when (val d = driverFor(which, owner, selectedDriver)) {
            is Either.Left -> return Out(d.value, error = true, summary = summary, decision = "unavailable")
            is Either.Right -> d.value
        }
        if (env.isLocked()) return locked(summary)
        lastScreen = which
        val elementTarget = if (id != null && requestedKind != WriteKind.TAP_XY) {
            val resolution = when {
                initialTargetRefusal != null -> Either.Left(initialTargetRefusal.first)
                requestedAction is PhoneAction.Scroll -> driver.resolveTarget(sid, id, requestedAction.direction)
                else -> driver.resolveTarget(sid, id)
            }
            when (resolution) {
                is Either.Right -> resolution.value
                is Either.Left -> {
                    val refusal = resolution.value
                    val sources = initialTargetRefusal?.second.orEmpty()
                    if (refusal.staleSnapshot) return stale(driver, sid, summary, owner, refusal.message.takeIf { it.isNotBlank() }, sources)
                    return targetMatchRefusal(driver, refusal, summary, owner, sources)
                }
            }
        } else null
        val coordinate = elementTarget?.coordinate
        if (coordinate != null && requestedAction !is PhoneAction.Tap)
            return Out("文字区域只支持 tap 或长按，不能用于输入、滚动或收集。", error = true, summary = summary) // l10n:keep
        val action = if (coordinate != null && requestedAction is PhoneAction.Tap)
            PhoneAction.TapXY(sid, coordinate.first, coordinate.second,
                if (requestedAction.long) PhoneAction.CoordinateGesture.LONG else PhoneAction.CoordinateGesture.TAP)
        else requestedAction
        // Keep the original public image sources across confirmation and driver consumption.
        val originalImageSources = if (which == PhoneScreen.MAIN && action is PhoneAction.TapXY) {
            cachedFrame(owner, action.screenId)?.snapshot?.takeIf { it.image != null }
                ?.imageReadPackages?.toSet().orEmpty()
        } else emptySet()
        val kind = if (coordinate != null) WriteKind.TAP_XY else requestedKind
        if (coordinate != null) point = coordinate
        // OCR supplies a point, never native evidence. A real ordinary target may keep its
        // existing visual grant, but cannot erase sensitive text from the recognized region.
        val visual = (action as? PhoneAction.TapXY)?.let { driver.coordinateTarget(it) }?.let {
            if (coordinate != null && (SafetyRules.isSecretTarget(elementTarget) ||
                SafetyRules.sensitiveWord(elementTarget?.label, elementTarget?.viewId) != null)) it.copy(scope = null) else it
        }
        var target = elementTarget ?: visual?.target
        var secret = kind == WriteKind.TYPE && SafetyRules.isSecretTarget(target)
        if (kind == WriteKind.TYPE && !secret) {
            summary = ui.get("phone_log_type", "输入 %1\$s#%2\$d（%3\$d 字%4\$s）", sid, id!!, typed!!.length, if (submit) ui.get("phone_log_submit", "，提交") else "") // l10n:keep test default
        }
        // A coordinate target can explicitly identify an unknown window app.
        var pkg = if (action is PhoneAction.TapXY && target != null) target.packageName
            else target?.packageName ?: driver.foregroundPackage()
        var appLabel = target?.appLabel
        var app = appLabel ?: pkg
        var admittedInputApplied = false
        fun writeVerdict() = safety.checkWrite(kind, target, pkg, appLabel, typed, submit, point,
            action as? PhoneAction.TapXY, which, visual, inputApplied = admittedInputApplied, retryConsent = operatorWriteRetry?.let { it::needsConfirmation })
        val verdict = writeVerdict()
        var ordinaryConfirmed = verdict is SafetyGate.Verdict.Confirm
        var confirmedTargetVerdict = verdict as? SafetyGate.Verdict.Confirm
        var decision = when (val r = safety.resolve(verdict, scope, owner)) {
            is SafetyGate.Result.No -> return Out(r.message, error = true, app = app, summary = summary, decision = r.decision)
            is SafetyGate.Result.Go -> r.decision
        }
        // A first-app ALLOW_ONCE covers this tap without recording a visual grant.
        if (action is PhoneAction.TapXY && visual != null &&
            !(verdict is SafetyGate.Verdict.Confirm && (verdict.reason == "tap_xy" ||
                verdict.reason == "first-in-app" && decision == "confirmed"))) {
            val visualVerdict = safety.checkVisual(action, visual, owner)
            when (val r = safety.resolve(visualVerdict, scope, owner)) {
                is SafetyGate.Result.No -> return Out(r.message, error = true, app = app, summary = summary, decision = r.decision)
                is SafetyGate.Result.Go -> {
                    if (r.decision != "allowed") decision = r.decision
                    // checkVisual can require an ordinary once for a newly ineligible coordinate.
                    if (visualVerdict is SafetyGate.Verdict.Confirm && visualVerdict.request.visualScope == null)
                        ordinaryConfirmed = true
                }
            }
        }
        // Re-read at the existing physical admission gates too: waiting for confirmation, target
        // resolution or channel capacity must not preserve an obsolete allow/waiver. This is a
        // memory-only check; no policy/Tasks lock is held across platform IO. An already admitted
        // physical step cannot be recalled by a later policy publication.
        val policyFailure = AtomicReference<SafetyGate.Result.No?>(null)
        val acknowledgementSources = AtomicReference(setOfNotNull(pkg))
        var targetRefusedBeforeDispatch = false
        var ticket: PhoneTaskTrace.Ticket? = null
        fun policyAllowed(): Boolean {
            if (policyFailure.get() != null) return false
            if (localDismiss && !env.policies().autoDismissEnabled) {
                policyFailure.compareAndSet(null, SafetyGate.Result.No(
                    "本机自动关闭已停用，没有继续点击。", "refused:auto-dismiss-disabled")) // l10n:keep
                return false
            }
            val refusal = when (val latest = writeVerdict()) {
                is SafetyGate.Verdict.Refuse -> SafetyGate.Result.No(latest.message, "refused:${latest.rule}")
                is SafetyGate.Verdict.Confirm -> if (ordinaryConfirmed) null else SafetyGate.Result.No(
                    "手机操作策略已变化，本次原授权不足。请重新观察并征得用户确认，不要自动重试。", "refused:policy-changed") // l10n:keep agent safety result
                SafetyGate.Verdict.Allow -> null
            }
            if (refusal != null) policyFailure.compareAndSet(null, refusal)
            return policyFailure.get() == null
        }
        dispatchTargetAuthorization?.invoke {
            target?.let { currentTarget ->
                val latest = writeVerdict() as? SafetyGate.Verdict.Confirm
                val confirmed = confirmedTargetVerdict
                val confirmation = if (ordinaryConfirmed && latest != null && confirmed != null &&
                    latest.reason == confirmed.reason && latest.packageName == confirmed.packageName &&
                    latest.request.sentence == confirmed.request.sentence) {
                    val projection = currentTarget.label.takeIf { it.isNotBlank() }
                        ?.let { "label:" + SafetyRules.quoteText(it, 30) } ?: "role:" + currentTarget.role
                    DispatchTargetConfirmation(latest.reason, latest.packageName, latest.request.sentence, projection)
                } else null
                DispatchTargetAuthorization(currentTarget, confirmation)
            }
        }
        fun observedTarget(actual: TargetInfo) {
            target = actual
            pkg = actual.packageName ?: driver.foregroundPackage()
            appLabel = actual.appLabel
            app = appLabel ?: pkg
            if (kind == WriteKind.TYPE) {
                secret = SafetyRules.isSecretTarget(actual)
                summary = if (secret) secretSummary(sid, id!!, submit) else
                    ui.get("phone_log_type", "输入 %1\$s#%2\$d（%3\$d 字%4\$s）", sid, id!!, typed!!.length,
                        if (submit) ui.get("phone_log_submit", "，提交") else "") // l10n:keep test default
            }
            skillTrace.updateTarget(ticket, owner, actual, pkg)
        }
        dispatchTargetObserved?.invoke(::observedTarget)
        dispatchTargetAdmission?.invoke { actual ->
            if (!current(owner) || deadline?.allowed() == false) {
                targetRefusedBeforeDispatch = true
                DispatchTargetAdmission.REFUSE
            } else {
                observedTarget(actual)
                val latest = writeVerdict()
                val confirmed = confirmedTargetVerdict
                val covered = latest is SafetyGate.Verdict.Confirm && confirmed != null &&
                    latest.reason == confirmed.reason && latest.packageName == confirmed.packageName &&
                    latest.request.sentence == confirmed.request.sentence
                ordinaryConfirmed = covered
                if (latest is SafetyGate.Verdict.Confirm && !covered) {
                    when (val accepted = safety.resolve(latest, scope, owner)) {
                        is SafetyGate.Result.No -> {
                            policyFailure.compareAndSet(null, accepted)
                            targetRefusedBeforeDispatch = true
                            DispatchTargetAdmission.REFUSE
                        }
                        is SafetyGate.Result.Go -> {
                            ordinaryConfirmed = true
                            confirmedTargetVerdict = latest
                            if (accepted.decision != "allowed") decision = accepted.decision
                            // Confirmation may have waited while the UI changed; never use that old capture.
                            DispatchTargetAdmission.RECHECK
                        }
                    }
                } else if (policyAllowed()) DispatchTargetAdmission.ALLOW else {
                    targetRefusedBeforeDispatch = true
                    DispatchTargetAdmission.REFUSE
                }
            }
        }
        if (!policyAllowed()) {
            val refusal = checkNotNull(policyFailure.get())
            return Out(refusal.message, error = true, app = app, summary = summary, decision = refusal.decision)
        }
        if (!tasks.isCurrent(owner) || Thread.currentThread().isInterrupted) return stoppedOut(summary)
        if (!tasks.setAppIfCurrent(owner, appLabel ?: pkg)) return stoppedOut(summary)
        say(owner, ui.get("phone_acting", "DSH 正在操作 · %1\$s", statusLine(kind, target, if (secret) SafetyRules.MASK else typed))) // l10n:keep test default
        if (!current(owner)) return stoppedOut(summary)
        fun actionSourcesAllowed(sources: Set<String>): Boolean {
            if (policyFailure.get() != null) return false
            val packages = buildSet { pkg?.let(::add); addAll(sources); addAll(originalImageSources) }
            val refusal = safety.checkReadSources(env.policies(), packages)
            if (refusal != null) {
                // Main coordinates check these sources before their single dispatch.
                if (driver.screen == PhoneScreen.MAIN && action is PhoneAction.TapXY) targetRefusedBeforeDispatch = true
                policyFailure.compareAndSet(null, SafetyGate.Result.No(refusal.message, "refused:${refusal.rule}"))
            }
            if (policyFailure.get() == null) acknowledgementSources.updateAndGet { it + packages }
            return policyFailure.get() == null
        }
        val dispatchedAction = when {
            requestedAction is PhoneAction.TapXY && requestedAction.gesture == PhoneAction.CoordinateGesture.TAP ->
                requestedAction.copy(originalMainScope = visual?.scope as? VisualScope.Main)
            action is PhoneAction.Type && action.submit -> action.copy(
                requiresSearchSubmit = { !ordinaryConfirmed && safety.requiresSearchSubmit(target, pkg) })
            else -> action
        }
        ticket = skillTrace.beginAction(owner, action, target, pkg)
        var submitDecision: String? = null
        fun dispatchAllowed() = current(owner) && !env.isLocked() && deadline?.reached?.get() != true &&
            deadline?.cancelled?.get() != true && policyAllowed() && deadline?.allowed() != false
        val res = traceResult(ticket) {
            var result = if (deadline?.allowed() == false) dispatchRefusal(deadline, summary) else {
                operatorWriteRetry?.enterDriver()
                driver.perform(dispatchedAction, ::dispatchAllowed, null, ::actionSourcesAllowed)
            }
            result.pendingSearchSubmit?.let { pending ->
                // Native locks and channel admission have returned. Keep the same owner, action
                // trace and deadline while the existing user-wait path asks about this exact input.
                try {
                    val actual = pending.target.copy(isSearchField = false)
                    val sameInput = action is PhoneAction.Type && action.submit && actual.screenId == action.screenId &&
                        actual.elementId == action.elementId && actual.packageName == pkg && actual.isEditable
                    if (sameInput && pending.inputApplied) onPendingInputApplied?.invoke()
                    result = if (!sameInput) {
                        ActionResult(false, "原输入目标无法核实，没有继续提交；请核对当前屏幕，不要自动重试。") // l10n:keep agent input receipt
                    } else if (!dispatchAllowed()) {
                        ActionResult(false, "本次操作已停止，没有继续提交；已输入的文字请在原输入框核对。", // l10n:keep agent input receipt
                            deadlineReached = deadline?.reached?.get() == true)
                    } else {
                        observedTarget(actual)
                        admittedInputApplied = pending.inputApplied
                        val ordinary = writeVerdict()
                        when (val resolved = safety.resolve(ordinary, scope, owner)) {
                            is SafetyGate.Result.No -> {
                                submitDecision = resolved.decision
                                val prefix = if (pending.inputApplied) "文字已输入，尚未提交。" else "尚未输入或提交。" // l10n:keep agent input receipt
                                ActionResult(false, prefix + resolved.message).beforeWrite(!pending.inputApplied)
                            }
                            is SafetyGate.Result.Go -> {
                                ordinaryConfirmed = ordinary is SafetyGate.Verdict.Confirm
                                if (resolved.decision != "allowed") decision = resolved.decision
                                if (!dispatchAllowed()) ActionResult(false,
                                    "本次操作已停止，没有继续提交；请核对原输入框，不要自动重试。", // l10n:keep agent input receipt
                                    deadlineReached = deadline?.reached?.get() == true)
                                else pending.perform(::dispatchAllowed)
                            }
                        }
                    }
                } finally { pending.close() }
            }
            operatorWriteRetry?.driverReturned(result)
            result = result.copy(pendingSearchSubmit = null)
            policyFailure.get()?.let {
                // A later gate (e.g. submit after text entry) can refuse after a prior side effect.
                result.copy(ok = false, staleSnapshot = false,
                    message = if (targetRefusedBeforeDispatch) it.message else
                        "手机操作策略已变化，已停止继续操作；已开始的步骤可能已有部分效果，请先核对，不要自动重试。\n${it.message}") // l10n:keep agent safety result
            } ?: if (!result.ok && deadline?.wasCancelled() != true &&
                (deadline?.reached?.get() == true || result.deadlineReached))
                result.copy(message = if (result.deadlineReached) result.message else deadlineOut(summary).text + "\n" + result.message,
                    deadlineReached = true, staleSnapshot = false)
            else result
        }
        if (targetRefusedBeforeDispatch) operatorWriteRetry?.noWrite()
        if (!res.ok && res.staleSnapshot) return stale(driver, sid, summary, owner, res.message)
        val matchingFailure = res.takeIf { it.targetMatchRefused }?.let { targetMatchRefusal(driver, it, summary, owner) }
        return Out(
            matchingFailure?.text ?: res.message,
            error = !res.ok,
            screen = if (matchingFailure != null) matchingFailure.screen else res.screen?.let { returnedScreen(driver, it, owner) },
            app = app,
            summary = summary,
            decision = if (res.ok) decision else submitDecision ?: policyFailure.get()?.decision ?:
                if (deadline?.wasCancelled() == true) "stopped" else if (res.deadlineReached) "timeout"
                else matchingFailure?.decision?.takeIf { nativeReference != null || it == "ambiguous" } ?: "failed",
            targetSensitive = target?.takeIf { res.ok }?.let {
                SafetyRules.isSecretTarget(it) || SafetyRules.sensitiveWord(it.label, it.viewId) != null
            },
            inputLabel = target?.takeIf { res.ok && kind == WriteKind.TYPE && it.isEditable }
                ?.inputLabel?.takeIf { it.isNotBlank() },
            acknowledgedInputOn = which.takeIf { res.ok && action is PhoneAction.Type && driver.screen == which && pkg != null },
            inputPackage = pkg.takeIf { (res.ok || res.deadlineReached) && kind == WriteKind.TYPE },
            acknowledgementSources = acknowledgementSources.get().takeIf { res.ok || res.deadlineReached },
            targetPackage = target?.packageName.takeIf { res.ok && localDismiss },
            traceIndex = ticket?.index.takeIf { res.ok && localDismiss },
            readSources = matchingFailure?.readSources.orEmpty(),
            candidates = matchingFailure?.candidates.orEmpty(),
        )
    }

    /** A `type` in the log without its length or text: 「输入 s3#5（••••）」. */
    private fun secretSummary(sid: String, id: Int, submit: Boolean): String =
        ui.get("phone_log_type_secret", "输入 %1\$s#%2\$d（%3\$s%4\$s）", sid, id, SafetyRules.MASK, if (submit) ui.get("phone_log_submit", "，提交") else "") // l10n:keep test default

    private fun statusLine(kind: WriteKind, t: TargetInfo?, typed: String?): String {
        val label = t?.label?.takeIf { it.isNotBlank() }?.let { SafetyRules.quoteText(it, 16) } ?: t?.role?.let(ui::role) ?: ""
        return when (kind) {
            WriteKind.TAP -> ui.get("phone_status_tap", "点「%1\$s」", label) // l10n:keep test default
            WriteKind.LONG_TAP -> ui.get("phone_status_long_tap", "长按「%1\$s」", label) // l10n:keep test default
            WriteKind.TYPE -> ui.get("phone_status_type", "输入「%1\$s」", if (typed == SafetyRules.MASK) typed else SafetyRules.quoteText(typed ?: "", 16)) // l10n:keep test default
            WriteKind.SCROLL -> ui.get("phone_status_scroll", "滚动") // l10n:keep test default
            WriteKind.TAP_XY -> ui.get("phone_status_coordinate", "执行截图坐标手势") // l10n:keep test default
            WriteKind.KEY -> ui.get("phone_status_key", "按键") // l10n:keep test default
        }
    }

    /** A target diagnostic can contain both a previous label and fresh candidates. */
    private fun targetMatchRefusal(driver: PhoneDriver, result: ActionResult, summary: String, owner: PhoneTasks.Owner,
                                  priorSources: Set<String> = emptySet()): Out {
        val snapshot = result.screen
        val sources = priorSources + snapshot?.let { it.readPackages + listOfNotNull(it.packageName) }.orEmpty()
        val policy = env.policies()
        val refusal = safety.checkReadSources(policy, sources)
        val message = refusal?.message ?: if (snapshot?.hidden == true)
            "当前应用隐藏了无障碍内容，没有执行。请交回用户。" // l10n:keep agent screen result
        else result.message
        val candidates = result.targetMatchCandidates.takeIf { refusal == null && snapshot?.hidden != true }.orEmpty()
        return Out(message, error = true, summary = summary,
            decision = refusal?.let { "refused:${it.rule}" } ?: if (snapshot?.hidden == true) "refused:secure"
                else if (result.targetMatchAmbiguous || candidates.isNotEmpty()) "ambiguous" else "stale",
            screen = snapshot?.let { returnedScreen(driver, it, owner, policy) }, readSources = sources, candidates = candidates)
    }

    /** The element no longer matches its snapshot: refuse and show the screen as it is now. */
    private fun stale(driver: PhoneDriver, sid: String, summary: String, owner: PhoneTasks.Owner, refusal: String? = null,
                      priorSources: Set<String> = emptySet()): Out {
        val now = try {
            if (!tasks.isCurrent(owner) || Thread.currentThread().isInterrupted || env.isLocked()) null
            else {
                val pkg = driver.foregroundPackage()
                if (safety.checkRead(pkg, null) != null || !tasks.isCurrent(owner) ||
                    Thread.currentThread().isInterrupted || env.isLocked()) null
                else {
                    val observed = driver.observe(detail = false, image = false)
                    if (!tasks.isCurrent(owner) || Thread.currentThread().isInterrupted || env.isLocked()) null
                    else returnedScreen(driver, observed, owner)
                }
            }
        } catch (e: InterruptedException) {
            throw e
        } catch (_: Exception) {
            null
        }
        val blocked = if (refusal != null && priorSources.isNotEmpty()) safety.checkReadSources(env.policies(), priorSources) else null
        return Out(
            // l10n:keep agent tool result
            blocked?.message ?: refusal ?: if (now != null) "屏幕 $sid 已经过期，或者这个元素变了，没有执行。按下面的新屏幕重新选。"
            // l10n:keep agent tool result
            else "屏幕 $sid 已经过期，或者这个元素变了，没有执行。请重新观察后再操作。",
            error = true,
            screen = now,
            summary = summary,
            decision = blocked?.let { "refused:${it.rule}" } ?: "stale",
            readSources = if (refusal != null) priorSources else emptySet(),
        )
    }

    private fun key(a: Args, owner: PhoneTasks.Owner, deadline: DispatchDeadline? = null,
                    selectedDriver: (() -> PhoneDriver?)? = null): Out {
        if (!current(owner)) return stoppedOut("key")
        val key = when (a.str("key")?.lowercase()) {
            "back" -> PhoneAction.GlobalKey.BACK
            "home" -> PhoneAction.GlobalKey.HOME
            "recents" -> PhoneAction.GlobalKey.RECENTS
            "notifications" -> PhoneAction.GlobalKey.NOTIFICATIONS
            // l10n:keep agent tool result
            else -> return Out("key 只能是 back / home / recents / notifications。", error = true)
        }
        val sid = a.str("screen")
        val which = if (sid == null) {
            PhoneScreen.MAIN
        } else {
            when (val r = routeScreenId(sid)) {
                is Either.Left -> return Out(r.value, error = true)
                is Either.Right -> r.value
            }
        }
        val summary = ui.get("phone_log_key", "按键 %1\$s", key.name.lowercase()) // l10n:keep test default
        val driver = when (val d = driverFor(which, owner, selectedDriver)) {
            is Either.Left -> return Out(d.value, error = true, summary = summary, decision = "unavailable")
            is Either.Right -> d.value
        }
        if (env.isLocked()) return locked(summary)
        lastScreen = which
        say(owner, ui.get("phone_status_press", "DSH 正在操作 · 按%1\$s", when (key) { // l10n:keep test default
            PhoneAction.GlobalKey.BACK -> ui.get("phone_key_back", "返回") // l10n:keep test default
            PhoneAction.GlobalKey.HOME -> ui.get("phone_key_home", "桌面") // l10n:keep test default
            PhoneAction.GlobalKey.RECENTS -> ui.get("phone_key_recents", "最近任务") // l10n:keep test default
            PhoneAction.GlobalKey.NOTIFICATIONS -> ui.get("phone_key_notifications", "通知栏") // l10n:keep test default
        }))
        if (!current(owner)) return stoppedOut(summary)
        val action = PhoneAction.Key(sid ?: "${which.prefix}0", key)
        val ticket = skillTrace.beginAction(owner, action, null)
        val res = traceResult(ticket) {
            if (deadline?.allowed() == false) dispatchRefusal(deadline, summary)
            else driver.perform(action) { current(owner) && deadline?.allowed() != false }
        }
        return Out(res.message, error = !res.ok, screen = res.screen?.let { returnedScreen(driver, it, owner) }, summary = summary,
            decision = if (res.ok) "ok" else if (deadline?.wasCancelled() == true) "stopped"
                else if (res.deadlineReached || deadline?.reached?.get() == true) "timeout" else "failed")
    }

    private inline fun traceResult(ticket: PhoneTaskTrace.Ticket?, action: () -> ActionResult): ActionResult {
        if (ticket == null) return action()
        try {
            return action().also { result ->
                val post = result.screen
                val readable = post != null && !post.hidden && !post.secure && safety.checkRead(post.packageName, post.appLabel) == null
                skillTrace.finish(ticket, result.ok, result.staleSnapshot, readable, result.navigationWitness, result.screenChanged)
            }
        } catch (e: Throwable) { skillTrace.fail(ticket); throw e }
    }

    private fun handoff(a: Args, scope: SerialWorker.Scope, owner: PhoneTasks.Owner, userTakeover: (() -> String)?): Out {
        if (!current(owner)) return stoppedOut("handoff")
        // l10n:keep agent tool result
        val reason = a.str("reason") ?: return Out("handoff 需要 reason：一句话告诉用户要做什么。", error = true)
        val gate = env.gate() ?: return Out(
            // l10n:keep agent tool result
            "现在没办法把手机交给用户（DSH 不能发通知，悬浮条也没开）。直接在回复里告诉用户要做什么。",
            error = true,
            summary = ui.get("phone_log_handoff", "交还用户"), // l10n:keep test default
            decision = "refused:no-gate",
        )
        var cause: HandoffCause? = null
        if (!tasks.runIfCurrent(owner) {
            cause = refusal?.takeIf { (who, _) -> tasks.isCurrent(who) && who.taskId == owner.taskId }?.second
            refusal = null
        }) return stoppedOut("handoff")
        skillTrace.handoffRequested(owner)
        val screen = lastScreen
        val note = if (userTakeover != null) userTakeover() else env.beforeHandoff(screen, owner)
        if (!tasks.isCurrent(owner)) return stoppedOut("handoff")
        val prompt = note?.let { "$it\n$reason" } ?: reason
        val (result, joined) = scope.userWait {
            awaitHandoff(owner, userTakeover == null && screen == PhoneScreen.BACKGROUND) { gate.handoff(prompt, HANDOFF_MS, cause, owner, it) }
        }
        val explicit = userTakeover != null || joined
        if (!tasks.isCurrent(owner) || Thread.currentThread().isInterrupted) return stoppedOut("handoff")
        if (explicit && result != HandoffResult.CONTINUE && result != HandoffResult.STOP)
            tasks.setPausedIfCurrent(owner, true)
        val prefix = note?.let { "$it\n" } ?: ""
        return when (result) {
            HandoffResult.CONTINUE -> {
                skillTrace.handoffContinued(owner)
                lastScreen = PhoneScreen.MAIN
                val screen = mainScreenAfter(owner)
                if (!current(owner)) return stoppedOut("handoff")
                if (explicit && (screen == null || screen.hidden || screen.secure)) {
                    tasks.setPausedIfCurrent(owner, true)
                    return Out(prefix + "用户已点「继续」，主屏尚未读到，请先核对当前页面。", error = true,
                        summary = "handoff", decision = "unconfirmed") // l10n:keep agent handoff result
                }
                Out(prefix + "用户点了「继续」。下面是现在的屏幕；接着做之前先确认状态。", screen = screen, summary = ui.get("phone_log_handoff", "交还用户"), decision = "continue") // l10n:keep test default
            }
            HandoffResult.STOP -> {
                // l10n:keep agent tool result
                tasks.stopIfCurrent(owner, "用户在交还时选择了停止")
                Out(prefix + PhoneTasks.STOPPED_MESSAGE + "。", error = true, summary = ui.get("phone_log_handoff", "交还用户"), decision = "stopped") // l10n:keep test default
            }
            HandoffResult.DISMISSED -> Out(
                prefix + "交还请求已关闭，用户没有选择继续。请等待用户回应。", // l10n:keep agent tool result
                error = true, summary = ui.get("phone_log_handoff", "交还用户"), decision = "dismissed",
            )
            HandoffResult.UNAVAILABLE -> Out(
                // l10n:keep agent tool result
                prefix + "当前无法显示交还请求。请告知用户需要做什么，等待用户回应。",
                error = true, summary = ui.get("phone_log_handoff", "交还用户"), decision = "refused:no-gate",
            )
            HandoffResult.TIMEOUT -> Out(
                // l10n:keep agent tool result
                prefix + "等了 10 分钟用户没有回应。停下来，告诉用户回来后可以接着做。",
                error = true,
                summary = ui.get("phone_log_handoff", "交还用户"), // l10n:keep test default
                decision = "timeout",
            )
        }
    }

    private fun callerInterruptedOut(summary: String, owner: PhoneTasks.Owner?): Out {
        // The caller stopped receiving this result. Only a stop of this exact lifetime identifies its source.
        val state = tasks.snapshot()
        val source = state.stopSource.takeIf { owner?.active == true && state.id == owner.taskId && state.lifecycle == owner.lifecycle + 1 }
        return when (source) {
            PhoneTasks.StopSource.USER -> stoppedOut(summary)
            PhoneTasks.StopSource.ENVIRONMENT, PhoneTasks.StopSource.SCREEN_OFF ->
                Out(PhoneTasks.ENV_STOPPED_MESSAGE + "。", error = true, summary = summary, decision = "interrupted")
            null -> Out("本次手机调用被中断。请先核对回执和当前状态，不要自动重试。", // l10n:keep agent interruption result
                error = true, summary = summary, decision = "interrupted")
        }
    }

    private fun stoppedOut(summary: String) = Out(PhoneTasks.STOPPED_MESSAGE + "。", error = true,
        summary = summary, decision = "stopped")

    companion object {
        private fun completeInputFrame(frame: RuntimeFrame) = frame.complete && frame.targetComplete && frame.formatted.hidden == 0

        /** Reuse the tap's existing capture; an unchanged unrelated focus is never a new input target. */
        private fun preparedInputFocus(original: RuntimeFrame, before: RuntimeFrame?, after: RuntimeFrame,
                                       target: ScreenElement, focus: ScreenElement): Boolean {
            if (!completeInputFrame(original) || before == null || !completeInputFrame(before) || !completeInputFrame(after)) return false
            fun match(element: ScreenElement, source: RuntimeFrame, frame: RuntimeFrame): DispatchTargetMatch.Result<ScreenElement> {
                val identity = element.dispatchIdentity ?: return DispatchTargetMatch.Result.Ambiguous(0, incomplete = true)
                // Only identity peers matter here: a newly opened input may replace another control's position.
                val peers = frame.formatted.elements.filter { it.packageName == element.packageName && it.dispatchIdentity == identity }
                return DispatchTargetMatch.resolve(identity, element.bounds, peers,
                    element.dispatchIdentityCount, completeInputFrame(source), completeInputFrame(frame),
                    identity = { it.dispatchIdentity }, bounds = { it.bounds }, exact = { it.bounds == element.bounds })
            }
            fun insideTap(frame: RuntimeFrame, editor: ScreenElement): Boolean {
                val clicked = if (frame === original) target else
                    (match(target, original, frame) as? DispatchTargetMatch.Result.Found)?.target ?: return false
                return generateSequence(editor) { element ->
                    (element.parentId ?: element.listId)?.let(frame.formatted::element)
                }.any { it.id == clicked.id }
            }
            fun remainsSeparate(editor: ScreenElement, frame: RuntimeFrame): Boolean {
                if (editor.dispatchIdentityCount != 1) return false
                val retained = (match(editor, frame, after) as? DispatchTargetMatch.Result.Found)?.target ?: return false
                return retained.dispatchIdentityCount == 1 && retained.id != focus.id && !retained.focused
            }
            fun accepts(frame: RuntimeFrame): Boolean = when (val previous = match(focus, after, frame)) {
                DispatchTargetMatch.Result.Missing -> focus.dispatchIdentityCount == 1 && frame.formatted.elements.none {
                    // A renamed/reformatted old editor is not evidence of a newly focused field.
                    it.kind == ElementKind.INPUT && it.focused && it.packageName == focus.packageName &&
                        (it.dispatchIdentity == null || it.dispatchIdentity.windowId == focus.dispatchIdentity?.windowId &&
                            (!it.viewId.isNullOrBlank() && it.viewId == focus.viewId || it.bounds == focus.bounds ||
                                // With an id missing in either frame, both name and position may have changed.
                                (it.viewId.isNullOrBlank() || focus.viewId.isNullOrBlank()) &&
                                    !remainsSeparate(it, frame) && !insideTap(frame, it)))
                }
                is DispatchTargetMatch.Result.Found -> if (!previous.target.focused) {
                    frame.formatted.elements.none { it.focused && it.packageName == focus.packageName &&
                        it.dispatchIdentity == focus.dispatchIdentity }
                } else insideTap(frame, previous.target)
                else -> false
            }
            return accepts(original) && accepts(before)
        }

        /** Identity evidence for skill repair only; action admission uses the existing driver path. */
        internal fun sameRepairDispatchTarget(screen: PhoneScreen, target: ScreenElement, current: ScreenElement): Boolean =
            when (screen) {
                PhoneScreen.MAIN -> current.fingerprint == target.fingerprint
                // The dispatch attachment omits optional dismissal permission, not target facts.
                PhoneScreen.BACKGROUND -> current.observationKey == target.observationKey
            }

        internal const val REPLAY = "replay"
        internal const val FOCUS_TEXT = "focus_text"

        /** Under DSH's 660 s MCP timeout, so the bridge always answers first. */
        const val MAX_TOTAL_MS = 640_000L
        const val PAUSE_WAIT_MS = 600_000L
        const val HANDOFF_MS = 600_000L

        /** Tools whose success means the agent got past whatever refused it before. */
        private val WRITES = setOf(FOCUS_TEXT, PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE, PhoneToolCatalog.TAP_XY, PhoneToolCatalog.OPEN)
        /** An uncertain effect call tightens draft eligibility; it does not prove input was dispatched. */
        private val TRACE_ACTIONS = setOf(FOCUS_TEXT, PhoneToolCatalog.OPEN, PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE,
            PhoneToolCatalog.SCROLL, PhoneToolCatalog.TAP_XY, PhoneToolCatalog.KEY, PhoneToolCatalog.COLLECT, PhoneToolCatalog.RUN)
        private val LITERAL_TOOLS = setOf(PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE, PhoneToolCatalog.SCROLL)
        private val DONE = setOf("ok", "allowed", "confirmed", "confirmed-app", "confirmed-task")
        const val MAX_APPS = 150
        const val MAX_COLLECT_CHARS = 16_000

        /** The call's own time, not counting waits for the person. */
        fun budgetMs(tool: String): Long = when (tool) {
            PhoneToolCatalog.ANDROID_SHELL -> 120_000L
            PhoneToolCatalog.APPS -> 15_000L
            PhoneToolCatalog.NOTIFY, PhoneToolCatalog.CLIPBOARD -> 10_000L
            PhoneToolCatalog.OPEN, PhoneToolCatalog.INTENT -> 25_000L
            PhoneToolCatalog.SCREEN -> 12_000L
            PhoneToolCatalog.COLLECT, PhoneToolCatalog.RUN -> 120_000L
            PhoneToolCatalog.HANDOFF -> 30_000L
            else -> 30_000L
        }
    }
}
