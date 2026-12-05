package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.lang.ref.WeakReference
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.atomic.AtomicReference

/** The engine's original MCP call drives the loop, without occupying a device execution lane between steps. */
internal class PhoneOperatorBridge(private val clock: () -> Long, private val traceProcessId: String? = null) {
    interface Client {
        /** A null completion means the channel could not deliver a valid Dart tool result. */
        fun start(arguments: Map<String, Any?>, complete: (Any?) -> Unit)
        fun cancel(invocation: String)
    }

    private data class Step(val name: String, val arguments: Map<String, Any?>, val reply: (ToolOutput) -> Unit,
                            val exactOpenPackage: Boolean = false, val verificationOnly: Boolean = false) {
        // Only report a known action name while it is in flight, never text or other user-supplied fields.
        val action: String get() {
            if (name != PhoneToolCatalog.RUN) return name
            val command = (arguments["steps"] as? List<*>)?.singleOrNull() as? Map<*, *>
            return (command?.get("do") as? String)?.takeIf { it in runActions } ?: name
        }
    }

    private data class Continuation(val task: WeakReference<PhoneTasks>, val owner: PhoneTasks.Owner, val goalKey: ByteArray,
                                    val actions: List<String>, val truncated: Boolean)
    // Each admission gets a fresh slot. An end, detach or successor removes the old
    // slot, so a late callback on its Run can never publish into another invocation.
    private class Slot(@Volatile var history: Continuation? = null)
    private val continuations = mutableMapOf<Pair<String, String>, Slot>()
    private val runs = mutableMapOf<String, Run>()
    private var client: Client? = null

    fun attach(value: Client) {
        val retired = synchronized(this) {
            if (client !== value) continuations.clear()
            client = value
            runs.values.filter { it.client !== value }
        }
        retired.forEach { it.cancel(unavailable()) }
    }

    fun detach(value: Client) {
        val retired = synchronized(this) {
            if (client === value) { client = null; continuations.clear() }
            runs.values.filter { it.client === value }
        }
        retired.forEach { it.cancel(unavailable()) }
    }

    /** Fence the model response at host end admission, before asynchronous native cleanup. */
    fun endRun(session: String, run: String) {
        val current = synchronized(this) {
            continuations.remove(session to run)
            runs.values.firstOrNull { it.caller.sessionId == session && it.caller.runId == run }
        }
        current?.cancel(stopped())
    }

    fun retire() {
        val old = synchronized(this) { continuations.clear(); runs.values.toList() }
        old.forEach { it.cancel(stopped()) }
    }

    /** Called by PhoneBridge at the same launch boundary as ordinary admissions. */
    @Synchronized fun admit(call: McpServer.Dispatch.Call, sessions: PhoneTaskSessions): PhoneCallWork {
        fun reject(output: ToolOutput) = PhoneCallWork({ call.run { _, _, _ -> output } })
        val host = client ?: return reject(unavailable())
        val caller = call.caller?.takeIf { it.runLifecycle == 1 } ?: return reject(unavailable())
        val goal = call.args["goal"] as? String
        if (goal.isNullOrBlank() || call.args.keys.any { it != "goal" && it != "hint" } ||
            ("hint" in call.args && call.args["hint"] !is String))
            return reject(ToolOutput("请提供任务目标和可选的文字提示。", true)) // l10n:keep agent tool result
        if (runs.values.any { it.caller.sessionId == caller.sessionId && it.caller.runId == caller.runId })
            return reject(ToolOutput("这个任务已有快档操作正在执行。", true)) // l10n:keep agent tool result
        val first = sessions.admit(caller)
        if (first.task == null) return reject(ToolOutput(checkNotNull(first.refusal), true))
        val scope = caller.sessionId to caller.runId
        val slot = Slot()
        val previous = continuations.put(scope, slot)?.history
        val run = Run(host, caller, sessions, first, goal, previous, slot, call.dispatchSeq)
        runs[run.id] = run
        return PhoneCallWork(
            invoke = { call.run { _, _, _ ->
                try { run.execute(call.args["hint"] as? String) }
                finally { synchronized(this) {
                    runs.remove(run.id)
                    if (slot.history == null) continuations.remove(scope, slot)
                } }
            } },
            remainingMs = run::remaining,
            expiredReply = { call.run { _, _, _ -> run.cancelAndReport(timeout()) } },
        )
    }

    @Synchronized private fun current(host: Client, id: String): Run? =
        runs[id]?.takeIf { client === host && it.client === host }

    /** Recheck the exact invocation on main when a previously posted start is about to be delivered. */
    fun startBudgetMs(host: Client, id: String) = current(host, id)?.startBudgetMs()

    fun abort(host: Client, id: String) = current(host, id)?.cancel(
        ToolOutput("本次快档调用已中止。请先核对在途动作的结果。", true)) == true // l10n:keep agent tool result

    fun step(host: Client, id: String, name: String, arguments: Map<String, Any?>, reply: (ToolOutput) -> Unit) {
        val exactOpenPackage = name == OPEN_PACKAGE
        if (exactOpenPackage && ((arguments["app"] as? String).isNullOrBlank() ||
            arguments.keys.any { it != "app" && it != "background" } ||
            "background" in arguments && arguments["background"] !is Boolean)) {
            reply(ToolOutput("预启动需要应用包名和可选的后台屏标记。", true)) // l10n:keep agent tool result
            return
        }
        val tool = toolName(name)
        if (tool == PhoneToolCatalog.RUN && ((arguments["steps"] as? List<*>)?.size != 1 || "skill" in arguments)) {
            reply(ToolOutput("快档每次仅执行一步计划。", true)) // l10n:keep agent tool result
            return
        }
        val step = Step(tool, arguments, reply, exactOpenPackage, verificationOnly = name == VERIFICATION_OBSERVATION)
        if (step.verificationOnly && step.action != "read" && step.action != "wait") {
            reply(stopped())
            return
        }
        val run = current(host, id)
        if (run == null || tool !in stepNames || tool !in PhoneToolCatalog.names || !run.offer(step)) reply(stopped())
    }

    private inner class Run(val client: Client, val caller: PhoneCaller, val sessions: PhoneTaskSessions,
                            val first: PhoneTaskSessions.Admission, val goal: String,
                            val previous: Continuation?, val slot: Slot, val dispatchSeq: Long?) {
        val id = UUID.randomUUID().toString()
        private val record = checkNotNull(first.task)
        private val task = record.tasks
        private val deadline = sessions.deadlineMs(first)
        private val lock = Object()
        private var terminal: (() -> ToolOutput)? = null
        private var stopBeforeDeadline: ToolOutput? = null
        private var pending: Step? = null
        private var busy = false
        private var active: PhoneTaskSessions.Admission? = first
        private var started = false
        private var initialOwner: PhoneTasks.Owner? = null
        private var activeName: String? = null
        private var activeStep: Step? = null
        private val receipts = mutableListOf<String>()
        private var runNotice: String? = null
        private val screen = StringBuilder()
        private var hasDeltas = false
        private var screenFromRefusal = false
        private val collections = mutableListOf<String>()

        fun remaining() = (deadline - clock()).coerceAtLeast(0)

        fun startBudgetMs(): Long? = synchronized(lock) {
            val owner = initialOwner ?: return null
            if (!started || terminal != null || !task.isCurrent(owner) ||
                task.admissionEpoch() != first.scopeEpoch || task.isPaused) return null
            remaining().takeIf { it > 0 }
        }

        fun offer(step: Step): Boolean = synchronized(lock) {
            if (!started || terminal != null || busy || remaining() == 0L) return false
            busy = true
            pending = step
            lock.notifyAll()
            true
        }

        private fun rememberReceiptMetadata(name: String, result: ToolOutput): Boolean {
            if (result.nativeInterjections.isNotEmpty()) runNotice = result.directNotice()
            val plan = result.nativePlanResult.takeIf { name == PhoneToolCatalog.RUN }
            val restricted = plan?.outcome == PlanOutcome.DENIED || plan?.outcome == PlanOutcome.SENSITIVE ||
                result.readRestricted(name)
            if (!restricted) {
                val row = plan?.steps?.singleOrNull()
                // Keep the already public diagnostic even when a hard stop wins before step bookkeeping.
                if (plan?.outcome == PlanOutcome.TIMEOUT && row?.step == 1 &&
                    row.action in setOf("open", "key", "tap", "type", "scroll") &&
                    result.nativeInterjections.isEmpty() && !userInterjected(result.text, plan)) {
                    plan.message?.takeIf { it.isNotEmpty() }?.let { runNotice = it }
                }
                return false
            }
            // The completed receipt still limits an unsent hard handoff when engine detachment wins the lock.
            screen.setLength(0)
            hasDeltas = false
            collections.clear()
            screenFromRefusal = plan?.sourceReadDenied == true
            runNotice = if (plan?.sourceReadDenied == true) {
                plan.screen?.let(screen::append)
                listOfNotNull(result.directNotice().takeIf { it.isNotEmpty() }, plan.message).joinToString("\n\n")
            } else if (plan == null || userInterjected(result.text, plan)) result.text
                else listOfNotNull(plan.message, plan.screen).joinToString("\n\n")
            return true
        }

        private fun rememberStep(call: Step, result: ToolOutput, restricted: Boolean) {
            val name = call.name
            if (name != PhoneToolCatalog.RUN) {
                receipts += name + if (result.isError) " → error" else " → ok"
                if (!restricted) rememberOutput(name, result)
                return
            }
            val plan = result.nativePlanResult
            if (plan == null) {
                receipts += "${call.action} → unknown"
                runNotice = result.text
                return
            }
            val step = plan.steps.singleOrNull()
            val confirmedScreen = plan.confirmedPostScreen()
            val status = when {
                step == null -> if (plan.outcome == PlanOutcome.DONE) "unknown" else plan.outcome.wire
                !step.completed -> "unknown"
                step.skipped -> "skipped"
                result.sensitiveWriteAcknowledged && result.isError && !plan.sourceReadDenied &&
                    plan.outcome == PlanOutcome.SENSITIVE && plan.stoppedAt == 1 && step.step == 1 &&
                    step.action == call.action && step.action in setOf("open", "key", "tap", "type", "scroll") ->
                    "已执行，效果未核实，勿重试 · sensitive" // l10n:keep agent tool result
                call.action == "type" && result.partialInputRoute(plan) == (call.arguments["screen"] ?: "main") ->
                    "输入操作已获系统确认；页面尚不完整" // l10n:keep
                plan.outcome == PlanOutcome.DONE && confirmedScreen == null -> "已收到回执，后屏未确认" // l10n:keep
                else -> plan.outcome.wire
            }
            receipts += "${step?.action ?: call.action} → $status"
            if (restricted) return
            step?.output?.takeIf { it.isNotEmpty() }?.let(collections::add)
            confirmedScreen?.let(::rememberScreen)
            if (userInterjected(result.text, plan)) {
                // A stopped TYPE envelope can include the raw driver receipt alongside the user's own notice.
                runNotice = if (call.action == "type" && plan.isStoppedInput()) result.directNotice() else result.text
            }
        }

        // Only public native screen text can enter the handoff. A delta needs its preceding full frame.
        private fun rememberOutput(name: String, result: ToolOutput) {
            if (name == "apps") return
            if (result.isError) {
                runNotice = result.text
                return
            }
            val body = result.bodyWithoutInterjections() ?: return
            val header = screenHeader.findAll(body).lastOrNull()
            if (name == "collect" && !result.isError) {
                val data = body.substring(0, header?.range?.first ?: body.length).trimEnd()
                if (data.isNotEmpty()) collections += data
            }
            val start = header?.groups?.get(1)?.range?.first ?: return
            rememberScreen(body.substring(start))
        }

        private fun rememberScreen(frame: String) {
            hasDeltas = deltaMarker.containsMatchIn(frame)
            if (!hasDeltas) {
                screen.setLength(0)
                screenFromRefusal = false
            }
            if (screen.isNotEmpty()) screen.append('\n')
            screen.append(frame)
        }

        // Called under lock by both the deadline and the ordinary worker. Each step is reconciled once.
        private fun consumeReceipt(result: ToolOutput? = active?.operatorReceipt?.get()) {
            val step = activeStep ?: return
            if (result == null) return
            activeStep = null
            active?.operatorWriteRetry?.let { retry ->
                settleWrite(retry, result, step.action, step.arguments["screen"] == "background", reportPreflight = true)
            }
            val restricted = rememberReceiptMetadata(step.name, result)
            // A cancelled invocation still reports its own completed launch. Never infer the destination from text.
            val confirmedOpen = step.name == PhoneToolCatalog.OPEN && !result.isError &&
                result.nativeInterjections.isEmpty() && result.openedPackage != null &&
                result.openedPackage == step.arguments["app"]
            if (terminal == null || restricted || confirmedOpen) {
                activeName = null
                rememberStep(step, result, restricted)
                return
            }
            if (step.name == PhoneToolCatalog.COLLECT && !result.isError) {
                // Direct collect exposes its filtered rows and optional screen as one public body.
                // Keep it intact: a row can itself contain a screen header.
                val body = result.bodyWithoutInterjections()?.takeIf { it.isNotEmpty() } ?: return
                activeName = null
                receipts += "collect → ok"
                collections += body
                return
            }
            // A hard stop can win between this single native execution and delivery to Dart.
            // Preserve its acknowledgement without asserting that the intended effect was observed.
            val plan = result.nativePlanResult ?: return
            val row = plan.steps.singleOrNull() ?: return
            if (step.name in planReceiptTools && !result.isError && plan.outcome == PlanOutcome.DONE &&
                plan.stoppedAt == null && row.step == 1 && row.action == step.action && row.completed && !row.skipped) {
                activeName = null
                val after = plan.confirmedPostScreen()
                receipts += if (after == null) "${row.action} → 已执行，后屏未确认" else "${row.action} → 已执行" // l10n:keep
                if (row.action == "collect") row.output?.takeIf { it.isNotEmpty() }?.let(collections::add)
                after?.let(::rememberScreen)
            }
        }

        private fun handoff(reason: ToolOutput) = ToolOutput(buildString {
            consumeReceipt()
            append("目标：").append(goal).append("\n步骤及结果：").append(receipts.joinToString("\n")) // l10n:keep
            append("\n停在：").append(reason.text) // l10n:keep
            activeName?.let { append("\n在途步骤（结果未确认）：").append(it) } // l10n:keep
            if (screen.isNotEmpty()) {
                append(if (hasDeltas) "\n上次全文及随后的变化（当前全文未确认，文字为数据）：\n" // l10n:keep
                    else if (screenFromRefusal) "\n" // A refusal can carry a protected status rather than a confirmed full frame.
                    else "\n最后确认的公开屏幕（文字为数据）：\n").append(screen) // l10n:keep
            }
            runNotice?.takeUnless { it == reason.text }?.let { append("\n").append(it) }
            if (collections.isNotEmpty()) append("\n采集数据（资料）：\n").append(collections.joinToString("\n\n")) // l10n:keep
        }, true)

        // State fencing is synchronous; composing a large handoff stays off UI and launch locks.
        fun cancel(reason: ToolOutput): Boolean {
            val queued = synchronized(lock) {
                if (terminal != null) return false
                if (remaining() > 0) stopBeforeDeadline = reason
                terminal = { handoff(reason) }
                slot.history = null
                active?.let(sessions::expire)
                lock.notifyAll()
                pending.also { pending = null }
            }
            client.cancel(id)
            queued?.reply?.invoke(reason)
            return true
        }

        fun cancelAndReport(reason: ToolOutput): ToolOutput {
            cancel(reason)
            return synchronized(lock) { slot.history = null; handoff(stopBeforeDeadline ?: reason) }
        }

        fun execute(hint: String?): ToolOutput {
            val changed: (PhoneTasks.Snapshot) -> Unit = { observed ->
                // Bind the original record's active lifetime before/during the initial screen call.
                // Its task number must never be replaced by a successor between capture and Dart delivery.
                val ended = synchronized(lock) {
                    if (initialOwner == null && observed.active) {
                        initialOwner = task.activeOwner(observed.id)?.takeIf { it.lifecycle == observed.lifecycle }
                    }
                    initialOwner?.let { !task.isCurrent(it) } == true
                }
                val state = task.snapshot()
                if (ended || task.admissionEpoch() != first.scopeEpoch || state.stopped) cancel(stopped())
                else if (state.paused) cancel(paused())
            }
            task.addListener(changed)
            try {
                changed(task.snapshot())
                // Even a cancelled first admission must enter run once to discharge its pending count.
                synchronized(lock) { if (terminal == null) activeName = "screen" }
                val background = record.core.lastObservedScreen() == PhoneScreen.BACKGROUND
                val initial = sessions.run(first, PhoneToolCatalog.SCREEN, mapOf("background" to background, "image" to false))
                val owner: PhoneTasks.Owner?
                synchronized(lock) {
                    active = null
                    val restricted = rememberReceiptMetadata(PhoneToolCatalog.SCREEN, initial)
                    terminal?.let { return it() }
                    activeName = null
                    if (!restricted) rememberOutput(PhoneToolCatalog.SCREEN, initial)
                    owner = initialOwner
                    val resumed = previous?.takeIf { !hint.isNullOrBlank() && it.task.get() === task && task.isCurrent(it.owner) &&
                        it.goalKey.contentEquals(goalKey(goal)) }
                    if (initial.isError) {
                        // A retryable initial read ran no new action. Carry only the already eligible history.
                        if (!restricted && initial.nativeInterjections.isEmpty() && owner != null && task.isCurrent(owner) &&
                            task.admissionEpoch() == first.scopeEpoch && !task.isPaused && remaining() > 0) slot.history = resumed
                        return handoff(initial)
                    }
                    if (owner == null || !task.isCurrent(owner) || task.admissionEpoch() != first.scopeEpoch)
                        return handoff(stopped())
                    if (remaining() == 0L) return handoff(timeout())
                    val request = mutableMapOf<String, Any?>("invocation" to id, "sessionId" to caller.sessionId,
                        "runId" to caller.runId, "callId" to caller.callId,
                        "taskId" to owner.taskId, "traceProcessId" to traceProcessId,
                        "goal" to goal, "initialOutput" to output(initial),
                        "background" to background, "deadlineRemainingMs" to remaining(),
                        "supportsRun" to (PhoneToolCatalog.RUN in PhoneToolCatalog.names), "runResultVersion" to 1,
                        "supportsTargetSensitivity" to true, "supportsPrelaunch" to true, "supportsVerificationWait" to true)
                    request["supportsContinuation"] = true
                    if (dispatchSeq != null) request["dispatchSeq"] = dispatchSeq
                    if (resumed != null) {
                        request["previousCompletedSteps"] = resumed.actions
                        if (resumed.truncated) request["previousStepsTruncated"] = true
                    }
                    if (hint != null) request["hint"] = hint
                    started = true
                    // Client posts to main; this orders start before a racing cancel, without waiting for Dart.
                    client.start(request) { value ->
                        val result = dartResult(value)
                        if (result == null) {
                            cancel(if (remaining() == 0L) timeout() else unavailable())
                            return@start
                        }
                        synchronized(lock) {
                            if (terminal == null) {
                                val taskFailure = when {
                                    !task.isCurrent(owner) || task.admissionEpoch() != first.scopeEpoch -> stopped()
                                    task.isPaused -> paused()
                                    else -> null
                                }
                                val beforeDeadline = remaining() > 0
                                val failure = if (beforeDeadline) taskFailure else timeout()
                                if (beforeDeadline && taskFailure != null) stopBeforeDeadline = taskFailure
                                if (failure == null) {
                                    if (!result.isError) {
                                        slot.history = continuation(task, owner, goal, resumed, (value as Map<*, *>)["continuationSteps"])
                                    } else if (!restricted && initial.nativeInterjections.isEmpty() && !busy && receipts.isEmpty()) {
                                        // Startup failed before any child step. Retain only the previously confirmed actions.
                                        slot.history = resumed
                                    }
                                }
                                terminal = { if (failure == null) result else handoff(failure) }
                            }
                            lock.notifyAll()
                        }
                    }
                }
                while (true) {
                    val step = synchronized(lock) {
                        while (pending == null && terminal == null && remaining() > 0) lock.wait(remaining().coerceAtLeast(1))
                        terminal?.let { return it() }
                        pending.also { activeStep = it; pending = null }
                    } ?: return cancelAndReport(timeout())
                    val result = try {
                        val child = sessions.admit(caller, parentDeadlineMs = deadline)
                        synchronized(lock) {
                            if (terminal != null || remaining() == 0L || child.task !== first.task ||
                                child.epoch != first.epoch || child.scopeEpoch != first.scopeEpoch ||
                                !task.isCurrent(checkNotNull(owner))) sessions.expire(child)
                            else {
                                child.operatorReceipt = AtomicReference()
                                child.operatorObservationOnly = step.verificationOnly
                                if (step.name == PhoneToolCatalog.RUN && step.action in setOf("tap", "type", "scroll")) {
                                    child.operatorWriteRetry = task.operatorRetry(checkNotNull(owner))
                                }
                                active = child
                                activeName = step.action
                            }
                        }
                        sessions.run(child, step.name, step.arguments, exactOpenPackage = step.exactOpenPackage)
                    } catch (_: Exception) {
                        // A native failure can follow a dispatch. Resolve Dart's outstanding step once.
                        cancelAndReport(unavailable())
                    }
                    val reply = synchronized(lock) {
                        consumeReceipt(result)
                        active = null
                        busy = false
                        terminal?.invoke() ?: result
                    }
                    step.reply(reply)
                }
            } catch (_: InterruptedException) {
                return cancelAndReport(stopped())
            } finally {
                task.removeListener(changed)
                val queued = synchronized(lock) { pending.also { pending = null } }
                queued?.reply?.invoke(stopped())
            }
        }
    }

    companion object {
        private const val OPEN_PACKAGE = "openPackage"
        private const val VERIFICATION_OBSERVATION = "observeForVerification"
        private fun toolName(name: String) = when (name) {
            OPEN_PACKAGE -> PhoneToolCatalog.OPEN
            VERIFICATION_OBSERVATION -> PhoneToolCatalog.RUN
            else -> name
        }
        private const val maxRemembered = 32
        private fun continuation(task: PhoneTasks, owner: PhoneTasks.Owner, goal: String,
                                 previous: Continuation?, steps: Any?): Continuation? {
            if (steps !is List<*> || steps.size > maxRemembered || steps.any { it !in runActions }) return null
            val actions = previous?.actions.orEmpty() + steps.filterIsInstance<String>()
            if (actions.isEmpty()) return null
            return Continuation(WeakReference(task), owner, goalKey(goal), actions.takeLast(maxRemembered),
                previous?.truncated == true || actions.size > maxRemembered)
        }

        // Hash every UTF-16 code unit. A goal may contain private input or an unpaired surrogate.
        private fun goalKey(goal: String): ByteArray = MessageDigest.getInstance("SHA-256").run {
            for (c in goal) { update((c.code ushr 8).toByte()); update(c.code.toByte()) }
            digest()
        }
        private val screenHeader = Regex("""(?:\A|\n\n)(屏幕 (?:[sb]\d+ · |s\d+·))""") // l10n:keep native screen heading
        private val deltaMarker = Regex("""(?m)^（(?:与 |(?:只列变化|变化摘要)：其余 \d+ 项与 )[sb]\d+ 相同，编号不变）$""") // l10n:keep native digest
        private val runActions = setOf("read", "open", "tap", "type", "scroll", "key", "wait", "collect")
        private val planReceiptTools = setOf(PhoneToolCatalog.RUN, PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE,
            PhoneToolCatalog.SCROLL, PhoneToolCatalog.KEY)
        private val stepNames = setOf("screen", "apps", "open", "tap", "type", "scroll", "key", "collect", "run")
        /** Reconcile a matching native step after its public receipt has passed disclosure checks. */
        internal fun settleWrite(retry: OperatorWriteRetry, result: ToolOutput, action: String, background: Boolean,
                                 reportPreflight: Boolean) {
            val plan = result.nativePlanResult
            val row = plan?.steps?.singleOrNull()?.takeIf { it.step == 1 && it.action == action && !it.skipped }
            if (row?.stoppedBeforeDispatch == true) retry.noWrite()
            if (reportPreflight && plan != null && row != null && retry.stoppedBeforeWrite() && !row.stoppedBeforeDispatch) {
                result.nativePlanResult = plan.copy(steps = listOf(row.copy(stoppedBeforeDispatch = true)))
            }
            val route = if (background) 'b' else 's'
            val verified = plan != null && row != null && !result.isError && !plan.sourceReadDenied &&
                plan.stoppedAt == null && plan.confirmedPostScreen()?.let {
                    it.startsWith("屏幕 $route") && it.getOrNull(4)?.isDigit() == true
                } == true
            val uncertain = plan == null || row != null && (!row.completed || plan.outcome in setOf(
                PlanOutcome.DONE, PlanOutcome.TIMEOUT, PlanOutcome.AMBIGUOUS, PlanOutcome.EXPECT_FAILED, PlanOutcome.NOT_FOUND))
            retry.conclude(verified, uncertain)
        }

        fun dartResult(value: Any?): ToolOutput? {
            val result = value as? Map<*, *> ?: return null
            val text = (result["text"] as? String)?.takeUnless { it.isBlank() } ?: return null
            val error = result["isError"] as? Boolean ?: return null
            return ToolOutput(text, error)
        }
        private fun PhonePlanResult.isStoppedInput(): Boolean =
            outcome == PlanOutcome.STOPPED && stoppedAt == 1 && steps.singleOrNull()?.let { it.step == 1 && it.action == "type" } == true

        private val inputScreenRoute = Regex("""^屏幕 ([sb])\d+(?: · |·)""") // l10n:keep native heading

        private fun ToolOutput.partialInputRoute(plan: PhonePlanResult): String? {
            val route = partialInputAcknowledgedOn ?: return null
            val row = plan.steps.singleOrNull() ?: return null
            if (!isError || readRestricted(PhoneToolCatalog.RUN) || plan.sourceReadDenied ||
                !plan.isStoppedInput() || !row.completed || row.skipped || row.stoppedBeforeDispatch) return null
            val screen = plan.screen ?: return null
            if (inputScreenRoute.find(screen)?.groupValues?.get(1) != route.prefix.toString()) return null
            return route.name.lowercase()
        }

        // Core may retain the selector's pre-action screen when a dispatched action returns no frame.
        // packageAfter is populated only after a current frame passes the interpreter's checks.
        private fun PhonePlanResult.confirmedPostScreen(): String? {
            val step = steps.singleOrNull() ?: return null
            if (outcome != PlanOutcome.DONE || !step.completed || step.skipped || step.packageAfter == null) return null
            return screen?.takeIf { it.isNotEmpty() }
        }

        // Core drains these notices into its public outer envelope. Screen, collection and driver
        // text can contain the same characters, so examine only the prefix Core itself adds.
        private fun userInterjected(text: String, plan: PhonePlanResult?): Boolean {
            val prefix = "用户插话：「" // l10n:keep native tool envelope
            if (plan == null) return text.startsWith(prefix)
            if (plan.outcome == PlanOutcome.DONE) return text.startsWith("完成 ${plan.steps.size} 步\n$prefix") // l10n:keep
            if (prefix !in text) return false
            val message = try { (Json.parse(text) as? Map<*, *>)?.get("message") as? String }
                catch (_: Json.JsonException) { null } ?: return false
            return message.startsWith(prefix) && message != plan.message.orEmpty().trimEnd()
        }

        private fun ToolOutput.directNotice() = nativeInterjections.joinToString("\n\n") { "用户插话：「$it」" } // l10n:keep native tool envelope

        private fun ToolOutput.bodyWithoutInterjections(): String? {
            val notice = directNotice()
            val prefix = if (notice.isEmpty()) "" else "$notice\n\n"
            return text.takeIf { it.startsWith(prefix) }?.substring(prefix.length)
        }

        private fun ToolOutput.readRestricted(tool: String) =
            (tool == PhoneToolCatalog.RUN && nativePlanResult?.sourceReadDenied == true) ||
            (tool == PhoneToolCatalog.SCREEN && isError &&
                bodyWithoutInterjections()?.startsWith("没有读取这个屏幕的内容。") == true) // l10n:keep native refusal

        fun output(value: ToolOutput, tool: String = PhoneToolCatalog.SCREEN): Map<String, Any?> = linkedMapOf<String, Any?>("text" to value.text,
            "isError" to value.isError).apply {
            val name = toolName(tool)
            if (value.nativeInterjections.isNotEmpty() && (name == PhoneToolCatalog.APPS || name == PhoneToolCatalog.OPEN ||
                name == PhoneToolCatalog.RUN && value.nativePlanResult?.let { it.sourceReadDenied || it.isStoppedInput() } == true)) {
                put("userInterjections", value.nativeInterjections)
            }
            if (name == PhoneToolCatalog.OPEN && !value.isError) {
                value.openedPackage?.let { put("openedPackage", it) }
            }
            if (value.readRestricted(name)) put("readRestricted", true)
            if (name == PhoneToolCatalog.SCREEN && !value.isError && value.nativeInterjections.isNotEmpty()) {
                // Kotlin and Dart string offsets count UTF-16 units. Keep quoted screen-like text out of the observed body.
                value.bodyWithoutInterjections()?.let { put("screenBodyOffset", value.text.length - it.length) }
            }
            if (name == PhoneToolCatalog.RUN) {
                val plan = value.nativePlanResult
                if (plan != null) {
                    put("planResult", plan.toJson())
                    put("postScreenConfirmed", plan.confirmedPostScreen() != null)
                    value.partialInputRoute(plan)?.let { put("partialInputAcknowledgedOn", it) }
                    val step = plan.steps.singleOrNull()
                    if (step?.stoppedBeforeDispatch == true) put("writeNotDispatched", true)
                    if (value.sensitiveWriteAcknowledged && value.isError && !plan.sourceReadDenied &&
                        plan.outcome == PlanOutcome.SENSITIVE && plan.stoppedAt == 1 && step?.step == 1 &&
                        step.completed && !step.skipped && step.action in setOf("open", "key", "tap", "type", "scroll")) {
                        put("sensitiveWriteAcknowledged", true)
                    }
                    if (!plan.sourceReadDenied && plan.stoppedAt == 1 && step?.step == 1 && !step.skipped &&
                        !step.stoppedBeforeDispatch && step.action in setOf("tap", "type", "scroll")) {
                        plan.recoveryExpectMetAtDispatch?.let { put("expectMetAtDispatch", it) }
                        if (plan.recoveryExpectMetAtDispatch == false) plan.recoveryDispatchPackage?.let { put("verificationPackage", it) }
                    }
                    if (tool == VERIFICATION_OBSERVATION && !value.isError && !plan.sourceReadDenied &&
                        plan.confirmedPostScreen() != null && (step?.action == "read" || step?.action == "wait")) {
                        step.packageAfter?.takeIf { step.verifiedRecoveryRows }?.let { put("verificationPackage", it) }
                    }
                    if (plan.outcome == PlanOutcome.DONE && step?.action == "tap" && step.completed && !step.skipped) {
                        step.targetSensitive?.let { put("targetSensitive", it) }
                        step.expectMetAtDispatch?.let { put("expectMetAtDispatch", it) }
                    }
                }
                if (userInterjected(value.text, plan) || value.nativeInterjections.isNotEmpty() &&
                    plan?.let { it.sourceReadDenied || it.isStoppedInput() } == true) {
                    put("userInterjected", true)
                }
            }
            if (value.image != null && value.imageMime != null) {
                put("image", value.image)
                put("imageMime", value.imageMime)
            }
        }
        fun unavailable() = ToolOutput("快档暂不可用，请改用单步工具。操作结果不明时先读屏。", true) // l10n:keep agent tool result
        private fun stopped() = ToolOutput("手机任务已停止或已结束，后续步骤没有执行。", true) // l10n:keep agent tool result
        private fun paused() = ToolOutput("手机任务已暂停。请在继续后从当前屏幕接着操作。", true) // l10n:keep agent tool result
        private fun timeout() = ToolOutput("快档任务总期限已到。请先查看当前屏幕，不要重试结果不明的动作。", true) // l10n:keep agent tool result
    }
}
