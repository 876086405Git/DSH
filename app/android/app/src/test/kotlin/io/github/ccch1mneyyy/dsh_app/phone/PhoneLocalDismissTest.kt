package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.ModelStep
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.ScriptedPhoneModel
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.time.ZoneId
import java.util.PriorityQueue
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test

/** Real Core, policy, owner ledger and wait protocol; only device IO uses fixtures. */
class PhoneLocalDismissTest {
    private val bounds = Box(0, 0, 400, 800)
    private fun button(text: String, y: Int = 10, viewId: String? = null,
                       focused: Boolean = false, state: String? = null, enabled: Boolean = true,
                       description: String? = null) = UiNode(
        ref = y, className = "android.widget.Button", text = text, clickable = true,
        viewId = viewId, focused = focused, stateDesc = state, enabled = enabled, desc = description,
        bounds = Box(0, y, 300, y + 40))
    private fun page() = listOf(button("Continue"), button("Ready", 80))
    private fun popup() = listOf(button("Skip", viewId = "sample.app:id/skip"))
    private fun listPage() = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
        scrollable = true, bounds = bounds, children = listOf(button("row one"))))

    private class Clock : RuntimeWaitClock {
        val time = AtomicLong(1000)
        private var count = 0L
        private var eventAt = time.get()
        private var sequence = 0L
        private data class Event(val at: Long, val sequence: Long, val fire: () -> Unit)
        private val events = PriorityQueue(compareBy<Event> { it.at }.thenBy { it.sequence })
        fun after(ms: Long, action: () -> Unit) { events += Event(time.get() + ms, ++sequence, action) }
        override fun nowMs() = time.get()
        override fun stamp() = RuntimeWaitClock.Stamp(count, eventAt)
        override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
            if (cancelled()) throw InterruptedException()
            if (count != since) return
            val next = events.peek()
            if (next == null || next.at > deadlineMs) time.set(deadlineMs) else {
                events.remove()
                time.set(next.at)
                next.fire()
                count++
                eventAt = next.at
            }
        }
    }

    private inner class Fixture(private val which: PhoneScreen = PhoneScreen.MAIN) : AutoCloseable {
        val clock = Clock()
        val tasks = PhoneTasks(clock = clock::nowMs)
        val worker = SerialWorker("local-dismiss-test", clock::nowMs) { false }
        val ledger = PhoneTaskObservations(tasks)
        val prompts = mutableListOf<ConfirmRequest>()
        val actions = mutableListOf<PhoneAction>()
        val tapped = mutableListOf<String>()
        var policies = PhonePolicies()
        var policyRead: (() -> PhonePolicies)? = null
        var onNow: (() -> Unit)? = null
        var answer: (ConfirmRequest) -> Decision = { Decision.ALLOW_ONCE }
        var afterTap: (String) -> Unit = { label -> driver.nodes = if (label == "Skip") page() else popup() }
        var afterCollect: () -> Unit = { driver.nodes = popup() }
        var afterLaunch: () -> Unit = { driver.nodes = popup() }
        var launches = 0
        var backgroundOpenConfirmed = true
        var collections = 0
        var collectSources = setOf("sample.app")
        var dismissalPackage: String? = "sample.app"
        val recorded = mutableListOf<PhonePlanResult>()
        var last: ToolOutput? = null
        var toolCalls = 0
        var outputChars = 0
        val log = ActionLog(clock = clock::nowMs)
        val driver = Driver()

        inner class Driver : PhoneDriver {
            override val screen = which
            var nodes = listOf(button("Continue"))
            var packageName = "sample.app"
            var additionalReadPackages: Set<String> = emptySet()
            var discardActionScreen = false
            var afterActionSettled: (String) -> Unit = {}
            var dispatchObservation: (String, RuntimeFrame) -> RuntimeFrame? = { _, frame -> frame }
            var latest: RuntimeFrame? = null
            var counter = 0
            var captures = 0
            var complete = true
            var windowId = 1
            var nextCaptureDelayMs = 0L
            var digestActions = false
            var resultNote = ""
            var nativeTypeReceipt = false
            val localDispatchFlags = mutableListOf<Boolean>()
            val waiting = RuntimeDriverWait()
            val waitLimits = mutableListOf<Long>()
            var defaultWaitMs = 1000L
            var onRuntimeFrame: (() -> Unit)? = null
            override fun availability() = Availability(true)
            override fun foregroundPackage() = packageName
            private fun capture(id: String = "${screen.prefix}${++counter}"): RuntimeFrame {
                captures++
                clock.time.addAndGet(nextCaptureDelayMs)
                nextCaptureDelayMs = 0
                val root = UiNode(bounds = bounds, children = nodes)
                val windows = listOf(UiWindow(windowId, WindowKind.APP, packageName, null, bounds, root))
                fun visits(node: UiNode): Long = 1 + node.children.sumOf(::visits)
                val count = visits(root)
                waiting.current()?.recordNodes(count)
                val formatted = ScreenFormat.format(ScreenInput(id, "Sample", packageName, 400, 800, false, windows))
                val snapshot = ScreenSnapshot(id, formatted.text, "Sample", packageName,
                    readPackages = setOf(packageName) + additionalReadPackages)
                return RuntimeFrame(snapshot, formatted, ScreenFormat.observationKeys(windows), complete,
                    hasSecretFields = secretFieldBounds(windows).isNotEmpty(), treeNodeVisits = count)
            }
            private fun publish() = capture().also { latest = it }.snapshot
            override fun runtimeBaseline() = capture("${screen.prefix}0")
            override fun observe(detail: Boolean, image: Boolean) = publish()
            override fun runtimeFrame(screenId: String) = latest?.takeIf { it.snapshot.id == screenId }
                ?.also { onRuntimeFrame?.invoke() }
            override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T) = waiting.within(wait) {
                waiting.current()!!.apply { recordEvents(0); recordNodes(0) }
                block()
            }

            private fun settle(scope: RuntimeDriverWait.Scope, before: RuntimeFrame?) {
                val limit = scope.limit(defaultWaitMs)
                waitLimits += limit
                val since = clock.stamp().count
                var check: ConditionCheck? = null
                val waited = RuntimeWaiter(clock).await(
                    since = since, firstMs = 300, quietMs = 100, timeoutMs = limit,
                    cancelled = { Thread.currentThread().isInterrupted || scope.request.remainingMs() <= 0 },
                    read = ::capture,
                    ready = { it.complete },
                    same = { a, b -> a.observationKeys == b.observationKeys },
                    changed = { before != null && before.observationKeys != it.observationKeys },
                    expect = scope.request.condition?.let { condition -> { frame: RuntimeFrame ->
                        check = condition(frame)
                        check != ConditionCheck.Pending
                    } },
                    yieldForLocalAction = scope.request.onLocalAction,
                )
                scope.record(waited.waitMs, waited.waitedFor, (check as? ConditionCheck.Ambiguous)?.candidates.orEmpty())
                scope.recordEvents(clock.stamp().count - since)
                if (waited.yieldedForLocalAction) scope.recordLocalActionYield()
                latest = waited.value
            }

            override fun awaitRuntime(wait: RuntimeWait): RuntimeDispatch {
                fun await(): RuntimeDispatch {
                    val scope = checkNotNull(waiting.current())
                    val beforeWait = scope.waitMs
                    val beforeEvents = scope.waitEventCount ?: 0
                    val beforeNodes = scope.treeNodeVisits ?: 0
                    settle(scope, latest)
                    return RuntimeDispatch(frame = latest, waitMs = scope.waitMs - beforeWait,
                        waitedFor = scope.waitedFor, candidates = scope.candidates,
                        waitEventCount = (scope.waitEventCount ?: 0) - beforeEvents,
                        treeNodeVisits = (scope.treeNodeVisits ?: 0) - beforeNodes,
                        yieldedForLocalAction = scope.yieldedForLocalAction)
                }
                return if (waiting.current() == null) withRuntimeWait(wait, ::await).value else await()
            }

            override fun target(screenId: String, elementId: Int): TargetInfo? {
                val element = runtimeFrame(screenId)?.formatted?.element(elementId) ?: return null
                return TargetInfo(screenId, elementId, element.role, element.label,
                    if (element.label == "Skip") dismissalPackage else packageName, "Sample",
                    element.password, element.secret, element.editable, element.viewId,
                    inputLabel = element.label.takeIf { element.editable })
            }

            override fun perform(action: PhoneAction): ActionResult {
                val previous = latest
                localDispatchFlags += waiting.current()?.request?.localDismissAction == true
                val label = when (action) {
                    is PhoneAction.Tap -> checkNotNull(target(action.screenId, action.elementId)).label
                    is PhoneAction.Type -> checkNotNull(target(action.screenId, action.elementId)).label
                    else -> error("Unexpected action $action")
                }
                val before = runtimeBaseline()
                if (waiting.current()?.request?.localDismissAction == true &&
                    LocalDismissCandidates.find(before)?.fingerprint != previous?.formatted?.elements?.singleOrNull { it.label == label }?.fingerprint) {
                    latest = before
                    return ActionResult(false, "Auxiliary target changed; no tap", before.snapshot)
                }
                waiting.current()?.request?.onBeforeDispatch?.invoke(before)
                waiting.current()?.request?.onDispatchObservation?.invoke(dispatchObservation(label, before))
                actions += action
                tapped += label
                afterTap(label)
                val scope = waiting.current()
                if (scope == null) publish() else settle(scope, before)
                afterActionSettled(label)
                val after = checkNotNull(latest)
                val text = if (digestActions && scope?.request?.fullResultScreen != true)
                    ScreenDigest.text(previous?.snapshot?.id, previous?.formatted, after.snapshot.id,
                        after.formatted, canReuse = previous?.formatted?.elements?.map { it.windowId } == after.formatted.elements.map { it.windowId },
                        observationChanged = previous?.observationKeys != after.observationKeys)
                    else after.snapshot.text
                val message = if (nativeTypeReceipt && action is PhoneAction.Type)
                    typedNote(label, ReadBackMatch.SAME) + if (action.submit) "已提交键盘上的发送 / 搜索操作。" else ""
                    else "Tap done"
                return ActionResult(true, message, after.snapshot.copy(text = text + resultNote).takeUnless { discardActionScreen })
            }

            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult {
                checkNotNull(target(screenId, listElementId))
                collections++
                val before = runtimeBaseline()
                waiting.current()?.request?.onBeforeDispatch?.invoke(before)
                afterCollect()
                val scope = waiting.current()
                if (scope == null) publish() else settle(scope, before)
                return CollectResult(listOf("row one", "row two"), 1, "end", checkNotNull(latest).snapshot,
                    readPackages = collectSources)
            }

            override fun open(target: PhoneAppIdentity): ActionResult {
                check(screen == PhoneScreen.BACKGROUND) { "Main open uses SystemApi" }
                launches++
                afterLaunch()
                val scope = waiting.current()
                if (scope == null) publish() else settle(scope, null)
                return ActionResult(true, "background opened", checkNotNull(latest).snapshot,
                    backgroundOpenConfirmed = backgroundOpenConfirmed)
            }
        }

        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = policyRead?.invoke() ?: policies
            override fun isLocked() = false
            override fun nowMs(): Long { onNow?.invoke(); return clock.nowMs() }
            override fun recordPlanRun(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult,
                                       traceStart: Int?, traceEnd: Int?) { recorded += result }
            override fun driver(screen: PhoneScreen) = driver
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) = ledger.bind(driver, owner)
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { prompts += request; return answer(request) }
                override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
                override fun status(text: String?) {}
            }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "background unavailable"
            override fun notifyFix(kind: String) {}
            override fun zone() = ZoneId.of("UTC")
            override fun system() = object : SystemApi {
                override fun apps() = listOf(AppEntry("Sample", PhoneAppIdentity("sample.app", 10123)))
                override fun isInstalled(pkg: String) = true
                override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = Either.Right(
                    TestSystemLaunch(SystemTarget.Known(app), packageName = app.packageName))
                override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("unused")
                override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("unused")
                override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult {
                    check(dispatch.commitStart())
                    launches++
                    afterLaunch()
                    return SysResult(true, "opened", plan.target)
                }
                override fun notify(title: String, text: String) = error("unused")
                override fun clipboardSet(text: String) = error("unused")
                override fun clipboardGet() = error("unused")
            }
        }, tasks, log, worker)

        fun run(step: Map<String, Any?>): PhonePlanResult = call(PhoneToolCatalog.RUN,
            mapOf("steps" to listOf(step))).nativePlanResult!!
        fun call(name: String, args: Map<String, Any?>) = core.call(name, args).also {
            toolCalls++; outputChars += it.text.length; last = it
        }
        override fun close() = worker.shutdown()
    }

    private fun exists(text: String) = mapOf("exists" to mapOf("text" to text))
    private fun tap(expect: Map<String, Any?> = exists("Ready"), timeoutMs: Long = 1000) = mapOf(
        "do" to "tap", "on" to mapOf("text" to "Continue"), "expect" to expect, "timeout_ms" to timeoutMs)

    private fun closedSkip(traceIndex: Int) = LocalActionResult("Skip", PlanOutcome.DONE, true,
        PlanSelector.Literal(text = "Skip", viewId = "sample.app:id/skip", role = "button"), "sample.app", traceIndex)

    @Test fun anIncompletePopupNeverEndsTheWaitForAnAutomaticClick() {
        Fixture().use { f ->
            f.afterTap = { f.driver.nodes = popup(); f.driver.complete = false }
            val result = f.run(tap(timeoutMs = 100))
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(listOf("Continue"), f.tapped)
            assertEquals(1, f.prompts.size)
            assertTrue(result.steps.single().localActions.isEmpty())
        }
    }

    @Test fun aLateMetFrameCannotTurnTheDriversTimeoutIntoSuccess() {
        lateMetFrame(readMs = 101, expected = PlanOutcome.EXPECT_FAILED, expectedTaps = listOf("Continue"))
    }

    @Test fun aFrameReadAtTheDeadlineCanStillMeetTheCondition() {
        lateMetFrame(readMs = 100, expected = PlanOutcome.DONE, expectedTaps = listOf("Continue", "Ready"))
    }

    private fun lateMetFrame(readMs: Long, expected: PlanOutcome, expectedTaps: List<String>) {
        Fixture().use { f ->
            f.afterTap = { label ->
                f.driver.nodes = page()
                if (label == "Continue") f.driver.nextCaptureDelayMs = readMs
            }
            val result = checkNotNull(f.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(
                tap(timeoutMs = 100), mapOf("do" to "tap", "on" to mapOf("text" to "Ready"))
            ))).nativePlanResult)
            assertEquals(readMs, result.steps.first().waitMs)
            assertTrue(result.screen.orEmpty().contains("Ready"))
            assertEquals(expected, result.outcome)
            assertEquals(expectedTaps, f.tapped)
            assertEquals(if (expected == PlanOutcome.DONE) WaitedFor.EXPECT else WaitedFor.TIMEOUT,
                result.steps.first().waitedFor)
            assertEquals(expected == PlanOutcome.DONE, result.steps.first().satisfiedExpect != null)
        }
    }

    @Test fun refusingAnAuxiliaryTapKeepsTheOriginalSuccessfulTapReceipt() {
        for (numbered in listOf(false, true)) Fixture().use { f ->
            f.answer = { if (f.prompts.size == 1) Decision.ALLOW_ONCE else Decision.DENY }
            val args = if (numbered) {
                f.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                mapOf("screen" to checkNotNull(f.driver.latest).snapshot.id, "id" to 1)
            } else mapOf("text" to "Continue")
            val out = f.call(PhoneToolCatalog.TAP, args)
            assertEquals(listOf("Continue"), f.tapped)
            assertEquals(PlanOutcome.DENIED, out.nativePlanResult!!.outcome)
            assertTrue(out.isError)
            assertTrue(out.text, out.text.contains("Tap done"))
            assertEquals("denied", f.log.last()?.decision)
        }
    }

    @Test fun refusingAnAuxiliaryTapKeepsTheRunCollectionBody() {
        Fixture().use { f ->
            f.driver.nodes = listPage()
            f.answer = { Decision.DENY }
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表"), "max_pages" to 1))
            assertEquals(1, f.collections)
            assertTrue(f.tapped.isEmpty())
            assertEquals(PlanOutcome.DENIED, result.outcome)
            assertTrue(result.steps.single().output.orEmpty().contains("row one"))
            assertTrue(result.steps.single().output.orEmpty().contains("row two"))
            val out = checkNotNull(f.last)
            val wire = Json.parseStrict(Json.write(McpServer.toolResult(out))) as Map<*, *>
            val text = ((wire["content"] as List<*>).single() as Map<*, *>)["text"] as String
            assertEquals(out.text, text)
            val message = (Json.parseStrict(text) as Map<*, *>)["message"] as String
            val body = checkNotNull(result.steps.single().output)
            assertEquals(1, message.split(body).size - 1)
            assertTrue(message, message.contains(PhoneTasks.CANCELLED_MESSAGE))
            assertTrue(message, message.contains("Skip"))
            assertEquals("denied", f.log.last()?.decision)
        }
    }

    @Test fun refusingAnAuxiliaryTapKeepsTheIndependentCollectionBody() {
        Fixture().use { f ->
            f.driver.nodes = listPage()
            f.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            f.answer = { Decision.DENY }
            val out = f.call(PhoneToolCatalog.COLLECT,
                mapOf("screen" to checkNotNull(f.driver.latest).snapshot.id, "list" to 1, "max_pages" to 1))
            assertEquals(1, f.collections)
            assertTrue(f.tapped.isEmpty())
            assertEquals(PlanOutcome.DENIED, out.nativePlanResult!!.outcome)
            assertTrue(out.isError)
            assertTrue(out.text, out.text.contains("row one") && out.text.contains("row two"))
            assertTrue(out.nativePlanResult!!.steps.single().output.orEmpty().contains("row two"))
            assertEquals("denied", f.log.last()?.decision)
        }
    }

    @Test fun refusingTheLaunchPromptIsAuditedAsTheRefusalWhileRetainingOpened() {
        Fixture().use { f ->
            f.answer = { Decision.DENY }
            val out = f.call(PhoneToolCatalog.OPEN, mapOf("app" to "sample.app"))
            assertEquals(1, f.launches)
            assertTrue(f.tapped.isEmpty())
            assertTrue(out.isError)
            assertTrue(out.text, out.text.contains("opened"))
            assertEquals(PlanOutcome.DENIED, out.nativePlanResult!!.outcome)
            assertEquals("denied", f.log.last()?.decision)
        }
    }

    @Test fun recreatingTheSamePromptInANewWindowDoesNotProveItClosed() {
        Fixture().use { f ->
            f.afterTap = { label ->
                f.driver.nodes = popup()
                if (label == "Skip") f.driver.windowId++
            }
            val result = f.run(tap(timeoutMs = 100))
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(false, result.steps.single().localActions.single().closed)
            assertFalse(f.last!!.text.contains("本机关了"))
        }
    }


    @Test fun changingOnlyTheNativeDismissLabelDoesNotProveClosure() {
        Fixture().use { f ->
            f.afterTap = { label -> f.driver.nodes = if (label == "Skip")
                listOf(button("Skipping…", viewId = "sample.app:id/skip")) else popup() }
            val result = f.run(tap(timeoutMs = 100))
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            val local = result.steps.single().localActions.single()
            assertEquals(PlanOutcome.DONE, local.outcome)
            assertEquals(false, local.closed)
            assertNull(local.resolved)
            assertFalse(f.last!!.text, f.last!!.text.contains("本机关了"))
        }
    }

    @Test fun aDismissTargetWithoutNativeIdentityKeepsClosureUnknown() {
        for (remaining in listOf(listOf(button("Skipping…")), page())) Fixture().use { f ->
            f.afterTap = { label -> f.driver.nodes = if (label == "Skip") remaining else listOf(button("Skip")) }
            val result = f.run(tap(timeoutMs = 100))
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            val local = result.steps.single().localActions.single()
            assertEquals(PlanOutcome.DONE, local.outcome)
            assertNull(local.closed)
            assertNull(local.resolved)
            assertFalse(f.last!!.text, f.last!!.text.contains("本机关了"))
        }
    }

    @Test fun refusingAnAuxiliaryTapRedactsARevokedParentInputReceipt() = parentInputReceipt("prompt")

    @Test fun finalSourceFilteringRedactsAnAlreadyPreservedInputReceipt() = parentInputReceipt("final")

    @Test fun refusingAnAuxiliaryTapKeepsAReadableParentInputReceipt() = parentInputReceipt("none")

    private fun parentInputReceipt(revocation: String) {
        Fixture().use { f ->
            val inputName = "Project Atlas"
            val inputText = "private search value"
            f.driver.nodes = listOf(UiNode(ref = 7, className = "android.widget.EditText", hint = inputName,
                editable = true, bounds = Box(0, 10, 300, 50)))
            f.driver.nativeTypeReceipt = true
            f.afterTap = { label ->
                assertEquals(inputName, label)
                f.driver.packageName = "result.app"
                f.dismissalPackage = "result.app"
                f.driver.nodes = popup()
            }
            var refusedAuxiliary = false
            var lateRevocation = false
            f.answer = {
                if (f.prompts.size == 1) Decision.ALLOW_ONCE else {
                    assertEquals(2, f.prompts.size)
                    assertEquals("result.app", f.driver.packageName)
                    refusedAuxiliary = true
                    if (revocation == "prompt") f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                    Decision.DENY
                }
            }
            if (revocation == "final") f.onNow = {
                // This clock read follows host.dispatch returning its already preserved receipt.
                // The local-action audit is written after the refusal's own clock checks.
                if (refusedAuxiliary && f.log.last()?.tool == "local-dismiss") {
                    assertFalse("the receipt was composed while A was still readable",
                        "sample.app" in f.policies.denyPackages)
                    lateRevocation = true
                    f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                    f.onNow = null
                }
            }
            val result = f.run(mapOf("do" to "type", "on" to mapOf("role" to "input"),
                "text" to inputText, "submit" to true, "expect" to exists("Ready")))
            val out = checkNotNull(f.last)
            val step = result.steps.single()
            assertTrue(refusedAuxiliary)
            assertEquals(revocation == "final", lateRevocation)
            assertEquals(PlanOutcome.DENIED, result.outcome)
            assertTrue("the parent type was acknowledged before the auxiliary refusal", step.completed)
            assertEquals(listOf(inputName), f.tapped)
            assertEquals(1, f.actions.size)
            assertEquals(if (revocation == "none") inputName else null, step.inputLabel)
            assertEquals(PlanOutcome.DENIED, step.localActions.single().outcome)
            assertNull(step.localActions.single().closed)
            assertTrue(result.screen.orEmpty(), result.screen.orEmpty().contains("Skip"))
            val detailed = typedNote(inputName, ReadBackMatch.SAME)
            val messages = listOf(result.message.orEmpty(), out.text, Json.write(McpServer.toolResult(out)))
            for (message in messages) {
                assertFalse(message, message.contains(inputText))
                assertEquals(message, revocation == "none", message.contains(inputName))
                assertEquals(message, revocation == "none", message.contains(detailed))
                assertTrue(message, message.contains(PhoneTasks.CANCELLED_MESSAGE))
                assertTrue("the input acknowledgement remains visible: $message", message.contains("输入"))
            }
        }
    }

    @Test fun anUnconfirmedBackgroundOpenDoesNotGainConfirmationFromADismissal() {
        for (confirmed in listOf(false, true)) Fixture(PhoneScreen.BACKGROUND).use { f ->
            f.backgroundOpenConfirmed = confirmed
            val out = f.call(PhoneToolCatalog.OPEN, mapOf("app" to "sample.app", "background" to true))
            assertFalse(out.text, out.isError)
            assertEquals(1, f.launches)
            assertEquals(listOf("Skip"), f.tapped)
            assertEquals(true, out.nativePlanResult!!.steps.single().localActions.single().closed)
            assertEquals(if (confirmed) "sample.app" else null, out.openedPackage)
        }
    }

    @Test fun aDescriptionChangedDuringConfirmationIsRejectedByTheFreshCapture() {
        Fixture().use { f ->
            f.answer = {
                if (f.prompts.size == 2) f.driver.nodes = listOf(button("Skip", viewId = "sample.app:id/skip", description = "支付"))
                Decision.ALLOW_ONCE
            }
            val result = f.run(tap())
            assertEquals(listOf(false, true), f.driver.localDispatchFlags)
            assertEquals(listOf("Continue"), f.tapped)
            assertNotEquals(PlanOutcome.DONE, result.outcome)
            assertNull(result.steps.single().localActions.single().closed)
        }
    }

    @Test fun theAuxiliaryDispatchFlagDoesNotLeakIntoTheNextOriginalStep() {
        Fixture().use { f ->
            f.afterTap = { label -> f.driver.nodes = if (label == "Continue") popup() else page() }
            val result = f.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(tap(),
                mapOf("do" to "tap", "on" to mapOf("text" to "Ready"))))).nativePlanResult!!
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("Continue", "Skip", "Ready"), f.tapped)
            assertEquals(listOf(false, true, false), f.driver.localDispatchFlags)
        }
    }

    @Test fun theFinalAuxiliaryScreenDoesNotReuseAnUnsentPopup() {
        for (numbered in listOf(false, true)) Fixture().use { f ->
            fun rows(first: String, prefix: String) = listOf(button(first, viewId = "sample.app:id/first")) +
                List(11) { index -> button("$prefix ${index + 1}", 80 + index * 45,
                    viewId = "sample.app:id/row_${index + 1}") }
            f.driver.nodes = rows("Continue", "Old item")
            f.driver.digestActions = true
            f.driver.resultNote = "\n同次最终帧 OCR/V 附文"
            f.afterTap = { label -> f.driver.nodes = rows(if (label == "Continue") "Skip" else "Ready", "New item") }
            val model = ScriptedPhoneModel()
            model.receive(f.call(PhoneToolCatalog.SCREEN, mapOf("image" to false)), ModelStep(PhoneToolCatalog.SCREEN))
            val request = if (numbered) model.request(ModelStep(PhoneToolCatalog.TAP, label = "Continue"))
                else mapOf("text" to "Continue")
            val out = f.call(PhoneToolCatalog.TAP, request)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertFalse(out.text, out.isError)
            val final = checkNotNull(f.driver.latest)
            println("local-dismiss final screen numbered=$numbered captures=${f.driver.captures} chars=${out.text.length}")
            model.receive(out, ModelStep(PhoneToolCatalog.TAP))
            val next = model.request(ModelStep(PhoneToolCatalog.TAP, label = "New item 7"))
            assertEquals(final.snapshot.id, next["screen"])
            assertEquals(final.formatted.elements.single { it.label == "New item 7" }.id, next["id"])
            assertTrue(out.text.contains(final.snapshot.text + f.driver.resultNote))
            assertFalse(out.text.contains("只列变化"))
            assertFalse(out.text.contains("变化摘要"))
        }
    }

    @Test fun verifiedDismissalRecordsTheActualTargetAndDispatchInsideItsParentStep() {
        Fixture().use { f ->
            val result = f.run(tap())
            val action = result.steps.single().localActions.single()
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(PlanSelector.Literal(text = "Skip", viewId = "sample.app:id/skip", role = "button"), action.resolved)
            assertEquals("sample.app", action.packageName)
            assertEquals(1, action.traceIndex)
            assertEquals(listOf(1), result.steps.map { it.step })
            assertEquals(result, f.recorded.single())
            assertFalse(result.toJson().toString().contains("sample.app:id/skip"))
        }
    }

    @Test fun aDismissalWithAnUnknownTargetPackageDoesNotBorrowTheForegroundIdentity() {
        Fixture().use { f ->
            f.dismissalPackage = null
            val action = f.run(tap()).steps.single().localActions.single()
            assertEquals(true, action.closed)
            assertNotNull(action.resolved)
            assertNull(action.packageName)
            assertEquals(1, action.traceIndex)
        }
    }

    @Test fun auxiliaryDismissalKeepsTheOriginalTargetClassificationAndInputName() {
        Fixture().use { f ->
            f.driver.nodes = listOf(UiNode(ref = 7, className = "android.widget.EditText", hint = "Query",
                editable = true, bounds = Box(0, 10, 300, 50)))
            val result = f.run(mapOf("do" to "type", "on" to mapOf("role" to "input"),
                "text" to "private search", "expect" to exists("Ready")))
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(false, result.steps.single().targetSensitive)
            assertEquals("Query", result.steps.single().inputLabel)
            assertEquals("type", result.steps.single().action)
            assertEquals(1, result.steps.single().localActions.size)
        }
    }

    @Test fun anInterruptedDismissalKeepsTheAcknowledgedParentAction() {
        for (typing in listOf(false, true)) Fixture().use { f ->
            if (typing) f.driver.nodes = listOf(UiNode(ref = 7, className = "android.widget.EditText", hint = "Query",
                editable = true, bounds = Box(0, 10, 300, 50)))
            f.afterTap = { label ->
                if (label == "Skip") throw InterruptedException()
                f.driver.nodes = popup()
            }
            val action = if (typing) mapOf("do" to "type", "on" to mapOf("role" to "input"),
                "text" to "private search", "expect" to exists("Ready")) else tap()
            val result = f.run(action)
            val step = result.steps.single()
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertTrue("the parent receipt preceded the interrupted auxiliary action", step.completed)
            assertEquals(false, step.targetSensitive)
            assertNull(step.inputLabel) // Existing stopped-owner privacy filtering still applies.
            assertNull(step.satisfiedExpect)
            assertEquals(listOf(LocalActionResult("Skip")), step.localActions)
            assertEquals(2, f.actions.size)
            assertEquals(1, f.tapped.count { it == "Skip" })
            assertFalse(result.toJson().toString().contains("private search"))
        }
    }

    @Test fun anAuxiliaryFailureKeepsOnlyStillReadableParentInputMetadata() {
        for (revoke in listOf(false, true)) Fixture().use { f ->
            f.driver.nodes = listOf(UiNode(ref = 7, className = "android.widget.EditText", hint = "Query",
                editable = true, bounds = Box(0, 10, 300, 50)))
            f.afterTap = { label ->
                if (label == "Skip") {
                    if (revoke) f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                    throw IllegalStateException("auxiliary receipt lost")
                }
                f.driver.nodes = popup()
            }
            val result = f.run(mapOf("do" to "type", "on" to mapOf("role" to "input"),
                "text" to "private search", "expect" to exists("Ready")))
            val step = result.steps.single()
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertTrue(step.completed)
            assertEquals(false, step.targetSensitive)
            assertEquals(if (revoke) null else "Query", step.inputLabel)
            assertNull(step.satisfiedExpect)
            assertEquals(listOf(LocalActionResult("Skip")), step.localActions)
            assertEquals(2, f.actions.size)
        }
    }

    @Test fun workerRetirementDuringDismissalKeepsTheParentReceiptInItsCheckpoint() {
        Fixture().use { f ->
            f.driver.nodes = listOf(UiNode(ref = 7, className = "android.widget.EditText", hint = "Query",
                editable = true, bounds = Box(0, 10, 300, 50)))
            f.afterTap = { label ->
                if (label == "Skip") {
                    f.worker.retire()
                    throw InterruptedException()
                }
                f.driver.nodes = popup()
            }
            val result = f.run(mapOf("do" to "type", "on" to mapOf("role" to "input"),
                "text" to "private search", "expect" to exists("Ready")))
            val step = result.steps.single()
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertTrue(step.completed)
            assertEquals(false, step.targetSensitive)
            assertNull(step.inputLabel)
            assertNull(step.resolved)
            assertNull(step.output)
            assertNull(step.satisfiedExpect)
            assertEquals(listOf(LocalActionResult("Skip")), step.localActions)
            assertEquals(2, f.actions.size)
            assertEquals(result, f.recorded.single())
        }
    }

    @Test fun anUnacknowledgedParentNeverBorrowsAnAuxiliaryReceipt() {
        Fixture().use { f ->
            f.afterTap = { throw InterruptedException() }
            val result = f.run(tap())
            val step = result.steps.single()
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertFalse(step.completed)
            assertNull(step.targetSensitive)
            assertNull(step.inputLabel)
            assertTrue(step.localActions.isEmpty())
            assertEquals(listOf("Continue"), f.tapped)
        }
    }

    @Test fun revokingTheDismissedOverlayOnlyClearsItsRawLocator() {
        Fixture().use { f ->
            f.dismissalPackage = "overlay.app"
            f.afterTap = { label ->
                f.driver.nodes = if (label == "Continue") popup() else page()
                if (label == "Ready") f.policies = f.policies.copy(denyPackages = listOf("overlay.app"))
            }
            val out = f.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(tap(),
                mapOf("do" to "tap", "on" to mapOf("text" to "Ready")))))
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("Continue", "Skip", "Ready"), f.tapped)
            val action = result.steps.first().localActions.single()
            assertEquals(true, action.closed)
            assertEquals("overlay.app", action.packageName)
            assertEquals(1, action.traceIndex)
            assertNull(action.resolved)
            assertNull(f.recorded.single().steps.first().localActions.single().resolved)
        }
    }

    @Test fun refusingAnAuxiliaryCloseKeepsTheSuccessfulOpenReceipt() {
        Fixture().use { f ->
            f.answer = { Decision.DENY }
            val out = f.call(PhoneToolCatalog.OPEN, mapOf("app" to "sample.app"))
            assertTrue(out.isError)
            assertEquals(1, f.launches)
            assertTrue(f.tapped.isEmpty())
            assertTrue(out.text, out.text.contains("opened"))
            val action = out.nativePlanResult!!.steps.single().localActions.single()
            assertNull(action.closed)
            assertNull(action.resolved)
            assertNull(action.packageName)
            assertNull(action.traceIndex)
        }
    }

    @Test fun localDismissalAvoidsOneCallerRoundTripForTheSameDelayedPopup() {
        fun execute(automatic: Boolean): List<Long> = Fixture().use { f ->
            f.policies = f.policies.copy(autoDismissEnabled = automatic)
            f.afterTap = { label ->
                f.driver.nodes = listOf(button("Loading"))
                f.clock.after(if (label == "Continue") 40 else 70) {
                    f.driver.nodes = if (label == "Continue") popup() else page()
                }
            }
            val start = f.clock.nowMs()
            val first = f.run(tap())
            if (!automatic) {
                assertEquals(PlanOutcome.EXPECT_FAILED, first.outcome)
                assertFalse(f.call(PhoneToolCatalog.TAP, mapOf("text" to "Skip")).isError)
            } else assertEquals(PlanOutcome.DONE, first.outcome)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertTrue(f.last!!.text.contains("Ready"))
            listOf(f.toolCalls.toLong(), f.actions.size.toLong(), f.driver.captures.toLong(),
                f.clock.nowMs() - start, f.outputChars.toLong())
        }
        val before = execute(false)
        val after = execute(true)
        assertEquals(2L, before[0])
        assertEquals(1L, after[0])
        assertEquals(before[1], after[1])
        assertEquals(1170L, before[3])
        assertEquals(110L, after[3])
        println("local-dismiss counters [tool_calls, dispatches, captures, virtual_ms, output_chars]: $before -> $after")
    }

    @Test fun dismissalCompletesTheOriginalExpectationWithoutAddingAUserStep() {
        Fixture().use { f ->
            val result = f.run(tap())
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(1, result.steps.size)
            val step = result.steps.single()
            assertEquals(1, step.step)
            assertEquals("tap", step.action)
            assertEquals(WaitedFor.EXPECT, step.waitedFor)
            assertEquals(PlanCondition.Exists(PlanSelector.Literal(text = "Ready")), step.satisfiedExpect)
            assertEquals(listOf(closedSkip(1)), step.localActions)
            assertTrue(f.last!!.text.contains("Skip"))
            assertTrue(f.last!!.text.contains("1 步"))
            assertFalse(f.last!!.text.contains("localActions"))
        }
    }

    @Test fun literalSingleTapUsesTheSameLocalWaitHandling() {
        Fixture().use { f ->
            val out = f.call(PhoneToolCatalog.TAP, mapOf("text" to "Continue"))
            assertFalse(out.text, out.isError)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(1, out.nativePlanResult!!.steps.size)
            assertEquals("Skip", out.nativePlanResult!!.steps.single().localActions.single().label)
            assertTrue(out.text.contains("Skip"))
        }
    }

    @Test fun anAlreadyMetExpectationDoesNotDismissAnotherVisibleControl() {
        Fixture().use { f ->
            f.afterTap = { f.driver.nodes = popup() + button("Ready", 80) }
            val result = f.run(tap())
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("Continue"), f.tapped)
            assertTrue(result.steps.single().localActions.isEmpty())
            assertEquals(0L, result.steps.single().waitMs)
        }
    }

    @Test fun aDisabledSettingLeavesThePromptForTheCaller() {
        Fixture().use { f ->
            f.policies = f.policies.copy(autoDismissEnabled = false)
            val result = f.run(tap())
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(listOf("Continue"), f.tapped)
            assertTrue(result.steps.single().localActions.isEmpty())
        }
    }

    @Test fun sensitiveOrAmbiguousDismissalCandidatesNeverDispatch() {
        val cases = listOf(
            listOf(button("Skip", viewId = "sample.app:id/payButton")),
            popup() + button("Skip", 80),
            popup() + button("Got it", 80),
        )
        for (nodes in cases) Fixture().use { f ->
            f.afterTap = { f.driver.nodes = nodes }
            val result = f.run(tap())
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(listOf("Continue"), f.tapped)
            assertEquals(1, f.prompts.size)
            assertTrue(result.steps.single().localActions.isEmpty())
        }
    }

    @Test fun disablingDuringTheDismissalConfirmationPreventsThePhysicalTap() {
        Fixture().use { f ->
            f.answer = {
                if (f.prompts.size == 2) f.policies = f.policies.copy(autoDismissEnabled = false)
                Decision.ALLOW_ONCE
            }
            val result = f.run(tap())
            assertEquals(2, f.prompts.size)
            assertEquals(listOf("Continue"), f.tapped)
            assertNotEquals(PlanOutcome.DONE, result.outcome)
        }
    }

    @Test fun denyingTheAppDuringTheDismissalConfirmationPreventsThePhysicalTap() {
        Fixture().use { f ->
            f.answer = {
                if (f.prompts.size == 2) f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                Decision.ALLOW_ONCE
            }
            val result = f.run(tap())
            assertEquals(2, f.prompts.size)
            assertEquals(listOf("Continue"), f.tapped)
            assertEquals(PlanOutcome.DENIED, result.outcome)
            assertFalse(result.screen.orEmpty(), result.screen.orEmpty().contains("[1]"))
        }
    }

    @Test fun stoppingDuringTheDismissalConfirmationDoesNotContinue() {
        Fixture().use { f ->
            f.answer = {
                if (f.prompts.size == 2) f.tasks.stop("user stopped")
                Decision.ALLOW_ONCE
            }
            val result = f.run(tap())
            assertEquals(2, f.prompts.size)
            assertEquals(listOf("Continue"), f.tapped)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
        }
    }

    @Test fun auxiliaryTapsDoNotReplaceTheOriginalChangedBaseline() {
        Fixture().use { f ->
            f.driver.nodes = page()
            val condition = mapOf("all" to listOf(mapOf("changed" to true), exists("Ready")))
            val result = f.run(tap(condition, timeoutMs = 100))
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertNull(result.steps.single().satisfiedExpect)
            assertEquals(100L, result.steps.single().waitMs)
        }
    }

    @Test fun auxiliaryTapsDoNotReplaceTheOriginalDispatchExpectation() {
        val publicResults = mutableListOf<String>()
        for (atDispatch in listOf(true, false, null)) Fixture().use { f ->
            f.driver.nodes = if (atDispatch == true) page() else listOf(button("Continue"))
            if (atDispatch == null) f.driver.dispatchObservation = { label, frame ->
                frame.takeUnless { label == "Continue" }
            }
            val result = f.run(tap())
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            val step = result.steps.single()
            assertEquals(atDispatch, step.expectMetAtDispatch)
            assertEquals(listOf(closedSkip(1)), step.localActions)
            publicResults += checkNotNull(f.last).text
        }
        assertEquals(1, publicResults.distinct().size)
    }

    @Test fun dismissalWaitsShareTheOriginalStepTimeout() {
        Fixture().use { f ->
            f.afterTap = { label ->
                f.driver.nodes = listOf(button("Loading"))
                if (label == "Continue") f.clock.after(40) { f.driver.nodes = popup() }
                else f.clock.after(70) { f.driver.nodes = page() }
            }
            val started = f.clock.nowMs()
            val result = f.run(tap(timeoutMs = 100))
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(100L, result.steps.single().waitMs)
            assertEquals(100L, f.clock.nowMs() - started)
            assertFalse(result.screen.orEmpty().contains("Ready"))
        }
    }

    @Test fun omittedTimeoutSharesTheDefaultConditionBudget() {
        Fixture().use { f ->
            delayedDismissalPrompt(f)
            f.driver.defaultWaitMs = 8_000L
            val started = f.clock.nowMs()
            val result = f.run(tap() - "timeout_ms")
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(listOf(8_000L, 5_600L), f.driver.waitLimits)
            assertEquals(3600L, f.clock.nowMs() - started)
            val step = result.steps.single()
            assertEquals(3600L, step.waitMs)
            assertEquals(WaitedFor.EXPECT, step.waitedFor)
            assertEquals(listOf(closedSkip(1)), step.localActions)
        }
    }

    @Test fun explicitTimeoutIsSharedAcrossThoseSamePhysicalActions() {
        Fixture().use { f ->
            delayedDismissalPrompt(f)
            val started = f.clock.nowMs()
            val result = f.run(tap(timeoutMs = 3000))
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(listOf(3000L, 600L), f.driver.waitLimits)
            assertEquals(3000L, f.clock.nowMs() - started)
            assertEquals(3000L, result.steps.single().waitMs)
            assertEquals(WaitedFor.TIMEOUT, result.steps.single().waitedFor)
            assertNull(result.steps.single().satisfiedExpect)
            assertFalse(result.screen.orEmpty().contains("Ready"))
        }
    }

    @Test fun omittedTimeoutWithoutDismissalStillUsesOneDefaultWindow() {
        Fixture().use { f ->
            delayedDismissalPrompt(f)
            f.policies = f.policies.copy(autoDismissEnabled = false)
            val result = f.run(tap() - "timeout_ms")
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(listOf("Continue"), f.tapped)
            assertEquals(listOf(3000L), f.driver.waitLimits)
            assertEquals(3000L, result.steps.single().waitMs)
            assertTrue(result.steps.single().localActions.isEmpty())
        }
    }

    private fun delayedDismissalPrompt(f: Fixture) {
        f.driver.defaultWaitMs = 3000L
        f.afterTap = { label ->
            f.driver.nodes = listOf(button("Loading"))
            if (label == "Continue") f.clock.after(2400) { f.driver.nodes = popup() }
            else f.clock.after(1200) { f.driver.nodes = page() }
        }
    }

    @Test fun theSameControlIsNotRetriedAfterFocusAndStateChanges() {
        Fixture().use { f ->
            f.afterTap = { label ->
                f.driver.nodes = if (label == "Continue") popup() else listOf(button("Skip",
                    viewId = "sample.app:id/skip", focused = true, state = "waiting"))
            }
            val result = f.run(tap(timeoutMs = 100))
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(1, result.steps.single().localActions.size)
            assertFalse(result.steps.single().localActions.single().closed == true)
        }
    }

    @Test fun runCollectionKeepsItsBodyWhenItsFinalPromptIsDismissed() {
        Fixture().use { f ->
            f.driver.nodes = listPage()
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表"),
                "max_pages" to 1, "expect" to exists("Ready")))
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(1, f.collections)
            assertEquals(listOf("Skip"), f.tapped)
            val step = result.steps.single()
            assertTrue(step.output.orEmpty().contains("row one"))
            assertTrue(step.output.orEmpty().contains("row two"))
            val out = checkNotNull(f.last)
            val wire = Json.parseStrict(Json.write(McpServer.toolResult(out))) as Map<*, *>
            val text = ((wire["content"] as List<*>).single() as Map<*, *>)["text"] as String
            assertEquals(out.text, text)
            assertEquals(1, text.split(checkNotNull(step.output)).size - 1)
            assertTrue(text, text.contains("本机关了「Skip」"))
            assertEquals("Skip", step.localActions.single().label)
        }
    }

    @Test fun aCompleteButClippedAfterPageCannotProveTheLocalTargetClosed() {
        Fixture().use { f ->
            f.afterTap = { label ->
                f.driver.nodes = if (label == "Continue") popup() else
                    listOf(button("Ready", 10)) +
                    List(100) { index -> button("Detail $index " + "x".repeat(55), 100 + index * 4) } +
                    button("Skip", 600, viewId = "sample.app:id/skip")
            }
            val result = f.run(tap())
            val after = checkNotNull(f.driver.latest)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertTrue(result.steps.single().completed)
            assertEquals(after.snapshot.text, result.screen)
            assertTrue(result.message.orEmpty().contains("尚不能确认计划完成"))
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertTrue(after.complete)
            assertTrue(after.formatted.hidden > 0)
            assertTrue(f.driver.nodes.any { it.text == "Skip" })
            assertFalse(after.formatted.elements.any { it.label == "Skip" })
            val action = result.steps.single().localActions.single()
            assertNull(action.closed)
            assertNull(action.resolved)
            assertNull(action.packageName)
            assertNull(action.traceIndex)
            assertFalse(f.last!!.text.contains("本机关了"))
        }
    }

    @Test fun aCollectionWithMetadataAndNoPromptKeepsOneFinalPolicySnapshot() = collectionPolicySnapshot(automatic = true)

    @Test fun aDisabledCollectionWithAVisiblePromptKeepsOneFinalPolicySnapshot() = collectionPolicySnapshot(automatic = false)

    private fun collectionPolicySnapshot(automatic: Boolean) {
        Fixture().use { f ->
            f.policies = f.policies.copy(autoDismissEnabled = automatic)
            f.driver.nodes = listPage()
            f.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            val frame = checkNotNull(f.driver.latest)
            val id = frame.formatted.elements.single { it.kind == ElementKind.LIST }.id
            var finalReads = 0
            f.afterCollect = {
                f.driver.nodes = if (automatic) page() else popup()
                f.driver.onRuntimeFrame = {
                    f.driver.onRuntimeFrame = null
                    f.policyRead = {
                        finalReads++
                        if (finalReads == 1) PhonePolicies(autoDismissEnabled = automatic)
                        else PhonePolicies(denyPackages = listOf("sample.app"), autoDismissEnabled = automatic)
                    }
                }
            }
            val out = f.call(PhoneToolCatalog.COLLECT, mapOf("screen" to frame.snapshot.id, "list" to id))
            assertFalse(out.text, out.isError)
            assertTrue(out.text.contains("row one"))
            assertTrue(out.text.contains(if (automatic) "Ready" else "Skip"))
            assertEquals(1, finalReads)
            assertTrue(f.tapped.isEmpty())
            assertTrue(out.nativePlanResult!!.steps.single().localActions.isEmpty())
        }
    }

    @Test fun independentCollectionKeepsItsBodyAndUsesLocalDismissal() {
        Fixture().use { f ->
            f.driver.nodes = listPage()
            f.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            val frame = checkNotNull(f.driver.latest)
            val id = frame.formatted.elements.single { it.kind == ElementKind.LIST }.id
            val out = f.call(PhoneToolCatalog.COLLECT, mapOf("screen" to frame.snapshot.id, "list" to id, "max_pages" to 1))
            assertFalse(out.text, out.isError)
            assertEquals(1, f.collections)
            assertEquals(listOf("Skip"), f.tapped)
            assertTrue(out.text.contains("row one"))
            assertTrue(out.text.contains("row two"))
            assertEquals(1, out.nativePlanResult!!.steps.size)
            assertEquals("Skip", out.nativePlanResult!!.steps.single().localActions.single().label)
        }
    }

    @Test fun independentOpenCanDismissItsLaunchPrompt() {
        Fixture().use { f ->
            val out = f.call(PhoneToolCatalog.OPEN, mapOf("app" to "sample.app"))
            assertFalse(out.text, out.isError)
            assertEquals(1, f.launches)
            assertEquals(listOf("Skip"), f.tapped)
            assertEquals("sample.app", out.openedPackage)
            assertEquals(1, out.nativePlanResult!!.steps.size)
            assertEquals("open", out.nativePlanResult!!.steps.single().action)
            assertEquals("Skip", out.nativePlanResult!!.steps.single().localActions.single().label)
            assertTrue(out.text.contains("Skip"))
        }
    }

    @Test fun singleToolsKeepUnacknowledgedLocalClicks() {
        for (kind in listOf("tap", "open", "collect")) for (interrupt in listOf(false, true)) Fixture().use { f ->
            f.afterTap = { label ->
                if (label == "Skip") {
                    if (interrupt) throw InterruptedException() else throw IllegalStateException("lost receipt")
                }
                f.driver.nodes = popup()
            }
            val out = when (kind) {
                "open" -> f.call(PhoneToolCatalog.OPEN, mapOf("app" to "sample.app"))
                "collect" -> {
                    f.driver.nodes = listPage()
                    f.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                    val frame = checkNotNull(f.driver.latest)
                    f.call(PhoneToolCatalog.COLLECT, mapOf("screen" to frame.snapshot.id, "list" to 1))
                }
                else -> {
                    f.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                    f.call(PhoneToolCatalog.TAP, mapOf("screen" to checkNotNull(f.driver.latest).snapshot.id, "id" to 1))
                }
            }
            assertTrue(out.text, out.isError)
            assertEquals(1, f.tapped.count { it == "Skip" })
            val result = checkNotNull(out.nativePlanResult) { "$kind must retain its attempted auxiliary click" }
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            val step = result.steps.single()
            assertTrue(step.completed)
            assertEquals(listOf(LocalActionResult("Skip")), step.localActions)
            assertTrue(out.text.contains("Skip"))
            assertFalse(out.text.contains("本机关了"))
        }
    }

    @Test fun aLiteralFailureReportsTheAttemptedLocalClick() {
        Fixture().use { f ->
            f.afterTap = { label ->
                if (label == "Skip") throw IllegalStateException("lost receipt")
                f.driver.nodes = popup()
            }
            val out = f.call(PhoneToolCatalog.TAP, mapOf("text" to "Continue"))
            assertTrue(out.isError)
            assertEquals(PlanOutcome.STOPPED, out.nativePlanResult!!.outcome)
            assertEquals(listOf(LocalActionResult("Skip")), out.nativePlanResult!!.steps.single().localActions)
            assertTrue(out.text.contains("Skip"))
            assertFalse(out.text.contains("本机关了"))
        }
    }

    @Test fun aSourceRevokedByTheLocalClickCannotRemainInCollectionOutput() {
        for (runtime in listOf(false, true)) Fixture().use { f ->
            f.driver.nodes = listPage()
            f.collectSources = setOf("earlier.app", "sample.app")
            f.afterTap = { f.driver.nodes = page(); f.policies = f.policies.copy(denyPackages = listOf("earlier.app")) }
            val out = if (runtime) {
                f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表"), "expect" to exists("Ready")))
                checkNotNull(f.last)
            } else {
                f.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                f.call(PhoneToolCatalog.COLLECT, mapOf("screen" to checkNotNull(f.driver.latest).snapshot.id, "list" to 1))
            }
            assertTrue(out.text, out.isError)
            assertEquals(listOf("Skip"), f.tapped)
            assertFalse(out.text.contains("row one"))
            assertNull(out.nativePlanResult!!.steps.single().output)
        }
    }

    @Test fun explicitReadAndWaitConditionsCanDismissBeforeReturning() {
        for (action in listOf("read", "wait")) Fixture().use { f ->
            f.driver.nodes = popup()
            val step = if (action == "read") mapOf("do" to action, "expect" to exists("Ready"))
                else mapOf("do" to action, "until" to exists("Ready"))
            val result = f.run(step)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("Skip"), f.tapped)
            assertEquals(action, result.steps.single().action)
            assertEquals(listOf(closedSkip(0)), result.steps.single().localActions)
        }
    }

    @Test fun candidatesAfterLocalDismissalKeepTheirPrivateSourcesWhenTheirFrameIsNotReturned() {
        for (action in listOf("read", "wait", "tap")) for (denied in listOf("sample.app", "overlay.app", null)) Fixture().use { f ->
            f.driver.packageName = "final.app"
            f.dismissalPackage = "final.app"
            f.driver.nodes = if (action == "tap") listOf(button("Continue")) else popup()
            f.afterTap = { label ->
                if (label == "Skip") {
                    f.driver.packageName = "sample.app"
                    f.driver.additionalReadPackages = setOf("overlay.app")
                    f.driver.nodes = listOf(button("private-candidate"), button("private-candidate", 80))
                } else f.driver.nodes = popup()
            }
            f.driver.afterActionSettled = { label ->
                if (label == "Skip") {
                    val scope = checkNotNull(f.driver.waiting.current())
                    assertEquals(WaitedFor.EXPECT, scope.waitedFor)
                    assertEquals(2, scope.candidates.size)
                    assertEquals(setOf("sample.app", "overlay.app"), f.driver.latest!!.snapshot.readPackages)
                    // The condition has already retained candidates, but the action's screen
                    // attachment can be absent. Only the prior final.app screen remains public.
                    f.driver.discardActionScreen = true
                    f.policies = f.policies.copy(denyPackages = listOfNotNull(denied))
                }
            }
            val condition = mapOf("text_equals" to mapOf(
                "on" to mapOf("text" to "private-candidate"), "text" to "anything"))
            val step = when (action) {
                "wait" -> mapOf("do" to action, "until" to condition)
                "tap" -> tap(condition)
                else -> mapOf("do" to action, "expect" to condition)
            }
            val result = f.run(step)
            val out = checkNotNull(f.last)
            assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
            assertEquals(if (action == "tap") listOf("Continue", "Skip") else listOf("Skip"), f.tapped)
            assertEquals("sample.app", f.driver.latest!!.snapshot.packageName)
            assertTrue(checkNotNull(result.screen).contains("Skip"))
            assertFalse(checkNotNull(result.screen).contains("private-candidate"))
            assertEquals(if (denied == null) 2 else 0, result.candidates.size)
            assertEquals(denied == null, out.text.contains("private-candidate"))
            val local = result.steps.single().localActions.single()
            assertEquals("Skip", local.label)
            assertEquals(PlanOutcome.AMBIGUOUS, local.outcome)
            assertNull(local.closed)
        }
    }

    @Test fun sourceRevocationDuringDismissalStopsBeforeTheNextOriginalStep() {
        Fixture().use { f ->
            f.driver.nodes = listPage()
            f.collectSources = setOf("earlier.app", "sample.app")
            f.afterTap = {
                f.driver.nodes = listOf(button("Next"))
                f.policies = f.policies.copy(denyPackages = listOf("earlier.app"))
            }
            val out = f.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(
                mapOf("do" to "collect", "on" to mapOf("role" to "列表")),
                mapOf("do" to "tap", "on" to mapOf("text" to "Next")))))
            assertTrue(out.isError)
            assertEquals(listOf("Skip"), f.tapped)
            assertEquals(PlanOutcome.DENIED, out.nativePlanResult!!.outcome)
            assertEquals(1, out.nativePlanResult!!.stoppedAt)
            assertEquals(1, out.nativePlanResult!!.steps.size)
            assertNull(out.nativePlanResult!!.steps.single().output)
        }
    }

    @Test fun aDisabledPromptWaitsForItsEnableEventBeforeTheAuxiliaryClick() {
        Fixture().use { f ->
            f.afterTap = { label ->
                if (label == "Continue") {
                    f.driver.nodes = listOf(button("Skip", viewId = "sample.app:id/skip", enabled = false))
                    f.clock.after(80) { f.driver.nodes = popup() }
                } else {
                    assertEquals(1080L, f.clock.nowMs())
                    f.driver.nodes = page()
                }
            }
            val result = f.run(tap(timeoutMs = 200))
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("Continue", "Skip"), f.tapped)
            assertEquals(80L, result.steps.single().waitMs)
        }
    }
}
