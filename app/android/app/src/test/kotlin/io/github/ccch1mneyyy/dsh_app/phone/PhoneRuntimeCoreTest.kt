package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.ModelStep
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.ScriptedPhoneModel
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundDispatchObservation
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundDispatchTarget
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundTargetMatch
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundRuntime
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundTree
import io.github.ccch1mneyyy.dsh_app.phone.background.Element as BackgroundElement
import io.github.ccch1mneyyy.dsh_app.phone.background.Region as BackgroundRegion
import io.github.ccch1mneyyy.dsh_app.phone.background.Proto
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRuns
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillScriptCompiler
import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Test

/** Actual Core, policy and observation ownership; only device services use fixtures. */
class PhoneRuntimeCoreTest {
    private val bounds = Box(0, 0, 400, 800)
    private class NativeFixture(val issuer: PhoneDriver, val frame: RuntimeFrame,
                                val nodes: List<IndexedElement>, val allowed: () -> Boolean) : NativeReference {
        override val screenId get() = frame.snapshot.id
    }
    private fun button(text: String, y: Int = 10, viewId: String? = null, ref: Int = y) = UiNode(ref = ref, className = "android.widget.Button",
        text = text, clickable = true, viewId = viewId, bounds = Box(0, y, 300, y + 40))
    private fun input(text: String = "old", secret: Boolean = false, focused: Boolean = true,
        hint: String = if (secret) "密码" else "搜索", desc: String? = null, offset: Int = 0,
        viewId: String? = "sample.app:id/query") = UiNode(
        ref = 90 + offset, className = "android.widget.EditText", text = text, hint = hint, desc = desc,
        editable = true, focused = focused, password = secret, viewId = viewId,
        bounds = Box(0, 100 + offset * 100, 300, 140 + offset * 100))

    private inner class Fixture(managedTasks: PhoneTasks? = null) : AutoCloseable {
        val time = AtomicLong(1000)
        val tasks = managedTasks ?: PhoneTasks(clock = time::get)
        val worker = SerialWorker("runtime-core-test", time::get) { false }
        val ledger = PhoneTaskObservations(tasks)
        val actions = mutableListOf<PhoneAction>()
        val prompts = mutableListOf<ConfirmRequest>()
        var locked = false
        var enabled = true
        var policies = PhonePolicies()
        var policyReadCountdown: Int? = null
        var policyReadDeniedPackages = listOf("sample.app")
        var answer: (ConfirmRequest) -> Decision = {
            if (it.appPackages.isNotEmpty()) Decision.ALLOW_APP_FOR_TASK else Decision.ALLOW_ONCE
        }
        var afterAction: (PhoneAction) -> Unit = {}
        var afterRuntimeFrame: () -> Unit = {}
        var afterLaunch: () -> Unit = {}
        var afterAwaitSettled: () -> Unit = {}
        var beforeObserve: () -> Unit = {}
        var launchCount = 0
        var unknownLaunch = false
        var installedApps = listOf(AppEntry("Sample", PhoneAppIdentity("sample.app", 10123)))
        var skillPlan: (String, Map<String, Any?>) -> Either<String, PhonePlan> = { _, _ -> Either.Left("skill has no script") }
        var repairTarget: PlanAction.Tap? = null
        var recordPlan: (PhoneTasks.Owner, PhonePlan, PhonePlanResult, Int?, Int?) -> Unit = { _, _, _, _, _ -> }
        var lastOutput: ToolOutput? = null
        val recordedRuns = mutableListOf<PhonePlanResult>()
        val main = Driver(PhoneScreen.MAIN)
        val background = Driver(PhoneScreen.BACKGROUND)
        inner class Driver(override val screen: PhoneScreen) : PhoneDriver {
            var nodes = listOf(button("继续"))
            var otherWindow: UiWindow? = null
            var onlyOtherWindow = false
            var packageName = "sample.app"
            var available = true
            var reads = 0
            var observeCalls = 0
            val observeDetails = mutableListOf<Boolean>()
            var completeRead = true
            var targetCompleteRead: Boolean? = null
            var settleTimedOut = false
            var baselineCalls = 0
            var afterBaseline: () -> Unit = {}
            var counter = 0
            var reportReadCounters = true
            var secureRead = false
            var hiddenRead = false
            var exposeRuntimeFrame = true
            val observationCounters = mutableListOf<Pair<Long?, Long?>>()
            var latest: RuntimeFrame? = null
            var keepRecentRuntime = false
            var previousRuntime: RuntimeFrame? = null
            private var returnedRuntime: RuntimeFrame? = null
            var nativeCommitAvailable = true
            private val nativeFrames = mutableMapOf<String, Pair<RuntimeFrame, List<IndexedElement>>>()
            val nativeSelections = mutableListOf<String>()
            val issuedReferences = mutableListOf<NativeFixture>()
            override fun nativeReference(screenId: String, allowed: () -> Boolean): NativeReference? {
                if (!allowed() || returnedRuntime?.snapshot?.id != screenId && previousRuntime?.snapshot?.id != screenId) return null
                val native = nativeFrames[screenId] ?: return null
                return NativeFixture(this, native.first, native.second, allowed).also(issuedReferences::add)
            }
            var collectStop: RuntimeStop? = null
            var collectRejection: CollectRejection? = null
            var collectReason = "end"
            var collectDeadlineReached = false
            var collectScreen = true
            var secureCollect = false
            var hiddenCollect = false
            var collectPackage: String? = null
            var collectSources: Set<String> = emptySet()
            var collectItems = listOf("row one", "row two")
            val collectRequests = mutableListOf<Triple<Int, Int, String?>>()
            var additionalReadPackages: Set<String> = emptySet()
            var beforeCollectScreen: () -> Unit = {}
            var afterCollect: () -> Unit = {}
            var resolvedTarget: (TargetInfo) -> TargetInfo = { it }
            var targetRefusal: (() -> ActionResult?)? = null
            var actionOk = true
            var actionReceipt: ActionResult? = null
            var actionMessage: String? = null
            var actionReadPackages: Set<String>? = null
            var settleDurationMs: Long? = null
            var dispatchCapture: (() -> RuntimeFrame?)? = { latest }
            var beforeAction: ((PhoneAction, RuntimeWait?) -> Unit)? = null
            var beforeInputRefusal: ActionResult? = null
            var afterNativeMissing: () -> Unit = {}
            var reportDispatchObservation = true
            var afterAcknowledgement: ((RuntimeWait?) -> Unit)? = null
            var localOcr: LocalOcrVisual.Output? = null
            var nativeVisualScope: VisualScope? = null
            var digestActionScreens = false
            var actionScreenSuffix: (String) -> String = { "" }
            val waiting = RuntimeDriverWait()
            val settleTimeouts = mutableListOf<Long?>()
            override fun availability() = Availability(available, "driver unavailable")
            override fun foregroundPackage() = packageName
            override fun visualScope(screenId: String) = nativeVisualScope.takeIf { latest?.snapshot?.id == screenId }
            override fun coordinateTarget(action: PhoneAction.TapXY): VisualTarget? = visualScope(action.screenId)?.let {
                VisualTarget(it, TargetInfo(action.screenId, 1, "按钮", "Continue", packageName, "Sample", false, false, false))
            }
            private fun capture(id: String): RuntimeFrame {
                reads++
                time.addAndGet(2)
                val root = UiNode(bounds = bounds, children = nodes)
                fun visits(node: UiNode): Long = 1 + node.children.sumOf(::visits)
                val count = visits(root)
                if (reportReadCounters) waiting.current()?.recordNodes(count)
                val windows = listOfNotNull(UiWindow(1, WindowKind.APP, packageName, null, bounds, root).takeUnless { onlyOtherWindow }, otherWindow)
                val native = ScreenFormat.format(ScreenInput(id, "Sample", packageName, 400, 800, false,
                    windows, captureComplete = completeRead && (targetCompleteRead ?: completeRead)))
                val ocr = localOcr?.numbered((native.elements.maxOfOrNull { it.id } ?: 0) + 1, 1, packageName)
                val formatted = ocr?.appendTo(native) ?: native
                val snapshot = ScreenSnapshot(id, formatted.text, "Sample", packageName,
                    secure = secureRead, hidden = hiddenRead, readPackages = setOfNotNull(packageName, otherWindow?.packageName) + additionalReadPackages)
                val frame = RuntimeFrame(snapshot, formatted, formatted.elements.map { it.observationKey }, completeRead,
                    hasSecretFields = formatted.elements.any { it.password || it.secret }, treeNodeVisits = count,
                    targetComplete = targetCompleteRead ?: completeRead)
                nativeFrames[id] = frame.copy(snapshot = snapshot.copy(text = native.text), formatted = native,
                    observationKeys = native.elements.map { it.observationKey }) to ScreenFormat.index(windows)
                return frame
            }
            override fun commitReturnedObservation(screenId: String): Boolean {
                if (!nativeCommitAvailable || latest?.snapshot?.id != screenId || latest?.snapshot?.hidden == true) return false
                if (returnedRuntime?.snapshot?.id != screenId) {
                    previousRuntime = returnedRuntime.takeIf { keepRecentRuntime }
                    returnedRuntime = nativeFrames[screenId]?.first
                }
                return true
            }
            private fun publish(): ScreenSnapshot {
                latest = capture("${screen.prefix}${++counter}")
                return latest!!.snapshot
            }
            override fun runtimeBaseline(): RuntimeFrame? {
                val frame = if (available) capture("${screen.prefix}0") else null
                baselineCalls++
                afterBaseline()
                return frame
            }
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                observeCalls++
                observeDetails += detail
                beforeObserve()
                return if (available) publish() else ScreenSnapshot("${screen.prefix}0", "screen unavailable", null, null)
            }
            override fun runtimeFrame(screenId: String): RuntimeFrame? {
                if (!exposeRuntimeFrame) return null
                val supplied = waiting.current()?.request?.nativeReference
                val frame = if (supplied?.screenId == screenId) (supplied as? NativeFixture)
                    ?.takeIf { it.issuer === this && it.allowed() }?.frame
                else latest?.takeIf { it.snapshot.id == screenId }
                    ?: returnedRuntime?.takeIf { it.snapshot.id == screenId }
                    ?: previousRuntime?.takeIf { it.snapshot.id == screenId }
                return frame?.also { afterRuntimeFrame() }
            }
            override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T) = waiting.within(wait) {
                if (reportReadCounters) waiting.current()!!.apply { recordEvents(0); recordNodes(0) }
                block()
            }.also { observationCounters += it.waitEventCount to it.treeNodeVisits }
            private fun settle(scope: RuntimeDriverWait.Scope) {
                settleTimeouts += scope.request.timeoutMs
                val limit = scope.limit(if (settleDurationMs == null) 7L else RuntimeDriverWait.DEFAULT_CONDITION_MS)
                val ms = minOf(settleDurationMs ?: 7L, limit)
                time.addAndGet(ms)
                scope.recordEvents(2)
                val check = scope.request.condition?.invoke(checkNotNull(latest))
                if (settleDurationMs != null && check == ConditionCheck.Pending && ms < limit &&
                    scope.request.onLocalAction?.invoke(checkNotNull(latest)) == true) {
                    scope.record(ms, WaitedFor.NONE)
                    scope.recordLocalActionYield()
                    return
                }
                when (check) {
                    null -> scope.record(ms, if (settleTimedOut) WaitedFor.TIMEOUT else WaitedFor.STABLE)
                    ConditionCheck.Met -> scope.record(ms, WaitedFor.EXPECT)
                    ConditionCheck.Pending -> scope.record(ms, WaitedFor.TIMEOUT)
                    is ConditionCheck.Ambiguous -> scope.record(ms, WaitedFor.EXPECT, check.candidates)
                }
            }
            override fun awaitRuntime(wait: RuntimeWait): RuntimeDispatch {
                fun await(): RuntimeDispatch {
                    val scope = checkNotNull(waiting.current())
                    val beforeWait = scope.waitMs
                    val beforeEvents = scope.waitEventCount ?: 0
                    val beforeNodes = scope.treeNodeVisits ?: 0
                    publish()
                    settle(scope)
                    afterAwaitSettled()
                    if (!available) return RuntimeDispatch(PlanOutcome.STOPPED, message = "driver unavailable")
                    return RuntimeDispatch(frame = latest, waitMs = scope.waitMs - beforeWait,
                        waitedFor = scope.waitedFor, candidates = scope.candidates,
                        waitEventCount = (scope.waitEventCount ?: 0) - beforeEvents,
                        treeNodeVisits = (scope.treeNodeVisits ?: 0) - beforeNodes)
                }
                return if (waiting.current() == null) withRuntimeWait(wait, ::await).value else await()
            }
            override fun target(screenId: String, elementId: Int): TargetInfo? =
                (resolveTarget(screenId, elementId) as? Either.Right)?.value

            private fun findTarget(screenId: String, elementId: Int): TargetInfo? {
                val frame = runtimeFrame(screenId) ?: return null
                val el = frame.formatted.element(elementId) ?: return null
                return resolvedTarget(TargetInfo(screenId, el.id, el.role, el.ocrText ?: el.label, packageName, "Sample",
                    el.password, el.secret, el.editable, el.viewId, el.label.takeIf { el.editable && it.isNotBlank() }, el.coordinate))
            }
            private fun nativeSelection(reference: NativeFixture, elementId: Int): Pair<RuntimeFrame, DispatchTargetMatch.Result<IndexedElement>> {
                val fresh = capture("${screen.prefix}${counter + 1}")
                val original = reference.frame.formatted.element(elementId)
                val current = checkNotNull(nativeFrames[fresh.snapshot.id]).second
                val matched = if (original == null || !reference.allowed()) DispatchTargetMatch.Result.Missing else
                    DispatchTargetMatch.resolve(original.dispatchIdentity, original.bounds, current,
                        reference.nodes.count { it.element.dispatchIdentity == original.dispatchIdentity },
                        reference.frame.complete && reference.frame.targetComplete,
                        fresh.complete && fresh.targetComplete, { it.element.dispatchIdentity }, { it.bounds },
                        { it.fingerprint == original.fingerprint }).also {
                            if (it == DispatchTargetMatch.Result.Missing) {
                                waiting.current()?.request?.onNativeTargetMissing?.invoke()
                                afterNativeMissing()
                            }
                        }
                return fresh to matched
            }
            private fun nativeRefusal(fresh: RuntimeFrame, result: DispatchTargetMatch.Result<*>): ActionResult {
                counter++
                latest = fresh
                return ActionResult(false, DispatchTargetMatch.refusal(result, "target"), fresh.snapshot,
                    targetMatchRefused = true, targetMatchAmbiguous = result is DispatchTargetMatch.Result.Ambiguous)
            }
            private fun nativeInfo(screenId: String, id: Int, element: ScreenElement) = resolvedTarget(TargetInfo(
                screenId, id, element.role, element.label, element.packageName, "Sample",
                element.password, element.secret, element.editable, element.viewId,
                element.label.takeIf { element.editable && it.isNotBlank() }))
            override fun resolveTarget(screenId: String, elementId: Int): Either<ActionResult, TargetInfo> {
                targetRefusal?.invoke()?.let { return Either.Left(it) }
                val reference = waiting.current()?.request?.nativeReference as? NativeFixture
                    ?: return findTarget(screenId, elementId)?.let { Either.Right(it) }
                        ?: Either.Left(ActionResult(false, "", staleSnapshot = true))
                val (fresh, matched) = nativeSelection(reference, elementId)
                return when (matched) {
                    is DispatchTargetMatch.Result.Found -> Either.Right(nativeInfo(screenId, elementId, matched.target.element))
                    else -> Either.Left(nativeRefusal(fresh, matched))
                }
            }
            override fun perform(action: PhoneAction): ActionResult {
                beforeAction?.invoke(action, waiting.current()?.request)
                beforeInputRefusal?.let { return it }
                val previous = latest
                val request = waiting.current()?.request
                val reference = request?.nativeReference as? NativeFixture
                val id = when (action) {
                    is PhoneAction.Tap -> action.elementId
                    is PhoneAction.Type -> action.elementId
                    is PhoneAction.Scroll -> action.elementId
                    else -> null
                }
                var nativeCapture: RuntimeFrame? = null
                var selectedFingerprint: String? = null
                if (request?.nativeReference != null && id != null) {
                    if (reference == null || reference.issuer !== this || reference.screenId != action.screenId)
                        return ActionResult(false, "reference not issued for screen")
                    val (fresh, matched) = nativeSelection(reference, id)
                    val found = (matched as? DispatchTargetMatch.Result.Found)?.target
                        ?: return nativeRefusal(fresh, matched)
                    nativeCapture = fresh
                    val shown = fresh.formatted.elements.singleOrNull { it.ref == found.ref && it.windowId == found.windowId }
                    val canonical = shown?.takeIf { fresh.complete && fresh.targetComplete && fresh.formatted.hidden == 0 }?.let {
                        PhoneSelector.resolve(PlanSelector.Id(fresh.snapshot.id, it.id), fresh.formatted, fresh.snapshot.id)
                            as? SelectorResolution.Found
                    }
                    val actual = nativeInfo(action.screenId, shown?.id ?: id, found.element).copy(
                        selectorResolved = canonical?.resolved, selectorResolvedRecordable = canonical?.recordable,
                        selectorReadPackages = fresh.snapshot.readPackages)
                    if (request.onDispatchTarget?.invoke(actual) == DispatchTargetAdmission.REFUSE)
                        return ActionResult(false, "not admitted", fresh.snapshot)
                    request.onDispatchTargetObserved?.invoke(actual)
                    if (!reference.allowed()) return ActionResult(false, "reference revoked")
                    selectedFingerprint = found.fingerprint
                }
                // Model the native action's existing capture independently of the diagnostic consumer.
                val observed = nativeCapture ?: dispatchCapture?.invoke()
                waiting.current()?.request?.onExistingDispatchCapture?.invoke(observed)
                if (reportDispatchObservation) waiting.current()?.request?.onDispatchObservation?.invoke(observed)
                waiting.current()?.request?.onBeforeDispatch?.let { it(runtimeBaseline()) }
                if (selectedFingerprint != null) {
                    if (!checkNotNull(reference).allowed()) return ActionResult(false, "reference revoked")
                    nativeSelections += selectedFingerprint
                }
                actions += action
                time.addAndGet(5)
                afterAcknowledgement?.invoke(waiting.current()?.request)
                afterAction(action)
                actionReceipt?.let { return it }
                val captured = publish()
                val text = if (!digestActionScreens || waiting.current()?.request?.fullResultScreen == true) captured.text
                    else ScreenDigest.text(previous?.snapshot?.id, previous?.formatted, captured.id, checkNotNull(latest).formatted)
                val snapshot = captured.copy(text = text + actionScreenSuffix(captured.id))
                waiting.current()?.let(::settle)
                return ActionResult(actionOk, actionMessage ?: "${action.javaClass.simpleName} done", snapshot)
            }
            override fun perform(action: PhoneAction, allowed: () -> Boolean,
                                 coordinateAdmission: ((() -> Boolean) -> Boolean)?): ActionResult {
                val admitted = if (action is PhoneAction.TapXY) coordinateAdmission?.invoke { true } ?: allowed() else allowed()
                return if (admitted) perform(action) else ActionResult(false, "not admitted")
            }
            override fun perform(action: PhoneAction, allowed: () -> Boolean,
                                 coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                                 actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult {
                // Model sources reported by the native action's existing capture.
                actionReadPackages?.let { if (!actionSourcesAllowed(it)) return ActionResult(false, "sources refused") }
                return perform(action, allowed, coordinateAdmission)
            }
            override fun open(target: PhoneAppIdentity): ActionResult {
                waiting.current()?.request?.onBeforeDispatch?.let { it(runtimeBaseline()) }
                launchCount++
                packageName = target.packageName
                val snapshot = publish()
                waiting.current()?.let(::settle)
                return ActionResult(true, "opened", snapshot, backgroundOpenConfirmed = true)
            }
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult {
                val supplied = waiting.current()?.request?.nativeReference
                val reference = supplied as? NativeFixture
                if (supplied != null && (reference == null || reference.issuer !== this || reference.screenId != screenId))
                    return CollectResult(emptyList(), 0, "reference not issued for screen", null,
                        rejection = CollectRejection.INVALID_TARGET)
                collectRequests += Triple(listElementId, maxPages, until)
                val items = collectItems
                val deadlineReached = collectDeadlineReached
                collectStop?.let { waiting.current()?.recordStop(it) }
                collectPackage?.let { packageName = it }
                beforeCollectScreen()
                val snapshot = publish().copy(secure = secureCollect, hidden = hiddenCollect)
                if (reference != null) {
                    val original = reference.frame.formatted.element(listElementId)
                    val current = checkNotNull(nativeFrames[snapshot.id]).second
                    val matched = if (original == null || !reference.allowed()) DispatchTargetMatch.Result.Missing else
                        DispatchTargetMatch.resolve(original.dispatchIdentity, original.bounds, current,
                            reference.nodes.count { it.element.dispatchIdentity == original.dispatchIdentity },
                            reference.frame.complete && reference.frame.targetComplete,
                            latest!!.complete && latest!!.targetComplete, { it.element.dispatchIdentity }, { it.bounds },
                            { it.fingerprint == original.fingerprint }).also {
                                if (it == DispatchTargetMatch.Result.Missing) {
                                    waiting.current()?.request?.onNativeTargetMissing?.invoke()
                                    afterNativeMissing()
                                }
                            }
                    val found = (matched as? DispatchTargetMatch.Result.Found)?.target
                        ?: return CollectResult(emptyList(), 0, DispatchTargetMatch.refusal(matched, "list"), snapshot,
                            rejection = if (matched is DispatchTargetMatch.Result.Ambiguous)
                                CollectRejection.TARGET_AMBIGUOUS else CollectRejection.TARGET_NOT_FOUND)
                    val shown = latest!!.formatted.elements.singleOrNull { it.ref == found.ref && it.windowId == found.windowId }
                    val canonical = shown?.takeIf { latest!!.complete && latest!!.targetComplete && latest!!.formatted.hidden == 0 }?.let {
                        PhoneSelector.resolve(PlanSelector.Id(snapshot.id, it.id), latest!!.formatted, snapshot.id) as? SelectorResolution.Found
                    }
                    waiting.current()?.request?.onDispatchTargetObserved?.invoke(nativeInfo(screenId,
                        shown?.id ?: listElementId, found.element).copy(selectorResolved = canonical?.resolved,
                        selectorResolvedRecordable = canonical?.recordable, selectorReadPackages = snapshot.readPackages))
                }
                afterCollect()
                return CollectResult(items, 1, collectReason, snapshot.takeIf { collectScreen },
                    readPackages = collectSources, rejection = collectRejection, deadlineReached = deadlineReached)
            }
        }
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = enabled
            override fun policies(): PhonePolicies {
                policyReadCountdown?.let { n ->
                    policyReadCountdown = n - 1
                    if (n <= 1) policies = policies.copy(denyPackages = policyReadDeniedPackages)
                }
                return policies
            }
            override fun isLocked() = locked
            override fun nowMs() = time.get()
            override fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner): Either<String, PhonePlan> {
                check(tasks.isCurrent(owner))
                return skillPlan(name, params)
            }
            override fun skillRepairTarget(owner: PhoneTasks.Owner) = repairTarget
            override fun recordPlanRun(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult,
                                       traceStart: Int?, traceEnd: Int?) {
                recordedRuns += result
                recordPlan(owner, plan, result, traceStart, traceEnd)
            }
            override fun driver(screen: PhoneScreen) = if (screen == PhoneScreen.MAIN) main else background
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) = ledger.bind(driver(screen), owner)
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
                override fun apps() = installedApps
                override fun isInstalled(pkg: String) = true
                override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = Either.Right(
                    TestSystemLaunch(if (unknownLaunch) SystemTarget.Unknown else SystemTarget.Known(app), packageName = app.packageName))
                override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("unused")
                override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("unused")
                override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult {
                    check(dispatch.commitStart())
                    launchCount++
                    (plan.target as? SystemTarget.Known)?.app?.let { main.packageName = it.packageName }
                    afterLaunch()
                    return SysResult(true, "opened", plan.target)
                }
                override fun notify(title: String, text: String) = error("unused")
                override fun clipboardSet(text: String) = error("unused")
                override fun clipboardGet() = error("unused")
            }
        }, tasks, ActionLog(), worker)
        fun run(vararg steps: Map<String, Any?>): Map<*, *> = runOn(PhoneScreen.MAIN, *steps)
        fun runOn(screen: PhoneScreen, vararg steps: Map<String, Any?>): Map<*, *> = core.call(PhoneToolCatalog.RUN,
            mapOf("screen" to screen.name.lowercase(), "steps" to steps.toList()))
            .also { lastOutput = it }.nativePlanResult!!.toJson()
        override fun close() = worker.shutdown()
    }

    private fun tap(text: String, vararg extra: Pair<String, Any?>) = mapOf("do" to "tap", "on" to mapOf("text" to text)) + extra
    private fun steps(result: Map<*, *>) = (result["steps"] as List<*>).map { it as Map<*, *> }

    @Test fun refusedOrClosedProbeDoesNotReserveAnUnusedRunSlot() {
        for (stage in listOf("reserved", "beforeAdmission", "afterAdmission")) Fixture().use { legacy ->
            val registryTasks = mutableListOf<Fixture>()
            val sessions = PhoneTaskSessions(legacy.time::get, legacy.time::incrementAndGet,
                { tasks, _ -> Fixture(tasks).also { registryTasks += it }.core }, legacy.tasks, legacy.core, maxRuns = 1)
            val lock = Any()
            val entered = java.util.concurrent.CountDownLatch(1)
            val release = java.util.concurrent.CountDownLatch(1)
            val server = McpServer(emptyList(), { _, _, _ -> error("managed call expected") })
            val probe = PhoneProbeRun(sessions, server, lock, { true }, { work, deliver ->
                if (stage == "afterAdmission") {
                    entered.countDown()
                    check(release.await(5, java.util.concurrent.TimeUnit.SECONDS))
                }
                checkNotNull(work.run()).let(deliver)
            }, sessions::settleEnd)
            val screen = PhoneProbeCommand.from("screen", { null }, { null }, { false })
            val result = java.util.concurrent.atomic.AtomicReference<Result<PhoneProbeReply>?>()
            val thread = Thread { result.set(runCatching { probe.call(screen) }) }
            try {
                when (stage) {
                    "reserved" -> {
                        val lease = checkNotNull(sessions.tryReserveSelfCheck())
                        try {
                            assertTrue(probe.call(screen).error)
                            assertTrue(probe.close())
                        } finally { sessions.releaseSelfCheck(lease) }
                    }
                    "beforeAdmission" -> {
                        synchronized(lock) {
                            thread.start()
                            val limit = System.nanoTime() + java.util.concurrent.TimeUnit.SECONDS.toNanos(5)
                            while (thread.state != Thread.State.BLOCKED && System.nanoTime() < limit) Thread.yield()
                            assertEquals(Thread.State.BLOCKED, thread.state)
                            assertTrue(probe.close())
                        }
                        thread.join(5_000)
                        assertTrue(checkNotNull(result.get()).isFailure)
                    }
                    "afterAdmission" -> {
                        thread.start()
                        assertTrue(entered.await(5, java.util.concurrent.TimeUnit.SECONDS))
                        assertTrue(probe.close())
                        release.countDown()
                        thread.join(5_000)
                        assertTrue(checkNotNull(result.get()).getOrThrow().error)
                    }
                }
                assertEquals(stage, 0, registryTasks.sumOf { it.main.observeCalls })
                assertEquals(stage, 0, registryTasks.sumOf { it.actions.size })
                val other = sessions.admit(PhoneCaller("other", "normal", "call", 1))
                val normal = sessions.run(other, PhoneToolCatalog.SCREEN, mapOf("image" to false))
                assertEquals(stage, stage == "afterAdmission", normal.isError)
                assertEquals(stage, if (stage == "afterAdmission") 0 else 1, registryTasks.sumOf { it.main.observeCalls })
            } finally {
                release.countDown()
                thread.join(5_000)
                probe.close()
                registryTasks.forEach { it.close() }
            }
        }
    }

    @Test fun managedProbeUsesNormalOwnershipSourceChecksAndConfirmation() {
        Fixture().use { legacy ->
            lateinit var f: Fixture
            val sessions = PhoneTaskSessions(legacy.time::get, legacy.time::incrementAndGet,
                { tasks, _ -> Fixture(tasks).also { f = it; it.main.keepRecentRuntime = true }.core }, legacy.tasks, legacy.core)
            val server = McpServer(emptyList(), { _, _, _ -> error("use managed admission") })
            fun command(name: String, vararg values: Pair<String, Any>) = values.toMap().let { fields ->
                PhoneProbeCommand.from(name, { fields[it] as? String }, { fields[it] as? Int }, { fields[it] == true })
            }
            fun binding() = PhoneProbeRun(sessions, server, Any(), { true },
                { work, deliver -> checkNotNull(work.run()).let(deliver) }, sessions::settleEnd)
            val first = binding()
            try {
                val screen = first.call(command("screen"))
                val sid = checkNotNull(screen.facts).id
                assertTrue(screen.body("screen").startsWith("id=$sid pkg=sample.app "))
                val initialReads = f.main.observeCalls
                assertTrue(first.target(sid, 1)?.contains("继续") == true)
                assertNull(first.target(sid, 999))
                assertEquals(initialReads, f.main.observeCalls)
                val denied = command("tap", "sid" to sid, "id" to 1)
                f.answer = { Decision.DENY }
                assertTrue(first.call(denied).error)
                assertTrue(f.prompts.isNotEmpty())
                assertTrue(f.actions.isEmpty())
                val newScreen = first.call(command("screen"))
                val fresh = checkNotNull(newScreen.facts).id
                f.answer = { Decision.ALLOW_ONCE }
                assertFalse(first.call(command("tap", "sid" to fresh, "id" to 1)).error)
                assertEquals(1, f.actions.filterIsInstance<PhoneAction.Tap>().size)
                val previous = checkNotNull(first.call(command("screen")).facts).id
                val visible = checkNotNull(first.call(command("screen")).facts).id
                assertTrue(first.target(previous, 1)?.contains("继续") == true)
                assertNull(first.target(fresh, 1))
                f.policies = f.policies.copy(denyPackages = listOf(f.main.packageName))
                assertNull(first.target(visible, 1))
                val refusal = first.call(command("screen"))
                assertTrue(refusal.error)
                assertNull(refusal.facts)
                assertNull(refusal.image)
                f.policies = PhonePolicies()
                val current = checkNotNull(first.call(command("screen")).facts).id
                f.tasks.stop("stopped")
                assertNull(first.target(current, 1))
                assertTrue(first.call(command("tap", "sid" to current, "id" to 1)).error)
                assertEquals(1, f.actions.filterIsInstance<PhoneAction.Tap>().size)
                assertTrue(first.close())
                val next = binding()
                assertNull(next.target(current, 1))
                assertFalse(next.close())
            } finally {
                first.close()
                f.close()
            }
        }
    }

    @Test fun ordinaryMcpAndProbeDeliverTheSameSelectedTextAcrossRevocationAndStop() {
        for (route in listOf("mcp", "probe")) for (change in listOf("source", "stop"))
            for (stage in listOf("beforeRead", "encoded", "selected")) Fixture().use { base ->
                lateinit var f: Fixture
                fun alter() {
                    if (change == "source") f.policies = f.policies.copy(denyPackages = listOf(f.main.packageName))
                    else f.tasks.stop("stopped")
                }
                val sessions = PhoneTaskSessions(base.time::get, base.time::incrementAndGet, { tasks, _ ->
                    Fixture(tasks).also {
                        f = it
                        it.main.keepRecentRuntime = true
                        it.main.nodes = listOf(button("ProbeFixtureValue"))
                        if (stage == "beforeRead") it.beforeObserve = ::alter
                    }.core
                }, base.tasks, base.core)
                val caller = PhoneCaller("fixture-session", "fixture-run", "call", 1)
                val server = McpServer(emptyList(), { _, _, _ -> error("use fixture admission") })
                val call = McpServer.Dispatch.Call(1, "screen", mapOf("image" to false), caller, server)
                val dir = java.nio.file.Files.createTempDirectory("probe-selection").toFile()
                val case = "$route/$change/$stage"
                try {
                    val work = if (route == "probe") sessions.nativeToolWork(call) { _, _ -> if (stage == "encoded") alter() }
                    else {
                        // The bridge's original prepared call, with an observer immediately after MCP encoding.
                        val a = sessions.admit(caller)
                        val ticket = PhoneReplyCommit()
                        PhoneCallWork({ call.runWithCommit(ticket) { n, args, _ -> sessions.run(a, n, args) }.also {
                            if (stage == "encoded") alter()
                        } }, { sessions.remainingMs(a) }, { call.run { _, _, _ -> sessions.expire(a) } }, ticket)
                    }
                    val selected = checkNotNull(work.run())
                    if (stage == "selected") alter()
                    val text = if (route == "probe") {
                        io.github.ccch1mneyyy.dsh_app.phone.a11y.ProbeReplyFiles(dir).publish(1, "screen", { 2 }, { error("unavailable") }) {
                            val reply = PhoneProbeReply.from(selected)
                            reply.body("screen") to reply.image
                        }
                        java.io.File(dir, "last.txt").readText()
                    } else {
                        val wire = java.io.ByteArrayOutputStream()
                        wire.write((selected + "\n").toByteArray(Charsets.UTF_8))
                        wire.flush()
                        PhoneProbeReply.from(wire.toString("UTF-8").trimEnd()).text
                    }
                    assertEquals(case, stage != "beforeRead", text.contains("ProbeFixtureValue"))
                    assertEquals(case, 0, f.actions.size)
                    assertEquals(case, 1, f.main.observeCalls)
                    println("PROBE_SELECTED $case body=" + text.contains("ProbeFixtureValue") +
                        " reads=" + f.main.observeCalls + " actions=" + f.actions.size)
                } finally {
                    sessions.admitEnd(caller.sessionId, caller.runId)?.let(sessions::settleEnd)
                    dir.deleteRecursively()
                    f.close()
                }
            }
    }

    @Test fun aSearchSelectedAtDispatchStillChecksItsLiveSubmitFact() {
        Fixture().use { f ->
            f.tasks.begin()
            f.tasks.approve("sample.app")
            f.main.nodes = listOf(input(hint = "Comment", desc = "Comment"))
            var completed = 0
            var closed = 0
            f.main.beforeAction = { action, wait ->
                val typing = action as PhoneAction.Type
                assertFalse(typing.requiresSearchSubmit?.invoke() == true)
                val selected = checkNotNull(f.main.target(action.screenId, typing.elementId))
                    .copy(label = "Search", inputLabel = "Search", isSearchField = true)
                assertEquals(DispatchTargetAdmission.ALLOW, checkNotNull(wait?.onDispatchTarget).invoke(selected))
                assertTrue("the newly selected search still needs native revalidation",
                    typing.requiresSearchSubmit?.invoke() == true)
                f.main.actionReceipt = ActionResult(false, "search changed after input", pendingSearchSubmit = object : PendingSearchSubmit {
                    override val target = selected.copy(isSearchField = false)
                    override val inputApplied = true
                    override fun perform(allowed: () -> Boolean): ActionResult {
                        assertTrue(allowed())
                        completed++
                        return ActionResult(true, "submitted existing text")
                    }
                    override fun close() { closed++ }
                })
            }
            f.run(mapOf("do" to "type", "on" to mapOf("role" to "input"), "text" to "coffee", "submit" to true))
            assertFalse(f.lastOutput!!.text, f.lastOutput!!.isError)
            assertEquals(1, f.actions.size)
            assertEquals(1, completed)
            assertEquals(1, closed)
            assertEquals(2, f.prompts.size)
            assertTrue(f.prompts.last().sentence.contains("仅发送 / 提交这些现有文字"))
        }
    }

    @Test fun pendingSubmitKeepsItsActualSelectorThroughConsentAndReadFiltering() {
        val privateScope = "PRIVATE_PENDING_SCOPE"
        val canonical = PlanSelector.Literal(viewId = "actual", role = "input",
            within = PlanSelector.Literal(text = privateScope, role = "list"))
        for (answer in listOf(Decision.ALLOW_ONCE, Decision.DENY))
            for (revoke in listOf(false, true)) Fixture().use { f ->
                f.tasks.begin()
                f.tasks.approve("sample.app")
                val driver = f.background
                driver.nodes = listOf(input(hint = "Search", desc = "Search"))
                driver.resolvedTarget = { it.copy(isSearchField = true) }
                driver.reportDispatchObservation = false
                var completed = 0
                var observed = 0
                var closed = 0
                f.answer = {
                    assertEquals(1, f.actions.size)
                    assertEquals(0, observed)
                    if (revoke) f.policies = f.policies.copy(denyPackages = listOf("capture.app"))
                    answer
                }
                driver.beforeAction = { action, wait ->
                    val typing = action as PhoneAction.Type
                    assertTrue(typing.requiresSearchSubmit?.invoke() == true)
                    val actual = checkNotNull(driver.target(action.screenId, typing.elementId)).copy(
                        isSearchField = false, selectorRecordable = true, selectorResolved = canonical,
                        selectorResolvedRecordable = true, selectorReadPackages = setOf("sample.app", "capture.app"))
                    driver.actionReceipt = ActionResult(false, "search changed after input", pendingSearchSubmit = object : PendingSearchSubmit {
                        override val target = actual
                        override val inputApplied = true
                        override fun perform(allowed: () -> Boolean): ActionResult {
                            assertTrue(allowed())
                            completed++
                            return ActionResult(true, "submitted existing text")
                        }
                        override fun close() {
                            assertEquals(1, f.prompts.size)
                            closed++
                            BackgroundDispatchObservation.attach(encode = { target }, publish = {
                                observed++
                                wait?.onDispatchTargetObserved?.invoke(it)
                            })
                        }
                    })
                }
                f.runOn(PhoneScreen.BACKGROUND, mapOf("do" to "type", "on" to mapOf("role" to "input"),
                    "text" to "coffee", "submit" to true))
                assertNull(PhoneOperatorBridge.output(f.lastOutput!!, "run")["partialInputAcknowledgedOn"])
                val result = checkNotNull(f.lastOutput!!.nativePlanResult)
                assertEquals(if (answer == Decision.ALLOW_ONCE) PlanOutcome.DONE else PlanOutcome.DENIED, result.outcome)
                val step = result.steps.single()
                assertEquals(!revoke, step.targetRecordable)
                assertEquals(if (revoke) null else canonical, step.resolved)
                assertEquals(!revoke, Json.write(result.toJson()).contains(privateScope))
                assertEquals(if (answer == Decision.ALLOW_ONCE) 1 else 0, completed)
                assertEquals(1, observed)
                assertEquals(1, closed)
                assertEquals(1, f.actions.size)
                assertEquals(1, f.prompts.size)
            }
    }

    @Test fun aMissingPostreadKeepsTheRetainedFramesCompletionLimit() {
        for (screen in PhoneScreen.entries) for (complete in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.completeRead = complete
            driver.actionReceipt = ActionResult(true, "key accepted without a postread")
            val result = f.runOn(screen, mapOf("do" to "read"), mapOf("do" to "key", "key" to "back"))
            val plan = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(if (complete) PlanOutcome.DONE else PlanOutcome.STOPPED, plan.outcome)
            assertEquals(if (complete) null else 2, plan.stoppedAt)
            assertEquals(driver.latest!!.snapshot.text, result["screen"])
            assertTrue(plan.steps.all { it.completed })
            assertEquals(1, f.actions.size)
            assertEquals(1, driver.observeCalls)
            assertEquals(1, driver.reads)
            assertEquals(0L, plan.steps.sumOf { it.waitMs ?: 0L })
            assertEquals(!complete, f.lastOutput!!.isError)
            assertEquals(complete, f.lastOutput!!.text.contains("完成 2 步"))
            if (!complete) assertTrue(f.lastOutput!!.text.contains("尚不能确认计划完成"))
        }
    }

    @Test fun aMissingPostreadWithoutARetainedFrameKeepsTheActionReceipt() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.actionReceipt = ActionResult(true, "key accepted without a postread")
            f.runOn(screen, mapOf("do" to "key", "key" to "back"))
            val plan = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, plan.outcome)
            assertTrue(plan.steps.single().completed)
            assertNull(plan.screen)
            assertEquals(1, f.actions.size)
            assertEquals(0, driver.observeCalls)
            assertEquals(0, driver.reads)
            assertFalse(f.lastOutput!!.isError)
        }
    }

    @Test fun partialFinalReceiptsRetainAcknowledgementsWithTheirOriginalReadSources() {
        for (screen in PhoneScreen.entries) for (type in listOf(false, true))
            for (postread in listOf(false, true))
                for (denied in listOf(null, "sample.app", "capture.app", "unrelated.app")) Fixture().use { f ->
                    val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                    val receipt = "Native accepted receipt-only-label with written-value"
                    driver.nodes = if (type) listOf(input()) else listOf(button("Continue"))
                    driver.completeRead = postread
                    driver.actionReadPackages = setOf("capture.app")
                    if (postread) {
                        driver.actionMessage = receipt
                        f.afterAction = { driver.completeRead = false }
                    } else driver.actionReceipt = ActionResult(true, receipt)
                    if (denied != null) {
                        f.policyReadDeniedPackages = listOf(denied)
                        if (postread) f.afterRuntimeFrame = {
                            if (driver.counter == 2) {
                                // Dispatch sees its allowed snapshot; final publication sees the revocation.
                                f.policyReadCountdown = 2
                                f.afterRuntimeFrame = {}
                            }
                        } else f.afterAction = { f.policyReadCountdown = 2 }
                    }
                    val action = if (type) mapOf("do" to "type", "on" to mapOf("role" to "input"),
                        "text" to "written-value") else tap("Continue")
                    f.runOn(screen, action)
                    val output = checkNotNull(f.lastOutput)
                    val result = checkNotNull(output.nativePlanResult)
                    val message = checkNotNull(result.message)
                    val privateInput = PhoneOperatorBridge.output(output, "run")["partialInputAcknowledgedOn"]
                    assertEquals(if (type) screen.name.lowercase() else null, privateInput)
                    assertFalse(result.toJson().containsKey("partialInputAcknowledgedOn"))
                    val label = "$screen type=$type postread=$postread denied=$denied: $message"
                    assertEquals(label, PlanOutcome.STOPPED, result.outcome)
                    assertEquals(1, result.stoppedAt)
                    assertTrue(result.steps.single().completed)
                    assertTrue(label, message.contains("尚不能确认计划完成"))
                    val readable = denied == null || denied == "unrelated.app"
                    assertEquals(label, readable, message.contains(receipt))
                    if (!readable) {
                        assertFalse(label, message.contains("receipt-only-label"))
                        assertFalse(label, message.contains("written-value"))
                        assertTrue(label, message.contains(if (type) "输入操作已获系统确认" else "本步动作已获系统确认"))
                    }
                    if (denied != null) assertEquals(listOf(denied), f.policies.denyPackages)
                    val model = Json.parseStrict(mcpText(output)) as Map<*, *>
                    assertEquals(message, model["message"])
                    assertEquals(1, f.actions.size)
                    assertEquals(1, driver.observeCalls)
                    assertEquals(if (postread) 2 else 1, driver.reads)
                    assertEquals(if (postread) 7L else 0L, result.steps.single().waitMs)
                    assertEquals(if (postread) 16L else 7L, f.time.get() - 1000)
                }
    }

    @Test fun interjectedPartialInputKeepsTheDirectNoticeSeparateFromTheDriverReceipt() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            val notes = listOf("暂停核对", "用户自己的第二段\n引号「原文」")
            driver.nodes = listOf(input())
            driver.completeRead = false
            driver.actionReceipt = ActionResult(true, "driver-private-target and input")
            f.afterAction = { notes.forEach(f.tasks::interject) }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("role" to "input"), "text" to "private-input"))
            val output = checkNotNull(f.lastOutput)
            val plan = checkNotNull(output.nativePlanResult)
            assertEquals(PlanOutcome.STOPPED, plan.outcome)
            assertTrue(checkNotNull(plan.message).contains("driver-private-target"))
            val wire = PhoneOperatorBridge.output(output, "run")
            assertEquals(true, wire["userInterjected"])
            assertEquals(notes, wire["userInterjections"])
            assertEquals(screen.name.lowercase(), wire["partialInputAcknowledgedOn"])
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun identicalInputAndTapReceiptsRetainTheFinalCaptureSource() {
        for (screen in PhoneScreen.entries) for (revoke in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            val receipt = "accepted receipt-only-label"
            driver.nodes = listOf(input(), button("Continue", 100))
            driver.actionReceipt = ActionResult(true, receipt)
            driver.actionReadPackages = setOf("first.capture")
            f.afterAction = { action ->
                if (action is PhoneAction.Type) {
                    driver.completeRead = false
                    driver.actionReadPackages = setOf("second.capture")
                } else if (revoke) {
                    f.policyReadDeniedPackages = listOf("second.capture")
                    f.policyReadCountdown = 2
                }
            }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("role" to "input"),
                "text" to "draft"), tap("Continue"))
            val output = checkNotNull(f.lastOutput)
            val result = checkNotNull(output.nativePlanResult)
            val message = checkNotNull(result.message)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(2, f.actions.size)
            assertTrue(result.steps.all { it.completed })
            assertEquals(message, !revoke, message.contains(receipt))
            if (revoke) assertTrue(message, message.contains("本步动作已获系统确认"))
            assertTrue(message.contains("尚不能确认计划完成"))
            assertEquals(message, (Json.parseStrict(mcpText(output)) as Map<*, *>)["message"])
        }
    }

    @Test fun anUnobservedOptionalTargetOnAPartialPageClaimsNoSkipOrAcknowledgement() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.completeRead = false
            f.runOn(screen, tap("Missing", "optional" to true))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
            assertFalse(result.steps.single().skipped)
            assertTrue(f.actions.isEmpty())
            assertFalse(result.message.orEmpty().contains("已获系统确认"))
            assertEquals(1, driver.reads)
        }
    }

    @Test fun trailingPartialReadKeepsTheEarlierTapReceiptWithItsOriginalSources() {
        for (screen in PhoneScreen.entries) for (collect in listOf(false, true))
            for (revoke in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                val receipt = "accepted at the original capture"
                driver.nodes = listOf(button("Continue"), UiNode(ref = 5, className = "android.widget.ListView",
                    scrollable = true, bounds = bounds, children = listOf(button("Item", 100))))
                driver.actionReceipt = ActionResult(true, receipt)
                driver.actionReadPackages = setOf("capture.app")
                fun partialRead() {
                    driver.completeRead = false
                    if (revoke) {
                        f.policyReadDeniedPackages = listOf("capture.app")
                        f.policyReadCountdown = 1
                    }
                }
                val read = mapOf("do" to "read")
                if (collect) {
                    driver.afterCollect = ::partialRead
                    f.runOn(screen, tap("Continue"), mapOf("do" to "collect", "on" to mapOf("role" to "list")), read)
                } else {
                    f.afterAction = { partialRead() }
                    f.runOn(screen, tap("Continue"), read)
                }
                val output = checkNotNull(f.lastOutput)
                val result = checkNotNull(output.nativePlanResult)
                val message = checkNotNull(result.message)
                assertEquals(message, PlanOutcome.STOPPED, result.outcome)
                assertEquals(if (collect) 3 else 2, result.stoppedAt)
                assertEquals(message, !revoke, message.contains(receipt))
                if (revoke) assertTrue(message, message.contains("本步动作已获系统确认"))
                assertTrue(message, message.contains("尚不能确认计划完成"))
                val body = if (collect) checkNotNull(result.steps[1].output) + "\n\n" else ""
                assertFalse(message, message.contains("row one"))
                assertEquals(body + message, (Json.parseStrict(mcpText(output)) as Map<*, *>)["message"])
                assertEquals(1, f.actions.size)
                assertEquals(if (collect) 1 else 0, driver.collectRequests.size)
                assertEquals(if (collect) 3 else 2, driver.observeCalls)
                assertEquals(if (collect) 4 else 2, driver.reads)
                assertEquals(if (collect) 13L else 9L, f.time.get() - 1000)
            }
    }

    @Test fun missingOrUnconfirmedReceiptsAreNotPromotedByPartialFinalization() {
        for (screen in PhoneScreen.entries) for (failure in listOf("unconfirmed", "exception", "retired")) for (type in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.completeRead = false
            driver.actionReceipt = ActionResult(failure == "retired", "receipt-only-label")
            if (failure == "exception") f.afterAction = { throw IllegalStateException("native disconnected") }
            if (failure == "retired") f.afterAction = { f.tasks.stop("owner retired") }
            if (type) driver.nodes = listOf(input())
            val action = if (type) mapOf("do" to "type", "on" to mapOf("role" to "input"), "text" to "private") else tap("继续")
            f.runOn(screen, action)
            assertNull(PhoneOperatorBridge.output(f.lastOutput!!, "run")["partialInputAcknowledgedOn"])
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(1, f.actions.size)
            assertFalse(result.message.orEmpty().contains("已获系统确认"))
            assertEquals(failure == "unconfirmed", result.message.orEmpty().contains("receipt-only-label"))
            if (failure == "exception") assertFalse(result.steps.single().completed)
        }
    }

    @Test fun unsettledStepReplayCounts() {
        val results = mutableListOf<Pair<String, String?>>()
        for (screen in PhoneScreen.entries) {
            for (scenario in listOf("complete", "partial", "explicit_expect", "stable")) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                assertFalse(f.core.call("screen", mapOf("background" to (screen == PhoneScreen.BACKGROUND),
                    "image" to false)).isError)
                f.afterAction = {
                    val first = f.actions.size == 1
                    driver.nodes = listOf(button(if (first) "下一步" else "完成"))
                    driver.settleTimedOut = first && scenario != "stable"
                    driver.completeRead = !first || scenario != "partial"
                }
                val first = if (scenario == "explicit_expect") tap("继续",
                    "expect" to mapOf("exists" to mapOf("text" to "尚未出现"))) else tap("继续")
                val result = f.runOn(screen, first, tap("下一步"))
                val plan = checkNotNull(f.lastOutput!!.nativePlanResult)
                val output = f.lastOutput!!.text
                val expectedStop = scenario == "explicit_expect"
                val expectedHint = !expectedStop && scenario != "stable"
                val row = linkedMapOf<String, Any?>(
                    "screen" to screen.name, "scenario" to scenario, "outcome" to result["outcome"],
                    "run_stops" to if (plan.outcome == PlanOutcome.DONE) 0 else 1,
                    "fixture_reads" to driver.reads, "observe_calls" to driver.observeCalls,
                    "fixture_actions" to f.actions.size, "extra_reads" to driver.reads - driver.observeCalls - f.actions.size,
                    "confirmations" to f.prompts.size, "fake_wait_ms" to plan.steps.sumOf { it.waitMs ?: 0 },
                    "fake_elapsed_ms" to f.time.get() - 1000,
                    "hint_visible" to output.contains("屏幕还在变化"), "scripted_tool_requests" to 2,
                    "model_requests" to null, "device_elapsed_ms" to null)
                println("R1_SETTLE " + Json.write(row))
                val problem = when {
                    plan.outcome != if (expectedStop) PlanOutcome.EXPECT_FAILED else PlanOutcome.DONE -> "unexpected outcome"
                    f.actions.size != if (expectedStop) 1 else 2 -> "unexpected actions"
                    output.contains("屏幕还在变化") != expectedHint -> "missing or spurious visible hint"
                    driver.observeCalls != 2 -> "returned frame caused another observation"
                    driver.reads != driver.observeCalls + f.actions.size -> "unexpected additional read"
                    !expectedStop && !plan.screen.orEmpty().contains("完成") -> "final returned frame missing"
                    !expectedStop && plan.steps.last().resolved?.text != "下一步" -> "next target not selected from returned frame"
                    else -> null
                }
                results += "${screen.name}/$scenario" to problem
            }
        }
        assertTrue(results.toString(), results.all { it.second == null })
    }

    @Test fun textOnlyScreenReplayCounts() {
        val results = mutableListOf<Pair<String, String?>>()
        for (screen in PhoneScreen.entries) for (screenshotRefused in listOf(false, true)) {
            for (scenario in listOf("ordinary", "password_neighbor", "secret_locked", "secret_unlocked", "collect")) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.secureRead = screenshotRefused
                driver.secureCollect = screenshotRefused
                if (scenario != "ordinary" && scenario != "collect")
                    driver.nodes = listOf(button("继续"), input(secret = true))
                if (scenario == "secret_unlocked") f.policies = f.policies.copy(unlocks = PhoneUnlocks(secretFields = true))
                if (scenario == "collect") driver.nodes = listOf(UiNode(ref = 5,
                    className = "androidx.recyclerview.widget.RecyclerView", scrollable = true, bounds = bounds,
                    children = listOf(button("条目"))))
                val read = f.core.call(PhoneToolCatalog.SCREEN,
                    mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to true))
                val initialCaptures = driver.reads
                val action = when (scenario) {
                    "collect" -> mapOf("do" to "collect", "on" to mapOf("role" to "列表"), "max_pages" to 1)
                    "secret_locked", "secret_unlocked" -> tap("密码")
                    else -> tap("继续")
                }
                val result = f.runOn(screen, action)
                val outcome = result["outcome"] as? String
                val expected = if (scenario == "secret_locked") "sensitive" else "done"
                results += "$screen/$screenshotRefused/$scenario" to if (outcome == expected) null else outcome ?: "missing"
                println("G2_TEXT_ONLY " + Json.write(linkedMapOf(
                    "screen" to screen.name, "screenshot_refused" to screenshotRefused, "case" to scenario,
                    "outcome" to outcome, "read_refusals" to if (read.isError) 1 else 0,
                    "run_stops" to if (outcome == "done") 0 else 1, "captures" to driver.reads,
                    "initial_captures" to initialCaptures, "run_captures" to driver.reads - initialCaptures,
                    "actions" to f.actions.size, "collections" to driver.collectRequests.size,
                    "confirmations" to f.prompts.size, "clock_ms" to f.time.get() - 1000,
                    "scripted_tool_requests" to 2, "model_requests" to null, "device_elapsed_ms" to null)))
            }
        }
        assertEquals(emptyList<Pair<String, String?>>(), results.filter { it.second != null })
    }

    @Test fun screenshotRefusalKeepsTreeReadAndOrdinaryPlanUsable() {
        for (screen in PhoneScreen.entries) for (screenshotRefused in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.secureRead = screenshotRefused
            val read = f.core.call(PhoneToolCatalog.SCREEN,
                mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to screenshotRefused))
            assertTrue("$screen screenshotRefused=$screenshotRefused: ${read.text}", read.text.contains("继续"))
            assertNull(read.image)
            val result = f.runOn(screen, tap("继续"))
            assertEquals("$screen reads=${driver.reads} actions=${f.actions.size}", "done", result["outcome"])
            assertEquals(1, f.actions.size)
            assertTrue(checkNotNull(result["screen"] as? String).contains("继续"))
        }
    }

    @Test fun passwordPageKeepsOrdinaryStepsAndChecksOnlyTheSelectedSecret() {
        for (screen in PhoneScreen.entries) for (unlocked in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("继续"), input(secret = true))
            driver.secureRead = true
            f.policies = f.policies.copy(unlocks = PhoneUnlocks(secretFields = unlocked))
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND)))
            val ordinary = f.runOn(screen, tap("继续"))
            assertEquals("$screen unlocked=$unlocked reads=${driver.reads} actions=${f.actions.size}",
                "done", ordinary["outcome"])
            assertEquals(1, f.actions.size)
            assertFalse(checkNotNull(ordinary["screen"] as? String).contains("old"))
            val secret = f.runOn(screen, tap("密码"))
            assertEquals(if (unlocked) "done" else "sensitive", secret["outcome"])
            assertEquals(if (unlocked) 2 else 1, f.actions.size)
            if (!unlocked) assertTrue(checkNotNull(f.lastOutput).text.contains("交给用户") ||
                checkNotNull(f.lastOutput).text.contains("handoff"))
        }
    }

    @Test fun screenshotRefusalDoesNotDiscardReadableCollectedRows() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            driver.secureRead = true
            driver.secureCollect = true
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND)))
            val result = f.runOn(screen, mapOf("do" to "collect", "on" to mapOf("role" to "列表"), "max_pages" to 1))
            assertEquals("$screen reads=${driver.reads} collections=${driver.collectRequests.size}",
                "done", result["outcome"])
            assertEquals(1, driver.collectRequests.size)
            assertTrue(checkNotNull(steps(result).single()["output"] as? String).contains("row one"))
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun hiddenContentStillStopsThePlanWithOrWithoutAScreenshotRefusal() {
        for (screen in PhoneScreen.entries) for (screenshotRefused in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.hiddenRead = true
            driver.secureRead = screenshotRefused
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND)))
            val result = f.runOn(screen, tap("继续"))
            assertEquals("sensitive", result["outcome"])
            assertTrue(f.actions.isEmpty())
            assertFalse(checkNotNull(f.lastOutput).text.contains("继续"))
        }
    }


    @Test fun hiddenSingletonDistinguishesObservationFromAnAcknowledgedKey() {
        for (dispatchFirst in listOf(false, true)) Fixture().use { f ->
            val ordinary = listOf(button("Continue"))
            val sensitive = listOf(input(secret = true))
            f.main.nodes = if (dispatchFirst) ordinary else sensitive
            f.main.hiddenRead = !dispatchFirst
            f.afterAction = { f.main.nodes = sensitive; f.main.hiddenRead = true }

            val result = f.run(mapOf("do" to "key", "key" to "back", "expect" to mapOf("changed" to true)))
            val output = checkNotNull(f.lastOutput)
            val plan = checkNotNull(output.nativePlanResult)
            assertTrue(output.isError)
            assertEquals(PlanOutcome.SENSITIVE, plan.outcome)
            assertEquals(1, plan.stoppedAt)
            assertEquals("key", plan.steps.single().action)
            assertTrue(plan.steps.single().completed)
            assertFalse(plan.steps.single().skipped)
            assertFalse(plan.sourceReadDenied)
            if (dispatchFirst) {
                assertEquals(PhoneAction.GlobalKey.BACK, (f.actions.single() as PhoneAction.Key).key)
            } else {
                assertTrue(f.actions.isEmpty())
            }
            assertEquals(dispatchFirst, output.sensitiveWriteAcknowledged)
            for (wire in listOf(Json.write(result), Json.write(McpServer.toolResult(output)))) {
                assertFalse(wire.contains("sensitiveWriteAcknowledged"))
                assertFalse(wire.contains("sensitive_write_acknowledged"))
            }
        }
    }

    @Test fun hiddenSingletonOpenRecordsLaunchAcceptanceEvenAfterRedirection() {
        val target = "target.app"
        val redirect = "different.foreground"
        for (after in listOf(null, target, redirect)) Fixture().use { f ->
            f.installedApps = listOf(AppEntry("Target", PhoneAppIdentity(target, 10124)))
            val sensitive = listOf(input(secret = true))
            if (after == null) {
                f.beforeObserve = { f.main.nodes = sensitive; f.main.hiddenRead = true }
            } else {
                f.afterLaunch = {
                    f.main.packageName = after
                    f.main.nodes = sensitive
                    f.main.hiddenRead = true
                }
            }

            val result = f.run(mapOf("do" to "open", "app" to target, "expect" to mapOf("changed" to true)))
            val output = checkNotNull(f.lastOutput)
            val plan = checkNotNull(output.nativePlanResult)
            assertTrue(output.isError)
            assertEquals(PlanOutcome.SENSITIVE, plan.outcome)
            assertEquals(1, plan.stoppedAt)
            val row = plan.steps.single()
            assertEquals("open", row.action)
            assertTrue(row.completed)
            assertFalse(row.skipped)
            assertFalse(plan.sourceReadDenied)
            assertEquals(if (after == null) 0 else 1, f.launchCount)
            assertTrue(f.actions.isEmpty())
            if (after != null) assertEquals(after, f.main.packageName)
            assertEquals(after != null, output.sensitiveWriteAcknowledged)
            assertTrue(f.prompts.any { target in it.appPackages })
            for (wire in listOf(Json.write(result), Json.write(McpServer.toolResult(output)))) {
                assertFalse(wire.contains("sensitiveWriteAcknowledged"))
                assertFalse(wire.contains("sensitive_write_acknowledged"))
            }
        }
    }

    @Test fun dispatchExpectationDistinguishesBothWorldsWithTheSameCoreWorkAndPublicResult() {
        for (screen in PhoneScreen.entries) {
            var publicText: String? = null
            var publicResult: Map<String, Any?>? = null
            for ((alreadyThere, report) in listOf(true to true, false to true, true to false)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND)))
                driver.reportDispatchObservation = report
                driver.dispatchCapture = {
                    driver.nodes = if (alreadyThere) listOf(button("继续"), button("marker", 80)) else listOf(button("继续"))
                    driver.runtimeBaseline()
                }
                f.afterAction = { driver.nodes = listOf(button("继续"), button("marker", 80)) }
                val started = f.time.get()
                val output = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                    "steps" to listOf(tap("继续", "expect" to mapOf("exists" to mapOf("text" to "marker"))))))
                val result = checkNotNull(output.nativePlanResult)
                assertEquals(PlanOutcome.DONE, result.outcome)
                assertEquals(if (report) alreadyThere else null, result.steps.single().expectMetAtDispatch)
                assertEquals(4, driver.reads)
                assertEquals(1, f.actions.size)
                assertEquals(9L, result.steps.single().actMs)
                assertEquals(7L, result.steps.single().waitMs)
                assertEquals(18L, f.time.get() - started)
                publicText?.let { assertEquals(it, output.text) }
                publicResult?.let { assertEquals(it, result.toJson()) }
                publicText = output.text
                publicResult = result.toJson()
                val wire = Json.write(McpServer.toolResult(output))
                assertFalse(wire.contains("expectMetAtDispatch"))
                assertFalse(wire.contains("expect_met_at_dispatch"))
            }
        }
    }

    @Test fun recoveryPresenceUsesTheNativeWindowOfTheMatchedRow() {
        for (screen in PhoneScreen.entries) for (kind in listOf("same", "foreign", "unknown", "ocr", "also-owned"))
            for (gone in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                val windowBounds = Box(0, 400, 400, 800)
                fun showMarker() {
                    if (kind == "ocr") {
                        driver.localOcr = LocalOcrVisual.Output("", false, true, regions =
                            listOf(LocalOcrVisual.Region("Sent", false, "", 100 to 460, Box(5, 440, 180, 490))))
                    } else {
                        val rowPackage = when (kind) { "same" -> driver.packageName; "unknown" -> null; else -> "other.app" }
                        driver.otherWindow = UiWindow(2, WindowKind.APP, rowPackage, null, windowBounds,
                            UiNode(bounds = windowBounds, children = listOf(button("Sent", 460))))
                        if (kind == "also-owned") driver.nodes = driver.nodes + button("Sent", 80)
                    }
                }
                val condition = mapOf((if (gone) "gone" else "exists") to mapOf("text" to "Sent"))
                if (gone) showMarker()
                driver.dispatchCapture = { driver.latest }
                f.runOn(screen, tap("继续", "expect" to condition))
                val write = PhoneOperatorBridge.output(checkNotNull(f.lastOutput), "run")
                val case = "$screen/$kind/gone=$gone"
                assertEquals(case, false, write["expectMetAtDispatch"])
                val native = kind == "same" || kind == "also-owned"
                assertEquals(case, driver.packageName.takeIf { !gone || native }, write["verificationPackage"])

                if (gone) {
                    driver.nodes = listOf(button("继续"))
                    driver.otherWindow = null
                    driver.localOcr = null
                } else showMarker()
                val sessions = PhoneTaskSessions(f.time::get, f.time::incrementAndGet, { _, _ -> error("legacy") }, f.tasks, f.core)
                val admission = sessions.admit(null).apply { operatorObservationOnly = true }
                val result = sessions.run(admission, PhoneToolCatalog.RUN, mapOf(
                    "screen" to screen.name.lowercase(), "steps" to listOf(mapOf("do" to "read", "expect" to condition))))
                val read = PhoneOperatorBridge.output(result, "observeForVerification")
                assertFalse(case, result.isError)
                assertEquals(case, true, read["postScreenConfirmed"])
                assertEquals(case, driver.packageName.takeIf { gone || native }, read["verificationPackage"])
                assertEquals(case, 1, f.actions.size)
            }
    }

    @Test fun absenceRequiresTheAppToHaveAVisibleNativeWindow() {
        for (windowPackage in listOf("sample.app", "other.app", null)) Fixture().use { f ->
            val driver = f.main
            driver.onlyOtherWindow = true
            driver.otherWindow = UiWindow(2, WindowKind.APP, windowPackage, null, bounds, UiNode(bounds = bounds))
            val sessions = PhoneTaskSessions(f.time::get, f.time::incrementAndGet, { _, _ -> error("legacy") }, f.tasks, f.core)
            val admission = sessions.admit(null).apply { operatorObservationOnly = true }
            val output = sessions.run(admission, PhoneToolCatalog.RUN, mapOf("steps" to listOf(
                mapOf("do" to "read", "expect" to mapOf("gone" to mapOf("text" to "Sent"))))))
            val read = PhoneOperatorBridge.output(output, "observeForVerification")
            assertFalse(output.isError)
            assertEquals(true, read["postScreenConfirmed"])
            assertEquals(windowPackage?.takeIf { it == driver.packageName }, read["verificationPackage"])
        }
    }

    @Test fun recoveryPackageComesFromTheSameAllowedDispatchCaptureAsTheMissingExpectation() {
        for (screen in PhoneScreen.entries) for (state in listOf("allowed", "missing", "revoked", "owner")) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.dispatchCapture = {
                val old = driver.packageName
                try {
                    driver.packageName = "dispatch.app"
                    driver.runtimeBaseline()?.let { fresh ->
                        fresh.copy(snapshot = fresh.snapshot.copy(packageName = driver.packageName.takeUnless { state == "missing" },
                            readPackages = setOf("dispatch.source")))
                    }
                } finally { driver.packageName = old }
            }
            f.afterAction = {
                if (state == "revoked") f.policies = f.policies.copy(denyPackages = listOf("dispatch.source"))
                if (state == "owner") f.tasks.stop("ended")
            }
            f.runOn(screen, tap("继续", "expect" to mapOf("exists" to mapOf("text" to "missing"))))
            val out = checkNotNull(f.lastOutput)
            val wire = PhoneOperatorBridge.output(out, "run")
            assertEquals(state, if (state == "allowed") "dispatch.app" else null, wire["verificationPackage"])
            assertFalse(Json.write(out.nativePlanResult!!.toJson()).contains("dispatch.app"))
            assertFalse(mcpText(out).contains("dispatch.app"))
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun goneDispatchFactDistinguishesApprovalExpiryWithoutChangingThePublicReceipt() {
        var publicText: String? = null
        var publicResult: Map<String, Any?>? = null
        for ((expired, report) in listOf(false to true, true to true, true to false)) Fixture().use { f ->
            assertEquals("done", f.run(mapOf("do" to "open", "app" to "sample.app"))["outcome"])
            f.main.nodes = listOf(button("发送"), button("Draft", 100))
            f.main.localOcr = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
                LocalOcrResult.Line("Draft", 20, 40, 100, 60))),
                400, 800, VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, .5f, .5f, 200, 400))
            assertFalse(f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false)).isError)
            val ordinaryAnswer = f.answer
            f.answer = { request ->
                if (expired) {
                    f.main.nodes = listOf(button("发送"))
                    f.main.localOcr = null
                }
                ordinaryAnswer(request)
            }
            f.main.reportDispatchObservation = report
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            f.afterAction = { f.main.nodes = listOf(button("Completed")); f.main.localOcr = null }
            val readsBefore = f.main.reads
            val actionsBefore = f.actions.size
            val confirmationsBefore = f.prompts.size
            val output = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to "main", "steps" to listOf(
                tap("发送", "expect" to mapOf("gone" to mapOf("text" to "Draft", "index" to 0))))))
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(if (report) expired else null, result.steps.single().expectMetAtDispatch)
            val bridge = PhoneOperatorBridge.output(output, PhoneToolCatalog.RUN)
            assertEquals(if (report) expired else null, bridge["expectMetAtDispatch"])
            assertEquals(report, bridge.containsKey("expectMetAtDispatch"))
            assertEquals(1, f.actions.size - actionsBefore)
            assertEquals(1, f.prompts.size - confirmationsBefore)
            assertEquals(3, f.main.reads - readsBefore)
            publicText?.let { assertEquals(it, output.text) }
            publicResult?.let { assertEquals(it, result.toJson()) }
            publicText = output.text
            publicResult = result.toJson()
            val wire = Json.write(McpServer.toolResult(output))
            assertFalse(wire.contains("expectMetAtDispatch"))
            assertFalse(wire.contains("expect_met_at_dispatch"))
        }
    }

    @Test fun dispatchAbsenceDoesNotForgetAnEarlierNumberedOrReadOnlyOcrOrigin() {
        fun ocr(readOnly: Boolean) = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            if (readOnly) LocalOcrResult.Line("marker", 1, 1, 2, 2)
            else LocalOcrResult.Line("marker", 20, 40, 100, 60))),
            400, 800, VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, .5f, .5f, 200, 400))
        for (screen in PhoneScreen.entries) for (readOnly in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.localOcr = ocr(readOnly)
            f.afterRuntimeFrame = { driver.localOcr = null }
            driver.dispatchCapture = { driver.runtimeBaseline() }
            f.afterAction = { driver.nodes = listOf(button("继续"), button("marker", 80)) }
            val output = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(), "steps" to listOf(
                mapOf("do" to "read"), mapOf("do" to "read"),
                tap("继续", "expect" to mapOf("exists" to mapOf("text" to "marker"))))))
            val result = checkNotNull(output.nativePlanResult)
            assertEquals("$screen readOnly=$readOnly", PlanOutcome.DONE, result.outcome)
            assertTrue(result.steps.all { it.expectMetAtDispatch == null })
            assertNotNull(result.steps.last().satisfiedExpect)
            assertEquals(4, driver.reads)
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun aRefusedDispatchOnlySourceClearsTheDiagnosticWithoutChangingTheActionResult() {
        for (screen in PhoneScreen.entries) {
            var publicResult: Map<String, Any?>? = null
            for (deny in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.dispatchCapture = {
                    driver.nodes = listOf(button("继续"), button("marker", 80))
                    driver.additionalReadPackages = setOf("dispatch.only")
                    driver.runtimeBaseline()
                }
                f.afterAction = {
                    driver.additionalReadPackages = emptySet()
                    if (deny) f.policies = f.policies.copy(denyPackages = listOf("dispatch.only"))
                }
                val output = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                    "steps" to listOf(tap("继续", "expect" to mapOf("exists" to mapOf("text" to "marker"))))))
                val result = checkNotNull(output.nativePlanResult)
                assertEquals(PlanOutcome.DONE, result.outcome)
                assertEquals(if (deny) null else true, result.steps.single().expectMetAtDispatch)
                assertNotNull(result.steps.single().satisfiedExpect)
                assertEquals(3, driver.reads)
                assertEquals(1, f.actions.size)
                publicResult?.let { assertEquals(it, result.toJson()) }
                publicResult = result.toJson()
            }
        }
    }

    @Test fun goneKeepsNumberedAndReadOnlyOcrOriginsThroughRealCoreReadsOnBothScreens() {
        fun ocr(text: String, readOnly: Boolean = false) = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            if (readOnly) LocalOcrResult.Line(text, 1, 1, 2, 2) else LocalOcrResult.Line(text, 20, 40, 100, 60))),
            400, 800, VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, .5f, .5f, 200, 400))
        for (screen in PhoneScreen.entries) for (readOnly in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = emptyList()
            driver.localOcr = ocr("Continue", readOnly)
            // Preserve the actual accepted frame while selecting the following capture's input.
            f.afterRuntimeFrame = { driver.localOcr = when (driver.reads) {
                2 -> ocr("Unrelated")
                else -> null
            } }
            val started = f.time.get()
            val output = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(), "steps" to listOf(
                mapOf("do" to "read"), mapOf("do" to "read"),
                mapOf("do" to "wait", "until" to mapOf("gone" to mapOf("text" to "Continue")), "timeout_ms" to 10))))
            val result = checkNotNull(output.nativePlanResult)
            assertEquals("$screen readOnly=$readOnly", PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(3, result.stoppedAt)
            assertEquals(4, driver.reads)
            assertEquals(7L, result.steps.last().waitMs)
            assertEquals(WaitedFor.TIMEOUT, result.steps.last().waitedFor)
            assertEquals(15L, f.time.get() - started)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
        }
    }

    @Test fun ocrElementTapUsesTheExistingCoordinateConfirmationAndDispatch() {
        for (background in listOf(false, true)) Fixture().use { f ->
            val driver = if (background) f.background else f.main
            driver.resolvedTarget = { it.copy(role = "文字区域", coordinate = 17 to 23) }
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to background))
            val sid = driver.latest!!.snapshot.id
            val result = f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to sid, "id" to 1))
            assertFalse(result.isError)
            assertEquals(listOf(PhoneAction.TapXY(sid, 17, 23)), f.actions)
            assertEquals(1, f.prompts.size)
            assertFalse(f.prompts.single().firstInApp)
            assertNull(f.prompts.single().visualScope)
        }
    }

    @Test fun ocrLongTapKeepsTheCoordinateLongGesture() {
        Fixture().use { f ->
            f.main.resolvedTarget = { it.copy(role = "文字区域", coordinate = 7 to 11) }
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            val sid = f.main.latest!!.snapshot.id
            val result = f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to sid, "id" to 1, "long" to true))
            assertFalse(result.isError)
            assertEquals(listOf(PhoneAction.TapXY(sid, 7, 11, PhoneAction.CoordinateGesture.LONG)), f.actions)
            assertFalse(f.prompts.single().firstInApp)
        }
    }

    @Test fun ocrRegionsDoNotDispatchNativeTypeOrScroll() {
        for (name in listOf(PhoneToolCatalog.TYPE, PhoneToolCatalog.SCROLL)) Fixture().use { f ->
            f.background.resolvedTarget = { it.copy(role = "文字区域", coordinate = 5 to 9) }
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true))
            val sid = f.background.latest!!.snapshot.id
            val args = mapOf("screen" to sid, "id" to 1) +
                if (name == PhoneToolCatalog.TYPE) mapOf("text" to "fixture") else mapOf("direction" to "down")
            assertTrue(f.core.call(name, args).isError)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
        }
    }

    @Test fun recognizedNumberedRegionCanBeTappedButNotCollected() {
        Fixture().use { f ->
            f.background.localOcr = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
                LocalOcrResult.Line("Canvas next", 20, 40, 100, 60))), 400, 800,
                VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, 1f, 1f, 400, 800))
            var collections = 0
            f.background.afterCollect = { collections++ }
            val read = f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true))
            val frame = f.background.latest!!
            val region = frame.formatted.elements.single { it.coordinate != null }
            assertTrue(read.text.contains("[${region.id}] 文字区域"))
            assertTrue(f.core.call(PhoneToolCatalog.COLLECT,
                mapOf("screen" to frame.snapshot.id, "list" to region.id)).isError)
            assertEquals(0, collections)
            assertTrue(f.actions.isEmpty())
            assertFalse(f.core.call(PhoneToolCatalog.TAP,
                mapOf("screen" to frame.snapshot.id, "id" to region.id)).isError)
            assertEquals(listOf(PhoneAction.TapXY(frame.snapshot.id, 20, 40)), f.actions)
        }
    }

    @Test fun ocrOrdinaryOverlapPreservesCoordinateGrantAndReadCounts() {
        fun counts(ocr: Boolean): List<Int> = Fixture().use { f ->
            f.main.nativeVisualScope = VisualScope.Main(Any(), Any(), 1, "sample.app")
            if (ocr) f.main.resolvedTarget = { it.copy(role = "文字区域", coordinate = 17 to 23) }
            f.answer = { if (it.visualScope != null) Decision.ALLOW_VISUAL_FOR_TASK else Decision.ALLOW_APP_FOR_TASK }
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            repeat(2) {
                val sid = f.main.latest!!.snapshot.id
                val result = if (ocr) f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to sid, "id" to 1))
                    else f.core.call(PhoneToolCatalog.TAP_XY, mapOf("observation" to sid, "x" to 17, "y" to 23))
                assertFalse(result.text, result.isError)
            }
            assertTrue(f.actions.all { it is PhoneAction.TapXY })
            listOf(f.prompts.size, f.actions.size, f.main.reads)
        }
        val coordinate = counts(false)
        val numbered = counts(true)
        assertEquals(coordinate, numbered)
        println("OCR_EQUIVALENT [confirmations,dispatches,reads]: $coordinate -> $numbered")
    }

    @Test fun sensitiveOcrTextCannotBorrowTheOrdinaryNativeVisualGrant() {
        Fixture().use { f ->
            f.main.nativeVisualScope = VisualScope.Main(Any(), Any(), 1, "sample.app")
            f.answer = { if (it.visualScope != null) Decision.ALLOW_VISUAL_FOR_TASK else Decision.ALLOW_APP_FOR_TASK }
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            assertFalse(f.core.call(PhoneToolCatalog.TAP_XY,
                mapOf("observation" to "s1", "x" to 17, "y" to 23)).isError)
            val ordinaryPrompts = f.prompts.size
            f.main.resolvedTarget = { it.copy(role = "文字区域", coordinate = 17 to 23, label = "x".repeat(400) + "发送") }
            repeat(2) {
                val result = f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to f.main.latest!!.snapshot.id, "id" to 1))
                assertFalse(result.text, result.isError)
                assertEquals(true, result.nativePlanResult!!.steps.single().targetSensitive)
            }
            assertEquals(ordinaryPrompts + 2, f.prompts.size)
            assertTrue(f.prompts.takeLast(2).all { it.visualScope == null })
            assertEquals(3, f.actions.size)
        }
    }

    @Test fun policyRevokedWhileConfirmingAnOcrRegionStillPreventsDispatch() {
        Fixture().use { f ->
            f.main.resolvedTarget = { it.copy(role = "文字区域", coordinate = 17 to 23) }
            f.answer = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")); Decision.ALLOW_ONCE }
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            assertTrue(f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to "s1", "id" to 1)).isError)
            assertTrue(f.actions.isEmpty())
            assertEquals(1, f.prompts.size)
        }
    }

    private fun mcpText(output: ToolOutput): String {
        val wire = Json.parseStrict(Json.write(McpServer.toolResult(output))) as Map<*, *>
        val text = ((wire["content"] as List<*>).single() as Map<*, *>)["text"] as String
        assertEquals(output.text, text)
        return text
    }

    private fun appendScreenNodes(count: Int) = (1..count).map { id ->
        button(if (id == 1) "Add row" else "Item %02d retained target label".format(id), 10 + (id - 1) * 45)
    }

    private fun modelCall(f: Fixture, model: ScriptedPhoneModel, step: ModelStep): ToolOutput =
        f.core.call(step.tool, model.request(step)).also { model.receive(it, step) }

    private fun assertModelTarget(model: ScriptedPhoneModel, id: Int, screen: String) {
        val request = model.request(ModelStep(PhoneToolCatalog.TAP, label = "Item %02d".format(id)))
        assertEquals(id, request["id"])
        assertEquals(screen, request["screen"])
    }

    /** Device services are fixtures; Core, formatter, digest and model text consumption are real. */
    private fun presentationEvidence(name: String, f: Fixture, model: ScriptedPhoneModel, out: ToolOutput) {
        println("S06_PRESENTATION " + Json.write(mapOf(
            "case" to name, "output_chars" to out.text.length, "screen" to out.nativePlanResult?.screen,
            "output" to out.text, "full_native_screen" to f.main.latest?.snapshot?.text,
            "reads" to f.main.reads, "actions" to f.actions.size, "confirmations" to f.prompts.size,
            "scripted_requests_before_target_probes" to model.calls, "clock_ms" to f.time.get() - 1000,
            "wait_ms" to out.nativePlanResult?.steps?.sumOf { it.waitMs ?: 0L },
        )))
    }

    @Test fun batchedAppendsReachTheModelWithoutPublishingIntermediateScreens() {
        Fixture().use { f ->
            val model = ScriptedPhoneModel()
            f.main.nodes = appendScreenNodes(12)
            f.main.digestActionScreens = true
            f.main.actionScreenSuffix = { "\n本地识字（$it）\n[V1] 当前截图附文" }
            modelCall(f, model, ModelStep(PhoneToolCatalog.SCREEN, args = mapOf("image" to false)))
            f.afterAction = { f.main.nodes = appendScreenNodes(12 + f.actions.size) }
            val out = modelCall(f, model, ModelStep(PhoneToolCatalog.RUN,
                args = mapOf("steps" to listOf(tap("Add row"), tap("Add row")))))
            presentationEvidence("batched_appends", f, model, out)
            assertEquals(PlanOutcome.DONE, out.nativePlanResult!!.outcome)
            assertEquals(2, model.calls)
            assertEquals(4, f.main.reads)
            assertEquals(2, f.actions.size)
            assertEquals(2, f.prompts.size)
            assertEquals(32L, f.time.get() - 1000)
            assertEquals(listOf(7L, 7L), out.nativePlanResult!!.steps.map { it.waitMs })
            assertTrue(out.text.contains("本地识字（s4）\n[V1] 当前截图附文"))
            assertFalse(out.text.contains("本地识字（s3）"))
            assertModelTarget(model, 13, "s4")
            assertModelTarget(model, 14, "s4")
            assertModelTarget(model, 2, "s4")
        }
    }

    @Test fun aSingleRunStepDoesNotAssumeItsPrivateInitialReadReachedTheModel() {
        Fixture().use { f ->
            val model = ScriptedPhoneModel()
            f.main.nodes = appendScreenNodes(12)
            f.main.digestActionScreens = true
            modelCall(f, model, ModelStep(PhoneToolCatalog.SCREEN, args = mapOf("image" to false)))
            f.main.nodes = appendScreenNodes(13)
            f.afterAction = { f.main.nodes = appendScreenNodes(14) }
            val out = modelCall(f, model, ModelStep(PhoneToolCatalog.RUN,
                args = mapOf("steps" to listOf(tap("Add row")))))
            presentationEvidence("run_private_initial_read", f, model, out)
            assertEquals(3, f.main.reads)
            assertEquals(1, f.actions.size)
            assertEquals(2, model.calls)
            assertModelTarget(model, 13, "s3")
            assertModelTarget(model, 14, "s3")
        }
    }

    @Test fun aLiteralSingleActionReturnsTargetsFromItsUnpublishedInitialRead() {
        Fixture().use { f ->
            val model = ScriptedPhoneModel()
            f.main.nodes = appendScreenNodes(12)
            f.main.digestActionScreens = true
            f.afterAction = { f.main.nodes = appendScreenNodes(13) }
            val out = f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "Add row"))
            model.receive(out, ModelStep(PhoneToolCatalog.TAP))
            presentationEvidence("literal_single_action", f, model, out)
            assertEquals(2, f.main.reads)
            assertEquals(1, f.actions.size)
            assertModelTarget(model, 2, "s2")
            assertModelTarget(model, 13, "s2")
        }
    }

    @Test fun aKeyDoesNotAssumeTheDriverCurrentScreenWasDeliveredToTheModel() {
        Fixture().use { f ->
            val model = ScriptedPhoneModel()
            f.main.nodes = appendScreenNodes(12)
            f.main.digestActionScreens = true
            f.main.observe(false, false) // A private capture, not a model tool result or owned screen.
            f.afterAction = { f.main.nodes = appendScreenNodes(13) }
            val out = f.core.call(PhoneToolCatalog.KEY, mapOf("key" to "back"))
            model.receive(out, ModelStep(PhoneToolCatalog.KEY))
            presentationEvidence("key_private_baseline", f, model, out)
            assertEquals(2, f.main.reads)
            assertEquals(1, f.actions.size)
            assertModelTarget(model, 2, "s2")
            assertModelTarget(model, 13, "s2")
        }
    }

    @Test fun aNumberedSingleActionKeepsItsOwnedScreenDelta() {
        Fixture().use { f ->
            val model = ScriptedPhoneModel()
            f.main.nodes = appendScreenNodes(12)
            f.main.digestActionScreens = true
            modelCall(f, model, ModelStep(PhoneToolCatalog.SCREEN, args = mapOf("image" to false)))
            f.afterAction = { f.main.nodes = appendScreenNodes(13) }
            val out = modelCall(f, model, ModelStep(PhoneToolCatalog.TAP, label = "Add row"))
            presentationEvidence("numbered_single_action", f, model, out)
            assertEquals(2, f.main.reads)
            assertEquals(1, f.actions.size)
            assertTrue(out.text.contains("编号不变）"))
            assertFalse(out.text.contains("Item 02"))
            assertModelTarget(model, 2, "s2")
            assertModelTarget(model, 13, "s2")
        }
    }

    @Test fun anUnchangedFinalStepStillPublishesTargetsAddedByAnEarlierStep() {
        Fixture().use { f ->
            val model = ScriptedPhoneModel()
            f.main.nodes = appendScreenNodes(12)
            f.main.digestActionScreens = true
            modelCall(f, model, ModelStep(PhoneToolCatalog.SCREEN, args = mapOf("image" to false)))
            f.afterAction = { if (f.actions.size == 1) f.main.nodes = appendScreenNodes(13) }
            val out = modelCall(f, model, ModelStep(PhoneToolCatalog.RUN,
                args = mapOf("steps" to listOf(tap("Add row"), mapOf("do" to "key", "key" to "back")))))
            presentationEvidence("unchanged_final_step", f, model, out)
            assertEquals(4, f.main.reads)
            assertEquals(2, f.actions.size)
            assertModelTarget(model, 13, "s4")
        }
    }

    @Test fun anUnconfirmedFinalActionKeepsTheSameFullResultAndDoesNotRepeat() {
        Fixture().use { f ->
            val model = ScriptedPhoneModel()
            f.main.nodes = appendScreenNodes(12)
            f.main.digestActionScreens = true
            f.afterAction = {
                f.main.nodes = appendScreenNodes(12 + f.actions.size)
                if (f.actions.size == 2) f.main.actionOk = false
            }
            val out = f.core.call(PhoneToolCatalog.RUN,
                mapOf("steps" to listOf(tap("Add row"), tap("Add row"), tap("Add row"))))
            presentationEvidence("unconfirmed_final_action", f, model, out)
            assertTrue(out.isError)
            assertEquals(PlanOutcome.STOPPED, out.nativePlanResult!!.outcome)
            assertEquals(2, f.actions.size)
            assertEquals(3, f.main.reads)
            val body = Json.parseStrict(out.text) as Map<*, *>
            val screen = body["screen"] as String
            assertEquals(out.nativePlanResult!!.screen, screen)
            assertTrue(screen.contains("Item 13"))
            assertTrue(screen.contains("Item 14"))
        }
    }

    @Test fun aFullPlanResultStillPassesThroughTheFinalReadPolicy() {
        Fixture().use { f ->
            val model = ScriptedPhoneModel()
            f.main.nodes = appendScreenNodes(12)
            f.main.digestActionScreens = true
            f.main.actionScreenSuffix = { "\n本地识字（$it）\n[V1] private footer" }
            f.afterAction = { f.main.nodes = appendScreenNodes(12 + f.actions.size) }
            f.afterRuntimeFrame = {
                if (f.main.counter == 3) {
                    f.policyReadCountdown = 2
                    f.afterRuntimeFrame = {}
                }
            }
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(tap("Add row"), tap("Add row"))))
            presentationEvidence("late_final_policy", f, model, out)
            assertEquals(2, f.actions.size)
            assertEquals(3, f.main.reads)
            assertTrue("sample.app" in f.policies.denyPackages)
            assertFalse(out.text.contains("Item 13"))
            assertFalse(out.text.contains("Item 14"))
            assertFalse(out.text.contains("private footer"))
            assertFalse(out.nativePlanResult!!.screen.orEmpty().contains("Item"))
        }
    }

    @Test fun knownPlanAppsAreConfirmedTogetherBeforeTheFirstOpen() {
        Fixture().use { f ->
            f.installedApps = listOf("first.app", "second.app", "third.app").mapIndexed { index, pkg ->
                AppEntry("App $index", PhoneAppIdentity(pkg, 10100 + index))
            }
            val dispatchedBeforePrompt = mutableListOf<Pair<Int, Int>>()
            f.answer = {
                dispatchedBeforePrompt += f.launchCount to f.actions.size
                Decision.ALLOW_APP_FOR_TASK
            }
            val result = f.run(*f.installedApps.flatMap { app ->
                listOf(mapOf("do" to "open", "app" to app.packageName), tap("继续"))
            }.toTypedArray())
            assertEquals("done", result["outcome"])
            assertEquals(1, f.prompts.size)
            assertEquals(listOf(0 to 0), dispatchedBeforePrompt)
            assertEquals(3, f.actions.size)
            assertEquals(3, f.launchCount)
            assertTrue(f.installedApps.all { f.tasks.isApproved(it.packageName) })
        }
    }

    @Test fun knownPlanAppsAreConfirmedBeforeAnInitialRead() {
        Fixture().use { f ->
            val readsBeforePrompt = mutableListOf<Pair<Int, Int>>()
            f.answer = {
                readsBeforePrompt += f.main.reads to f.launchCount
                Decision.ALLOW_APP_FOR_TASK
            }
            val result = f.run(mapOf("do" to "read"), mapOf("do" to "open", "app" to "sample.app"), tap("继续"))
            assertEquals("done", result["outcome"])
            assertEquals(1, f.prompts.size)
            assertEquals(listOf(0 to 0), readsBeforePrompt)
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun appApprovalIsReusedByLaterRunsButSensitiveActionsStillAsk() {
        Fixture().use { f ->
            val open = mapOf("do" to "open", "app" to "sample.app")
            assertEquals("done", f.run(open, tap("继续"))["outcome"])
            assertEquals("done", f.run(open, tap("继续"))["outcome"])
            assertEquals(1, f.prompts.size)
            f.main.nodes = listOf(button("发送"))
            assertEquals("done", f.run(tap("发送"), tap("发送"))["outcome"])
            assertEquals(3, f.prompts.size)
            assertTrue(f.prompts.drop(1).all { it.appPackages.isEmpty() && "发送" in it.sentence })
        }
    }

    @Test fun taskModePlanAppApprovalDoesNotWaiveLaterSensitiveOrUnlistedActions() {
        Fixture().use { f ->
            f.policies = f.policies.copy(confirmMode = ConfirmMode.TASK)
            assertEquals("done", f.run(mapOf("do" to "open", "app" to "sample.app"))["outcome"])
            f.main.nodes = listOf(button("发送"))
            assertEquals("done", f.run(tap("发送"), tap("发送"))["outcome"])
            f.main.packageName = "other.app"
            f.main.nodes = listOf(button("继续"))
            assertEquals("done", f.run(tap("继续"))["outcome"])
            assertEquals(4, f.prompts.size)
            assertEquals(setOf("sample.app"), f.prompts.first().appPackages)
            assertTrue(f.prompts.drop(1).all { it.appPackages.isEmpty() })
            assertEquals("other.app", f.prompts.last().packageName)
            assertFalse(f.tasks.isWaived)
            assertEquals(1, f.launchCount)
            assertEquals(3, f.actions.size)
        }
    }

    @Test fun declinedOrStoppedAppApprovalNeverStartsThePlan() {
        for (decision in listOf(Decision.DENY, Decision.STOP, Decision.UNAVAILABLE)) Fixture().use { f ->
            f.answer = { decision }
            val result = f.run(mapOf("do" to "read"), mapOf("do" to "open", "app" to "sample.app"), tap("继续"))
            assertEquals(if (decision == Decision.STOP) "stopped" else "denied", result["outcome"])
            assertEquals(1, result["stopped_at"])
            assertTrue(steps(result).isEmpty())
            assertEquals(0, f.launchCount)
            assertEquals(0, f.main.reads)
            assertTrue(f.actions.isEmpty())
            assertFalse(f.tasks.isApproved("sample.app"))
        }
    }

    @Test fun pausingOrLockingDuringAppApprovalPreventsTheFirstStep() {
        for (lock in listOf(false, true)) Fixture().use { f ->
            f.answer = {
                if (lock) f.locked = true else f.tasks.setPaused(true)
                Decision.ALLOW_APP_FOR_TASK
            }
            val result = f.run(mapOf("do" to "open", "app" to "sample.app"), tap("继续"))
            assertEquals("stopped", result["outcome"])
            assertEquals(0, f.launchCount)
            assertEquals(0, f.main.reads)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun anInterruptedResolvingReadDoesNotCompleteAnAbsentOptionalStep() {
        val outcomes = mutableListOf<PlanOutcome>()
        val skipped = mutableListOf<Boolean>()
        for (screen in PhoneScreen.entries) for (interruption in listOf("none", "pause", "lock")) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            var observed = false
            f.afterRuntimeFrame = {
                observed = true
                assertEquals(1, driver.reads)
                when (interruption) {
                    "pause" -> f.tasks.setPaused(true)
                    "lock" -> f.locked = true
                }
            }
            val output = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                "steps" to listOf(tap("absent", "optional" to true))))
            val result = checkNotNull(output.nativePlanResult)
            assertTrue(observed)
            assertNotNull(f.tasks.activeOwner())
            assertEquals(interruption == "pause", f.tasks.isPaused)
            assertEquals(interruption == "lock", f.locked)
            assertEquals(1, driver.reads)
            assertEquals(0, (if (screen == PhoneScreen.MAIN) f.background else f.main).reads)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
            assertEquals(2L, f.time.get() - 1000)
            assertEquals(0L, result.steps.single().waitMs)
            outcomes += result.outcome
            skipped += result.steps.single().skipped
        }
        assertEquals(listOf(PlanOutcome.DONE, PlanOutcome.STOPPED, PlanOutcome.STOPPED,
            PlanOutcome.DONE, PlanOutcome.STOPPED, PlanOutcome.STOPPED), outcomes)
        assertEquals(listOf(true, false, false, true, false, false), skipped)
    }

    @Test fun aLateBatchAnswerCannotDispatchIntoTheReplacementTask() {
        Fixture().use { f ->
            f.answer = { f.tasks.endTask(); f.tasks.begin(); Decision.ALLOW_APP_FOR_TASK }
            val result = f.run(mapOf("do" to "open", "app" to "sample.app"), tap("继续"))
            assertEquals("stopped", result["outcome"])
            assertEquals(0, f.launchCount)
            assertTrue(f.actions.isEmpty())
            assertFalse(f.tasks.isApproved("sample.app"))
        }
    }

    @Test fun appApprovalHumanWaitDoesNotConsumeThePlanBudget() {
        Fixture().use { f ->
            f.answer = { f.time.addAndGet(PhoneCore.budgetMs(PhoneToolCatalog.RUN) + 1); Decision.ALLOW_APP_FOR_TASK }
            val result = f.run(mapOf("do" to "open", "app" to "sample.app"), tap("继续"))
            assertEquals("done", result["outcome"])
            assertEquals(1, f.prompts.size)
            assertEquals(1, f.actions.size)
            assertEquals(1, f.launchCount)
        }
    }

    @Test fun policyChangesDuringAppApprovalAreCheckedBeforeActualDispatch() {
        for (deny in listOf(false, true)) Fixture().use { f ->
            f.answer = { request ->
                if (request.appPackages.isNotEmpty()) {
                    f.policies = if (deny) f.policies.copy(denyPackages = listOf("sample.app"))
                        else f.policies.copy(confirmEveryWritePackages = listOf("sample.app"))
                    Decision.ALLOW_APP_FOR_TASK
                } else Decision.ALLOW_ONCE
            }
            val result = f.run(mapOf("do" to "open", "app" to "sample.app"), tap("继续"))
            assertEquals(if (deny) "denied" else "done", result["outcome"])
            assertEquals(if (deny) 1 else 2, f.prompts.size)
            assertEquals(if (deny) 0 else 1, f.launchCount)
            assertEquals(if (deny) 0 else 1, f.actions.size)
            if (!deny) assertFalse(f.tasks.isApproved("sample.app"))
        }
    }

    @Test fun appApprovalCannotAuthorizeAnUnlistedActualTarget() {
        Fixture().use { f ->
            f.afterLaunch = { f.main.packageName = "other.app" }
            f.run(mapOf("do" to "open", "app" to "sample.app"), tap("继续"))
            assertEquals(2, f.prompts.size)
            assertEquals(setOf("sample.app"), f.prompts.first().appPackages)
            assertEquals("other.app", f.prompts.last().packageName)
            assertTrue(f.prompts.last().appPackages.isEmpty())
            assertFalse(f.tasks.isApproved("other.app"))
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun unknownLaunchTargetKeepsItsOriginalQuestions() {
        Fixture().use { f ->
            f.unknownLaunch = true
            f.run(mapOf("do" to "open", "app" to "sample.app"), tap("继续"))
            assertEquals(2, f.prompts.size)
            assertTrue(f.prompts.all { it.appPackages.isEmpty() })
            assertFalse(f.tasks.isApproved("sample.app"))
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun lockedNumberedPasswordDoesNotOfferAnAppGrant() {
        for (screen in PhoneScreen.entries) for (unlocked in listOf(false, true))
            for (action in listOf("tap", "type")) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.nodes = listOf(input(secret = true, hint = "Field"))
                f.policies = f.policies.copy(unlocks = PhoneUnlocks(secretFields = unlocked))
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND)))
                val frame = checkNotNull(driver.latest)
                val field = frame.formatted.elements.single { it.password }
                val step = mutableMapOf<String, Any?>("do" to action,
                    "on" to mapOf("screen" to frame.snapshot.id, "id" to field.id))
                if (action == "type") step["text"] = "sample"
                val result = f.runOn(screen, step)
                assertEquals(if (unlocked) "done" else "sensitive", result["outcome"])
                assertEquals(if (unlocked) listOf(setOf("sample.app")) else emptyList(), f.prompts.map { it.appPackages })
                assertEquals(unlocked, f.tasks.isApproved("sample.app"))
                assertEquals(if (unlocked) 1 else 0, f.actions.size)
            }
    }

    @Test fun ordinaryNumberedStepStillListsItsAppAlongsideALockedPassword() {
        Fixture().use { f ->
            f.main.nodes = listOf(button("继续"), input(secret = true, hint = "Field"))
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            val frame = checkNotNull(f.main.latest)
            fun tapId(id: Int) = mapOf("do" to "tap", "on" to mapOf("screen" to frame.snapshot.id, "id" to id))
            val ordinary = frame.formatted.elements.single { it.label == "继续" }
            val locked = frame.formatted.elements.single { it.password }
            val result = f.run(tapId(ordinary.id), tapId(locked.id))
            assertEquals("sensitive", result["outcome"])
            assertEquals(listOf(setOf("sample.app")), f.prompts.map { it.appPackages })
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun aChangedNumberedPasswordTargetUsesItsActualFirstWriteCard() {
        Fixture().use { f ->
            f.main.nodes = listOf(input(secret = true, hint = "Field"))
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            val frame = checkNotNull(f.main.latest)
            val field = frame.formatted.elements.single { it.password }
            f.main.resolvedTarget = { it.copy(isPassword = false, isSecretField = false, label = "Field") }
            val result = f.run(mapOf("do" to "tap", "on" to mapOf("screen" to frame.snapshot.id, "id" to field.id)))
            assertEquals("done", result["outcome"])
            assertTrue(f.prompts.single().firstInApp)
            assertEquals("sample.app", f.prompts.single().packageName)
            assertFalse(f.tasks.isApproved("sample.app"))
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun numberedPlanTargetsUseTheirActualReferencePackageBeforeReadingAgain() {
        Fixture().use { f ->
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            val frame = f.main.latest!!
            val target = frame.formatted.elements.first { it.label == "继续" }
            f.answer = {
                assertEquals(1, f.main.reads)
                assertEquals(setOf("sample.app"), it.appPackages)
                Decision.ALLOW_APP_FOR_TASK
            }
            val result = f.run(mapOf("do" to "tap", "on" to mapOf("screen" to frame.snapshot.id, "id" to target.id)))
            assertEquals("done", result["outcome"])
            assertEquals(1, f.prompts.size)
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun realCoreRunsConsecutiveLiteralActionsWithSeparateTimingAndNoExtraPostRead() {
        Fixture().use { f ->
            f.afterAction = { f.main.nodes = listOf(button(if (f.actions.size == 1) "第二步" else "完成")) }
            val result = f.run(tap("继续", "expect" to mapOf("exists" to mapOf("text" to "第二步"))),
                tap("第二步", "expect" to mapOf("exists" to mapOf("text" to "完成"))))
            assertEquals("done", result["outcome"])
            assertNull(result["stopped_at"])
            assertEquals(2, f.actions.size)
            assertEquals(3, f.main.reads)
            assertEquals(listOf(7L, 7L), steps(result).map { it["act_ms"] })
            assertEquals(listOf(7L, 7L), steps(result).map { it["wait_ms"] })
            assertEquals(listOf("expect", "expect"), steps(result).map { it["waited_for"] })
            assertEquals(2, f.prompts.size)
            assertTrue(f.lastOutput!!.text.startsWith("完成 2 步"))
            assertFalse(f.lastOutput!!.text.contains("act_ms"))
            assertFalse(f.lastOutput!!.text.contains("resolved"))
        }
    }

    @Test fun aConditionMayBindThePreviousReturnedScreenButNotTheThirdOldest() {
        for (screen in PhoneScreen.entries) for (observations in listOf(2, 3)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            repeat(observations) {
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false))
            }
            val before = driver.reads
            val result = f.runOn(screen, mapOf("do" to "wait", "until" to mapOf("exists" to
                mapOf("screen" to "${screen.prefix}1", "id" to 1))))
            assertEquals(if (observations == 2) "done" else "not_found", result["outcome"])
            assertEquals(if (observations == 2) 2 else 1, driver.reads - before)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun aReadRefusalDropsBothReturnedIdsUntilAnotherScreenIsRead() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            repeat(2) { f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND))) }
            f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
            assertTrue(f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND))).isError)
            f.policies = PhonePolicies()
            val bound = f.ledger.bind(driver, checkNotNull(f.tasks.activeOwner()))
            for (id in 1..3) assertNull(bound.target("${screen.prefix}$id", 1))
            val result = f.runOn(screen, mapOf("do" to "wait", "until" to mapOf("exists" to
                mapOf("screen" to "${screen.prefix}2", "id" to 1))))
            assertEquals("not_found", result["outcome"])
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND)))
            assertNotNull(bound.target(checkNotNull(driver.latest).snapshot.id, 1))
            assertNull(bound.target("${screen.prefix}2", 1))
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun collectReadRefusalsClearIdsEvenWhenTheFinalPageAloneIsReadable() {
        for (duringCollection in listOf(false, true)) for (runtime in listOf(false, true)) Fixture().use { f ->
            f.main.keepRecentRuntime = true
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("public row"))))
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            val first = checkNotNull(f.main.latest).snapshot.id
            if (duringCollection) {
                f.main.collectSources = setOf("earlier.app")
                f.main.afterCollect = { f.policies = f.policies.copy(denyPackages = listOf("earlier.app")) }
            } else f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
            val out = if (runtime) {
                f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表"), "max_pages" to 1))
                checkNotNull(f.lastOutput)
            } else f.core.call(PhoneToolCatalog.COLLECT, mapOf("screen" to first, "list" to 1, "max_pages" to 1))
            assertTrue(out.text, out.isError)
            val last = checkNotNull(f.main.latest).snapshot.id
            f.policies = PhonePolicies()
            val bound = f.ledger.bind(f.main, checkNotNull(f.tasks.activeOwner()))
            assertNull(bound.target(first, 1))
            assertNull(bound.target(last, 1))
            assertEquals(if (duringCollection) 1 else 0, f.main.collectRequests.size)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun screenshotProtectionDoesNotRevokeReadableNativeIds() {
        Fixture().use { f ->
            f.main.keepRecentRuntime = true
            f.main.secureRead = true
            repeat(2) { assertFalse(f.core.call(PhoneToolCatalog.SCREEN, emptyMap()).isError) }
            val bound = f.ledger.bind(f.main, checkNotNull(f.tasks.activeOwner()))
            assertNotNull(bound.target("s1", 1))
            assertNotNull(bound.target("s2", 1))
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun aSuccessfulWaitReturnsTheBoundUntilInItsPrivateCoreReceipt() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false))
            val reference = checkNotNull(driver.latest).snapshot.id
            val output = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                "steps" to listOf(mapOf("do" to "wait",
                    "until" to mapOf("exists" to mapOf("screen" to reference, "id" to 1)),
                    "expect" to mapOf("app" to "sample.app")))))
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            val receipt = result.steps.single()
            assertNotNull(receipt.satisfiedUntil)
            val target = (receipt.satisfiedUntil as PlanCondition.Exists).selector as PlanSelector.Literal
            assertEquals("继续", target.text)
            assertEquals(PlanCondition.App("sample.app"), receipt.satisfiedExpect)
            assertEquals(3, driver.reads)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
            for (key in listOf("satisfiedUntil", "satisfied_until")) {
                assertFalse(output.text.contains(key))
                assertFalse(Json.write(result.toJson()).contains(key))
                assertFalse(mcpText(output).contains(key))
            }
        }
    }

    @Test fun stoppingAfterACompletedWaitClearsItsPrivateUntilReceipt() {
        Fixture().use { f ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val pool = Executors.newSingleThreadExecutor()
            try {
                f.afterAction = { entered.countDown(); release.await() }
                val pending = pool.submit<ToolOutput> { f.core.call(PhoneToolCatalog.RUN,
                    mapOf("steps" to listOf(mapOf("do" to "wait", "until" to mapOf("app" to "sample.app"),
                        "expect" to mapOf("exists" to mapOf("text" to "继续"))), tap("继续"), tap("继续")))) }
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                f.tasks.stop("user stopped")
                f.worker.interruptCurrent(f.tasks)
                release.countDown()
                val result = checkNotNull(pending.get(5, TimeUnit.SECONDS).nativePlanResult)
                assertEquals(PlanOutcome.STOPPED, result.outcome)
                assertEquals(2, result.stoppedAt)
                assertEquals(2, result.steps.size)
                assertTrue(result.steps.first().completed)
                assertEquals(WaitedFor.EXPECT, result.steps.first().waitedFor)
                assertTrue(result.steps.all { it.satisfiedUntil == null && it.satisfiedExpect == null })
                assertEquals(1, f.actions.size)
            } finally { release.countDown(); pool.shutdownNow() }
        }
    }

    @Test fun nativeStepMetadataStaysOutOfModelTextAndJson() {
        Fixture().use { f ->
            val expect = mapOf("exists" to mapOf("text" to "继续"))
            f.run(tap("继续", "expect" to expect), tap("继续"))
            val result = f.lastOutput!!.nativePlanResult!!
            assertEquals(listOf(2L, 2L), result.steps.map { it.waitEventCount })
            assertEquals(listOf(4L, 2L), result.steps.map { it.treeNodeVisits })
            assertEquals(listOf("sample.app", "sample.app"), result.steps.map { it.packageAfter })
            assertEquals(PlanCondition.Exists(PlanSelector.Literal(text = "继续")), result.steps.first().satisfiedExpect)
            assertNull(result.steps.last().satisfiedExpect)
            assertEquals(listOf(false, false), result.steps.map { it.targetSensitive })
            for (key in listOf("waitEventCount", "treeNodeVisits", "packageAfter", "satisfiedExpect", "targetSensitive", "inputLabel")) {
                assertFalse(Json.write(result.toJson()).contains(key))
                assertFalse(f.lastOutput!!.text.contains(key))
            }
            assertEquals(3, f.main.reads)
        }
    }

    private fun assertReadCounters(f: Fixture, outcome: PlanOutcome, events: Long?, nodes: Long?) {
        f.run(mapOf("do" to "read"))
        val output = checkNotNull(f.lastOutput)
        val result = checkNotNull(output.nativePlanResult)
        assertEquals(outcome, result.outcome)
        assertEquals(if (outcome == PlanOutcome.DONE) null else 1, result.stoppedAt)
        assertEquals(1, f.main.reads)
        assertTrue(f.actions.isEmpty())
        assertEquals(0, f.launchCount)
        assertTrue(f.prompts.isEmpty())
        assertEquals(listOf(events to nodes), f.main.observationCounters)
        val step = result.steps.single()
        assertEquals(events, step.waitEventCount)
        assertEquals(nodes, step.treeNodeVisits)
        for (key in listOf("waitEventCount", "treeNodeVisits", "wait_event_count", "tree_node_visits")) {
            assertFalse(Json.write(result.toJson()).contains(key))
            assertFalse(output.text.contains(key))
        }
    }

    @Test fun aPlanReadRequestsBackgroundMetadataInItsOnlyObservation() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            // The background wire requires detailed bounds for a complete runtime frame.
            // This fixture checks the Core request boundary, not Android serialization.
            if (screen == PhoneScreen.BACKGROUND) {
                f.beforeObserve = { driver.completeRead = driver.observeDetails.last() }
            }
            val result = f.runOn(screen, mapOf("do" to "read"))
            println("INITIAL_READ_DETAIL " + Json.write(linkedMapOf(
                "scenario" to "read", "screen" to screen.name, "outcome" to result["outcome"],
                "detail_args" to driver.observeDetails, "fixture_reads" to driver.reads,
                "observe_calls" to driver.observeCalls, "fixture_actions" to f.actions.size,
                "fake_elapsed_ms" to f.time.get() - 1000, "model_requests" to null,
                "device_elapsed_ms" to null)))
            assertEquals("done", result["outcome"])
            assertEquals(listOf(screen == PhoneScreen.BACKGROUND), driver.observeDetails)
            assertEquals(1, driver.observeCalls)
            assertEquals(1, driver.reads)
            assertTrue(f.actions.isEmpty())
            assertEquals(2L, f.time.get() - 1000)
        }
    }

    @Test fun anInitialBackgroundOrdinalUsesTheDetailedReadWithoutAnExtraCapture() {
        Fixture().use { f ->
            val driver = f.background
            driver.nodes = listOf(button("继续", 10, "sample.app:id/first"),
                button("继续", 80, "sample.app:id/second"))
            f.beforeObserve = { driver.completeRead = driver.observeDetails.last() }
            val result = f.runOn(PhoneScreen.BACKGROUND,
                mapOf("do" to "tap", "on" to mapOf("text" to "继续", "index" to 1)))
            println("INITIAL_READ_DETAIL " + Json.write(linkedMapOf(
                "scenario" to "ordinal", "screen" to PhoneScreen.BACKGROUND.name,
                "outcome" to result["outcome"], "detail_args" to driver.observeDetails,
                "fixture_reads" to driver.reads, "observe_calls" to driver.observeCalls,
                "fixture_actions" to f.actions.size, "fake_elapsed_ms" to f.time.get() - 1000,
                "model_requests" to null, "device_elapsed_ms" to null)))
            assertEquals("done", result["outcome"])
            assertEquals(2, (f.actions.single() as PhoneAction.Tap).elementId)
            assertEquals(listOf(true), driver.observeDetails)
            assertEquals(1, driver.observeCalls)
            assertEquals(2, driver.reads)
        }
    }

    @Test fun aStandaloneBackgroundScreenKeepsItsCompactDefault() {
        Fixture().use { f ->
            val result = f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true, "image" to false))
            assertFalse(result.text, result.isError)
            assertEquals(listOf(false), f.background.observeDetails)
            assertEquals(1, f.background.observeCalls)
            assertEquals(1, f.background.reads)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun ordinaryReadKeepsKnownZeroEventsAndActualVisitedNodes() {
        Fixture().use { f ->
            f.main.nodes = listOf(input()) + List(28) { UiNode(text = "row $it", bounds = bounds) }
            assertReadCounters(f, PlanOutcome.DONE, 0L, 30L)
            assertFalse(f.main.latest!!.hasSecretFields)
        }
    }

    @Test fun passwordReadKeepsCountersFromTheSameObservation() {
        Fixture().use { f ->
            f.main.nodes = listOf(input(secret = true)) + List(28) { UiNode(text = "row $it", bounds = bounds) }
            assertReadCounters(f, PlanOutcome.DONE, 0L, 30L)
            assertTrue(f.main.latest!!.hasSecretFields)
        }
    }

    @Test fun refusedReadKeepsCountersWithoutPublishingBlockedNodes() {
        Fixture().use { f ->
            f.afterRuntimeFrame = { f.policies = PhonePolicies(denyPackages = listOf("sample.app")) }
            assertReadCounters(f, PlanOutcome.DENIED, 0L, 2L)
            assertFalse(f.lastOutput!!.text.contains("继续"))
        }
    }

    @Test fun hiddenScreenReadKeepsCountersWhileWithholdingContent() {
        Fixture().use { f ->
            f.main.hiddenRead = true
            assertReadCounters(f, PlanOutcome.SENSITIVE, 0L, 2L)
            assertFalse(f.lastOutput!!.text.contains("继续"))
        }
    }

    @Test fun readWithoutALocatableFrameKeepsObservedCounters() {
        Fixture().use { f ->
            f.main.exposeRuntimeFrame = false
            assertReadCounters(f, PlanOutcome.STOPPED, 0L, 2L)
            assertNotNull(f.main.latest)
        }
    }

    @Test fun missingObservationCountersStayUnknownEvenWhenTheFrameHasNodeCounts() {
        for (secret in listOf(false, true)) Fixture().use { f ->
            f.main.reportReadCounters = false
            f.main.nodes = listOf(input(secret = secret))
            assertReadCounters(f, PlanOutcome.DONE, null, null)
            assertEquals(2L, f.main.latest!!.treeNodeVisits)
        }
    }

    @Test fun targetClassificationUsesTheActualGateTargetInsteadOfThePlanSelector() {
        Fixture().use { f ->
            f.main.resolvedTarget = { it.copy(label = "发送", viewId = "sample.app:id/send") }
            f.run(tap("继续"))
            val step = f.lastOutput!!.nativePlanResult!!.steps.single()
            assertEquals(true, step.targetSensitive)
            assertEquals("继续", step.resolved!!.text)
            assertTrue(f.prompts.single().sentence.contains("发送"))
            assertEquals(1, f.actions.size)
            assertEquals(2, f.main.reads)
        }
    }

    @Test fun anExistingWaiverDoesNotTurnASensitiveTargetIntoAnOrdinaryOne() {
        Fixture().use { f ->
            f.policies = PhonePolicies(confirmMode = ConfirmMode.ALWAYS)
            f.main.resolvedTarget = { it.copy(viewId = "sample.app:id/send") }
            f.run(tap("继续"))
            assertEquals(true, f.lastOutput!!.nativePlanResult!!.steps.single().targetSensitive)
            assertTrue(f.prompts.isEmpty())
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun inputNamesComeFromTheDispatchedInputAndStayNative() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(input(text = "old private content"))
            driver.resolvedTarget = { it.copy(inputLabel = "actual_native_name") }
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                "steps" to listOf(mapOf("do" to "type", "text" to "new private content"))))
            val step = out.nativePlanResult!!.steps.single()
            assertEquals(PlanOutcome.DONE, out.nativePlanResult!!.outcome)
            assertEquals("actual_native_name", step.inputLabel)
            assertEquals(false, step.targetSensitive)
            assertEquals("搜索", step.resolved!!.text)
            assertFalse(Json.write(out.nativePlanResult!!.toJson()).contains("actual_native_name"))
            assertFalse(out.text.contains("actual_native_name"))
            assertEquals(2, driver.reads)
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun aBackgroundAcknowledgementKeepsTheNativeInputNameInsteadOfTheDisplayedValue() {
        Fixture().use { f ->
            val driver = f.background
            driver.nodes = listOf(input(text = "already entered"))
            driver.resolvedTarget = { it.copy(inputLabel = "previous native name") }
            driver.reportDispatchObservation = false
            val viewId = "sample.app:id/query"
            val name = BackgroundTree.inputLabel(null, "Actual field", "already entered", false, viewId)
            val element = BackgroundElement(1, "输入框", BackgroundTree.label("already entered", name.orEmpty(), true, false, false),
                BackgroundRegion.MIDDLE, packageName = "sample.app", isEditable = true, viewId = viewId, inputLabel = name)
            val snapshot = ScreenSnapshot("b1:dispatch", BackgroundTree.render("b1:dispatch", "Sample", true, true,
                listOf(element), background = true, poorTree = false), "Sample", "sample.app")
            val frame = BackgroundRuntime.frame(snapshot, listOf(BackgroundRuntime.Fact(element, false, false, true)),
                complete = true, hidden = 0, portrait = true, keyboardUp = true)
            assertEquals("already entered", frame.formatted.element(1)!!.label)
            assertEquals("Actual field", element.inputLabel)
            val packet = mapOf<String, Any?>(
                Proto.DISPATCH_OBSERVATION_VERSION to 1, Proto.TARGET_IDENTITY_VERSION to 1,
                Proto.PKG to "sample.app", Proto.TARGET_UID to 10123,
                Proto.TREE_COMPLETE to true, Proto.POOR to false, Proto.DISPATCH_HAS_SECRETS to false,
                Proto.ELEMENT_OVERFLOW to 0, Proto.COUNT to 1, Proto.SECURE to false,
                Proto.DISPATCH_READ_PACKAGES to arrayOf("sample.app"),
                Proto.A_ROLE to arrayOf(element.role), Proto.A_LABEL to arrayOf(element.label),
                Proto.A_STATES to arrayOf(""), Proto.A_VIEW_ID to arrayOf(element.viewId),
                Proto.A_INPUT_LABEL to arrayOf(element.inputLabel),
                Proto.A_FLAGS to intArrayOf(Proto.FLAG_EDITABLE or Proto.FLAG_FOCUSED),
                Proto.A_REGION to intArrayOf(1), Proto.A_INDENT to intArrayOf(0), Proto.A_BOUNDS to IntArray(4))
            val identity = PhoneAppIdentity("sample.app", 10123)
            assertTrue(BackgroundDispatchObservation.valid(identity, packet::get))
            val actual = TargetInfo("b1", element.id, element.role, element.label, element.packageName, "Sample",
                element.isPassword, element.isSecretField, element.isEditable, element.viewId, element.inputLabel)
            val received = checkNotNull(BackgroundDispatchTarget.target(BackgroundDispatchTarget.target(actual)))
            var callbacks = 0
            driver.afterAcknowledgement = { wait ->
                assertEquals(1, f.actions.size)
                val reads = driver.reads
                val prompts = f.prompts.size
                wait?.onDispatchTargetObserved?.invoke(received)
                BackgroundDispatchObservation.accept(wait, identity, true, { packet }, { data, key -> data[key] }, { frame })
                assertEquals(reads, driver.reads)
                assertEquals(prompts, f.prompts.size)
                callbacks++
            }
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to "background", "steps" to listOf(
                mapOf("do" to "type", "on" to mapOf("view_id" to viewId), "text" to "replacement"))))
            assertEquals(out.text, PlanOutcome.DONE, out.nativePlanResult!!.outcome)
            assertEquals("Actual field", out.nativePlanResult!!.steps.single().inputLabel)
            assertFalse(out.text, "Actual field" in out.text)
            assertEquals(1, callbacks)
            assertEquals(2, driver.reads)
            assertEquals(1, f.actions.size)
            assertEquals(1, f.prompts.size)
        }
    }

    @Test fun aChangedDispatchSelectorKeepsItsScopeSourcesUntilFinalDelivery() {
        val privateScope = "PRIVATE_DISPATCH_SCOPE"
        val viewId = "sample.app:id/query"
        for (revoke in listOf(false, true)) Fixture().use { f ->
            val runs = PhoneSkillRuns(f.core.skillTrace)
            val key = PhoneSkillRuns.Key("chat", "dispatch-source-cleanup")
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val epoch = checkNotNull(runs.start(owner, key.session, key.run))
            val recordedPlans = mutableListOf<PhonePlan>()
            f.recordPlan = { actualOwner, plan, result, start, end ->
                recordedPlans += plan
                runs.recordPlan(actualOwner, plan, result, start, end)
            }
            val driver = f.background
            driver.nodes = listOf(UiNode(ref = 1, text = "Active", scrollable = true,
                className = "android.widget.ListView", viewId = "active", bounds = bounds,
                children = listOf(input(hint = "Search"))))
            driver.reportDispatchObservation = false // submit has no passive dispatch observation.
            val elements = listOf(
                BackgroundElement(1, "列表", BackgroundTree.label(privateScope, "", false, false, false),
                    BackgroundRegion.MIDDLE, packageName = "capture.app", isScrollable = true, viewId = "active"),
                BackgroundElement(2, "输入框", BackgroundTree.label("", "Filter", true, false, false),
                    BackgroundRegion.MIDDLE, indent = 1, packageName = "sample.app", isEditable = true,
                    viewId = viewId, inputLabel = "Filter"),
                BackgroundElement(3, "列表", "Other", BackgroundRegion.MIDDLE,
                    packageName = "sample.app", isScrollable = true, viewId = "other"),
                BackgroundElement(4, "输入框", BackgroundTree.label("", "Filter", true, false, false),
                    BackgroundRegion.MIDDLE, indent = 1, packageName = "sample.app", isEditable = true,
                    viewId = viewId, inputLabel = "Filter"))
            val facts = elements.map { BackgroundRuntime.Fact(it, false, false, false) }
            var callbacks = 0
            driver.afterAcknowledgement = { wait ->
                assertEquals(1, f.actions.size)
                val reads = driver.reads
                val prompts = f.prompts.size
                val actual = (BackgroundTargetMatch.literal(checkNotNull(wait?.dispatchSelector), facts,
                    "sample.app", complete = true, omitted = 0) as DispatchTargetMatch.Result.Found).target
                assertEquals(2, actual.id)
                assertEquals(true, actual.selectorRecordable)
                assertEquals(true, actual.selectorResolvedRecordable)
                assertEquals(privateScope, (actual.selectorResolved!!.within as PlanSelector.Literal).text)
                val metadata = TargetInfo("b1", actual.id, actual.role, actual.label, actual.packageName, "Sample",
                    actual.isPassword, actual.isSecretField, actual.isEditable, actual.viewId, actual.inputLabel,
                    selectorRecordable = actual.selectorRecordable, selectorResolved = actual.selectorResolved,
                    selectorResolvedRecordable = actual.selectorResolvedRecordable,
                    selectorReadPackages = elements.mapNotNull { it.packageName }.toSet() + "sample.app")
                val received = checkNotNull(BackgroundDispatchTarget.target(BackgroundDispatchTarget.target(metadata)))
                assertEquals(setOf("sample.app", "capture.app"), received.selectorReadPackages)
                wait?.onDispatchTargetObserved?.invoke(received)
                assertEquals(reads, driver.reads)
                assertEquals(prompts, f.prompts.size)
                callbacks++
            }
            f.afterAction = {
                driver.packageName = "next.app"
                driver.nodes = listOf(button("Done"))
                if (revoke) f.policies = f.policies.copy(denyPackages = listOf("capture.app"))
            }
            f.runOn(PhoneScreen.BACKGROUND, mapOf("do" to "type", "on" to mapOf("role" to "input",
                "in" to mapOf("view_id" to "active", "role" to "list")), "text" to "replacement", "submit" to true))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            val step = result.steps.single()
            assertEquals(setOf("sample.app", "capture.app"), step.resolvedReadPackages)
            assertEquals(!revoke, step.targetRecordable)
            if (revoke) assertNull(step.resolved)
            else assertEquals(privateScope, (step.resolved!!.within as PlanSelector.Literal).text)
            assertEquals(!revoke, Json.write(result.toJson()).contains(privateScope))
            assertFalse(Json.write(result.toJson()).contains("resolvedReadPackages"))
            assertEquals(1, callbacks)
            assertEquals(2, driver.reads)
            assertEquals(1, f.actions.size)
            assertEquals(1, f.prompts.size)
            val prepared = PhoneSkillScriptCompiler.prepareRun(recordedPlans.single(), result)
            val appended = PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepared).single()
            assertEquals(if (revoke) PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION else null,
                prepared.record.rejection)
            assertEquals(prepared.record.rejection, appended.record.rejection)
            assertTrue(runs.complete(owner, epoch, "completed"))
            f.tasks.finish(owner.taskId)
            val drained = checkNotNull(runs.awaitFinish(key, epoch))
            assertTrue(drained.planCoverageComplete)
            val records = mapOf("prepared" to prepared.record, "appended" to appended.record,
                "drained" to drained.plans.single())
            println("receiptSources revoke=$revoke raw=${step.resolvedReadPackages?.size} retained=" +
                records.mapValues { it.value.result.steps.single().resolvedReadPackages?.size ?: 0 })
            assertEquals(listOf(1, 2, 1), listOf(f.actions.size, driver.reads, f.prompts.size))
            for ((stage, record) in records)
                assertNull("$stage revoke=$revoke", record.result.steps.single().resolvedReadPackages)
        }
    }

    @Test fun aMissingInputNameNeverFallsBackToTheVisibleValue() {
        Fixture().use { f ->
            f.main.nodes = listOf(input())
            f.main.resolvedTarget = { it.copy(label = "old private content", inputLabel = null) }
            f.run(mapOf("do" to "type", "text" to "new private content"))
            assertNull(f.lastOutput!!.nativePlanResult!!.steps.single().inputLabel)
            assertEquals(false, f.lastOutput!!.nativePlanResult!!.steps.single().targetSensitive)
        }
    }

    @Test fun legacyNumberedTypeAlsoKeepsTheActualNativeInputName() {
        Fixture().use { f ->
            f.main.nodes = listOf(input())
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            val out = f.core.call(PhoneToolCatalog.TYPE,
                mapOf("screen" to "s1", "id" to 1, "text" to "private input"))
            val step = out.nativePlanResult!!.steps.single()
            assertEquals(false, step.targetSensitive)
            assertEquals("搜索", step.inputLabel)
            assertFalse(out.text.contains("inputLabel"))
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun failedAndUndispatchedStepsHaveNoTargetFacts() {
        Fixture().use { f ->
            f.answer = { Decision.DENY }
            f.run(tap("继续"))
            val step = f.lastOutput!!.nativePlanResult!!.steps.single()
            assertNull(step.targetSensitive)
            assertNull(step.inputLabel)
            assertTrue(f.actions.isEmpty())
        }
        Fixture().use { f ->
            f.main.actionOk = false
            f.run(tap("继续"))
            assertNull(f.lastOutput!!.nativePlanResult!!.steps.single().targetSensitive)
            assertEquals(1, f.actions.size)
        }
        Fixture().use { f ->
            f.run(tap("missing", "optional" to true), mapOf("do" to "read"))
            val steps = f.lastOutput!!.nativePlanResult!!.steps
            assertTrue(steps.first().skipped)
            assertTrue(steps.all { it.targetSensitive == null && it.inputLabel == null })
            assertTrue(f.actions.isEmpty())
        }
        Fixture().use { f ->
            f.main.nodes = listOf(input())
            f.afterAction = { throw IllegalStateException("receipt lost") }
            f.run(mapOf("do" to "type", "text" to "private input"))
            val step = f.lastOutput!!.nativePlanResult!!.steps.single()
            assertFalse(step.completed)
            assertNull(step.targetSensitive)
            assertNull(step.inputLabel)
        }
    }

    @Test fun anUnmetExpectationDoesNotEraseAcknowledgedTargetFacts() {
        Fixture().use { f ->
            f.main.nodes = listOf(input())
            f.run(mapOf("do" to "type", "text" to "private input",
                "expect" to mapOf("exists" to mapOf("text" to "missing"))))
            val result = f.lastOutput!!.nativePlanResult!!
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals("搜索", result.steps.single().inputLabel)
            assertEquals(false, result.steps.single().targetSensitive)
            assertNull(result.steps.single().satisfiedExpect)
        }
    }

    @Test fun finalReadRevocationClearsTheNativeInputName() {
        Fixture().use { f ->
            f.main.nodes = listOf(input())
            f.afterAction = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")) }
            f.run(mapOf("do" to "type", "text" to "private input"))
            assertEquals(PlanOutcome.DENIED, f.lastOutput!!.nativePlanResult!!.outcome)
            assertNull(f.lastOutput!!.nativePlanResult!!.steps.single().inputLabel)
        }
    }

    @Test fun inputNameDigestsKeepTheExistingCapturesOwnSourcePermission() {
        val name = "Query: " + "x".repeat(400)
        for (revoke in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(input(focused = false, hint = name))
            f.main.reportDispatchObservation = false // MAIN submit has only its existing target capture.
            f.main.dispatchCapture = {
                f.main.additionalReadPackages = setOf("capture.app")
                try { f.main.runtimeBaseline() } finally { f.main.additionalReadPackages = emptySet() }
            }
            f.afterAction = {
                f.main.packageName = "next.app"
                f.main.nodes = listOf(button("Done"))
                if (revoke) f.policies = f.policies.copy(denyPackages = listOf("capture.app"))
            }
            f.run(mapOf("do" to "type", "on" to mapOf("view_id" to "sample.app:id/query"),
                "text" to "private input", "submit" to true, "expect" to mapOf("app" to "next.app")))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            val step = result.steps.single()
            assertEquals(ScreenFormat.clip(name, ScreenFormat.LABEL_CAP), step.inputLabel)
            assertEquals(revoke, step.inputLabelSources.isEmpty())
            assertTrue(step.clippedSources.isEmpty())
            assertFalse(Json.write(result.toJson()).contains("inputLabelSources"))
            assertEquals(1, f.actions.size)
            assertEquals(3, f.main.reads)
        }
    }

    @Test fun revokingOnlyAnInputNameCaptureKeepsIndependentSelectorDigests() {
        val name = "Query: " + "x".repeat(400)
        val next = "Continue: " + "y".repeat(400)
        for (revoke in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(input(focused = false, hint = name))
            // Model submit's existing target capture and the later tap's passive observation.
            f.main.reportDispatchObservation = false
            f.main.dispatchCapture = {
                f.main.additionalReadPackages = if (f.actions.isEmpty()) setOf("capture.app") else emptySet()
                try { f.main.runtimeBaseline() } finally { f.main.additionalReadPackages = emptySet() }
            }
            f.afterAction = {
                f.main.reportDispatchObservation = true
                f.main.nodes = if (f.actions.size == 1)
                    listOf(button(next, viewId = "sample.app:id/continue")) else listOf(button("Done"))
                if (revoke && f.actions.size == 2)
                    f.policies = f.policies.copy(denyPackages = listOf("capture.app"))
            }
            f.run(mapOf("do" to "type", "on" to mapOf("view_id" to "sample.app:id/query"),
                "text" to "private input", "submit" to true, "expect" to mapOf("app" to "sample.app")),
                mapOf("do" to "tap", "on" to mapOf("view_id" to "sample.app:id/continue",
                    "text" to ScreenFormat.clip(next, ScreenFormat.LABEL_CAP)),
                    "expect" to mapOf("exists" to mapOf("text" to "Done"))))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(2, result.steps.size)
            assertEquals(2, f.actions.size)
            assertEquals(5, f.main.reads)
            assertEquals(0, f.background.reads)
            assertEquals(1034L, f.time.get())
            println("labelSourceCleanup revoke=$revoke actions=${f.actions.size} reads=${f.main.reads} elapsedMs=${f.time.get() - 1000}")
            assertEquals(revoke, result.steps.first().inputLabelSources.isEmpty())
            assertTrue(result.steps.first().clippedSources.isEmpty())
            assertTrue("the tap only observed sample.app; label source revoked=$revoke", result.steps.last().clippedSources.isNotEmpty())
            assertFalse(Json.write(result.toJson()).contains("clippedSources"))
        }
    }

    @Test fun theLastNullInputNameCaptureCannotReuseAnEarlierFrameOrBaseline() {
        for (clear in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(input(focused = false, hint = "Query: " + "x".repeat(400)))
            f.main.reportDispatchObservation = false
            f.main.dispatchCapture = {
                val captured = f.main.runtimeBaseline()
                f.main.waiting.current()?.request?.onExistingDispatchCapture?.invoke(captured)
                captured.takeUnless { clear }
            }
            f.afterAction = { f.main.nodes = listOf(button("Done")) }
            f.run(mapOf("do" to "type", "on" to mapOf("view_id" to "sample.app:id/query"),
                "text" to "private input", "submit" to true, "expect" to mapOf("changed" to true)))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(clear, result.steps.single().inputLabelSources.isEmpty())
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun ownerRetirementClearsInputNameDigestsFromCompletedSteps() {
        for (stop in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(input(focused = false, hint = "Query: " + "x".repeat(400)))
            f.main.reportDispatchObservation = false
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            f.afterAction = {
                f.main.nodes = listOf(button(if (f.actions.size == 1) "Next" else "Done"))
                if (stop && f.actions.size == 2) f.tasks.stop("owner retired")
            }
            f.run(mapOf("do" to "type", "on" to mapOf("view_id" to "sample.app:id/query"),
                "text" to "private input", "submit" to true), tap("Next"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(if (stop) PlanOutcome.STOPPED else PlanOutcome.DONE, result.outcome)
            assertTrue(result.steps.first().completed)
            if (stop) assertTrue(result.steps.all { it.inputLabelSources.isEmpty() })
            else assertEquals(1, result.steps.first().inputLabelSources.size)
            assertEquals(2, f.actions.size)
        }
    }

    @Test fun inputNamesDoNotDoubleChargeAnExistingDispatchWitness() {
        Fixture().use { f ->
            val name = "Public " + "z".repeat(5000)
            val target = mapOf("view_id" to "sample.app:id/query", "text" to ScreenFormat.clip(name, ScreenFormat.LABEL_CAP))
            f.main.nodes = listOf(input(desc = name))
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            f.afterAction = { f.main.nodes = listOf(button("Done")) }
            val action = mapOf("do" to "type", "on" to target, "text" to "private input",
                "expect" to mapOf("app" to "sample.app"))
            f.run(action)
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            val step = result.steps.single()
            assertEquals(2, step.clippedSources.size)
            assertTrue(step.inputLabelSources.isEmpty())
            val work = step.clippedSources.sumOf { it.work }
            assertTrue(work < PhoneSkillClippedSources.MAX_WORK)
            assertTrue(work + step.clippedSources.first().work > PhoneSkillClippedSources.MAX_WORK)
            val prepared = PhoneSkillScriptCompiler.prepareRun(PhonePlanParser.parse(mapOf("steps" to listOf(action))), result)
            assertNull(prepared.record.rejection)
            assertEquals(ScreenFormat.clip(name, ScreenFormat.LABEL_CAP), prepared.record.script!!.parameters.single().label)
            println("inputNameDedup globalWork=$work labelFacts=${step.inputLabelSources.size}")
        }
    }

    @Test fun learnedPostconditionsAreClearedWhenTheirOriginalCaptureSourceIsRevoked() {
        for (revoke in listOf(false, true)) Fixture().use { f ->
            // The fixture's native target capture exists independently of its consumers.
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            f.afterAction = {
                f.main.packageName = "next.app"
                f.main.nodes = listOf(button("Observed result"))
                if (revoke) f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
            }
            f.run(tap("继续"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals("next.app", result.steps.single().packageAfter)
            val observed = result.steps.single().observedPostconditions
            if (revoke) assertTrue(observed.isEmpty()) else {
                assertTrue(observed.any { it is PlanCondition.Exists &&
                    (it.selector as? PlanSelector.Literal)?.text == "Observed result" })
                assertTrue(PlanCondition.Changed in observed)
            }
            assertEquals(1, f.actions.size)
            assertEquals(3, f.main.reads)
            assertFalse(Json.write(result.toJson()).contains("observedPostconditions"))
        }
    }

    @Test fun retiringAnOwnerClearsAlreadyCompletedStepsObservedPostconditions() {
        for (stop in listOf(false, true)) Fixture().use { f ->
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            f.afterAction = {
                f.main.nodes = listOf(button(if (f.actions.size == 1) "Next" else "Observed result"))
                if (stop && f.actions.size == 2) f.tasks.stop("owner retired")
            }
            f.run(tap("继续"), tap("Next"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(if (stop) PlanOutcome.STOPPED else PlanOutcome.DONE, result.outcome)
            assertTrue(result.steps.first().completed)
            if (stop) assertTrue(result.steps.all { it.observedPostconditions.isEmpty() })
            else assertTrue(result.steps.all { it.observedPostconditions.isNotEmpty() })
            assertEquals(2, f.actions.size)
        }
    }

    @Test fun afterSourceDigestsAreClearedWithTheirOriginalCapturePermission() {
        for (revoke in listOf(false, true)) Fixture().use { f ->
            val displayed = "Saved: " + "x".repeat(400)
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            f.afterAction = {
                f.main.packageName = "next.app"
                f.main.nodes = listOf(button(displayed))
                if (revoke) f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
            }
            f.run(tap("继续"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            val step = result.steps.single()
            assertEquals(revoke, step.observedPostconditions.isEmpty())
            assertEquals(revoke, step.postconditionClippedSources.isEmpty())
            assertTrue(step.clippedSources.isEmpty())
            assertFalse(Json.write(result.toJson()).contains("postconditionClippedSources"))
            assertEquals(1, f.actions.size)
            assertEquals(3, f.main.reads)
        }
    }

    @Test fun ownerRetirementClearsAfterSourceDigestsFromCompletedSteps() {
        for (stop in listOf(false, true)) Fixture().use { f ->
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            f.afterAction = {
                f.main.nodes = listOf(button(if (f.actions.size == 1) "Next" else "Done"),
                    button("Saved: " + "x".repeat(400), 80))
                if (stop && f.actions.size == 2) f.tasks.stop("owner retired")
            }
            f.run(tap("继续"), tap("Next"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(if (stop) PlanOutcome.STOPPED else PlanOutcome.DONE, result.outcome)
            assertTrue(result.steps.first().completed)
            if (stop) assertTrue(result.steps.all { it.postconditionClippedSources.isEmpty() })
            else assertTrue(result.steps.first().postconditionClippedSources.isNotEmpty())
            assertEquals(2, f.actions.size)
        }
    }

    @Test fun localDismissalKeepsTheOriginalDefaultOrExplicitConditionBudget() {
        for (screen in PhoneScreen.entries) for (condition in listOf(true, false))
            for (timeout in listOf<Long?>(null, 8_000L)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                val limits = mutableListOf<Long>()
                val timeouts = mutableListOf<Long?>()
                val firstWait = if (condition) 7_997L else 7L
                f.afterAction = {
                    val scope = checkNotNull(driver.waiting.current())
                    limits += scope.limit(8_000L)
                    timeouts += scope.request.timeoutMs
                    driver.settleDurationMs = if (f.actions.size == 1) firstWait else 7L
                    driver.nodes = if (f.actions.size == 1)
                        listOf(button("Skip", viewId = "sample.app:id/skip"))
                    else listOf(button("Ready"))
                }
                val step = tap("继续").toMutableMap()
                if (condition) step["expect"] = mapOf("exists" to mapOf("text" to "Ready"))
                if (timeout != null) step["timeout_ms"] = timeout
                val result = f.runOn(screen, step)
                val childTimeout = if (condition || timeout != null) 8_000L - firstWait else null
                assertEquals("done", result["outcome"])
                assertEquals(listOf(8_000L, childTimeout ?: 8_000L), limits)
                assertEquals(listOf(timeout, childTimeout), timeouts)
                val completed = checkNotNull(f.lastOutput!!.nativePlanResult).steps.single()
                assertEquals(if (condition) 8_000L else 14L, completed.waitMs)
                assertEquals(2, f.actions.size)
                assertTrue(f.actions.all { it is PhoneAction.Tap })
                assertEquals(3, driver.reads)
                assertEquals(1, driver.observeCalls)
                assertTrue(completed.completed)
                assertEquals(true, completed.localActions.single().closed)
            }
    }

    @Test fun aDismissalCannotReplaceTheOriginalActionsLearningBaseline() {
        Fixture().use { f ->
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            val visibleResult = button("Observed result", 80)
            f.afterAction = {
                f.main.nodes = if (f.actions.size == 1)
                    listOf(button("Skip", viewId = "sample.app:id/skip"), visibleResult)
                else listOf(visibleResult)
            }
            val step = tap("继续")
            f.run(step)
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(2, f.actions.size)
            assertEquals("Skip", result.steps.single().localActions.single().label)
            assertEquals(true, result.steps.single().localActions.single().closed)
            // Absent before the original tap, already visible before the auxiliary Skip.
            val expected = PlanCondition.Exists(PlanSelector.Literal(text = "Observed result", role = "button"))
            assertEquals(expected, result.steps.single().observedPostconditions.first())
            val prepared = PhoneSkillScriptCompiler.prepareRun(
                PhonePlanParser.parse(mapOf("steps" to listOf(step))), result)
            assertNull(prepared.record.rejection)
            assertEquals(expected, checkNotNull(prepared.record.script).bind(emptyMap()).steps.single().expect)
        }
    }

    @Test fun unsuccessfulAndSkippedStepsNeverPublishObservedPostconditions() {
        Fixture().use { f ->
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            f.main.actionOk = false
            f.afterAction = { f.main.nodes = listOf(button("Observed result")) }
            f.run(tap("继续"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertTrue(f.lastOutput!!.isError)
            assertNotEquals(PlanOutcome.DONE, result.outcome)
            assertTrue(result.steps.single().completed) // An unsuccessful receipt was fully returned.
            assertTrue(result.steps.single().observedPostconditions.isEmpty())
            assertEquals(1, f.actions.size)
        }
        Fixture().use { f ->
            f.run(tap("Missing", "optional" to true), mapOf("do" to "read"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertTrue(result.steps.first().skipped)
            assertTrue(result.steps.first().observedPostconditions.isEmpty())
            assertTrue(f.actions.isEmpty())
        }
    }

    private fun lateFinalInputRevocation(legacy: Boolean) {
        Fixture().use { f ->
            f.main.nodes = listOf(input())
            f.main.resolvedTarget = { it.copy(inputLabel = "native_account_name") }
            f.afterRuntimeFrame = {
                if (f.main.counter == 2) {
                    // The post-action publish already took its allowed policy snapshot.
                    // Dispatch is still readable; only the final result snapshot denies it.
                    f.policyReadCountdown = 2
                    f.afterRuntimeFrame = {}
                }
            }
            val out = if (legacy) {
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to "s1", "id" to 1, "text" to "private input"))
            } else f.core.call(PhoneToolCatalog.RUN,
                mapOf("steps" to listOf(mapOf("do" to "type", "text" to "private input"))))
            val result = out.nativePlanResult!!
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertTrue("sample.app" in f.policies.denyPackages)
            assertNull(result.steps.single().inputLabel)
            assertEquals(false, result.steps.single().targetSensitive)
            assertEquals(1, f.actions.size)
            assertEquals(2, f.main.reads)
        }
    }

    @Test fun aLateFinalPolicyRevocationClearsTheRunInputName() = lateFinalInputRevocation(false)

    @Test fun aLateFinalPolicyRevocationClearsTheLegacyInputName() = lateFinalInputRevocation(true)

    @Test fun aDeniedOriginalInputSourceCannotBeReplacedByTheAllowedFinalPage() {
        Fixture().use { f ->
            f.main.nodes = listOf(input())
            f.main.resolvedTarget = { it.copy(inputLabel = "native_name_from_a") }
            f.afterAction = {
                f.main.packageName = "next.app"
                f.main.nodes = listOf(button("完成"))
                f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
            }
            f.run(mapOf("do" to "type", "text" to "private input", "submit" to true))
            val result = f.lastOutput!!.nativePlanResult!!
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals("next.app", result.steps.single().packageAfter)
            assertEquals(false, result.steps.single().targetSensitive)
            assertNull(result.steps.single().inputLabel)
            assertEquals(1, f.actions.size)
            assertEquals(2, f.main.reads)
        }
    }

    @Test fun aPageChangeDuringConfirmationDoesNotSatisfyChanged() {
        Fixture().use { f ->
            f.answer = { f.main.nodes = listOf(button("继续"), button("确认期间先变的页面", 60)); Decision.ALLOW_ONCE }
            val result = f.run(tap("继续", "expect" to mapOf("changed" to true)))
            assertEquals("expect_failed", result["outcome"])
            assertEquals(1, f.actions.size)
            assertEquals("s1", (f.actions.single() as PhoneAction.Tap).screenId)
            assertEquals(3, f.main.reads)
        }
    }

    @Test fun aPostDispatchChangeUsesTheFreshBaselineForTheFinalCheck() {
        Fixture().use { f ->
            f.answer = { f.main.nodes = listOf(button("继续"), button("派发前B", 60)); Decision.ALLOW_ONCE }
            f.afterAction = { f.main.nodes = listOf(button("继续")) }
            // The response happens to match the original published page A. Only B -> A proves changed.
            val result = f.run(tap("继续", "expect" to mapOf("changed" to true)))
            assertEquals("done", result["outcome"])
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun mainOpenContinuesWhenItsFreshBaselineHasAnUnrelatedPassword() {
        Fixture().use { f ->
            f.unknownLaunch = true
            f.answer = { f.main.nodes = listOf(button("继续"), input(secret = true)); Decision.ALLOW_ONCE }
            f.afterLaunch = { f.main.nodes = listOf(button("已打开"), input(secret = true)) }
            val result = f.run(mapOf("do" to "open", "app" to "sample.app", "expect" to mapOf("changed" to true)))
            assertEquals(1, f.prompts.size)
            assertEquals(1, f.launchCount)
            assertEquals("done", result["outcome"])
            assertTrue((result["screen"] as String).contains("不可代填"))
        }
    }

    @Test fun mainOpenTakesItsChangedBaselineAfterConfirmationBeforeLaunch() {
        Fixture().use { f ->
            f.unknownLaunch = true
            f.answer = { f.main.nodes = listOf(button("确认期间先变的页面")); Decision.ALLOW_ONCE }
            val result = f.run(mapOf("do" to "open", "app" to "sample.app", "expect" to mapOf("changed" to true)))
            assertEquals("expect_failed", result["outcome"])
            assertEquals(1, f.launchCount)
            assertEquals(1, f.prompts.size)
            assertEquals(3, f.main.reads)
        }
    }

    @Test fun lockingDuringMainOpenBaselinePreventsTheSystemStart() {
        Fixture().use { f ->
            f.unknownLaunch = true
            val policies = f.policies
            var approvedOwner: PhoneTasks.Owner? = null
            f.answer = {
                approvedOwner = checkNotNull(f.tasks.activeOwner())
                assertFalse(f.locked)
                Decision.ALLOW_ONCE
            }
            f.main.afterBaseline = {
                assertEquals(1, f.prompts.size)
                assertEquals(2, f.main.reads)
                assertEquals(0, f.launchCount)
                assertTrue(f.tasks.isCurrent(checkNotNull(approvedOwner)))
                assertFalse(f.tasks.isPaused)
                assertFalse(f.tasks.isStopped())
                assertFalse(Thread.currentThread().isInterrupted)
                assertFalse(f.locked)
                assertSame(policies, f.policies)
                f.locked = true
                f.main.available = false
            }

            f.run(mapOf("do" to "open", "app" to "sample.app", "expect" to mapOf("changed" to true)),
                mapOf("do" to "key", "key" to "back"))
            val output = checkNotNull(f.lastOutput)
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertTrue(output.isError)
            assertEquals(1, result.stoppedAt)
            assertEquals(1, f.main.baselineCalls)
            assertEquals(2, f.main.reads)
            assertEquals(0, f.background.reads)
            assertEquals(1004L, f.time.get())
            assertEquals(1, f.prompts.size)
            assertTrue(f.tasks.isCurrent(checkNotNull(approvedOwner)))
            assertFalse(f.tasks.isPaused)
            assertFalse(f.tasks.isStopped())
            assertSame(policies, f.policies)
            assertTrue(f.actions.isEmpty())
            assertEquals("STOPPED after the private baseline must also prevent the system start", 0, f.launchCount)
            val step = result.steps.single()
            assertEquals("open", step.action)
            assertEquals(0L, step.waitMs)
            assertNull(step.satisfiedExpect)
            assertTrue(step.observedPostconditions.isEmpty())
        }
    }

    @Test fun anUnlockedOpenStillUsesItsBaselineOnTheSelectedScreen() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            f.unknownLaunch = screen == PhoneScreen.MAIN
            if (screen == PhoneScreen.BACKGROUND) f.main.packageName = "other.app"
            driver.afterBaseline = {
                assertFalse(f.locked)
                assertEquals(1, f.prompts.size)
                assertEquals(2, driver.reads)
                assertEquals(0, f.launchCount)
                driver.nodes = listOf(button("opened screen"))
            }

            val output = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                "steps" to listOf(mapOf("do" to "open", "app" to "sample.app",
                    "expect" to mapOf("changed" to true)))))
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertFalse(output.isError)
            assertEquals(1, f.launchCount)
            assertEquals(1, driver.baselineCalls)
            assertEquals(3, driver.reads)
            assertEquals(0, if (screen == PhoneScreen.MAIN) f.background.reads else f.main.reads)
            assertEquals(1, f.prompts.size)
            assertEquals(1013L, f.time.get())
            assertTrue(f.actions.isEmpty())
            val step = result.steps.single()
            assertEquals(7L, step.waitMs)
            assertNotNull(step.satisfiedExpect)
            assertEquals("sample.app", step.packageAfter)
        }
    }

    @Test fun mainOpenExpectationTimeoutKeepsItsReceiptAndStopsBeforeTheNextAction() {
        Fixture().use { f ->
            f.afterLaunch = { f.main.packageName = "different.foreground" }
            val result = f.run(mapOf("do" to "open", "app" to "sample.app", "timeout_ms" to 5,
                "expect" to mapOf("app" to "sample.app")), mapOf("do" to "key", "key" to "back"))
            assertEquals("expect_failed", result["outcome"])
            assertEquals(1, result["stopped_at"])
            assertEquals(1, f.launchCount)
            assertTrue(f.actions.isEmpty())
            assertEquals(1, f.main.reads)
            val step = f.lastOutput!!.nativePlanResult!!.steps.single()
            assertEquals("open", step.action)
            assertTrue(step.completed)
            assertEquals(WaitedFor.TIMEOUT, step.waitedFor)
            assertEquals(5L, step.waitMs)
            assertNull(step.satisfiedExpect)
            assertTrue((result["message"] as String).contains("opened"))
            assertTrue((result["message"] as String).contains("后续读屏未确认原处理应用位于前台；不会重复启动。"))
        }
    }

    @Test fun mainOpenWithoutAnExpectationKeepsItsUnconfirmedLaunchReceipt() {
        Fixture().use { f ->
            f.afterLaunch = { f.main.packageName = "different.foreground" }
            val result = f.run(mapOf("do" to "open", "app" to "sample.app"))
            assertEquals("done", result["outcome"])
            assertEquals(1, f.launchCount)
            assertEquals(1, f.main.reads)
            assertTrue((result["message"] as String).contains("opened"))
            assertTrue((result["message"] as String).contains("不会重复启动"))
        }
    }

    @Test fun anOrdinaryBoundSystemStartRetainsItsReceipt() = systemStartReceipt(null)
    @Test fun pausingBeforeTheBoundPostReadRetainsTheSystemReceipt() = systemStartReceipt("before")
    @Test fun pausingAfterTheBoundPostReadRetainsTheSystemReceipt() = systemStartReceipt("after")

    private fun systemStartReceipt(pause: String?) {
        Fixture().use { f ->
            var originalOwner: PhoneTasks.Owner? = null
            var started = 0
            var settled = 0
            var paused = 0
            fun pauseOwner() {
                paused++
                assertTrue(f.tasks.setPausedIfCurrent(checkNotNull(originalOwner), true))
            }
            f.afterLaunch = {
                started++
                originalOwner = checkNotNull(f.tasks.activeOwner())
                if (pause == "before") pauseOwner()
            }
            f.afterAwaitSettled = {
                settled++
                if (pause == "after") pauseOwner()
            }
            val output = f.core.call(PhoneToolCatalog.OPEN, mapOf("app" to "sample.app"))
            val result = checkNotNull(output.nativePlanResult)
            val diagnostic = output.text + "\n" + Json.write(result.toJson())
            assertEquals(1, started)
            assertEquals(1, f.launchCount)
            assertTrue(f.actions.isEmpty())
            assertEquals(if (pause == "before") 0 else 1, f.main.reads)
            assertEquals(0, f.background.reads)
            assertEquals(0, f.prompts.size)
            assertEquals(if (pause == "before") 0 else 1, settled)
            assertEquals(if (pause == null) 0 else 1, paused)
            assertTrue(f.tasks.isCurrent(checkNotNull(originalOwner)))
            assertFalse(f.tasks.isStopped())
            assertEquals(pause != null, f.tasks.isPaused)
            assertEquals(pause != null, output.isError)
            assertEquals(if (pause == null) PlanOutcome.DONE else PlanOutcome.STOPPED, result.outcome)
            assertTrue(diagnostic, output.text.contains("opened"))
            assertTrue(diagnostic, result.message.orEmpty().contains("opened"))
        }
    }

    @Test fun aTypedSystemStartKeepsItsNativeReceiptAndCompactSuccess() = typedSystemStartReceipt(false)
    @Test fun aTypedSystemStartKeepsItsReceiptWhenThePostReadIsPaused() = typedSystemStartReceipt(true)

    private fun typedSystemStartReceipt(pauseAfterRead: Boolean) {
        Fixture().use { f ->
            var originalOwner: PhoneTasks.Owner? = null
            var started = 0
            var settled = 0
            f.afterLaunch = {
                started++
                originalOwner = checkNotNull(f.tasks.activeOwner())
            }
            f.afterAwaitSettled = {
                settled++
                if (pauseAfterRead) assertTrue(f.tasks.setPausedIfCurrent(checkNotNull(originalOwner), true))
            }
            val output = f.core.call(PhoneToolCatalog.RUN,
                mapOf("steps" to listOf(mapOf("do" to "open", "app" to "sample.app"))))
            val result = checkNotNull(output.nativePlanResult)
            val diagnostic = output.text + "\n" + Json.write(result.toJson())
            assertEquals(1, started)
            assertEquals(1, f.launchCount)
            assertEquals(1, f.main.reads)
            assertEquals(0, f.background.reads)
            assertEquals(1, f.prompts.size)
            assertEquals(1, settled)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.tasks.isCurrent(checkNotNull(originalOwner)))
            assertFalse(f.tasks.isStopped())
            assertEquals(pauseAfterRead, f.tasks.isPaused)
            assertEquals(pauseAfterRead, output.isError)
            assertEquals(if (pauseAfterRead) PlanOutcome.STOPPED else PlanOutcome.DONE, result.outcome)
            assertTrue(result.steps.single().completed)
            assertTrue(diagnostic, result.message.orEmpty().contains("opened"))
            if (pauseAfterRead) {
                assertTrue(diagnostic, output.text.contains("opened"))
                assertTrue(diagnostic, result.message.orEmpty().contains("用户已暂停本任务"))
                assertTrue(diagnostic, output.text.contains("用户已暂停本任务"))
            } else {
                assertTrue(diagnostic, output.text.startsWith("完成 1 步"))
                assertFalse(diagnostic, output.text.contains("opened"))
            }
        }
    }

    @Test fun secondExpectationFailureDoesNotDispatchThirdStep() {
        Fixture().use { f ->
            val result = f.run(tap("继续"), tap("继续", "expect" to mapOf("exists" to mapOf("text" to "未出现"))), tap("继续"))
            assertEquals("expect_failed", result["outcome"])
            assertEquals(2, result["stopped_at"])
            assertEquals(2, f.actions.size)
            assertEquals("timeout", steps(result).last()["waited_for"])
        }
    }

    @Test fun duplicateTargetsStopBeforeConfirmationAndOptionalOnlySkipsMissingTargets() {
        Fixture().use { f ->
            f.main.nodes = listOf(button("继续"), button("继续", 60))
            val result = f.run(tap("不存在", "optional" to true), tap("继续", "optional" to true))
            assertEquals("ambiguous", result["outcome"])
            assertEquals(true, steps(result).first()["skipped"])
            assertEquals(2, (result["candidates"] as List<*>).size)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
        }
    }

    @Test fun aLateLiteralMismatchKeepsItsOriginalFailureAndStopsBeforeTheNextStep() {
        for (optional in listOf(false, true)) Fixture().use { f ->
            f.tasks.begin()
            f.tasks.approve("sample.app")
            f.main.nodes = listOf(button("Target"))
            f.main.beforeAction = { _, wait ->
                assertNull(wait?.nativeReference)
                f.main.beforeInputRefusal = ActionResult(false, "target changed", targetMatchRefused = true)
            }
            val result = f.run(tap("Target", "optional" to optional), mapOf("do" to "key", "key" to "back"))
            assertEquals("stopped", result["outcome"])
            assertFalse(checkNotNull(f.lastOutput!!.nativePlanResult).steps.single().skipped)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun aNativeTargetLostDuringPerformOnlySkipsAProvenOptionalMiss() {
        for (screen in PhoneScreen.entries)
            for (kind in listOf("missing", "required", "replaced", "ambiguous", "read_denied", "stopped", "sensitive")) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                f.tasks.begin()
                f.tasks.approve("sample.app")
                driver.nodes = listOf(button("Target"))
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false))
                val source = checkNotNull(driver.latest).snapshot.id
                var performCalls = 0
                driver.beforeAction = { _, _ ->
                    performCalls++
                    driver.nodes = when (kind) {
                        "replaced" -> listOf(button("Other"))
                        "ambiguous" -> listOf(button("Target", 200), button("Target", 300))
                        else -> listOf(button("Other", 200))
                    }
                }
                var missingFacts = 0
                driver.afterNativeMissing = {
                    missingFacts++
                    when (kind) {
                        "read_denied" -> f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                        "stopped" -> driver.waiting.current()?.recordStop(RuntimeStop(PlanOutcome.STOPPED, "paused"))
                        "sensitive" -> driver.waiting.current()?.recordStop(RuntimeStop(PlanOutcome.SENSITIVE, "hidden content"))
                    }
                }
                val result = f.runOn(screen,
                    mapOf("do" to "tap", "on" to mapOf("screen" to source, "id" to 1), "optional" to (kind != "required")),
                    mapOf("do" to "read"))
                val expected = when (kind) {
                    "missing" -> "done"
                    "required", "replaced" -> "not_found"
                    "read_denied" -> "denied"
                    else -> kind
                }
                val case = "$screen/$kind"
                assertEquals(case, expected, result["outcome"])
                val receipt = checkNotNull(f.lastOutput!!.nativePlanResult)
                assertEquals(case, 1, performCalls)
                assertEquals(case, if (kind in listOf("replaced", "ambiguous")) 0 else 1, missingFacts)
                assertEquals(case, kind == "missing", receipt.steps.first().skipped)
                assertEquals(case, if (kind == "missing") 2 else 1, receipt.steps.size)
                assertTrue(case, f.actions.isEmpty())
                assertTrue(case, f.prompts.isEmpty())
            }
    }

    @Test fun aBridgeReplyThatLosesTheDeadlineCannotEvictAnEarlierReturnedNumber() {
        for (screen in PhoneScreen.entries) for (winner in listOf("normal", "clock", "timer")) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            f.tasks.begin()
            f.tasks.approve("sample.app")
            val args = mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false)
            val server = McpServer(emptyList(), { name, input, _ -> f.core.call(name, input) })
            val ids = (1..2).map {
                f.core.call(PhoneToolCatalog.SCREEN, args)
                checkNotNull(driver.latest).snapshot.id
            }
            val ticket = PhoneReplyCommit()
            var remaining = 1L
            var timerReply: String? = null
            lateinit var work: PhoneCallWork
            work = PhoneCallWork({
                val line = server.runCall(7, PhoneToolCatalog.SCREEN, args, null, nativeReplyCommit = ticket)
                if (winner != "normal") remaining = 0
                if (winner == "timer") timerReply = work.expire()
                line
            }, { remaining }, { "timeout" }, ticket)
            val reply = work.run()
            val third = checkNotNull(driver.latest).snapshot.id
            val case = "$screen/$winner"
            assertTrue(case, third !in ids)
            when (winner) {
                "normal" -> assertTrue(case, checkNotNull(reply).contains(third))
                "clock" -> assertEquals(case, "timeout", reply)
                "timer" -> { assertNull(case, reply); assertEquals(case, "timeout", timerReply) }
            }
            assertEquals(case, 3, driver.observeCalls)
            assertEquals(case, winner != "normal", driver.nativeReference(ids[0]) { true } != null)
            assertNotNull(case, driver.nativeReference(ids[1]) { true })
            assertEquals(case, winner == "normal", driver.nativeReference(third) { true } != null)
            assertTrue(case, f.actions.isEmpty())
        }
    }

    @Test fun sameTaskKeepsItsExecutionSlotThroughTheNumberedReplyDecision() {
        for (normal in listOf(false, true)) Fixture().use { f ->
            f.main.keepRecentRuntime = true
            val sessions = PhoneTaskSessions(f.time::get, f.time::incrementAndGet, { _, _ -> error("legacy only") }, f.tasks, f.core)
            val args = mapOf("image" to false)
            fun observe() = sessions.run(sessions.admit(null), PhoneToolCatalog.SCREEN, args)
            repeat(2) { assertFalse(observe().isError) }
            val previous = checkNotNull(f.main.latest).snapshot.id
            val admission = sessions.admit(null)
            val server = McpServer(emptyList(), { name, input, _ -> sessions.run(admission, name, input) })
            val ticket = PhoneReplyCommit()
            var third = ""
            val work = PhoneCallWork({
                val line = server.runCall(3, PhoneToolCatalog.SCREEN, args, null, nativeReplyCommit = ticket)
                third = checkNotNull(f.main.latest).snapshot.id
                assertTrue(checkNotNull(admission.task).running)
                assertNull(f.main.nativeReference(third) { true })
                line
            }, { if (normal) 1L else 0L }, { "timeout" }, ticket)
            val result = checkNotNull(work.run())
            assertEquals(normal, result.contains(third))
            assertFalse(observe().isError)
            val fourth = checkNotNull(f.main.latest).snapshot.id
            assertEquals(!normal, f.main.nativeReference(previous) { true } != null)
            assertEquals(normal, f.main.nativeReference(third) { true } != null)
            assertNotNull(f.main.nativeReference(fourth) { true })
            assertEquals(4, f.main.observeCalls)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun timerWinnerAllowsTheNextSameTaskReadWhileTheOldEncodedCallerIsPaused() {
        Fixture().use { f ->
            f.main.keepRecentRuntime = true
            val sessions = PhoneTaskSessions(f.time::get, f.time::incrementAndGet, { _, _ -> error("legacy only") }, f.tasks, f.core)
            val args = mapOf("image" to false)
            fun observe() = sessions.run(sessions.admit(null), PhoneToolCatalog.SCREEN, args)
            repeat(2) { assertFalse(observe().isError) }
            val second = checkNotNull(f.main.latest).snapshot.id
            val admission = sessions.admit(null)
            val server = McpServer(emptyList(), { name, input, _ -> sessions.run(admission, name, input) })
            val ticket = PhoneReplyCommit()
            val remaining = AtomicLong(1)
            val encoded = CountDownLatch(1)
            val resume = CountDownLatch(1)
            val pool = Executors.newFixedThreadPool(2)
            val work = PhoneCallWork({
                server.runCall(3, PhoneToolCatalog.SCREEN, args, null, nativeReplyCommit = ticket).also {
                    encoded.countDown()
                    check(resume.await(10, TimeUnit.SECONDS))
                }
            }, remaining::get, { "timeout" }, ticket)
            try {
                val late = pool.submit<String?> { work.run() }
                assertTrue(encoded.await(5, TimeUnit.SECONDS))
                val third = checkNotNull(f.main.latest).snapshot.id
                remaining.set(0)
                assertEquals("timeout", work.expire())
                val fourthReply = pool.submit<ToolOutput> { observe() }.get(5, TimeUnit.SECONDS)
                assertFalse(fourthReply.isError)
                val fourth = checkNotNull(f.main.latest).snapshot.id
                assertFalse(late.isDone)
                resume.countDown()
                assertNull(late.get(5, TimeUnit.SECONDS))
                assertNotNull(f.main.nativeReference(second) { true })
                assertNull(f.main.nativeReference(third) { true })
                assertNotNull(f.main.nativeReference(fourth) { true })
                assertEquals(4, f.main.observeCalls)
                assertTrue(f.actions.isEmpty())
            } finally {
                resume.countDown()
                pool.shutdownNow()
            }
        }
    }

    @Test fun optionalNativeMissingKeepsCoreReadAndStopPriorityForBothScreens() {
        for (screen in PhoneScreen.entries) for (collect in listOf(false, true))
            for (resultKind in listOf("missing", "read_denied", "stopped", "sensitive")) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                f.tasks.begin()
                f.tasks.approve("sample.app")
                driver.nodes = if (collect) listOf(UiNode(ref = 5, desc = "Items", scrollable = true,
                    bounds = bounds, children = listOf(button("row")))) else listOf(button("Target"))
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false))
                val original = checkNotNull(driver.latest).snapshot.id
                driver.nodes = listOf(button("Other", 200))
                var missingFacts = 0
                driver.afterNativeMissing = {
                    missingFacts++
                    when (resultKind) {
                        "read_denied" -> f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                        "stopped" -> driver.waiting.current()?.recordStop(RuntimeStop(PlanOutcome.STOPPED, "paused"))
                        "sensitive" -> driver.waiting.current()?.recordStop(RuntimeStop(PlanOutcome.SENSITIVE, "hidden content"))
                    }
                }
                val step = mapOf("do" to if (collect) "collect" else "tap",
                    "on" to mapOf("screen" to original, "id" to 1), "optional" to true,
                    "expect" to mapOf("exists" to mapOf("text" to "Never shown"))) +
                    if (collect) mapOf("max_pages" to 1) else emptyMap()
                val result = f.runOn(screen, step, mapOf("do" to "read"))
                val expected = when (resultKind) {
                    "missing" -> "done"
                    "read_denied" -> "denied"
                    else -> resultKind
                }
                assertEquals("$screen/collect=$collect/$resultKind", expected, result["outcome"])
                val plan = checkNotNull(f.lastOutput!!.nativePlanResult)
                assertEquals(1, missingFacts)
                assertEquals(resultKind == "missing", plan.steps.first().skipped)
                assertEquals(if (resultKind == "missing") 2 else 1, plan.steps.size)
                assertNull(plan.steps.first().satisfiedExpect)
                assertTrue(f.actions.isEmpty())
                assertTrue(f.prompts.isEmpty())
                assertEquals(if (collect) 1 else 0, driver.collectRequests.size)
                if (resultKind == "missing") {
                    assertEquals(3, driver.observeCalls)
                    assertEquals(4, driver.reads)
                }
            }
    }

    @Test fun refusedSensitiveActionStopsWithoutRetryOrNextAction() {
        Fixture().use { f ->
            f.main.nodes = listOf(button("发送"))
            f.answer = { Decision.DENY }
            val result = f.run(tap("发送"), mapOf("do" to "key", "key" to "back"))
            assertEquals("denied", result["outcome"])
            assertEquals(1, f.prompts.size)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun passwordPageLetsThePlanUseTheSameOrdinaryButtonAsLegacy() {
        Fixture().use { f ->
            f.main.nodes = listOf(button("继续"), input(secret = true))
            val result = f.run(tap("继续"))
            assertEquals("done", result["outcome"])
            assertEquals(1, f.actions.size)
            val snapshot = checkNotNull(f.main.latest)
            val id = snapshot.formatted.elements.single { it.label == "继续" }.id
            assertFalse(f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to snapshot.snapshot.id, "id" to id)).isError)
            assertEquals(2, f.actions.size)
        }
    }

    @Test fun retainedNumberPreparesAnInputOnlyOnItsNewUnambiguousFocus() {
        for (screen in PhoneScreen.entries) for (duplicate in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            driver.nodes = listOf(button("搜索"))
            repeat(2) { f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND))) }
            val original = screen.prefix + "1"
            f.afterAction = { action ->
                if (action is PhoneAction.Tap) {
                    val first = input(hint = "关键字")
                    driver.nodes = if (duplicate) listOf(first, input(hint = "备注", offset = 1)) else listOf(first)
                }
            }
            driver.beforeAction = { action, _ ->
                if (action is PhoneAction.Tap) {
                    assertEquals(original, action.screenId)
                }
                if (action is PhoneAction.Type) {
                    assertNotEquals(original, action.screenId)
                    assertTrue(action.requiresPreparedFocus)
                }
            }
            val res = f.runOn(screen, mapOf("do" to "type", "on" to mapOf("screen" to original, "id" to 1), "text" to "sample"))
            val kinds = f.actions.map { it.javaClass.simpleName }
            println("R4_R5_RETAINED route=$screen duplicate=$duplicate outcome=" + res["outcome"] + " calls=" + kinds + " reads=" + driver.reads)
            assertEquals(if (duplicate) listOf("Tap") else listOf("Tap","Type"), kinds)
            assertEquals(!duplicate, res["outcome"] == "done")
        }
    }

    @Test fun aRejectedPreparedWriteDoesNotSkipTheAlreadyPerformedTap() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            driver.nodes = listOf(button("搜索"))
            repeat(2) { f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND))) }
            f.afterAction = { if (it is PhoneAction.Tap) driver.nodes = listOf(input(hint = "关键字")) }
            driver.beforeAction = { action, wait ->
                if (action is PhoneAction.Type) {
                    wait?.onNativeTargetMissing?.invoke()
                    driver.beforeInputRefusal = ActionResult(false, "target disappeared", driver.latest?.snapshot, targetMatchRefused = true)
                }
            }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("screen" to screen.prefix + "1", "id" to 1),
                "text" to "sample", "optional" to true), mapOf("do" to "key", "key" to "home"))
            val plan = checkNotNull(f.lastOutput?.nativePlanResult)
            assertEquals(1, plan.steps.size)
            assertFalse(plan.steps.single().skipped)
            assertFalse(plan.steps.single().targetRecordable)
            assertEquals(listOf("Tap"), f.actions.map { it.javaClass.simpleName })
        }
    }

    @Test fun typeOpensTheTargetAndUsesOnlyTheNewFocusedInput() {
        for (screen in PhoneScreen.entries) for (legacy in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索"))
            driver.beforeAction = { action, wait ->
                assertEquals(action is PhoneAction.Tap, wait?.preparingInput)
                if (action is PhoneAction.Type) {
                    assertTrue(action.requiresPreparedFocus)
                    assertNull("prepared TYPE must retain the snapshot target, not reselect a literal", wait?.dispatchSelector)
                    assertEquals(driver.latest!!.snapshot.id, action.screenId)
                    val input = driver.latest!!.formatted.element(action.elementId)!!
                    assertTrue(input.focused)
                    assertEquals("关键字", input.label)
                }
            }
            f.afterAction = { action ->
                if (action is PhoneAction.Tap) driver.nodes = listOf(input(hint = "关键字"))
            }
            val out = if (legacy) {
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND)))
                f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to driver.latest!!.snapshot.id,
                    "id" to 1, "text" to "replacement"))
            } else {
                f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
                f.lastOutput!!
            }
            assertFalse(out.text, out.isError)
            assertEquals(2, f.actions.size)
            val tapped = f.actions[0] as PhoneAction.Tap
            val typed = f.actions[1] as PhoneAction.Type
            assertNotEquals(tapped.screenId, typed.screenId)
            assertEquals("replacement", typed.text)
            assertEquals(3, driver.reads)
            assertEquals(14L, out.nativePlanResult!!.steps.single().waitMs)
            assertEquals("关键字", out.nativePlanResult!!.steps.single().inputLabel)
            assertNull(out.nativePlanResult!!.steps.single().resolved)
            assertFalse(out.nativePlanResult!!.steps.single().targetRecordable)
            assertEquals(2, f.core.skillTrace.snapshot(f.tasks.activeOwner()!!)!!.steps.size)
            println("R5_PREPARED_TYPE " + Json.write(mapOf("screen" to screen.name, "legacy" to legacy,
                "required" to typed.requiresPreparedFocus, "reads" to driver.reads, "actions" to f.actions.size,
                "wait_ms" to out.nativePlanResult!!.steps.single().waitMs)))
        }
    }

    @Test fun explicitInputTargetsKeepOrdinaryTypingWithOrWithoutPriorFocus() {
        for (screen in PhoneScreen.entries) for (legacy in listOf(false, true))
            for (focused in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.nodes = listOf(input(focused = focused, hint = "备注"))
                val out = if (legacy) {
                    f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND)))
                    f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to driver.latest!!.snapshot.id,
                        "id" to 1, "text" to "replacement"))
                } else {
                    f.runOn(screen, mapOf("do" to "type", "on" to mapOf("role" to "input"), "text" to "replacement"))
                    f.lastOutput!!
                }
                assertFalse(out.text, out.isError)
                val typing = f.actions.single() as PhoneAction.Type
                assertFalse(typing.requiresPreparedFocus)
                assertEquals(2, driver.reads)
                assertEquals(7L, out.nativePlanResult!!.steps.single().waitMs)
                println("R5_ORDINARY_TYPE " + Json.write(mapOf("screen" to screen.name, "legacy" to legacy,
                    "focused" to focused, "required" to typing.requiresPreparedFocus,
                    "reads" to driver.reads, "actions" to f.actions.size,
                    "wait_ms" to out.nativePlanResult!!.steps.single().waitMs)))
            }
    }

    @Test fun preparationNeverUsesAnUnchangedUnrelatedFocus() {
        for (screen in PhoneScreen.entries) for (legacy in listOf(false, true))
            for (moves in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                val note = input(text = "unsaved note", hint = "备注")
                driver.nodes = listOf(button("搜索"), note)
                f.afterAction = { action ->
                    if (action is PhoneAction.Tap && moves) driver.nodes = listOf(button("搜索"),
                        input(text = "unsaved note", hint = "备注", offset = 2))
                }
                val out = if (legacy) {
                    f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND)))
                    f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to driver.latest!!.snapshot.id,
                        "id" to 1, "text" to "replacement"))
                } else {
                    f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
                    f.lastOutput!!
                }
                assertTrue(out.text, out.isError)
                assertTrue(f.actions.single() is PhoneAction.Tap)
                assertEquals(2, driver.reads)
                assertTrue(out.text, out.text.contains("没有输入"))
                assertTrue(out.text, out.text.contains("Tap done"))
                assertEquals(driver.latest!!.snapshot.text, out.nativePlanResult!!.screen)
                println("R5_FOCUS " + Json.write(mapOf("screen" to screen.name, "legacy" to legacy,
                    "moves" to moves, "reads" to driver.reads, "actions" to f.actions.size,
                    "wait_ms" to out.nativePlanResult!!.steps.single().waitMs)))
            }
    }

    @Test fun anUnrelatedFocusedFieldWithAChangedNameIsNotANewInput() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索"), input(text = "unsaved note", hint = "备注"))
            f.afterAction = { driver.nodes = listOf(button("搜索"), input(text = "updated note", hint = "备注（已自动保存）")) }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            assertTrue(f.lastOutput!!.isError)
            assertTrue(f.actions.single() is PhoneAction.Tap)
        }
    }

    @Test fun aRenamedAndMovedIdlessEditorCannotBeTreatedAsNewFocus() {
        val ids = listOf(null to null, null to "sample.app:id/loaded", "sample.app:id/query" to null,
            "" to "sample.app:id/loaded", "sample.app:id/query" to "  ")
        for (screen in PhoneScreen.entries) for (onlyInOriginal in listOf(false, true)) for ((beforeId, afterId) in ids) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            val button = button("搜索")
            val old = input(hint = "备注", viewId = beforeId)
            val after = input(hint = "备注（已自动保存）", offset = 1, viewId = afterId)
            driver.nodes = if (onlyInOriginal) listOf(button, old) else listOf(button)
            driver.beforeAction = { action, _ -> if (action is PhoneAction.Tap)
                driver.nodes = if (onlyInOriginal) listOf(button) else listOf(button, old) }
            driver.dispatchCapture = { driver.runtimeBaseline() }
            f.afterAction = { action -> if (action is PhoneAction.Tap) driver.nodes = listOf(button, after) }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"),
                "text" to "replacement", "submit" to true))
            val out = f.lastOutput!!
            assertTrue(out.text, out.isError)
            assertTrue(out.text, out.text.contains("Tap done"))
            assertEquals(driver.latest!!.snapshot.text, out.nativePlanResult!!.screen)
            assertTrue(f.actions.single() is PhoneAction.Tap)
        }
    }

    @Test fun aDuplicateMovingToTheOldEditorsPositionCannotProveItWasReplaced() {
        for (screen in PhoneScreen.entries) for (duplicateBefore in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            val button = button("搜索")
            val old = input(hint = "备注", viewId = null)
            val other = input(hint = "备注", offset = 1, focused = false, viewId = null)
            driver.nodes = if (duplicateBefore) listOf(button, old, other) else listOf(button, old)
            f.afterAction = { action -> if (action is PhoneAction.Tap) {
                val stillFocused = input(hint = "备注（已自动保存）", offset = 2, viewId = null)
                val atOldPosition = input(hint = "备注", focused = false, viewId = null)
                driver.nodes = if (duplicateBefore) listOf(button, atOldPosition, stillFocused) else
                    listOf(button, atOldPosition, other, stillFocused)
            } }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"),
                "text" to "replacement", "submit" to true))
            val out = f.lastOutput!!
            assertTrue(out.text, out.isError)
            assertTrue(out.text, out.text.contains("Tap done"))
            assertTrue(f.actions.single() is PhoneAction.Tap)
        }
    }

    @Test fun aSeparatelyLocatedIdlessEditorDoesNotBlockTheNewFocus() {
        for (screen in PhoneScreen.entries) for (absent in listOf(null, "", "  ")) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            val button = button("搜索")
            val old = input(hint = "备注", viewId = absent)
            val fresh = input(hint = "搜索关键词", offset = 1, viewId = absent)
            driver.nodes = listOf(button, old)
            f.afterAction = { action -> if (action is PhoneAction.Tap)
                driver.nodes = listOf(button, input(hint = "备注", focused = false, viewId = absent), fresh) }
            val result = f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "key"))
            assertEquals(result.toString(), "done", result["outcome"])
            assertEquals(listOf("Tap", "Type"), f.actions.map { it.javaClass.simpleName })
        }
    }

    @Test fun preparingAContainerCanUseItsAlreadyFocusedDescendant() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 10, className = "android.widget.Button", text = "搜索",
                clickable = true, bounds = Box(0, 10, 300, 180), children = listOf(input(hint = "关键字"))))
            val result = f.run(mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            assertEquals("done", result["outcome"])
            assertEquals(listOf("Tap", "Type"), f.actions.map { it.javaClass.simpleName })
            assertEquals(3, f.main.reads)
        }
    }

    @Test fun aFocusAlreadyPresentAtTheActualTapCannotMasqueradeAsNew() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索"))
            driver.dispatchCapture = {
                driver.nodes = listOf(button("搜索"), input(hint = "备注"))
                driver.runtimeBaseline()
            }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            assertTrue(f.lastOutput!!.isError)
            assertTrue(f.actions.single() is PhoneAction.Tap)
            assertEquals(3, driver.reads)
        }
    }

    @Test fun preparedInputReadsAnIncompleteTapFrameOnceBeforeSelectingFocus() {
        for (screen in PhoneScreen.entries) for (legacy in listOf(false, true))
            for (truncated in listOf(false, true)) for (recovers in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.nodes = listOf(button("搜索"))
                f.afterAction = { action ->
                    if (action is PhoneAction.Tap) {
                        driver.nodes = listOf(input(hint = "关键字")) + if (truncated)
                            (0 until 80).map { button("long row $it " + "x".repeat(60), 200 + it) } else emptyList()
                        driver.completeRead = truncated
                    }
                }
                f.beforeObserve = {
                    if (f.actions.isNotEmpty() && recovers) {
                        driver.nodes = listOf(input(hint = "关键字"))
                        driver.completeRead = true
                    }
                }
                val out = if (legacy) {
                    f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND)))
                    f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to driver.latest!!.snapshot.id,
                        "id" to 1, "text" to "replacement"))
                } else {
                    f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
                    f.lastOutput!!
                }
                assertEquals(out.text, !recovers, out.isError)
                assertEquals(if (recovers) 2 else 1, f.actions.size)
                assertEquals(if (recovers) 4 else 3, driver.reads)
                assertEquals(2, driver.observeCalls)
                if (!recovers) {
                    assertTrue(out.text, out.text.contains("补读的屏幕仍不完整"))
                    assertTrue(out.text, out.text.contains("Tap done"))
                    assertEquals(driver.latest!!.snapshot.text, out.nativePlanResult!!.screen)
                }
                println("R5_COVERAGE " + Json.write(mapOf("screen" to screen.name, "legacy" to legacy,
                    "truncated" to truncated, "recovers" to recovers, "reads" to driver.reads,
                    "actions" to f.actions.size, "observe_calls" to driver.observeCalls,
                    "wait_ms" to out.nativePlanResult!!.steps.single().waitMs)))
            }
    }

    @Test fun inputPreparationNeedsTheOriginalAndDispatchCapturesToBeComplete() {
        for (screen in PhoneScreen.entries) for (partialOriginal in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索"))
            driver.completeRead = !partialOriginal
            driver.dispatchCapture = { driver.latest!!.copy(complete = partialOriginal, targetComplete = partialOriginal) }
            f.afterAction = {
                driver.nodes = listOf(input(hint = "关键字"))
                driver.completeRead = true
            }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            assertTrue(f.lastOutput!!.isError)
            if (partialOriginal) assertTrue(f.actions.isEmpty())
            else assertTrue(f.actions.single() is PhoneAction.Tap)
            assertEquals(if (partialOriginal) 1 else 2, driver.reads)
        }
    }

    @Test fun identicalNonEditableTargetsNeverTriggerAnInputPreparationTap() {
        for (screen in PhoneScreen.entries) for (legacy in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索"), button("搜索", 60))
            val out = if (legacy) {
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND)))
                f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to driver.latest!!.snapshot.id, "id" to 1, "text" to "query"))
            } else {
                f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索", "index" to 0), "text" to "query"))
                f.lastOutput!!
            }
            assertTrue(out.text, out.isError)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
            assertEquals(1, driver.reads)
        }
    }

    @Test fun onlyAnUntouchedSingletonReportsInputPreparationAsUndispatched() {
        for (screen in PhoneScreen.entries) for (state in listOf("duplicate", "partial", "after-tap", "ready", "previous-step"))
            Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                val search = button("Search")
                val duplicate = listOf(search, button("Search", 60))
                val multi = state == "previous-step"
                driver.nodes = when {
                    multi -> listOf(button("Start"))
                    state == "duplicate" -> duplicate
                    else -> listOf(search)
                }
                driver.completeRead = state != "partial"
                f.afterAction = { action -> if (action is PhoneAction.Tap) driver.nodes = when (state) {
                    "previous-step" -> duplicate
                    "after-tap" -> listOf(button("No input here"))
                    else -> listOf(input(hint = "Edit"))
                } }
                val indexed = multi || state == "duplicate"
                val selector = if (indexed) mapOf("text" to "Search", "index" to 0) else mapOf("text" to "Search")
                val type = mapOf("do" to "type", "on" to selector, "text" to "replacement")
                val args = mapOf("screen" to screen.name.lowercase(), "steps" to if (multi) listOf(tap("Start"), type) else listOf(type))
                val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                val retry = f.tasks.operatorRetry(owner)
                val prepared = (f.core.prepareCall(PhoneToolCatalog.RUN, args, owner) as Either.Right).value
                prepared.operatorWriteRetry = retry
                val out = f.core.call(prepared, f.worker)
                PhoneOperatorBridge.settleWrite(retry, out, if (multi) "run" else "type", screen == PhoneScreen.BACKGROUND,
                    reportPreflight = !multi)
                val untouched = state == "duplicate" || state == "partial"
                assertEquals("$screen $state", untouched, retry.stoppedBeforeWrite())
                assertEquals(true.takeIf { untouched }, PhoneOperatorBridge.output(out, "run")["writeNotDispatched"])
                assertEquals(if (untouched) 0 else 1, f.actions.count { it is PhoneAction.Tap })
                assertEquals(if (state == "ready") 1 else 0, f.actions.count { it is PhoneAction.Type })
                assertEquals(state != "ready", out.isError)
            }
    }

    @Test fun numberedInputUsesTheFrameThatOriginallyNamedItsPreparationTarget() {
        for (screen in PhoneScreen.entries) for (original in listOf("unique", "duplicate", "partial", "partial-window"))
            for (editable in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                fun field(index: Int) = if (editable) input(hint = "Search", offset = index) else button("Search", index * 60)
                driver.nodes = if (original == "duplicate") listOf(field(0), field(1)) else listOf(field(0))
                driver.completeRead = original != "partial"
                driver.targetCompleteRead = original != "partial-window"
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND)))
                val on = mapOf("screen" to checkNotNull(driver.latest).snapshot.id, "id" to 1)
                driver.completeRead = true
                driver.targetCompleteRead = true
                driver.nodes = listOf(field(0))
                f.afterAction = { if (it is PhoneAction.Tap) driver.nodes = listOf(input(hint = "Query")) }
                f.runOn(screen, mapOf("do" to "type", "on" to on, "text" to "replacement"))
                val out = checkNotNull(f.lastOutput)
                val prepares = !editable && original == "unique"
                assertEquals("$screen $original $editable: ${out.text}", !editable && !prepares, out.isError)
                assertEquals(if (prepares) 1 else 0, f.actions.count { it is PhoneAction.Tap })
                assertEquals(if (editable || prepares) 1 else 0, f.actions.count { it is PhoneAction.Type })
            }
    }

    @Test fun inputPreparationRequiresCompleteTargetWindowCoverage() {
        for (legacy in listOf(false, true)) for (phase in listOf("original", "dispatch", "after", "recovers"))
            Fixture().use { f ->
                val driver = f.main
                driver.nodes = listOf(button("搜索"))
                driver.targetCompleteRead = phase != "original"
                if (phase == "dispatch") driver.dispatchCapture = {
                    driver.targetCompleteRead = false
                    try { driver.runtimeBaseline() } finally { driver.targetCompleteRead = true }
                }
                f.afterAction = { action ->
                    if (action is PhoneAction.Tap) {
                        driver.nodes = listOf(input(hint = "关键字"))
                        driver.targetCompleteRead = phase != "after" && phase != "recovers"
                    }
                }
                f.beforeObserve = {
                    if (f.actions.isNotEmpty() && phase == "recovers") driver.targetCompleteRead = true
                }
                val out = if (legacy) {
                    f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                    f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to driver.latest!!.snapshot.id,
                        "id" to 1, "text" to "replacement"))
                } else {
                    f.run(mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
                    f.lastOutput!!
                }
                assertEquals(out.text, phase != "recovers", out.isError)
                assertTrue(driver.completeRead)
                assertEquals(when (phase) { "original" -> 0; "recovers" -> 2; else -> 1 }, f.actions.size)
                if (phase != "original") assertTrue(f.actions.first() is PhoneAction.Tap)
                assertEquals(when (phase) { "dispatch", "after" -> 3; "recovers" -> 4; else -> 1 }, driver.reads)
                assertEquals(if (phase == "after" || phase == "recovers") 2 else 1, driver.observeCalls)
                if (phase != "recovers") {
                    assertEquals(phase != "original", out.text.contains("Tap done"))
                    assertTrue(out.text, out.text.contains(if (phase == "original") "未点击，未输入" else "没有输入"))
                    assertEquals(driver.latest!!.snapshot.text, out.nativePlanResult!!.screen)
                } else assertTrue(f.actions.last() is PhoneAction.Type)
                println("R5_TARGET_COVERAGE " + Json.write(mapOf("phase" to phase, "legacy" to legacy,
                    "reads" to driver.reads, "actions" to f.actions.size, "observe_calls" to driver.observeCalls,
                    "wait_ms" to out.nativePlanResult!!.steps.single().waitMs)))
            }
    }

    @Test fun preparingInputDoesNotPickAMovedCopyFromDuplicateOriginalInputs() {
        for (screen in PhoneScreen.entries) for (offset in listOf(1, 2)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            val prior = input(hint = "备注")
            driver.nodes = listOf(button("搜索"), prior, input(hint = "备注", offset = 1, focused = false))
            f.afterAction = { driver.nodes = listOf(button("搜索"), input(hint = "备注", offset = offset)) }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            assertTrue(f.lastOutput!!.isError)
            assertTrue(f.actions.single() is PhoneAction.Tap)
        }
    }

    @Test fun aDuplicateAtTheNewFocusPositionMustBeUnfocusedInBothEarlierCaptures() {
        for (screen in PhoneScreen.entries) for (oldFocus in listOf(false, true))
            for (dispatchFocus in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                fun peers(focused: Boolean) = listOf(button("搜索"), input(hint = "备注", focused = focused),
                    input(hint = "备注", offset = 1, focused = false))
                driver.nodes = peers(oldFocus)
                driver.beforeAction = { action, _ -> if (action is PhoneAction.Tap) driver.nodes = peers(dispatchFocus) }
                driver.dispatchCapture = { driver.runtimeBaseline() }
                f.afterAction = { action ->
                    if (action is PhoneAction.Tap) driver.nodes = listOf(button("搜索"), input(hint = "备注", offset = 1))
                }
                f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
                assertEquals(oldFocus || dispatchFocus, f.lastOutput!!.isError)
                assertEquals(if (oldFocus || dispatchFocus) 0 else 1, f.actions.count { it is PhoneAction.Type })
            }
    }

    @Test fun inputPreparationDoesNotWaitForTheFinalExpectationOrRestartItsBudget() {
        for (timeout in listOf(10L, null)) Fixture().use { f ->
            val limits = mutableListOf<Long>()
            f.main.nodes = listOf(button("搜索"))
            f.afterAction = { action ->
                limits += f.main.waiting.current()!!.limit(10_000)
                f.main.nodes = if (action is PhoneAction.Tap) listOf(input())
                    else listOf(input(), button("输入完成", 200))
            }
            val request = mutableMapOf<String, Any?>("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement",
                "expect" to mapOf("exists" to mapOf("text" to "输入完成")))
            if (timeout != null) request["timeout_ms"] = timeout
            val result = f.run(request)
            assertEquals("done", result["outcome"])
            assertEquals(listOf(timeout ?: 8_000L, (timeout ?: 8_000L) - 7), limits)
            assertEquals(if (timeout == null) 14L else 10L, steps(result).single()["wait_ms"])
            assertEquals(2, f.actions.size)
        }
    }

    @Test fun missingOrAmbiguousFocusAfterPreparationNeverTypes() {
        for (count in listOf(0, 2)) Fixture().use { f ->
            f.main.nodes = listOf(button("搜索"))
            f.afterAction = {
                f.main.nodes = (0 until count).map { n -> input(hint = "输入$n", offset = n) }
            }
            val result = f.run(mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            assertEquals("stopped", result["outcome"])
            assertTrue(f.actions.single() is PhoneAction.Tap)
            assertTrue(result["message"].toString().contains("没有输入"))
            assertEquals(f.main.latest!!.snapshot.text, result["screen"])
        }
    }

    @Test fun inputPreparationKeepsBothActionsOnTheExistingPolicyPath() {
        for (secret in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(button("搜索"))
            f.afterAction = {
                f.main.nodes = listOf(input(secret = secret))
                if (!secret) f.locked = true
            }
            val result = f.run(mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "private"))
            assertNotEquals("done", result["outcome"])
            assertTrue(f.actions.single() is PhoneAction.Tap)
            assertTrue(result["message"].toString().contains("Tap done"))
        }
        Fixture().use { f ->
            f.main.nodes = listOf(button("搜索"))
            f.answer = { Decision.DENY }
            val result = f.run(mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "private"))
            assertEquals("denied", result["outcome"])
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun aPreparationWithoutANewFrameNeverReusesTheOldTargetForTyping() {
        Fixture().use { f ->
            f.main.nodes = listOf(button("搜索"))
            f.main.actionReceipt = ActionResult(true, "Tap confirmed")
            val result = f.run(mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            assertEquals("stopped", result["outcome"])
            assertTrue(f.actions.single() is PhoneAction.Tap)
            assertTrue(result["message"].toString().contains("Tap confirmed"))
            assertTrue(result["message"].toString().contains("没有输入"))
        }
    }

    @Test fun undispatchedMainTapCannotGiveTheResolutionScreenANewNumber() {
        for (legacy in listOf(false, true)) for (fresh in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(button("Before"))
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            val before = checkNotNull(f.main.latest).snapshot
            var expected = before
            f.afterAction = {
                expected = checkNotNull(f.main.latest).snapshot
                f.main.nodes = listOf(button("Current"))
                val observed = if (fresh) f.main.observe(detail = false, image = false) else null
                if (observed != null) expected = observed
                f.main.actionReceipt = undispatchedMainTap(false, observed)
            }
            val out = if (legacy) f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to before.id, "id" to 1)) else {
                f.run(tap("Before"))
                f.lastOutput!!
            }
            assertTrue(out.text, out.isError)
            val visible = checkNotNull(out.nativePlanResult).screen
            if (fresh || visible != null) assertEquals(expected.text, visible)
            assertEquals(expected.id, checkNotNull(f.main.latest).snapshot.id)
            assertEquals(!fresh, out.text.contains("先用 screen"))
        }
    }

    @Test fun preparationDoesNotSupplyTheChangedBaselineForTyping() {
        for (changes in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(button("搜索"))
            f.afterAction = { action ->
                f.main.nodes = listOf(input(text = if (action is PhoneAction.Type && changes) "replacement" else "old"))
            }
            val result = f.run(mapOf("do" to "type", "on" to mapOf("text" to "搜索"),
                "text" to "replacement", "expect" to mapOf("changed" to true)))
            assertEquals(if (changes) "done" else "expect_failed", result["outcome"])
            assertEquals(2, f.actions.size)
            assertEquals(1, f.main.baselineCalls)
        }
    }

    @Test fun interruptedInputKeepsItsConfirmedPreparationWithoutPrivateLabels() {
        for (legacy in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(button("private_search_label"))
            f.afterAction = { action ->
                if (action is PhoneAction.Tap) f.main.nodes = listOf(input())
                else throw InterruptedException("input interrupted")
            }
            val out = if (legacy) {
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to "s1", "id" to 1, "text" to "private_value"))
            } else {
                f.run(mapOf("do" to "type", "on" to mapOf("text" to "private_search_label"), "text" to "private_value"))
                f.lastOutput!!
            }
            assertNull(PhoneOperatorBridge.output(out, "run")["partialInputAcknowledgedOn"])
            assertTrue(out.text, out.isError)
            assertTrue(out.text, out.text.contains("输入前的点击已获系统确认"))
            assertFalse(out.text.contains("private_search_label"))
            assertFalse(out.text.contains("private_value"))
            assertEquals(2, f.actions.size)
            assertFalse(out.nativePlanResult!!.steps.single().completed)
        }
    }

    @Test fun interruptedStandaloneLiteralInputKeepsOnlyAcknowledgedActions() {
        for (screen in PhoneScreen.entries) for (failAt in 1..2) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("private_search_label"))
            f.afterAction = {
                if (f.actions.size == failAt) {
                    f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                    throw InterruptedException("private exception detail")
                }
                driver.nodes = listOf(input(hint = "private_editor"))
            }
            val out = f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to "${screen.prefix}1",
                "target_text" to "private_search_label", "text" to "private_value"))
            assertTrue(out.text, out.isError)
            assertEquals(out.text, failAt, f.actions.size)
            assertEquals(out.text, failAt == 2, out.text.contains("输入前的点击已获系统确认"))
            assertFalse(out.text, out.text.contains("输入操作已获系统确认"))
            assertFalse(out.text, out.text.contains("private"))
            if (failAt == 2) {
                val plan = checkNotNull(out.nativePlanResult)
                assertEquals(PlanOutcome.STOPPED, plan.outcome)
                assertEquals(1, plan.stoppedAt)
                assertFalse(plan.steps.single().completed)
                assertNull(plan.screen)
                assertTrue(plan.candidates.isEmpty())
                assertFalse(plan.toJson().toString().contains("private"))
            }
        }
    }

    @Test fun callerInterruptionDuringInputOrDismissalPublishesOnlyTheReturnedSystemReceipts() {
        for (screen in PhoneScreen.entries) for (prepare in listOf(false, true)) for (typed in listOf(false, true)) Fixture().use { f ->
            val stopAt = (if (prepare) 1 else 0) + (if (typed) 2 else 1)
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(if (prepare) button("private_search_label") else input(hint = "private_search_label"))
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val caller = AtomicReference<Thread>()
            val pool = Executors.newSingleThreadExecutor()
            try {
                f.afterAction = { action ->
                    if (f.actions.size == stopAt) {
                        entered.countDown()
                        while (release.count != 0L) {
                            try { release.await() } catch (_: InterruptedException) { /* Driver has not returned. */ }
                        }
                    } else if (action is PhoneAction.Type) {
                        driver.nodes = listOf(input(text = "private_value"), button("Skip", 220, "sample.app:id/skip"))
                    } else driver.nodes = listOf(input(hint = "private_editor"))
                }
                val future = pool.submit<ToolOutput> {
                    caller.set(Thread.currentThread())
                    f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to "${screen.prefix}1",
                        "target_text" to "private_search_label", "text" to "private_value"))
                }
                assertTrue("Did not reach action $stopAt on $screen", entered.await(5, TimeUnit.SECONDS))
                f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                f.tasks.stop("user stopped")
                checkNotNull(caller.get()).interrupt()
                val out = future.get(5, TimeUnit.SECONDS)
                assertNull(PhoneOperatorBridge.output(out, "run")["partialInputAcknowledgedOn"])
                assertTrue(out.text, out.isError)
                assertEquals(1L, release.count)
                assertEquals(stopAt, f.actions.size)
                assertEquals(out.text, prepare, out.text.contains("输入前的点击已获系统确认"))
                assertEquals(out.text, typed, out.text.contains("输入操作已获系统确认"))
                val plan = checkNotNull(out.nativePlanResult)
                assertEquals(PlanOutcome.STOPPED, plan.outcome)
                assertEquals(typed, plan.steps.single().completed)
                assertNull(plan.screen)
                assertNull(plan.steps.single().resolved)
                assertFalse(out.text + plan.toJson(), (out.text + plan.toJson()).contains("private"))
            } finally {
                release.countDown()
                pool.shutdownNow()
            }
        }
    }

    @Test fun preparationAndSubmittingInputKeepTheirSeparateExistingConfirmations() {
        for (denyInput in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(button("发送"))
            f.afterAction = { if (it is PhoneAction.Tap) f.main.nodes = listOf(input(hint = "评论")) }
            f.answer = { request ->
                if (request.appPackages.isNotEmpty()) Decision.ALLOW_APP_FOR_TASK
                else if (denyInput && "输入" in request.sentence) Decision.DENY else Decision.ALLOW_ONCE
            }
            val result = f.run(mapOf("do" to "type", "on" to mapOf("text" to "发送"),
                "text" to "replacement", "submit" to true))
            assertEquals(if (denyInput) "denied" else "done", result["outcome"])
            assertEquals(if (denyInput) 1 else 2, f.actions.size)
            assertEquals(2, f.prompts.size)
            assertTrue(f.prompts[0].sentence.contains("点「发送」"))
            assertTrue(f.prompts[1].sentence.contains("输入"))
        }
    }

    @Test fun missingOriginalLabelIsRecheckedAgainstItsOriginalSource() {
        for (legacy in listOf(true, false)) Fixture().use { f ->
            val originalLabel = "earlier_private_label"
            val oldSource = "old.overlay"
            f.main.nodes = listOf(button(originalLabel))
            f.main.additionalReadPackages = setOf(oldSource)
            f.main.targetRefusal = {
                val previous = checkNotNull(f.main.latest).snapshot
                assertTrue(oldSource in previous.readPackages)
                f.main.additionalReadPackages = emptySet()
                f.main.nodes = listOf(button("safe_page"))
                val fresh = f.main.observe(detail = false, image = false)
                assertFalse(oldSource in fresh.readPackages)
                f.policies = f.policies.copy(denyPackages = listOf(oldSource))
                ActionResult(false, DispatchTargetMatch.refusal(DispatchTargetMatch.Result.Missing, originalLabel),
                    fresh, targetMatchRefused = true)
            }
            val out = if (legacy) {
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to f.main.latest!!.snapshot.id, "id" to 1, "text" to "value"))
            } else {
                f.run(mapOf("do" to "type", "on" to mapOf("text" to originalLabel), "text" to "value"))
                f.lastOutput!!
            }
            assertTrue(out.isError)
            assertTrue(f.actions.isEmpty())
            assertFalse("revoked old source in public response: ${out.text}", out.text.contains(originalLabel))
            assertFalse("revoked old source in structured response", out.nativePlanResult?.toJson().toString().contains(originalLabel))
        }
    }

    @Test fun preparationKeepsItsFirstTargetRefusal() {
        for (screen in PhoneScreen.entries) for (legacy in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索"))
            var resolutions = 0
            driver.targetRefusal = {
                if (++resolutions == 1) ActionResult(false, "两个目标仍然相同", driver.latest!!.snapshot,
                    targetMatchRefused = true, targetMatchAmbiguous = true) else null
            }
            val out = if (legacy) {
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false, "background" to (screen == PhoneScreen.BACKGROUND)))
                f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to driver.latest!!.snapshot.id,
                    "id" to 1, "text" to "replacement"))
            } else {
                f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
                f.lastOutput!!
            }
            assertTrue(out.text, out.isError)
            assertTrue(out.text, out.text.contains("两个目标仍然相同"))
            assertEquals(1, resolutions)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun automaticInputPreparationKeepsTheSameFixtureReadsAndActionsAsTwoExplicitCalls() {
        fun measure(automatic: Boolean): Map<String, Any?> = Fixture().use { f ->
            f.main.nodes = listOf(button("搜索"))
            f.afterAction = { if (it is PhoneAction.Tap) f.main.nodes = listOf(input(hint = "关键字")) }
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            val outputs = mutableListOf<ToolOutput>()
            if (!automatic) outputs += f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to "s1", "id" to 1))
            outputs += f.core.call(PhoneToolCatalog.TYPE, mapOf("screen" to f.main.latest!!.snapshot.id,
                "id" to 1, "text" to "replacement"))
            assertTrue(outputs.none { it.isError })
            mapOf("tool_calls_after_screen" to outputs.size, "reads" to f.main.reads,
                "actions" to f.actions.size, "wait_ms" to outputs.sumOf { it.nativePlanResult!!.steps.single().waitMs!! },
                "confirmations" to f.prompts.size, "result_chars" to outputs.sumOf { it.text.length })
        }
        val explicit = measure(false)
        val automatic = measure(true)
        for (key in listOf("reads", "actions", "wait_ms", "confirmations")) assertEquals(key, explicit[key], automatic[key])
        assertEquals(2, explicit["tool_calls_after_screen"])
        assertEquals(1, automatic["tool_calls_after_screen"])
        println("R5_INPUT " + Json.write(mapOf("explicit_two_calls" to explicit, "automatic" to automatic,
            "model_requests" to null, "device_elapsed_ms" to null)))
    }

    @Test fun preparedInputKeepsItsReceiptButCannotCompleteOnAPartialFrame() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索"))
            f.afterAction = { action ->
                driver.nodes = listOf(input(hint = "关键字"))
                if (action is PhoneAction.Type) driver.completeRead = false
            }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertEquals(screen.name.lowercase(), PhoneOperatorBridge.output(f.lastOutput!!, "run")["partialInputAcknowledgedOn"])
            val row = result.steps.single()
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertTrue(row.completed)
            assertFalse(row.targetRecordable)
            assertNull(row.resolved)
            assertEquals(listOf("Tap", "Type"), f.actions.map { it.javaClass.simpleName })
            assertEquals(3, driver.reads)
            assertEquals(14L, row.waitMs)
            assertEquals(driver.latest!!.snapshot.text, result.screen)
            assertTrue(result.message.orEmpty().contains("尚不能确认计划完成"))
        }
    }

    @Test fun automaticClosingCannotMakePreparedInputRecordableAgain() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索"))
            f.afterAction = { action ->
                driver.nodes = if (action is PhoneAction.Type) listOf(input(), button("Skip", 220, "sample.app:id/skip"))
                    else listOf(input())
            }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            val row = f.lastOutput!!.nativePlanResult!!.steps.single()
            assertEquals(listOf("Tap", "Type", "Tap"), f.actions.map { it.javaClass.simpleName })
            assertTrue(row.localActions.single().closed == true)
            assertFalse(row.targetRecordable)
            assertNull(row.resolved)
            assertTrue(row.observedPostconditions.isEmpty())
        }
    }

    @Test fun interruptedAutomaticClosingKeepsPreparedInputUnrecordable() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(button("搜索", viewId = "sample.app:id/fake_search"))
            f.afterAction = { action ->
                when {
                    f.actions.size == 1 -> driver.nodes = listOf(input(hint = "关键字"))
                    action is PhoneAction.Type -> driver.nodes = listOf(input(text = "replacement", hint = "关键字"),
                        button("Skip", 220, "sample.app:id/skip"))
                    else -> throw InterruptedException("auxiliary dismissal interrupted")
                }
            }
            f.runOn(screen, mapOf("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement"))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            val row = result.steps.single()
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(listOf("Tap", "Type", "Tap"), f.actions.map { it.javaClass.simpleName })
            assertTrue("The primary input acknowledgement survives the auxiliary interruption", row.completed)
            assertEquals(1, row.localActions.size)
            assertNull(row.localActions.single().closed)
            assertFalse(row.targetRecordable)
            assertNull(row.resolved)
            assertTrue(row.observedPostconditions.isEmpty())
        }
    }

    @Test fun automaticClosingUsesThePreparedInputConditionsRemainingBudget() {
        for (screen in PhoneScreen.entries) for (explicit in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            val limits = mutableListOf<Long>()
            driver.nodes = listOf(button("搜索"))
            var taps = 0
            f.afterAction = { action ->
                limits += driver.waiting.current()!!.limit(8_000)
                when (action) {
                    is PhoneAction.Tap -> {
                        taps++
                        driver.settleDurationMs = 7
                        driver.nodes = if (taps == 1) listOf(input()) else listOf(input(), button("Ready", 220))
                    }
                    is PhoneAction.Type -> {
                        driver.settleDurationMs = 7_990
                        driver.nodes = listOf(input(), button("Skip", 220, "sample.app:id/skip"))
                    }
                    else -> error("unexpected action")
                }
            }
            val step = mutableMapOf<String, Any?>("do" to "type", "on" to mapOf("text" to "搜索"), "text" to "replacement",
                "expect" to mapOf("exists" to mapOf("text" to "Ready")))
            if (explicit) step["timeout_ms"] = 8_000
            val result = f.runOn(screen, step)
            assertEquals("done", result["outcome"])
            assertEquals(listOf(8_000L, 7_993L, 3L), limits)
            assertEquals(8_000L, steps(result).single()["wait_ms"])
            assertEquals(3, f.actions.size)
            assertEquals(4, driver.reads)
            assertFalse(f.lastOutput!!.nativePlanResult!!.steps.single().targetRecordable)
        }
    }

    @Test fun focusedTypeUsesTheExistingWholeFieldActionAndDoesNotRecordInputTextInSteps() {
        Fixture().use { f ->
            f.main.nodes = listOf(input())
            val result = f.run(mapOf("do" to "type", "text" to "replacement", "submit" to true))
            assertEquals("done", result["outcome"])
            val action = f.actions.single() as PhoneAction.Type
            assertEquals("replacement", action.text)
            assertTrue(action.submit)
            assertFalse(action.requiresPreparedFocus)
            assertEquals("text_1", steps(result).single()["text_parameter"])
            assertFalse(Json.write(steps(result)).contains("replacement"))
        }
    }

    @Test fun fixtureRejectsReferencesForAnotherDriverOrScreenBeforeRecordingATap() {
        for (kind in listOf("own", "wrong-id", "other-driver", "other-route")) Fixture().use { f ->
            Fixture().use { other ->
                val consumer = f.main
                val issuer = when (kind) {
                    "other-driver" -> other.main // Same screen ID and native contents, distinct driver.
                    "other-route" -> f.background
                    else -> consumer
                }
                val shown = consumer.observe(false, false)
                val issued = if (issuer === consumer) shown else issuer.observe(false, false)
                assertTrue(issuer.commitReturnedObservation(issued.id))
                val reference = checkNotNull(issuer.nativeReference(issued.id) { true })
                val requested = if (kind == "wrong-id") consumer.observe(false, false).id else shown.id
                val result = consumer.withRuntimeWait(RuntimeWait({ 100L }, nativeReference = reference)) {
                    consumer.perform(PhoneAction.Tap(requested, 1))
                }.value
                assertEquals(kind, kind == "own", result.ok)
                assertEquals(kind, if (kind == "own") 1 else 0, consumer.nativeSelections.size)
                assertEquals(kind, if (kind == "own") 1 else 0, f.actions.size)
            }
        }
    }

    @Test fun collectionFixtureRequiresTheOriginalDriverAndScreen() {
        for (kind in listOf("own", "wrong-id", "other-driver", "other-route", "unknown-reference")) Fixture().use { f ->
            Fixture().use { other ->
                val consumer = f.main
                val issuer = when (kind) {
                    "other-driver" -> other.main
                    "other-route" -> f.background
                    else -> consumer
                }
                consumer.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                    scrollable = true, bounds = bounds, children = listOf(button("Row"))))
                issuer.nodes = consumer.nodes
                val shown = consumer.observe(false, false)
                val issued = if (issuer === consumer) shown else issuer.observe(false, false)
                assertTrue(issuer.commitReturnedObservation(issued.id))
                val reference = if (kind == "unknown-reference") object : NativeReference { override val screenId = shown.id }
                    else checkNotNull(issuer.nativeReference(issued.id) { true })
                val requested = if (kind == "wrong-id") consumer.observe(false, false).id else shown.id
                val result = consumer.withRuntimeWait(RuntimeWait({ 100L }, nativeReference = reference)) {
                    consumer.collect(requested, 1, 1, null)
                }.value
                assertEquals(kind, if (kind == "own") null else CollectRejection.INVALID_TARGET, result.rejection)
                assertEquals(kind, if (kind == "own") 1 else 0, result.pages)
                assertEquals(kind, kind == "own", result.items.isNotEmpty())
            }
        }
    }

    @Test fun fixtureRechecksTheGrantAfterDispatchCallbacksBeforeRecordingTheSelection() {
        for (screen in PhoneScreen.entries) for (revoke in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            val shown = driver.observe(false, false)
            assertTrue(driver.commitReturnedObservation(shown.id))
            var allowed = true
            val reference = checkNotNull(driver.nativeReference(shown.id) { allowed })
            var callbacks = 0
            driver.afterBaseline = { if (revoke) allowed = false }
            val wait = RuntimeWait({ 100L }, nativeReference = reference, onBeforeDispatch = { callbacks++ })
            val result = driver.withRuntimeWait(wait) { driver.perform(PhoneAction.Tap(shown.id, 1)) }.value
            assertEquals(1, callbacks)
            assertEquals(!revoke, result.ok)
            assertEquals(if (revoke) 0 else 1, driver.nativeSelections.size)
            assertEquals(if (revoke) 0 else 1, f.actions.size)
        }
    }

    @Test fun numberReferencesBindBeforeFreshObservationChangesElementNumbers() {
        Fixture().use { f ->
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            val original = checkNotNull(f.main.latest).snapshot.id
            f.main.nodes = listOf(button("另一个", 100), button("继续", 160))
            val result = f.run(mapOf("do" to "tap", "on" to mapOf("screen" to original, "id" to 1)))
            assertEquals("done", result["outcome"])
            assertEquals(1, (f.actions.single() as PhoneAction.Tap).elementId)
            assertEquals(f.main.latest!!.formatted.element(2)!!.fingerprint, f.main.nativeSelections.single())
        }
    }

    @Test fun thePreviousScreenBindsNativeIdentityAcrossInternalReadsAndMultipleSteps() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            repeat(2) { f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND))) }
            val original = "${screen.prefix}1"
            driver.nodes = listOf(button("继续", 150))
            val result = f.runOn(screen,
                mapOf("do" to "tap", "on" to mapOf("screen" to original, "id" to 1)),
                mapOf("do" to "tap", "on" to mapOf("screen" to original, "id" to 1)))
            assertEquals("done", result["outcome"])
            assertEquals(listOf(original, original), f.actions.map { it.screenId })
            assertEquals(2, driver.nativeSelections.size)
            assertEquals(9, driver.reads)
            assertTrue(driver.issuedReferences.isNotEmpty())
            assertTrue(driver.issuedReferences.all { !it.allowed() })
            assertNull(f.ledger.bind(driver, checkNotNull(f.tasks.activeOwner())).nativeReference(original) { true })
            assertFalse(f.lastOutput!!.text.contains("NativeReference"))
        }
    }

    @Test fun onlyTheScreenDeliveredByAPlanAdvancesItsCrossCallNativeWindow() {
        for (screen in PhoneScreen.entries) for (systemOpen in if (screen == PhoneScreen.MAIN) listOf(false, true) else listOf(false)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND)))
            val original = checkNotNull(driver.latest).snapshot.id
            val firstStep = if (systemOpen) mapOf("do" to "open", "app" to "sample.app") else tap("继续")
            val result = f.runOn(screen, firstStep, tap("继续"))
            assertEquals("done", result["outcome"])
            val delivered = checkNotNull(driver.latest).snapshot.id
            assertEquals(checkNotNull(driver.latest).snapshot.text, f.lastOutput!!.nativePlanResult!!.screen)
            val bound = f.ledger.bind(driver, checkNotNull(f.tasks.activeOwner()))
            assertNotNull("the first publicly returned screen must survive private reads", bound.nativeReference(original) { true })
            assertNotNull(bound.nativeReference(delivered) { true })
            val privateId = "${screen.prefix}2"
            assertNotEquals(delivered, privateId)
            assertNull(bound.nativeReference(privateId) { true })
            assertNull(bound.target(privateId, 1))
            val priorActions = f.actions.size
            assertFalse(bound.perform(PhoneAction.Tap(privateId, 1)).ok)
            assertEquals(priorActions, f.actions.size)
            val follow = f.runOn(screen, mapOf("do" to "tap", "on" to mapOf("screen" to original, "id" to 1)))
            assertEquals("done", follow["outcome"])
            assertEquals(original, f.actions.last().screenId)
            assertNull("the third public screen now evicts the first", bound.nativeReference(original) { true })
            assertNotNull(bound.nativeReference(delivered) { true })
            assertNull(bound.nativeReference(privateId) { true })
            println("returnedWindow screen=$screen systemOpen=$systemOpen toolCalls=3 reads=${driver.reads} actions=${f.actions.size} confirmations=${f.prompts.size}")
        }
    }

    @Test fun revokingThePreviousAppKeepsTheAlreadyReadCurrentAppForDelivery() {
        for (screen in PhoneScreen.entries) for (revokePrevious in listOf(false, true))
            for (nativeStorage in listOf(false, true)) for (optional in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.keepRecentRuntime = true
                val read = mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false)
                f.core.call(PhoneToolCatalog.SCREEN, read)
                val previous = checkNotNull(driver.latest).snapshot.id
                val bound = f.ledger.bind(driver, checkNotNull(f.tasks.activeOwner()))
                val previousReference = checkNotNull(bound.nativeReference(previous) { true })
                val previousContext = checkNotNull(bound.returnedObservationContext(previous))
                if (revokePrevious) f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                driver.packageName = "other.app"
                driver.nativeCommitAvailable = nativeStorage
                val shown = f.core.call(PhoneToolCatalog.SCREEN, read)
                val target = checkNotNull(driver.latest).snapshot.id
                val label = "$screen revokePrevious=$revokePrevious nativeStorage=$nativeStorage optional=$optional"
                assertFalse(label, shown.isError)
                assertTrue(label, shown.text.contains("[1]"))
                assertEquals(label, 2, driver.reads)
                assertEquals(label, 2, driver.observeCalls)
                assertTrue(f.actions.isEmpty())
                assertNotNull(label, bound.returnedObservationContext(target))
                assertEquals(label, nativeStorage, bound.nativeReference(target) { true } != null)
                assertEquals(label, !revokePrevious, bound.nativeReference(previous) { true } != null)
                if (revokePrevious) {
                    assertNotSame(previousContext, bound.returnedObservationContext(target))
                    assertThrows(InterruptedException::class.java) {
                        bound.withRuntimeWait(RuntimeWait({ 100 }, nativeReference = previousReference)) {
                            fail("revoked app reference was revived by the new readable app")
                        }
                    }
                } else assertSame(previousContext, bound.returnedObservationContext(target))
                f.tasks.approve("other.app")
                val result = f.runOn(screen, mapOf("do" to "tap",
                    "on" to mapOf("screen" to target, "id" to 1), "optional" to optional))
                assertEquals(label, if (nativeStorage) "done" else "denied", result["outcome"])
                assertEquals(label, false, steps(result).single()["skipped"] ?: false)
                assertEquals(label, if (nativeStorage) 1 else 0, f.actions.size)
                assertEquals(label, if (nativeStorage) 6 else 3, driver.reads)
                assertTrue(f.prompts.isEmpty())
                if (!nativeStorage) assertTrue(f.lastOutput!!.text.contains("编号授权已不可用"))
            }
    }

    @Test fun anUnreadableCurrentAppCannotBeRetainedWhenThePreviousAppWasRevoked() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            val read = mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false)
            f.core.call(PhoneToolCatalog.SCREEN, read)
            val previous = checkNotNull(driver.latest).snapshot.id
            val bound = f.ledger.bind(driver, checkNotNull(f.tasks.activeOwner()))
            val reference = checkNotNull(bound.nativeReference(previous) { true })
            f.policies = f.policies.copy(denyPackages = listOf("sample.app", "other.app"))
            driver.packageName = "other.app"
            val shown = f.core.call(PhoneToolCatalog.SCREEN, read)
            val current = checkNotNull(driver.latest).snapshot.id
            assertTrue(shown.isError)
            assertFalse(shown.text.contains("[1]"))
            assertEquals(2, driver.reads)
            for (id in listOf(previous, current)) {
                assertNull(bound.returnedObservationContext(id))
                assertNull(bound.nativeReference(id) { true })
            }
            assertThrows(InterruptedException::class.java) {
                bound.withRuntimeWait(RuntimeWait({ 100 }, nativeReference = reference)) { fail("refused source revived") }
            }
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun aDeliveredFrameWithoutNativeStorageStillRefusesOptionalNumberedActions() {
        for (screen in PhoneScreen.entries) for (previous in listOf(false, true))
            for (optional in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.keepRecentRuntime = true
                val read = mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false)
                if (previous) f.core.call(PhoneToolCatalog.SCREEN, read)
                driver.nativeCommitAvailable = false
                val shown = f.core.call(PhoneToolCatalog.SCREEN, read)
                val target = checkNotNull(driver.latest).snapshot.id
                assertTrue(shown.text.contains("[1]"))
                if (previous) f.core.call(PhoneToolCatalog.SCREEN, read)
                assertNull(f.ledger.bind(driver, checkNotNull(f.tasks.activeOwner())).nativeReference(target) { true })
                val result = f.runOn(screen, mapOf("do" to "tap", "on" to mapOf("screen" to target, "id" to 1), "optional" to optional),
                    mapOf("do" to "key", "key" to "back"))
                assertEquals("$screen previous=$previous optional=$optional", "denied", result["outcome"])
                assertEquals(1, result["stopped_at"])
                assertEquals(1, steps(result).size)
                assertEquals(false, steps(result).single()["skipped"] ?: false)
                assertTrue(f.lastOutput!!.text.contains("编号授权已不可用"))
                assertTrue(f.actions.isEmpty())
                assertEquals(if (previous) 4 else 2, driver.reads)
            }
    }

    @Test fun aBoundNativeIdUsesOriginalMultiplicityAndCoverageWithoutOrdinalSubstitution() {
        for (screen in PhoneScreen.entries) for (scenario in listOf("unique", "duplicate", "replaced", "partial_exact", "partial_moved",
            "target_partial_exact", "target_partial_moved")) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            driver.completeRead = !scenario.startsWith("partial")
            driver.targetCompleteRead = !scenario.startsWith("target_partial")
            driver.nodes = if (scenario == "duplicate") listOf(button("Target", 10), button("Target", 100))
                else listOf(button("Target", 10))
            repeat(2) { f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND))) }
            driver.completeRead = true
            driver.targetCompleteRead = true
            driver.nodes = when (scenario) {
                "replaced" -> listOf(button("Replacement", 10), button("Target", 100))
                "partial_exact", "target_partial_exact" -> listOf(button("Target", 10))
                else -> listOf(button("Target", 100))
            }
            val result = f.runOn(screen, mapOf("do" to "tap", "on" to mapOf("screen" to "${screen.prefix}1", "id" to 1)))
            val accepted = scenario in listOf("unique", "partial_exact", "target_partial_exact")
            assertEquals(scenario, if (accepted) "done" else if (scenario == "replaced") "not_found" else "ambiguous", result["outcome"])
            assertEquals(scenario, if (accepted) 1 else 0, f.actions.size)
            assertEquals(scenario, if (accepted) 6 else 4, driver.reads)
            assertEquals(scenario, if (accepted) 1 else 0, driver.nativeSelections.size)
        }
    }

    @Test fun aNativeExactDuplicateOutsideTheFormattedPrefixStillRefusesTheOldId() {
        for (screen in PhoneScreen.entries) for (covered in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            fun list(children: List<UiNode>) = UiNode(ref = 800, desc = "Items", scrollable = true,
                bounds = bounds, children = children)
            val originalNode = button("Target", 20, ref = 900)
            driver.keepRecentRuntime = true
            driver.nodes = listOf(list(listOf(originalNode)))
            repeat(2) { f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND))) }
            val original = driver.previousRuntime!!.formatted.elements.single { it.ref == 900 }
            val filler = List(60) { i -> button("filler-$i-" + "x".repeat(55), 120 + i * 5, ref = 1000 + i) }
            driver.nodes = listOf(list(listOf(originalNode) + filler + button("Target", 20, ref = 901)))
            driver.targetCompleteRead = covered
            val windows = listOf(UiWindow(1, WindowKind.APP, "sample.app", null, bounds,
                UiNode(bounds = bounds, children = driver.nodes)))
            val allNative = ScreenFormat.index(windows)
            val visible = ScreenFormat.format(ScreenInput("check", "Sample", "sample.app", 400, 800, false, windows))
            assertEquals(2, allNative.count { it.fingerprint == original.fingerprint })
            assertTrue(visible.hidden > 0)
            assertEquals(1, visible.elements.count { it.fingerprint == original.fingerprint })
            val result = f.runOn(screen, mapOf("do" to "tap",
                "on" to mapOf("screen" to "${screen.prefix}1", "id" to original.id)))
            assertEquals("ambiguous", result["outcome"])
            assertTrue(f.actions.isEmpty())
            assertTrue(driver.nativeSelections.isEmpty())
            assertEquals(4, driver.reads)
            assertEquals(driver.latest!!.snapshot.text, f.lastOutput!!.nativePlanResult!!.screen)
        }
    }

    @Test fun anActualNativeTargetBeyondTheFormattedPrefixDoesNotBecomeAnOrdinal() {
        for (screen in PhoneScreen.entries) for (exact in listOf(false, true))
            for (covered in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                fun list(children: List<UiNode>) = UiNode(ref = 800, desc = "Items", scrollable = true,
                    bounds = bounds, children = children)
                val originalNode = button("Target", 20, ref = 900)
                driver.keepRecentRuntime = true
                driver.nodes = listOf(list(listOf(originalNode)))
                repeat(2) { f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND))) }
                val original = driver.previousRuntime!!.formatted.elements.single { it.ref == 900 }
                val filler = List(60) { i -> button("filler-$i-" + "x".repeat(55), 120 + i * 5, ref = 1000 + i) }
                val actual = if (exact) originalNode else button("Target", 80, ref = 900)
                driver.nodes = listOf(list(filler + actual))
                driver.targetCompleteRead = covered
                val windows = listOf(UiWindow(1, WindowKind.APP, "sample.app", null, bounds,
                    UiNode(bounds = bounds, children = driver.nodes)))
                val allNative = ScreenFormat.index(windows)
                val visible = ScreenFormat.format(ScreenInput("check", "Sample", "sample.app", 400, 800, false, windows))
                assertEquals(1, allNative.count { it.element.dispatchIdentity == original.dispatchIdentity })
                assertTrue(visible.hidden > 0)
                assertTrue(visible.elements.none { it.ref == actual.ref })
                val result = f.runOn(screen, mapOf("do" to "tap",
                    "on" to mapOf("screen" to "${screen.prefix}1", "id" to original.id)))
                val accepted = exact || covered
                // Native G1 may act, but the existing final hidden-frame guard still prevents DONE.
                assertEquals(if (accepted) "stopped" else "ambiguous", result["outcome"])
                assertEquals(if (accepted) 1 else 0, f.actions.size)
                assertEquals(if (accepted) 1 else 0, driver.nativeSelections.size)
                assertEquals(if (accepted) 6 else 4, driver.reads)
                val plan = f.lastOutput!!.nativePlanResult!!
                if (accepted) assertTrue(plan.message.orEmpty().contains("返回页面仍不完整"))
                val step = plan.steps.single()
                assertNull(step.resolved)
                assertFalse(step.targetRecordable)
                if (accepted) assertEquals(allNative.single { it.ref == actual.ref }.fingerprint,
                    driver.nativeSelections.single())
            }
    }

    @Test fun oldActionScopeIdsStayLatestOnlyAndNeverObtainANativeActionReference() {
        for (useLatest in listOf(false, true)) Fixture().use { f ->
            f.main.keepRecentRuntime = true
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("Continue", 30))))
            repeat(2) { f.core.call(PhoneToolCatalog.SCREEN, emptyMap()) }
            val result = f.run(mapOf("do" to "tap", "on" to mapOf("text" to "Continue",
                "in" to mapOf("screen" to if (useLatest) "s2" else "s1", "id" to 1))))
            assertEquals(if (useLatest) "done" else "not_found", result["outcome"])
            assertEquals(if (useLatest) 1 else 0, f.actions.size)
            assertTrue(f.main.issuedReferences.isEmpty())
        }
    }

    @Test fun thePreviousCoreFrameDoesNotRetainAnOcrActionId() {
        for (nativeStorage in listOf(false, true)) Fixture().use { f ->
            f.main.nativeCommitAvailable = nativeStorage
            f.main.keepRecentRuntime = true
            f.main.localOcr = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
                LocalOcrResult.Line("Continue", 20, 40, 100, 60))), 400, 800,
                VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, .5f, .5f, 200, 400))
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            val first = checkNotNull(f.main.latest)
            val ocr = first.formatted.elements.single { it.coordinate != null }.id
            f.core.call(PhoneToolCatalog.SCREEN, emptyMap())
            val result = f.run(mapOf("do" to "tap", "on" to mapOf("screen" to first.snapshot.id, "id" to ocr)))
            assertEquals("not_found", result["outcome"])
            assertTrue(f.actions.isEmpty())
            assertTrue(f.main.issuedReferences.isEmpty())
            assertEquals(3, f.main.reads)
        }
    }

    @Test fun optionalIdsRequireAbsenceFromTheDeliveredNumberRange() {
        for (screen in PhoneScreen.entries) for (nativeStorage in listOf(false, true))
            for (mode in listOf("displayed", "beyond", "partial", "read_only")) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.nativeCommitAvailable = nativeStorage
                driver.keepRecentRuntime = true
                driver.completeRead = mode != "partial"
                driver.nodes = listOf(button("One", 30), button("Two", 100))
                val line = if (mode == "read_only") LocalOcrResult.Line("Continue", 1, 1, 2, 2)
                    else LocalOcrResult.Line("Continue", 20, 40, 100, 60)
                driver.localOcr = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(line)), 400, 800,
                    VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, .5f, .5f, 200, 400))
                val args = mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false)
                f.core.call(PhoneToolCatalog.SCREEN, args)
                val first = checkNotNull(driver.latest)
                val nativeId = first.formatted.elements.last { it.coordinate == null }.id
                val lostId = nativeId + 1
                assertEquals(mode != "read_only", first.formatted.element(lostId)?.coordinate != null)
                driver.localOcr = null
                driver.completeRead = true
                f.core.call(PhoneToolCatalog.SCREEN, args)
                val id = if (mode == "beyond" || mode == "partial") lostId + 1 else lostId
                val result = f.runOn(screen, mapOf("do" to "tap", "optional" to true,
                    "on" to mapOf("screen" to first.snapshot.id, "id" to id)), mapOf("do" to "key", "key" to "back"))
                val skip = mode == "beyond" || mode == "read_only"
                val case = "$screen/$nativeStorage/$mode"
                assertEquals(case, if (skip) "done" else "not_found", result["outcome"])
                assertEquals(case, if (skip) 1 else 0, f.actions.size)
                assertTrue(case, driver.issuedReferences.isEmpty())
            }
    }

    @Test fun nativeStorageAloneCannotReconstructAnUnobservedPublicNumberRange() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.keepRecentRuntime = true
            driver.nodes = listOf(button("First", 30))
            driver.localOcr = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
                LocalOcrResult.Line("Continue", 20, 40, 100, 60))), 400, 800,
                VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, .5f, .5f, 200, 400))
            driver.exposeRuntimeFrame = false
            val args = mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false)
            f.core.call(PhoneToolCatalog.SCREEN, args)
            val first = checkNotNull(driver.latest)
            val id = first.formatted.elements.single { it.coordinate != null }.id
            driver.exposeRuntimeFrame = true
            driver.localOcr = null
            f.core.call(PhoneToolCatalog.SCREEN, args)
            val result = f.runOn(screen, mapOf("do" to "tap", "optional" to true,
                "on" to mapOf("screen" to first.snapshot.id, "id" to id)), mapOf("do" to "key", "key" to "back"))
            assertEquals("not_found", result["outcome"])
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun invalidPlanAndMixedLiteralArgumentsNeverEnterTheDevice() {
        Fixture().use { f ->
            assertTrue(f.core.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(mapOf("do" to "repeat")))).isError)
            assertTrue(f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to "s1", "id" to 1, "text" to "继续")).isError)
            assertTrue(f.core.call(PhoneToolCatalog.TYPE, mapOf("target_text" to "继续", "text" to "a", "background" to "true")).isError)
            assertEquals(0, f.main.reads)
            assertEquals(0, f.background.reads)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun outOfRangePlanTargetsRejectTheWholePlanBeforeAnyReadOrInput() {
        for (screen in PhoneScreen.entries) {
            val prefix = screen.prefix
            val selectors = listOf(
                mapOf("text" to "继续", "index" to -1),
                mapOf("text" to "继续", "index" to Int.MAX_VALUE.toLong() + 1),
                mapOf("screen" to "${prefix}1", "id" to 0),
                mapOf("screen" to "${prefix}1", "id" to Int.MAX_VALUE.toLong() + 1),
                mapOf("screen" to "${prefix}0", "id" to 1),
                mapOf("screen" to "${prefix}-1", "id" to 1),
                mapOf("screen" to "${prefix}01", "id" to 1),
                mapOf("screen" to "$prefix" + "9".repeat(64), "id" to 1),
                mapOf("screen" to if (screen == PhoneScreen.MAIN) "b1" else "s1", "id" to 1),
            )
            for (on in selectors) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false))
                assertEquals("${prefix}1", driver.latest!!.snapshot.id)
                val beforeReads = driver.reads
                // A later invalid target rejects before even the earlier valid tap can run.
                val steps = listOf(tap("继续"), mapOf("do" to "tap", "on" to on, "extra" to "PRIVATE_VALUE"))
                val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(), "steps" to steps))
                assertTrue("$screen/$on: ${out.text}", out.isError)
                assertTrue(out.text, out.text.contains("plan.steps[1].on."))
                assertFalse(out.text.contains("PRIVATE_VALUE"))
                assertEquals(beforeReads, driver.reads)
                assertEquals(1, f.main.reads + f.background.reads)
                assertTrue(f.actions.isEmpty())
                assertTrue(f.prompts.isEmpty())
                assertTrue(driver.collectRequests.isEmpty())
            }
        }
    }

    @Test fun recoveredInputsReachTheDriverWithoutExtraReadsAndAppearInBothResults() {
        for (screen in PhoneScreen.entries) {
            val counts = mutableListOf<Pair<Int, Int>>()
            for (recover in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                val on = mapOf("text" to "继续", "index" to 0L)
                val step = mapOf("do" to "tap", "on" to on, "timeout_ms" to if (recover) Long.MAX_VALUE else 60_000L) +
                    if (recover) mapOf("extra" to "ignored-payload") else emptyMap()
                val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(), "steps" to listOf(step)))
                assertFalse(out.text, out.isError)
                val result = checkNotNull(out.nativePlanResult)
                assertEquals(PlanOutcome.DONE, result.outcome)
                assertEquals(7L, result.steps.single().waitMs)
                assertEquals(listOf(60_000L), driver.settleTimeouts)
                assertTrue(result.steps.single().completed)
                assertEquals(1, (f.actions.single() as PhoneAction.Tap).elementId)
                counts += driver.reads to f.actions.size
                assertEquals(result.toJson(), f.recordedRuns.single().toJson())
                val warnings = result.toJson()["warnings"] as? List<*>
                if (recover) {
                    assertFalse(warnings.isNullOrEmpty())
                    for (warning in warnings!!) assertTrue(out.text, out.text.contains(warning.toString()))
                    assertFalse(out.text.contains("ignored-payload"))
                } else assertNull(warnings)
            }
            assertEquals(counts[0], counts[1])
        }
    }

    @Test fun recoveredPlanWarningsDoNotConsumeTheLearningScriptAllowance() {
        val viewId = "sample.app:id/" + "a".repeat(230)
        val ignored = (0 until 6).associate { "ignored_${it}_" + "x".repeat(54) to true }
        val scripts = mutableListOf<Map<String, Any?>>()
        val counts = mutableListOf<List<Long>>()
        for (recover in listOf(false, true)) Fixture().use { f ->
            val runs = PhoneSkillRuns(f.core.skillTrace)
            val key = PhoneSkillRuns.Key("chat", "warning-allowance")
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val epoch = checkNotNull(runs.start(owner, key.session, key.run))
            val recordedPlans = mutableListOf<PhonePlan>()
            f.recordPlan = { actualOwner, plan, result, start, end ->
                recordedPlans += plan
                runs.recordPlan(actualOwner, plan, result, start, end)
            }
            f.main.nodes = listOf(button("继续", viewId = viewId))
            val explicit = mapOf("all" to List(4) { group -> mapOf("all" to List(25) { index ->
                mapOf("exists" to (mapOf("view_id" to viewId, "role" to "button") +
                    if (recover && group == 0 && index < 12) ignored else emptyMap()))
            }) })
            val startedAt = f.time.get()
            f.run(tap("继续"), tap("继续"), tap("继续", "expect" to explicit))
            val out = checkNotNull(f.lastOutput)
            assertFalse(out.text, out.isError)
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(if (recover) 12 else 0, result.warnings.size)
            assertEquals(result.toJson(), f.recordedRuns.single().toJson())
            for (warning in result.warnings) assertTrue(out.text.contains(warning))
            val prepared = PhoneSkillScriptCompiler.prepareRun(recordedPlans.single(), result)
            val appended = PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepared).single()
            assertTrue(runs.complete(owner, epoch, "completed"))
            f.tasks.finish(owner.taskId)
            val drained = checkNotNull(runs.awaitFinish(key, epoch))
            assertTrue(drained.planCoverageComplete)
            val records = listOf(prepared.record, appended.record, drained.plans.single())
            val scriptBytes = prepared.record.script?.let { Json.write(it.toMap()).toByteArray(Charsets.UTF_8).size }
            counts += listOf(f.actions.size.toLong(), f.main.reads.toLong(), f.prompts.size.toLong(), f.time.get() - startedAt)
            println("receiptWarnings recover=$recover warnings=${result.warnings.size} " +
                "warningBytes=${Json.write(result.warnings).toByteArray(Charsets.UTF_8).size} " +
                "scriptBytes=$scriptBytes rejection=${prepared.record.rejection} counts=${counts.last()}")
            assertEquals(3, f.actions.size)
            assertEquals(0, f.background.reads)
            for (record in records) {
                assertNull(record.rejection)
                assertNotNull(record.script)
                assertTrue(record.result.warnings.isEmpty())
            }
            val compiled = PhoneSkillScriptCompiler.compilePrepared(drained.trace, drained.plans)
            assertTrue(compiled.toString(), compiled is PhoneSkillScriptCompiler.Result.Ready)
            val script = (compiled as PhoneSkillScriptCompiler.Result.Ready).script
            assertEquals(recordedPlans.single().steps.last().expect, script.bind(emptyMap()).steps.last().expect)
            scripts += script.toMap()
        }
        assertEquals(scripts[0], scripts[1])
        assertEquals(counts[0], counts[1])
    }

    @Test fun recoveredPlanWarningsSurviveDispatchRefusalAndAnAdmissionDeadline() {
        for (stop in listOf("locked", "deadline", "disabled", "retired")) Fixture().use { f ->
            val args = mapOf("steps" to listOf(tap("继续", "extra" to "ignored-payload")))
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val prepared = f.core.prepareCall(PhoneToolCatalog.RUN, args, owner)
            assertTrue(prepared.toString(), prepared is Either.Right)
            when (stop) {
                "locked" -> f.locked = true
                "disabled" -> { f.enabled = false; f.tasks.interject("pending interjection") }
                "retired" -> f.tasks.stop("owner retired")
            }
            val out = f.core.call((prepared as Either.Right).value, f.worker,
                remainingMs = { if (stop == "deadline") 0L else PhoneCore.MAX_TOTAL_MS })
            assertTrue(out.isError)
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(if (stop == "deadline") PlanOutcome.TIMEOUT else PlanOutcome.STOPPED, result.outcome)
            assertEquals(result.toJson(), f.recordedRuns.single().toJson())
            if (stop == "disabled") {
                assertTrue(out.nativeInterjections.isEmpty())
                assertEquals(listOf("pending interjection"), f.tasks.drainInterjections())
            }
            val warnings = result.toJson()["warnings"] as? List<*>
            assertFalse(warnings.isNullOrEmpty())
            val message = Json.parse(out.text) as Map<*, *>
            for (warning in warnings!!) assertTrue((message["message"] as String).contains(warning.toString()))
            assertFalse(out.text.contains("ignored-payload"))
            assertEquals(0, f.main.reads + f.background.reads)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun aPreparationFailureKeepsKnownWarningsAndTheActualFailure() {
        Fixture().use { f ->
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            // This fixture's URL preparation throws before any native launch can begin.
            val args = mapOf("steps" to listOf(mapOf("do" to "open", "url" to "https://example.com", "extra" to true)))
            val out = (f.core.prepareCall(PhoneToolCatalog.RUN, args, owner) as Either.Left).value
            assertTrue(out.isError)
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertTrue(result.message!!.contains("unused"))
            assertEquals(listOf("plan.steps[0]：已忽略 1 个未知字段（[\"extra\"]）"), result.warnings)
            assertTrue((Json.parse(out.text) as Map<*, *>)["message"].toString().contains(result.warnings.single()))
            assertEquals(result.toJson(), f.recordedRuns.single().toJson())
            assertEquals(0, f.main.reads + f.background.reads + f.launchCount)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun numericSingleActionsKeepTheirTextAndDoNotAddARead() {
        for (name in listOf(PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE, PhoneToolCatalog.SCROLL, PhoneToolCatalog.KEY)) {
            Fixture().use { f ->
                f.main.nodes = listOf(input())
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                val args = mapOf("screen" to "s1") + when (name) {
                    PhoneToolCatalog.TAP -> mapOf("id" to 1)
                    PhoneToolCatalog.TYPE -> mapOf("id" to 1, "text" to "value")
                    PhoneToolCatalog.SCROLL -> mapOf("id" to 1, "direction" to "down")
                    else -> mapOf("key" to "back")
                }
                val out = f.core.call(name, args)
                assertFalse(out.text, out.isError)
                assertEquals("${f.actions.single().javaClass.simpleName} done\n\n${f.main.latest!!.snapshot.text}", out.text)
                assertEquals(2, f.main.reads)
            }
        }
    }

    @Test fun numericSingleActionCannotReturnAFrameRejectedByItsFinalPolicy() {
        Fixture().use { f ->
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            f.afterAction = { f.afterRuntimeFrame = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")) } }
            val out = f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to "s1", "id" to 1))
            assertTrue(out.text, out.isError)
            assertEquals(PlanOutcome.DENIED, out.nativePlanResult!!.outcome)
            assertFalse(out.text.contains("[1]"))
            assertFalse(out.nativePlanResult!!.screen!!.contains("[1]"))
            assertEquals(1, f.actions.size)
            assertEquals(2, f.main.reads)
            val bound = f.ledger.bind(f.main, checkNotNull(f.tasks.activeOwner()))
            assertNull(bound.nativeReference("s1") { true })
            assertNull(bound.nativeReference("s2") { true })
            f.afterRuntimeFrame = {}
            f.policies = PhonePolicies()
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            assertNotNull(bound.nativeReference("s3") { true })
            assertNull(bound.nativeReference("s1") { true })
            assertNull(bound.nativeReference("s2") { true })
        }
    }

    @Test fun literalSingleActionUsesTheScreenFilteredByItsFinalPolicy() {
        Fixture().use { f ->
            f.afterAction = {
                f.main.nodes = listOf(button("private-after-action"))
                f.afterRuntimeFrame = {
                    f.afterRuntimeFrame = {}
                    // returnedScreen froze its policy; dispatch still reads it before finalization revokes it.
                    f.policyReadCountdown = 2
                }
            }
            val out = f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "继续"))
            assertEquals(listOf("sample.app"), f.policies.denyPackages)
            assertEquals(1, f.actions.size)
            assertEquals(2, f.main.reads)
            assertEquals(PlanOutcome.DONE, out.nativePlanResult!!.outcome)
            assertTrue(out.text.startsWith("Tap done"))
            assertFalse(out.nativePlanResult!!.screen!!.contains("private-after-action"))
            assertFalse(out.text.contains("private-after-action"))
        }
    }

    private fun literalActionWithoutReadback(accepted: Boolean) {
        Fixture().use { f ->
            f.main.nodes = listOf(button("继续"), button("old form", 60))
            val receipt = "Action submitted; the new screen could not be read. Do not retry."
            f.main.actionReceipt = ActionResult(accepted, receipt)
            f.afterAction = { f.main.nodes = listOf(button("unread new page")) }
            val out = f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "继续"))
            assertEquals(1, f.actions.size)
            assertEquals(1, f.main.reads)
            assertEquals(1, f.prompts.size)
            assertEquals(!accepted, out.isError)
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(if (accepted) PlanOutcome.DONE else PlanOutcome.STOPPED, result.outcome)
            assertEquals(receipt, result.message)
            assertNull(result.steps.single().packageAfter)
            assertEquals(receipt, out.text)
            assertNull(out.image)
            assertNull(out.focusObservation)
        }
    }

    @Test fun acceptedLiteralActionWithoutReadbackKeepsOnlyItsReceipt() = literalActionWithoutReadback(true)

    @Test fun unconfirmedLiteralActionWithoutReadbackKeepsOnlyItsReceipt() = literalActionWithoutReadback(false)

    @Test fun deniedLiteralActionDoesNotAppendItsTargetResolutionScreen() {
        Fixture().use { f ->
            f.main.nodes = listOf(button("继续"), button("old form", 60))
            f.answer = { Decision.DENY }
            val out = f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "继续"))
            assertTrue(f.actions.isEmpty())
            assertEquals(1, f.main.reads)
            assertEquals(1, f.prompts.size)
            assertTrue(out.isError)
            assertEquals(PlanOutcome.DENIED, out.nativePlanResult!!.outcome)
            assertEquals(PhoneTasks.CANCELLED_MESSAGE + "。", out.text)
            assertNull(out.image)
            assertNull(out.focusObservation)
        }
    }

    @Test fun finalReadRefusalClearsCandidatesFromThatCapture() {
        for (runtime in listOf(false, true)) for (denied in listOf("sample.app", "overlay.app")) Fixture().use { f ->
            f.main.nodes = listOf(button("private-candidate"), button("private-candidate", 60))
            f.main.additionalReadPackages = setOf("overlay.app")
            f.policyReadDeniedPackages = listOf(denied)
            f.afterRuntimeFrame = {
                f.afterRuntimeFrame = {}
                // Observation is still readable; refusal takes effect at plan finalization.
                f.policyReadCountdown = 2
            }
            val out = if (runtime) {
                f.run(tap("private-candidate"))
                checkNotNull(f.lastOutput)
            } else f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "private-candidate"))
            assertEquals(listOf(denied), f.policies.denyPackages)
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
            assertEquals(1, f.main.reads)
            assertFalse(checkNotNull(result.screen).contains("private-candidate"))
            assertTrue(result.candidates.isEmpty())
            assertFalse(out.text.contains("private-candidate"))
            val id = checkNotNull(f.main.latest).snapshot.id
            f.policies = PhonePolicies()
            assertNull(f.ledger.bind(f.main, checkNotNull(f.tasks.activeOwner())).target(id, 1))
        }
    }

    @Test fun readableAmbiguousCandidatesSurviveAnUnrelatedCollectionSourceRefusal() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("Candidate"), button("Candidate", 60))))
            f.main.collectPackage = "final.app"
            f.main.collectSources = setOf("sample.app", "final.app")
            f.main.afterCollect = { f.afterRuntimeFrame = { if (f.policyReadCountdown == null) f.policyReadCountdown = 3 } }
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表")), tap("Candidate"))
            assertEquals(listOf("sample.app"), f.policies.denyPackages)
            assertEquals("ambiguous", result["outcome"])
            assertEquals(2, result["stopped_at"])
            assertEquals(2, f.lastOutput!!.nativePlanResult!!.candidates.size)
            assertTrue((result["screen"] as String).contains("Candidate"))
            assertNull(steps(result).first()["output"])
            assertFalse(f.lastOutput!!.text.contains("row one"))
        }
    }

    @Test fun privateWaitCandidatesKeepTheirSourceWhenTheirFrameCannotBePublished() {
        for (denied in listOf("sample.app", "overlay.app", null)) Fixture().use { f ->
            f.main.packageName = "initial.app"
            f.main.nodes = listOf(button("initial page"))
            f.afterLaunch = {
                f.main.packageName = "sample.app"
                f.main.additionalReadPackages = setOf("overlay.app")
                f.main.nodes = listOf(button("private-candidate"), button("private-candidate", 60))
            }
            f.afterAwaitSettled = {
                // Main's late availability gate can discard the frame after the real condition
                // has produced candidates; its fallback observation may belong to another app.
                f.main.available = false
                f.policies = f.policies.copy(denyPackages = listOfNotNull(denied))
                f.beforeObserve = {
                    f.beforeObserve = {}
                    f.main.available = true
                    f.main.packageName = "final.app"
                    f.main.additionalReadPackages = emptySet()
                    f.main.nodes = listOf(button("readable final page"))
                }
            }
            f.run(mapOf("do" to "read"), mapOf("do" to "open", "app" to "sample.app",
                "expect" to mapOf("text_equals" to mapOf("on" to mapOf("text" to "private-candidate"), "text" to "anything"))))
            val out = checkNotNull(f.lastOutput)
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
            assertEquals(1, f.launchCount)
            assertTrue(f.actions.isEmpty())
            assertEquals(3, f.main.reads)
            assertEquals("final.app", f.main.latest!!.snapshot.packageName)
            assertTrue(checkNotNull(result.screen).contains("readable final page"))
            assertFalse(checkNotNull(result.screen).contains("private-candidate"))
            assertEquals(if (denied == null) 2 else 0, result.candidates.size)
            assertEquals(denied == null, out.text.contains("private-candidate"))
        }
    }

    @Test fun independentOpenReportsOnlyTheActuallyObservedPackage() {
        Fixture().use { f ->
            f.afterLaunch = { f.main.packageName = "different.foreground" }
            val out = f.core.call(PhoneToolCatalog.OPEN, mapOf("app" to "sample.app"))
            assertFalse(out.text, out.isError)
            assertEquals("different.foreground", out.openedPackage)
            assertEquals(PlanOutcome.DONE, out.nativePlanResult!!.outcome)
            assertEquals("open", out.nativePlanResult!!.steps.single().action)
        }
        Fixture().use { f ->
            f.main.available = false
            val out = f.core.call(PhoneToolCatalog.OPEN, mapOf("app" to "sample.app"))
            assertEquals(1, f.launchCount)
            assertNull(out.openedPackage)
        }
    }

    @Test fun runtimeCollectKeepsItsSensitiveFinalScreenAndDropsCollectedBody() {
        for (hidden in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.hiddenCollect = hidden
            if (!hidden) f.main.collectStop = RuntimeStop(PlanOutcome.SENSITIVE, "content hidden during collection")
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表"), "max_pages" to 1))
            assertEquals("sensitive", result["outcome"])
            assertNotNull(result["screen"])
            assertNull(steps(result).single()["output"])
            assertFalse(mcpText(checkNotNull(f.lastOutput)).contains("row one"))
            if (hidden) assertFalse((result["screen"] as String).contains("条目"))
        }
    }

    @Test fun typedCollectMatchingFailuresRemainBelowReadRevocationAndHiddenScreens() {
        val matchLabel = "PRIVATE_MATCH_LABEL"
        val bodyLabel = "PRIVATE_COLLECT_BODY"
        for (screen in PhoneScreen.entries)
            for (rejection in listOf(CollectRejection.TARGET_NOT_FOUND, CollectRejection.TARGET_AMBIGUOUS))
                for (hidden in listOf(false, true)) for (revoke in listOf(false, true)) Fixture().use { f ->
                    val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                    driver.nodes = listOf(UiNode(ref = 5, desc = "Items", scrollable = true,
                        bounds = bounds, children = listOf(button("row"))))
                    driver.collectRejection = rejection
                    driver.collectReason = "原位置现在是「$matchLabel」，没有收集。"
                    driver.collectItems = listOf(bodyLabel)
                    driver.collectSources = setOf("sample.app")
                    driver.hiddenCollect = hidden
                    if (revoke) driver.afterCollect = {
                        f.policies = f.policies.copy(denyPackages = listOf("sample.app"))
                    }
                    val result = f.runOn(screen,
                        mapOf("do" to "collect", "on" to mapOf("role" to "list"), "max_pages" to 1),
                        mapOf("do" to "key", "key" to "back"))
                    val expected = when {
                        revoke -> "denied"
                        hidden -> "sensitive"
                        rejection == CollectRejection.TARGET_AMBIGUOUS -> "ambiguous"
                        else -> "not_found"
                    }
                    assertEquals("$screen/$rejection/hidden=$hidden/revoke=$revoke", expected, result["outcome"])
                    assertEquals(1, result["stopped_at"])
                    val out = checkNotNull(f.lastOutput)
                    val plan = checkNotNull(out.nativePlanResult)
                    assertNull(plan.steps.single().output)
                    for (text in listOf(out.text, Json.write(result), mcpText(out))) {
                        assertFalse(text.contains(bodyLabel))
                        if (hidden || revoke) assertFalse(text.contains(matchLabel))
                    }
                    if (!hidden && !revoke) assertTrue(plan.message!!.contains(matchLabel))
                    assertEquals(1, driver.collectRequests.size)
                    assertEquals(2, driver.reads)
                    assertTrue(f.actions.isEmpty())
                    assertTrue(f.prompts.isEmpty())
                }
    }

    @Test fun collectMatchingDiagnosticsRecheckTheirSourcesAtFinalDelivery() {
        val matchLabel = "PRIVATE_FINAL_MATCH_LABEL"
        for (screen in PhoneScreen.entries)
            for (rejection in listOf(CollectRejection.TARGET_NOT_FOUND, CollectRejection.TARGET_AMBIGUOUS))
                for (denied in listOf<String?>(null, "sample.app", "earlier.app")) Fixture().use { f ->
                    val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                    driver.nodes = listOf(UiNode(ref = 5, desc = "Items", scrollable = true,
                        bounds = bounds, children = listOf(button("row"))))
                    driver.collectRejection = rejection
                    driver.collectReason = "原位置现在是「$matchLabel」，没有收集。"
                    driver.collectSources = setOf("sample.app", "earlier.app")
                    if (denied != null) driver.afterCollect = {
                        // The batch and dispatch policies permit the diagnostic; final settlement revokes its source.
                        f.policyReadDeniedPackages = listOf(denied)
                        f.policyReadCountdown = 3
                    }
                    val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                        "steps" to listOf(mapOf("do" to "collect", "on" to mapOf("role" to "list"),
                            "max_pages" to 1), mapOf("do" to "key", "key" to "back"))))
                    val result = checkNotNull(out.nativePlanResult)
                    assertEquals(if (rejection == CollectRejection.TARGET_AMBIGUOUS)
                        PlanOutcome.AMBIGUOUS else PlanOutcome.NOT_FOUND, result.outcome)
                    assertEquals(denied != null, result.sourceReadDenied)
                    assertEquals(1, result.stoppedAt)
                    assertNull(result.steps.single().output)
                    if (denied != null) assertEquals(listOf(denied), f.policies.denyPackages)
                    for (text in listOf(out.text, Json.write(result.toJson()), mcpText(out)))
                        assertEquals("$screen/$rejection/$denied", denied == null, text.contains(matchLabel))
                    assertEquals(1, driver.collectRequests.size)
                    assertEquals(2, driver.reads)
                    assertTrue(f.actions.isEmpty())
                    assertTrue(f.prompts.isEmpty())
                }
    }

    @Test fun timeoutCollectionKeepsAuthorizedRowsAndStopsBeforeTheNextAction() {
        for (screen in PhoneScreen.entries) for (withScreen in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            val stopped = "deadline stopped before next scroll"
            driver.collectDeadlineReached = true
            driver.collectScreen = withScreen
            driver.collectSources = setOf("sample.app")
            driver.collectStop = RuntimeStop(PlanOutcome.TIMEOUT, stopped)
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                "steps" to listOf(mapOf("do" to "collect", "on" to mapOf("role" to "list"), "max_pages" to 2),
                    mapOf("do" to "key", "key" to "back"))))
            val result = checkNotNull(out.nativePlanResult)
            assertTrue(out.isError)
            assertEquals(PlanOutcome.TIMEOUT, result.outcome)
            assertEquals(1, result.stoppedAt)
            assertFalse(result.sourceReadDenied)
            val row = result.steps.single()
            assertEquals("collect", row.action)
            assertTrue(row.completed)
            assertNotNull(row.resolved)
            assertEquals(listOf(Triple(1, 2, null)), driver.collectRequests)
            assertEquals(2, driver.reads)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
            val body = "收集到 2 条（读取 1 页，停下原因：本次手机调用总期限已到）：\n1. row one\n2. row two"
            val model = Json.parseStrict(mcpText(out)) as Map<*, *>
            assertEquals("$screen withScreen=$withScreen", mapOf(
                "native_output" to body, "model_message" to "$body\n\n$stopped"), mapOf(
                "native_output" to row.output, "model_message" to model["message"]))
        }
    }

    @Test fun timeoutCollectionsStillHonorTheFinalSourcePolicy() {
        for (screen in PhoneScreen.entries) for (withScreen in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            driver.collectDeadlineReached = true
            driver.collectScreen = withScreen
            driver.collectSources = setOf("earlier.app", "sample.app")
            driver.collectStop = RuntimeStop(PlanOutcome.TIMEOUT, "deadline stopped before next scroll")
            // Batch and dispatch checks pass; revoke the earlier page at final result settlement.
            driver.afterCollect = {
                f.policyReadDeniedPackages = listOf("earlier.app")
                f.policyReadCountdown = 3
            }
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                "steps" to listOf(mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                    mapOf("do" to "key", "key" to "back"))))
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(listOf("earlier.app"), f.policies.denyPackages)
            assertEquals(PlanOutcome.TIMEOUT, result.outcome)
            assertTrue(result.sourceReadDenied)
            assertNull(result.steps.single().output)
            assertFalse(Json.write(result.toJson()).contains("row one"))
            assertFalse(mcpText(out).contains("row one"))
            assertEquals(1, driver.collectRequests.size)
            assertEquals(2, driver.reads)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
        }
    }

    @Test fun anEarlierSourceStillRestrictsASecondTimedOutCollection() {
        for (revoke in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectItems = listOf("first collection")
            f.main.collectPackage = "final.app"
            f.main.collectSources = setOf("sample.app")
            val stopped = "deadline stopped before next scroll"
            f.main.afterCollect = {
                f.main.collectItems = listOf("second collection")
                f.main.collectSources = setOf("final.app")
                f.main.collectDeadlineReached = true
                f.main.collectStop = RuntimeStop(PlanOutcome.TIMEOUT, stopped)
                if (revoke && f.main.collectRequests.size == 2) f.policyReadCountdown = 3
            }
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                mapOf("do" to "key", "key" to "back"))
            val out = checkNotNull(f.lastOutput)
            val plan = checkNotNull(out.nativePlanResult)
            assertEquals(PlanOutcome.TIMEOUT, plan.outcome)
            assertEquals(2, plan.stoppedAt)
            assertEquals(2, plan.steps.size)
            assertTrue(plan.steps.all { it.completed })
            assertEquals(revoke, plan.sourceReadDenied)
            if (revoke) {
                assertEquals(listOf("sample.app"), f.policies.denyPackages)
                assertTrue(plan.steps.all { it.output == null })
                for (text in listOf(Json.write(result), mcpText(out))) {
                    assertFalse(text.contains("first collection"))
                    assertFalse(text.contains("second collection"))
                }
            } else {
                val first = "收集到 1 条（读取 1 页，停下原因：end）：\n1. first collection"
                val second = "收集到 1 条（读取 1 页，停下原因：本次手机调用总期限已到）：\n1. second collection"
                assertEquals(listOf(first, second), plan.steps.map { it.output })
                assertEquals("$first\n\n$second\n\n$stopped", (Json.parseStrict(mcpText(out)) as Map<*, *>)["message"])
            }
            assertEquals(2, f.main.collectRequests.size)
            assertEquals(3, f.main.reads)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
        }
    }

    @Test fun timeoutCollectionDoesNotPublishDataForOtherTerminalStops() {
        for (stop in listOf(PlanOutcome.STOPPED, PlanOutcome.DENIED, PlanOutcome.SENSITIVE)) Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectDeadlineReached = true
            f.main.collectStop = RuntimeStop(stop, "collection stopped")
            f.run(mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                mapOf("do" to "key", "key" to "back"))
            val out = checkNotNull(f.lastOutput)
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(stop, result.outcome)
            assertNull(result.steps.single().output)
            assertFalse(Json.write(result.toJson()).contains("row one"))
            assertEquals("collection stopped", (Json.parseStrict(mcpText(out)) as Map<*, *>)["message"])
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun timeoutCollectionBodiesDoNotSurviveWorkerRetirement() {
        for (screen in PhoneScreen.entries) for (revoke in listOf(false, true)) Fixture().use { f ->
            var drained = false
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            driver.collectDeadlineReached = true
            driver.collectStop = RuntimeStop(PlanOutcome.TIMEOUT, "deadline stopped before next scroll")
            driver.collectSources = setOf("earlier.app", "sample.app")
            driver.afterCollect = {
                if (revoke) {
                    f.policyReadDeniedPackages = listOf("earlier.app")
                    f.policyReadCountdown = 3
                }
                // Retire after full Core settlement, before SerialWorker can deliver its value.
                f.worker.afterDrained(f.tasks) { drained = true; f.worker.retire() }
            }
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                "steps" to listOf(mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                    mapOf("do" to "key", "key" to "back"))))
            val result = checkNotNull(out.nativePlanResult)
            assertTrue(drained)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(revoke, result.sourceReadDenied)
            assertTrue(result.steps.all { it.output == null && it.resolved == null })
            assertFalse(Json.write(result.toJson()).contains("row one"))
            assertFalse(mcpText(out).contains("row one"))
            assertEquals(1, driver.collectRequests.size)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
        }
    }

    @Test fun readThenCollectPassesTheSameUntilAsTheSingleToolOnBothScreens() {
        for (screen in PhoneScreen.entries) for (until in listOf(null, "Page 3 item 4", "", "  ", "  终点  ")) {
            var directBody: String? = null
            var directRequest: Triple<Int, Int, String?>? = null
            for (planned in listOf(false, true)) Fixture().use { f ->
                val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
                driver.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                    scrollable = true, bounds = bounds, children = listOf(button("条目"))))
                val args = linkedMapOf<String, Any?>("max_pages" to 3).apply {
                    if (until != null) put("until", until)
                }
                if (planned) {
                    val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                        "steps" to listOf(mapOf("do" to "read"),
                            args + mapOf("do" to "collect", "on" to mapOf("role" to "list")))))
                    assertFalse(out.text, out.isError)
                    val result = checkNotNull(out.nativePlanResult)
                    assertEquals(PlanOutcome.DONE, result.outcome)
                    assertEquals(listOf("read", "collect"), result.steps.map { it.action })
                    assertTrue(result.steps.all { it.completed })
                    assertEquals(directBody, result.steps.last().output)
                    assertTrue(out.text, out.text.contains(checkNotNull(directBody)))
                    assertTrue(mcpText(out).contains(checkNotNull(directBody)))
                } else {
                    f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (screen == PhoneScreen.BACKGROUND), "image" to false))
                    val out = f.core.call(PhoneToolCatalog.COLLECT,
                        args + mapOf("screen" to checkNotNull(driver.latest).snapshot.id, "list" to 1))
                    assertFalse(out.text, out.isError)
                    directBody = out.text.substringBefore("\n\n屏幕 ")
                    directRequest = driver.collectRequests.single()
                }
                assertEquals(listOf(checkNotNull(directRequest)), driver.collectRequests)
                assertEquals(2, driver.reads)
                assertTrue(f.prompts.isEmpty())
                assertTrue(f.actions.isEmpty())
            }
        }
    }

    @Test fun multipleCollectionBodiesRemainPublicWhenALaterTargetIsMissing() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectItems = listOf("first page \"quoted\"\ncontinued")
            f.main.afterCollect = { f.main.collectItems = listOf("second page \\ slash") }
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                mapOf("do" to "collect", "on" to mapOf("role" to "list")), tap("Missing"))
            assertEquals("not_found", result["outcome"])
            val output = checkNotNull(f.lastOutput)
            val bodies = checkNotNull(output.nativePlanResult).steps.mapNotNull { it.output }
            assertEquals(2, bodies.size)
            assertTrue(bodies[0].contains("first page \"quoted\"\ncontinued"))
            assertTrue(bodies[1].contains("second page \\ slash"))
            val model = Json.parseStrict(mcpText(output)) as Map<*, *>
            val message = model["message"] as String
            var after = 0
            for (body in bodies) {
                val found = message.indexOf(body, after)
                assertTrue(message, found >= 0)
                after = found + body.length
            }
            assertFalse(model.containsKey("steps"))
            assertEquals(2, f.main.collectRequests.size)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun collectionBodyIsNotDuplicatedWhenItIsAlsoTheFailedExpectationMessage() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "list"),
                "expect" to mapOf("exists" to mapOf("text" to "Missing"))))
            assertEquals("expect_failed", result["outcome"])
            val output = checkNotNull(f.lastOutput)
            val body = checkNotNull(output.nativePlanResult).steps.single().output
            assertNotNull(body)
            val model = Json.parseStrict(mcpText(output)) as Map<*, *>
            assertEquals(body, model["message"])
        }
    }

    @Test fun aPartialFinalCollectionIsPublishedOnceEvenAfterAnOptionalSkip() {
        for (screen in PhoneScreen.entries) for (optionalFirst in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            driver.completeRead = optionalFirst
            driver.beforeCollectScreen = { driver.completeRead = false }
            val collect = mapOf("do" to "collect", "on" to mapOf("role" to "list"))
            val plan = if (optionalFirst) listOf(tap("Missing", "optional" to true), collect) else listOf(collect)
            f.runOn(screen, *plan.toTypedArray())
            val output = checkNotNull(f.lastOutput)
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            val body = checkNotNull(result.steps.last().output)
            val model = Json.parseStrict(mcpText(output)) as Map<*, *>
            val message = model["message"] as String
            assertEquals(message, 1, message.windowed(body.length).count { it == body })
            assertTrue(message, message.contains("尚不能确认计划完成"))
            assertFalse(checkNotNull(result.message).contains(body))
            if (optionalFirst) assertTrue(result.steps.first().skipped)
            assertEquals(1, driver.collectRequests.size)
            assertEquals(2, driver.reads)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun collectionBeforeAProvenOptionalSkipAppearsOnceOnAPartialFinalPage() {
        for (screen in PhoneScreen.entries) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            fun entries(label: String) = UiNode(ref = 5, className = "android.widget.ListView",
                viewId = "entries", scrollable = true, bounds = bounds, rawChildCount = 1,
                subtreeReadComplete = true, children = listOf(
                    UiNode(ref = 6, className = "android.widget.Button", text = label, clickable = true,
                        bounds = Box(20, 20, 300, 65), rawChildCount = 0, subtreeReadComplete = true)))
            driver.nodes = listOf(entries("Temporary"))
            driver.beforeCollectScreen = {
                driver.nodes = listOf(entries("Permanent"))
                driver.completeRead = false
            }
            f.runOn(screen, mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                mapOf("do" to "tap", "on" to mapOf("text" to "Temporary", "in" to mapOf("view_id" to "entries")), "optional" to true))
            val output = checkNotNull(f.lastOutput)
            val result = checkNotNull(output.nativePlanResult)
            val body = checkNotNull(result.steps.first().output)
            val message = (Json.parseStrict(mcpText(output)) as Map<*, *>)["message"] as String
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(2, result.steps.size)
            assertEquals(2, result.stoppedAt)
            assertFalse(result.steps.first().skipped)
            assertTrue(result.steps.last().skipped)
            assertTrue(message.contains("尚不能确认计划完成"))
            assertEquals(message, 1, message.windowed(body.length).count { it == body })
            assertFalse(checkNotNull(result.message).contains(body))
            assertEquals(1, driver.collectRequests.size)
            assertEquals(2, driver.reads)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun earlierCollectionSurvivesAnUnresolvedOrFailedSecondCollection() {
        for (secondHasTarget in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectItems = listOf("first collection")
            f.main.afterCollect = { f.main.collectItems = listOf("second collection") }
            val second = if (secondHasTarget) mapOf("do" to "collect", "on" to mapOf("role" to "list"),
                "expect" to mapOf("exists" to mapOf("text" to "Missing")))
            else mapOf("do" to "collect", "on" to mapOf("text" to "Missing"))
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                second, mapOf("do" to "key", "key" to "back"))
            assertEquals(if (secondHasTarget) "expect_failed" else "not_found", result["outcome"])
            assertEquals(2, result["stopped_at"])
            val output = checkNotNull(f.lastOutput)
            val bodies = checkNotNull(output.nativePlanResult).steps.mapNotNull { it.output }
            assertEquals(if (secondHasTarget) 2 else 1, bodies.size)
            val model = Json.parseStrict(mcpText(output)) as Map<*, *>
            assertEquals(bodies.joinToString("\n\n"), model["message"])
            assertEquals(if (secondHasTarget) 2 else 1, f.main.collectRequests.size)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun aSecondCollectionCannotRepublishARevokedFirstCollectionSource() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectItems = listOf("first collection")
            f.main.collectPackage = "final.app"
            f.main.collectSources = setOf("sample.app")
            f.main.afterCollect = {
                if (f.main.collectRequests.size == 1) {
                    f.main.collectItems = listOf("second collection")
                    f.main.collectSources = setOf("final.app")
                } else {
                    f.afterRuntimeFrame = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")) }
                }
            }
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "list")),
                mapOf("do" to "collect", "on" to mapOf("role" to "list")), mapOf("do" to "key", "key" to "back"))
            assertEquals("denied", result["outcome"])
            assertTrue(steps(result).all { it["output"] == null })
            val text = mcpText(checkNotNull(f.lastOutput))
            assertFalse(text.contains("first collection"))
            assertFalse(text.contains("second collection"))
            assertEquals(2, f.main.collectRequests.size)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun collectUntilSurvivesNumberedSelectorRebinding() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
            val previous = checkNotNull(f.main.latest).snapshot.id
            val result = f.run(mapOf("do" to "read"), mapOf("do" to "collect",
                "on" to mapOf("screen" to previous, "id" to 1), "max_pages" to 2, "until" to "终点"))
            assertEquals("done", result["outcome"])
            assertEquals(listOf(Triple(1, 2, "终点")), f.main.collectRequests)
            assertNotNull(steps(result).last()["resolved"])
            assertEquals(3, f.main.reads)
        }
    }

    @Test fun invalidCollectUntilRejectsTheWholePlanBeforeAnyReadOrAction() {
        for (until in listOf(null, 3, mapOf("changed" to true), "x".repeat(2001))) Fixture().use { f ->
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(mapOf("do" to "read"),
                mapOf("do" to "collect", "on" to mapOf("role" to "list"), "until" to until))))
            assertTrue(out.text, out.isError)
            assertNull(out.nativePlanResult)
            assertEquals(0, f.main.reads)
            assertTrue(f.main.collectRequests.isEmpty())
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun collectUntilDoesNotReturnRevokedEarlierPagesOrDispatchTheNextStep() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectPackage = "final.app"
            f.main.collectSources = setOf("sample.app", "final.app")
            f.main.afterCollect = { f.afterRuntimeFrame = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")) } }
            val result = f.run(mapOf("do" to "read"), mapOf("do" to "collect", "on" to mapOf("role" to "list"),
                "until" to "row two"), mapOf("do" to "key", "key" to "back"))
            assertEquals("denied", result["outcome"])
            assertEquals(listOf(Triple(1, 10, "row two")), f.main.collectRequests)
            assertNull(steps(result).last()["output"])
            assertFalse(mcpText(checkNotNull(f.lastOutput)).contains("row one"))
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun finalCollectMetadataCannotHideARevokedEarlierPageSource() {
        for (runtime in listOf(false, true)) Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectPackage = "final.app"
            f.main.collectSources = setOf("sample.app", "final.app")
            f.main.afterCollect = { f.afterRuntimeFrame = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")) } }
            val out = if (runtime) {
                f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表")))
                checkNotNull(f.lastOutput)
            } else {
                f.core.call(PhoneToolCatalog.SCREEN, mapOf("image" to false))
                f.core.call(PhoneToolCatalog.COLLECT, mapOf("screen" to "s1", "list" to 1))
            }
            assertTrue(out.text, out.isError)
            assertFalse(out.text.contains("row one"))
            if (runtime) {
                assertEquals(PlanOutcome.DENIED, out.nativePlanResult!!.outcome)
                assertNull(out.nativePlanResult!!.steps.single().output)
            }
        }
    }

    @Test fun aLaterStepCannotReturnCollectionFromANewlyRevokedSource() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectPackage = "final.app"
            f.main.collectSources = setOf("sample.app", "final.app")
            f.afterAction = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")) }
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表")), mapOf("do" to "key", "key" to "back"))
            assertEquals("denied", result["outcome"])
            assertNull(steps(result).first()["output"])
            assertFalse(mcpText(checkNotNull(f.lastOutput)).contains("row one"))
        }
    }

    @Test fun deniedCollectedSourceCannotRemainInAFailedExpectationMessage() {
        Fixture().use { f ->
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectPackage = "final.app"
            f.main.collectSources = setOf("sample.app", "final.app")
            f.main.afterCollect = { f.afterRuntimeFrame = { if (f.policyReadCountdown == null) f.policyReadCountdown = 3 } }
            val result = f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表"),
                "expect" to mapOf("exists" to mapOf("text" to "Missing"))))
            assertEquals(listOf("sample.app"), f.policies.denyPackages)
            assertEquals("expect_failed", result["outcome"])
            assertNull(steps(result).single()["output"])
            assertFalse((result["message"] as String).contains("row one"))
            assertFalse(mcpText(checkNotNull(f.lastOutput)).contains("row one"))
            assertTrue(f.lastOutput!!.nativePlanResult!!.sourceReadDenied)
        }
    }

    @Test fun finalCollectionRefusalIsSeparateFromAnOrdinaryFailedExpectation() {
        for (screen in PhoneScreen.entries) for (revoke in listOf(false, true)) Fixture().use { f ->
            val driver = if (screen == PhoneScreen.MAIN) f.main else f.background
            driver.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            driver.collectPackage = "final.app"
            driver.collectSources = setOf("sample.app", "final.app")
            if (revoke) driver.afterCollect = {
                f.afterRuntimeFrame = { if (f.policyReadCountdown == null) f.policyReadCountdown = 3 }
            }
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("screen" to screen.name.lowercase(),
                "steps" to listOf(mapOf("do" to "collect", "on" to mapOf("role" to "列表"),
                    "expect" to mapOf("exists" to mapOf("text" to "Missing"))))))
            val result = checkNotNull(out.nativePlanResult)
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals("$screen revoke=$revoke", revoke, result.sourceReadDenied)
            if (revoke) {
                assertNull(result.steps.single().output)
                assertFalse(out.text.contains("row one"))
            } else {
                assertTrue(checkNotNull(result.steps.single().output).contains("row one"))
            }
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
            for (key in listOf("sourceReadDenied", "source_read_denied")) {
                assertFalse(out.text.contains(key))
                assertFalse(Json.write(result.toJson()).contains(key))
            }
        }
    }

    @Test fun retirementAfterTheFinalSourceCheckKeepsItsPrivateRefusal() {
        for (revoke in listOf(false, true)) Fixture().use { f ->
            var drained = false
            val originalDenied = f.policies.denyPackages
            f.main.nodes = listOf(UiNode(ref = 5, className = "androidx.recyclerview.widget.RecyclerView",
                scrollable = true, bounds = bounds, children = listOf(button("条目"))))
            f.main.collectPackage = "final.app"
            f.main.collectSources = setOf("sample.app", "final.app")
            f.main.afterCollect = {
                if (revoke) f.afterRuntimeFrame = { if (f.policyReadCountdown == null) f.policyReadCountdown = 3 }
                // Retire after the body returns, before SerialWorker publishes its value.
                f.worker.afterDrained(f.tasks) { drained = true; f.worker.retire() }
            }
            f.run(mapOf("do" to "collect", "on" to mapOf("role" to "列表"),
                "expect" to mapOf("exists" to mapOf("text" to "Missing"))))
            val result = checkNotNull(f.lastOutput!!.nativePlanResult)
            assertTrue(drained)
            assertEquals(if (revoke) listOf("sample.app") else originalDenied, f.policies.denyPackages)
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(revoke, result.sourceReadDenied)
            assertTrue(result.steps.all { it.output == null && it.resolved == null })
            assertFalse(f.lastOutput!!.text.contains("row one"))
            assertTrue(f.actions.isEmpty())
            assertTrue(f.prompts.isEmpty())
        }
    }

    @Test fun refusalWithoutANewScreenRechecksTheLastShownPolicy() {
        Fixture().use { f ->
            f.answer = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")); Decision.ALLOW_ONCE }
            val result = f.run(tap("继续"))
            assertEquals("denied", result["outcome"])
            assertEquals(0, f.actions.size)
            assertFalse((result["screen"] as String).contains("[1]"))
        }
    }

    @Test fun literalSingleActionsKeepActionOutputAndSelectTheirRequestedScreen() {
        Fixture().use { f ->
            val out = f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "继续", "screen" to "b0"))
            assertFalse(out.text, out.isError)
            assertEquals("Tap done\n\n${f.background.latest!!.snapshot.text}", out.text)
            assertTrue(f.actions.single().screenId.startsWith("b"))
            assertEquals(0, f.main.reads)
        }
    }

    @Test fun lockingBetweenStepsStopsBeforeAnotherAction() {
        Fixture().use { f ->
            f.afterAction = { f.locked = true }
            val result = f.run(tap("继续"), tap("继续"))
            assertEquals("stopped", result["outcome"])
            assertEquals(1, f.actions.size)
        }
    }

    @Test fun userInterjectionsRemainVisibleWithTheShortRunResult() {
        Fixture().use { f ->
            val notes = listOf("先停在这里核对\n\"逐字检查\"", "重复", "重复")
            f.afterAction = { notes.forEach(f.tasks::interject) }
            val result = f.run(tap("继续"))
            assertEquals("done", result["outcome"])
            assertEquals(notes, f.lastOutput!!.nativeInterjections)
            assertEquals("完成 1 步\n" + notes.joinToString("\n") { "用户插话：「$it」" } +
                "\n\n${f.main.latest!!.snapshot.text}", f.lastOutput!!.text)
            assertFalse(f.lastOutput!!.text.contains("resolve_ms"))
            f.afterAction = {}
            f.run(tap("继续"))
            assertTrue(f.lastOutput!!.nativeInterjections.isEmpty())
        }
    }

    @Test fun singleActionsKeepTheSameTextAndReturnOnlyTheirDrainedInterjections() {
        Fixture().use { f ->
            val notes = listOf("line one\nline two", "「quoted」", "「quoted」")
            f.afterAction = { notes.forEach(f.tasks::interject) }
            val out = f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "继续"))
            assertFalse(out.isError)
            assertEquals(notes, out.nativeInterjections)
            assertEquals(notes.joinToString("") { "用户插话：「$it」\n\n" } +
                "Tap done\n\n${f.main.latest!!.snapshot.text}", out.text)
            f.afterAction = {}
            assertTrue(f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "继续")).nativeInterjections.isEmpty())
        }
    }

    @Test fun preparationRefusalReturnsTheSameBatchWithoutDrainingOnCheapRejection() {
        Fixture().use { f ->
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val notes = listOf("check this\nfirst", "same", "same")
            notes.forEach(f.tasks::interject)
            assertTrue(checkNotNull(f.core.rejection("unknown-tool")).nativeInterjections.isEmpty())
            val args = mapOf("steps" to emptyList<Any>())
            val refused = f.core.prepareCall(PhoneToolCatalog.RUN, args, owner) as Either.Left
            assertTrue(refused.value.isError)
            assertEquals(notes, refused.value.nativeInterjections)
            assertEquals(0, f.main.reads + f.background.reads)
            val next = f.core.prepareCall(PhoneToolCatalog.RUN, args, owner) as Either.Left
            assertTrue(next.value.nativeInterjections.isEmpty())
        }
    }

    @Test fun readPolicyTightenedAfterFilteringCannotLeakTheRejectedFrame() {
        Fixture().use { f ->
            f.afterAction = { f.afterRuntimeFrame = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")) } }
            val result = f.run(tap("继续"), mapOf("do" to "key", "key" to "back"))
            assertEquals("denied", result["outcome"])
            assertEquals(1, f.actions.size)
            assertFalse((result["screen"] as String).contains("[1]"))
            assertTrue((result["candidates"] as? List<*>).isNullOrEmpty())
        }
    }

    @Test fun readPolicyTightenedDuringWaitCannotReturnTheRefusedFrame() {
        Fixture().use { f ->
            f.afterRuntimeFrame = { if (f.main.reads >= 2) f.policies = f.policies.copy(denyPackages = listOf("sample.app")) }
            val result = f.run(mapOf("do" to "read", "expect" to mapOf("exists" to mapOf("text" to "继续"))))
            assertEquals("denied", result["outcome"])
            assertFalse((result["screen"] as String).contains("[1]"))
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun flatSelectorsRejectPlanFieldsBeforeAnyDeviceRead() {
        val extras = listOf(mapOf("on" to mapOf("text" to "删除")), mapOf("do" to "read"),
            mapOf("expect" to mapOf("changed" to true)), mapOf("optional" to true), mapOf("timeout_ms" to 100))
        for (extra in extras) Fixture().use { f ->
            val out = f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "继续") + extra)
            assertTrue("accepted extra $extra", out.isError)
            assertEquals(0, f.main.reads)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun aDeniedPostActionPageStopsEvenWhenTheNextStepNeedsNoSelector() {
        Fixture().use { f ->
            f.afterAction = { f.policies = f.policies.copy(denyPackages = listOf("sample.app")) }
            val result = f.run(tap("继续"), mapOf("do" to "key", "key" to "back"))
            assertEquals("denied", result["outcome"])
            assertEquals(1, f.actions.size)
            assertFalse((result["screen"] as String).contains("[1]"))
        }
    }

    @Test fun openCanStillLaunchWhenAccessibilityIsUnavailable() {
        Fixture().use { f ->
            f.main.available = false
            val result = f.run(mapOf("do" to "open", "app" to "sample.app"))
            assertEquals("done", result["outcome"])
            assertEquals(1, f.launchCount)
            assertEquals(0, f.main.reads)
        }
    }

    @Test fun retirementDuringSecondActionReturnsItsCheckpointWithoutOldScreenContent() {
        for (stop in listOf(false, true)) Fixture().use { f ->
            val region = PlanSelector.Literal(viewId = "sample.app:id/actions", role = "list")
            f.repairTarget = PlanAction.Tap(PlanSelector.Literal(text = "继续", role = "button", within = region))
            f.main.nodes = listOf(UiNode(ref = 1, className = "android.widget.ListView", viewId = region.viewId,
                scrollable = true, bounds = bounds, children = listOf(button("继续"))))
            f.main.dispatchCapture = { f.main.runtimeBaseline() }
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val caller = AtomicReference<Thread>()
            val pool = Executors.newSingleThreadExecutor()
            try {
                f.afterAction = { if (f.actions.size == 2) {
                    entered.countDown()
                    while (release.count != 0L) {
                        try { release.await() } catch (_: InterruptedException) { /* controlled late driver */ }
                    }
                } }
                val pending = pool.submit<ToolOutput> {
                    caller.set(Thread.currentThread())
                    f.core.call(PhoneToolCatalog.RUN,
                    mapOf("steps" to listOf(tap("继续", "expect" to mapOf("exists" to mapOf("text" to "继续")),
                        "on" to mapOf("text" to "继续", "role" to "button",
                            "in" to mapOf("view_id" to region.viewId, "role" to "list"))),
                        tap("继续"), tap("继续")))) }
                val enteredSecond = entered.await(5, TimeUnit.SECONDS)
                assertTrue(if (pending.isDone) pending.get().text else "Second action did not enter", enteredSecond)
                if (stop) {
                    f.tasks.stop("user stopped")
                    checkNotNull(caller.get()).interrupt()
                } else release.countDown()
                val out = pending.get(5, TimeUnit.SECONDS)
                if (!stop) {
                    assertFalse(out.isError)
                    assertEquals(PlanOutcome.DONE, out.nativePlanResult!!.outcome)
                    assertEquals(region, out.nativePlanResult!!.steps.first().repairRegionAtDispatch)
                    assertEquals(3, f.actions.size)
                    continue
                }
                assertTrue(out.isError)
                assertEquals(1L, release.count)
                val result = out.nativePlanResult!!.toJson()
                assertEquals("stopped", result["outcome"])
                assertEquals(2, result["stopped_at"])
                assertEquals(2, steps(result).size)
                assertEquals(false, steps(result).last()["completed"])
                assertNull(steps(result).last()["act_ms"])
                assertNull(result["screen"])
                assertTrue(steps(result).all { it["resolved"] == null && it["output"] == null })
                assertTrue(out.nativePlanResult!!.steps.all { it.expectMetAtDispatch == null })
                assertTrue(out.nativePlanResult!!.steps.all { it.repairRegionAtDispatch == null })
                assertEquals(2, f.actions.size)
                val model = Json.parseStrict(out.text) as Map<*, *>
                assertFalse(model.containsKey("steps"))
                assertTrue((model["step"] as String).contains("未获回执"))
            } finally { release.countDown(); pool.shutdownNow() }
        }
    }

    @Test fun aNativeSkillPlanUsesTheSameConfirmationAndStopPath() {
        Fixture().use { f ->
            f.skillPlan = { name, params ->
                assertEquals("example", name)
                assertEquals(mapOf("label" to "继续"), params)
                Either.Right(PhonePlan(listOf(PlanStep(PlanAction.Tap(PlanSelector.Literal(text = params["label"] as String))))))
            }
            f.answer = { Decision.DENY }
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("skill" to "example", "params" to mapOf("label" to "继续")))
            assertEquals(PlanOutcome.DENIED, out.nativePlanResult!!.outcome)
            assertEquals(1, f.prompts.size)
            assertTrue(f.actions.isEmpty())
            assertTrue(f.core.call(PhoneToolCatalog.RUN, mapOf("skill" to "example", "steps" to listOf(mapOf("do" to "read")))).isError)
        }
    }

    @Test fun aMissingSkillScriptReturnsItsExplanationWithoutDeviceAccess() {
        Fixture().use { f ->
            val out = f.core.call(PhoneToolCatalog.RUN, mapOf("skill" to "missing"))
            assertTrue(out.isError)
            assertTrue(out.text.contains("skill has no script"))
            assertEquals(0, f.main.reads)
            assertTrue(f.actions.isEmpty())
        }
    }

    @Test fun lastObservedScreenBelongsOnlyToTheCurrentTaskLifetime() {
        Fixture().use { f ->
            assertEquals(PhoneScreen.MAIN, f.core.lastObservedScreen())
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true, "image" to false))
            assertEquals(PhoneScreen.BACKGROUND, f.core.lastObservedScreen())
            assertFalse(f.core.call(PhoneToolCatalog.TAP, mapOf("text" to "继续")).isError)
            assertTrue(f.actions.single().screenId.startsWith("b"))
            f.tasks.stop("finish")
            f.tasks.clearStop()
            f.tasks.begin()
            assertEquals(PhoneScreen.MAIN, f.core.lastObservedScreen())
        }
    }
}
