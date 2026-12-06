package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*

internal enum class BenchmarkWaitPolicy { BASELINE, RUNTIME }

internal data class DeviceFrame(val windows: List<UiWindow>, val keyboard: Boolean = false,
                               val localText: LocalOcrResult? = null, val secure: Boolean = false,
                               val hidden: Boolean = false, val targetComplete: Boolean = true) {
    fun observation() = ScreenObservation(PACKAGE, windows, DISPLAY, keyboard, false, false,
        ScreenFormat.observationKeys(windows))

    companion object {
        const val PACKAGE = "org.dsh.benchmark.fixture"
        const val LABEL = "Benchmark"
        val DISPLAY = Box(0, 0, 400, 800)
    }
}

/** Script inputs describe the device, not the expected counter totals. Delays are fixture data. */
internal data class DeviceTransition(
    val tool: String,
    val targetViewId: String? = null,
    val next: DeviceFrame,
    val readyMs: Long = 100,
    val eventsMs: List<Long> = listOf(100),
    val during: DeviceFrame? = null,
    val typed: String? = null,
    val submit: Boolean = false,
    val key: PhoneAction.GlobalKey? = null,
    val dispatchMs: Long = 20,
    val eventType: String = "content_changed",
    val noiseEventsMs: List<Long> = emptyList(),
)

/**
 * Android-free PhoneDriver. Core, policy, formatting, fingerprints and text deltas remain real.
 * Capture and baseline waiting are simulated; the runtime policy executes the production waiter.
 * Optional OCR lines exercise only the pure boundary
 * and formatter, never a bitmap/recognizer/permission path. Background fixtures support reads and
 * cached single-page collection only, not virtual-display acquisition or background actions.
 */
internal class ScriptedPhoneDriver(
    private val clock: BenchmarkClock,
    initial: DeviceFrame,
    transitions: List<DeviceTransition>,
    private val waitPolicy: BenchmarkWaitPolicy = BenchmarkWaitPolicy.BASELINE,
    override val screen: PhoneScreen = PhoneScreen.MAIN,
) : PhoneDriver {
    private val transitions = ArrayDeque(transitions)
    private var frame = initial
    private var serial = 0
    private data class Published(val id: String, val formatted: FormattedScreen, val frame: DeviceFrame)
    private var latest: Published? = null
    private val runtimeWaits = RuntimeDriverWait()
    var screenReads = 0
        private set
    var actions = 0
        private set
    var captureNodes = 0L
        private set
    var ocrCalls = 0
        private set
    var targetChangeRefusals = 0
        private set
    val dispatchedTargets = mutableListOf<ScreenElement>()

    override fun availability() = Availability(true)
    override fun foregroundPackage() = DeviceFrame.PACKAGE

    private fun capture(): DeviceFrame {
        screenReads++
        clock.advance(5, "capture")
        fun nodes(node: UiNode): Long = 1L + node.children.sumOf(::nodes)
        val visited = frame.windows.sumOf { it.root?.let(::nodes) ?: 0L }
        captureNodes += visited
        runtimeWaits.current()?.recordNodes(visited)
        return frame
    }

    /** MainScreenDriver's complete-tree wrapper, with every read charged to the same capture seam. */
    private fun waitCapture(since: Long, previous: ScreenObservation?, firstMs: Long, quietMs: Long,
                            timeoutMs: Long = 3_000, previousPoorTree: Boolean = false,
                            unfinishedMs: Long = 0, allowEarlyStable: Boolean = true,
                            runtimeCondition: Boolean = true): DeviceFrame {
        val scope = runtimeWaits.current()
        val expected = scope?.request?.condition?.takeIf { runtimeCondition }
        var condition: ConditionCheck? = null
        val beforeEvents = clock.eventCount
        val limit = scope?.limit(if (expected != null) RuntimeDriverWait.DEFAULT_CONDITION_MS else timeoutMs) ?: timeoutMs
        val extra = if (scope == null) unfinishedMs else if (scope.request.timeoutMs != null) 0L
            else minOf(unfinishedMs, (scope.request.remainingMs() - limit).coerceAtLeast(0))
        val result = try { RuntimeWaiter(clock).await(
            since = since, firstMs = firstMs, quietMs = quietMs, timeoutMs = limit,
            cancelled = { Thread.currentThread().isInterrupted || scope?.request?.remainingMs()?.let { it <= 0 } == true }, read = ::capture,
            ready = { it.windows.isNotEmpty() &&
                (ScreenFormat.textCount(it.windows) >= ScreenFormat.POOR_TREE || previousPoorTree) },
            same = { a, b -> a.observation().sameState(b.observation()) },
            changed = { allowEarlyStable && previous != null && !it.observation().sameState(previous) },
            expect = expected?.let { check -> { captured: DeviceFrame ->
                condition = check(runtimeCapture(captured))
                condition != ConditionCheck.Pending
            } },
            unfinishedMs = extra,
        ) } finally { scope?.recordEvents(clock.eventCount - beforeEvents) }
        scope?.record(result.waitMs, result.waitedFor, (condition as? ConditionCheck.Ambiguous)?.candidates.orEmpty())
        // result.waitMs includes captures. The report keeps clock.waitMs, which counts only waiting.
        return result.value
    }

    private fun format(id: String, frame: DeviceFrame, detail: Boolean = false,
                       previousKeys: Set<String>? = null): FormattedScreen {
        val formatted = ScreenFormat.format(ScreenInput(id, DeviceFrame.LABEL, DeviceFrame.PACKAGE,
            400, 800, frame.keyboard, frame.windows, detail, previousKeys = previousKeys,
            captureComplete = frame.targetComplete && frame.windows.isNotEmpty() && frame.windows.all { it.root != null }))
        if (screen != PhoneScreen.BACKGROUND) return formatted
        // BackgroundTree retains spaced header separators and the background marker.
        // Only this header follows that contract; the fixture's body remains ScreenFormat output.
        val header = formatted.text.substringBefore('\n').replace("·", " · ")
            .replaceFirst("屏幕 $id", "屏幕 $id · 后台屏")
        val text = header + formatted.text.substringAfter('\n', "").let { if (it.isEmpty()) "" else "\n$it" }
        return FormattedScreen(text, formatted.elements, formatted.textNodes, formatted.poorTree,
            formatted.keys, formatted.hidden)
    }

    private fun publish(frame: DeviceFrame, detail: Boolean = false): Published {
        val id = "${screen.prefix}${++serial}"
        val formatted = format(id, frame, detail, latest?.formatted?.keys)
        return Published(id, formatted, frame).also { latest = it }
    }

    private fun snapshot(published: Published, text: String = published.formatted.text) = ScreenSnapshot(
        published.id, text, DeviceFrame.LABEL, DeviceFrame.PACKAGE, poorTree = published.formatted.poorTree,
        readPackages = setOf(DeviceFrame.PACKAGE), secure = published.frame.secure, hidden = published.frame.hidden,
    )

    private fun runtimeFrame(published: Published): RuntimeFrame {
        val observed = published.frame.observation()
        return RuntimeFrame(snapshot(published), published.formatted,
            listOf("keyboard:${published.frame.keyboard}") + observed.elements,
            published.frame.windows.isNotEmpty() && published.frame.windows.all { it.root != null },
            hasSecretFields = observed.hasSecretFields, targetComplete = published.frame.targetComplete)
    }

    override fun runtimeFrame(screenId: String): RuntimeFrame? =
        latest?.takeIf { it.id == screenId }?.let(::runtimeFrame)

    /** A private condition/baseline frame uses the captured tree without publishing an id. */
    private fun runtimeCapture(captured: DeviceFrame): RuntimeFrame {
        val id = "${screen.prefix}0"
        val formatted = format(id, captured)
        return runtimeFrame(Published(id, formatted, captured))
    }

    override fun runtimeBaseline(): RuntimeFrame = runtimeCapture(capture())

    override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T): RuntimeDriverResult<T> =
        runtimeWaits.within(wait) {
            checkNotNull(runtimeWaits.current()).apply { recordEvents(0); recordNodes(0) }
            block()
        }

    /** Main launch wait: real predicate and first-read baseline, simulated capture and event delivery. */
    override fun awaitRuntime(wait: RuntimeWait): RuntimeDispatch {
        val scope = runtimeWaits.current() ?: RuntimeDriverWait.Scope(wait)
        val request = scope.request
        val beforeEvents = clock.eventCount
        val beforeNodes = captureNodes
        var baseline: ScreenObservation? = null
        var condition: ConditionCheck? = null
        val waited = RuntimeWaiter(clock).await(
            since = beforeEvents, firstMs = 1_200, quietMs = 300,
            timeoutMs = scope.limit(if (request.condition != null) RuntimeDriverWait.DEFAULT_CONDITION_MS else 3_000),
            cancelled = { Thread.currentThread().isInterrupted || request.remainingMs() <= 0 },
            read = { capture().also { if (baseline == null) baseline = it.observation() } },
            ready = { it.windows.isNotEmpty() && ScreenFormat.textCount(it.windows) >= ScreenFormat.POOR_TREE },
            same = { a, b -> a.observation().sameState(b.observation()) },
            changed = { !it.observation().sameState(checkNotNull(baseline)) },
            expect = request.condition?.let { expected -> { frame: DeviceFrame ->
                val formatted = ScreenFormat.format(ScreenInput("${screen.prefix}0", DeviceFrame.LABEL,
                    DeviceFrame.PACKAGE, 400, 800, frame.keyboard, frame.windows))
                condition = expected(runtimeFrame(Published("${screen.prefix}0", formatted, frame)))
                condition != ConditionCheck.Pending
            } },
            fixedFallback = true,
        )
        scope.record(waited.waitMs, waited.waitedFor, (condition as? ConditionCheck.Ambiguous)?.candidates.orEmpty())
        return RuntimeDispatch(frame = runtimeFrame(publish(waited.value)), waitMs = waited.waitMs,
            waitedFor = waited.waitedFor, candidates = (condition as? ConditionCheck.Ambiguous)?.candidates.orEmpty(),
            waitEventCount = clock.eventCount - beforeEvents, treeNodeVisits = captureNodes - beforeNodes)
    }

    override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
        check(!image) { "Image capture is outside this fixture" }
        val published = publish(capture(), detail)
        val localText = published.frame.localText ?: return snapshot(published)
        check(published.formatted.poorTree)
        ocrCalls++
        // Synthetic recognizer results and a declared admitted viewport; this does not execute
        // MainScreenDriver.ocrAllowed/ScreenShooter/MlKitLocalOcr or mint visual action evidence.
        val result = LocalOcrBoundary.read(true, true, 400, 800, clock.now + 1_000,
            { clock.now }, { false }) { localText }
        val text = LocalOcrVisual.format(result, 400, 800, VisualBounds(0, 0, 400, 800),
            ImageGeometry(0, 0, 1f, 1f, 400, 800)).text
        return snapshot(published, published.formatted.text + "\n" + text)
    }

    override fun target(screenId: String, elementId: Int): TargetInfo? =
        (resolveTarget(screenId, elementId) as? Either.Right)?.value

    override fun resolveTarget(screenId: String, elementId: Int): Either<ActionResult, TargetInfo> {
        val old = latest?.takeIf { it.id == screenId }
            ?: return Either.Left(ActionResult(false, "", staleSnapshot = true))
        val element = old.formatted.element(elementId)
            ?: return Either.Left(ActionResult(false, "", staleSnapshot = true))
        val captured = capture()
        val selected = select(captured, element)
        if (selected !is DispatchTargetMatch.Result.Found) {
            targetChangeRefusals++
            return Either.Left(ActionResult(false, DispatchTargetMatch.refusal(selected, element.label), snapshot(publish(captured)), targetMatchRefused = true,
                targetMatchAmbiguous = selected is DispatchTargetMatch.Result.Ambiguous,
                targetMatchCandidates = (selected as? DispatchTargetMatch.Result.Ambiguous)?.candidates.orEmpty()))
        }
        return Either.Right(info(screenId, elementId, selected.target.element))
    }

    private class SelectedTarget(val element: ScreenElement, val recordable: Boolean? = null,
                                 val resolved: PlanSelector.Literal? = null, val resolvedRecordable: Boolean? = null,
                                 val readPackages: Set<String> = emptySet())

    private fun info(screenId: String, elementId: Int, element: ScreenElement) =
        TargetInfo(screenId, elementId, element.role, element.label, element.packageName,
            DeviceFrame.LABEL, element.password, element.secret, element.editable, element.viewId,
                inputLabel = element.label.takeIf { screen == PhoneScreen.MAIN && element.editable && it.isNotBlank() })

    private fun select(frame: DeviceFrame, element: ScreenElement): DispatchTargetMatch.Result<SelectedTarget> {
        runtimeWaits.current()?.request?.dispatchSelector?.let { literal ->
            val current = runtimeCapture(frame)
            val complete = current.complete && current.targetComplete && current.formatted.hidden == 0
            return when (val found = PhoneSelector.resolve(literal, current.formatted, complete = complete)) {
                is SelectorResolution.Found -> {
                    val bound = PhoneSelector.resolve(PlanSelector.Id(current.snapshot.id, found.element.id),
                        current.formatted, current.snapshot.id) as SelectorResolution.Found
                    DispatchTargetMatch.Result.Found(SelectedTarget(found.element, found.recordable,
                        bound.resolved, bound.recordable,
                        current.snapshot.readPackages + listOfNotNull(current.snapshot.packageName)))
                }
                is SelectorResolution.Ambiguous -> DispatchTargetMatch.Result.Ambiguous(found.candidates.size,
                    found.candidates, incomplete = !complete)
                SelectorResolution.NotFound -> DispatchTargetMatch.Result.Missing
            }
        }
        val current = ScreenFormat.index(frame.windows)
        return when (val matched = DispatchTargetMatch.resolve(element.dispatchIdentity, element.bounds, current,
            previousMatchCount = element.dispatchIdentityCount, previousComplete = element.dispatchCaptureComplete,
            currentComplete = frame.targetComplete && frame.windows.isNotEmpty() && frame.windows.all { it.root != null },
            identity = { it.element.dispatchIdentity }, bounds = { it.bounds }, exact = { it.fingerprint == element.fingerprint })) {
            is DispatchTargetMatch.Result.Found -> DispatchTargetMatch.Result.Found(SelectedTarget(matched.target.element))
            is DispatchTargetMatch.Result.Ambiguous -> matched
            is DispatchTargetMatch.Result.Replaced -> DispatchTargetMatch.Result.Replaced(matched.label)
            DispatchTargetMatch.Result.Missing -> DispatchTargetMatch.Result.Missing
        }
    }

    private fun begin(tool: String, element: ScreenElement?, action: PhoneAction? = null): Long {
        element?.let(dispatchedTargets::add)
        val change = transitions.removeFirstOrNull() ?: error("Unexpected $tool after the device script ended")
        check(change.tool == tool) { "Expected ${change.tool}, got $tool" }
        check(change.targetViewId == element?.viewId) { "Unexpected target for $tool: ${element?.viewId}" }
        if (action is PhoneAction.Type) {
            check(element?.editable == true)
            check(action.text == change.typed && action.submit == change.submit)
        }
        if (action is PhoneAction.Key) check(action.key == change.key)
        if (action is PhoneAction.Scroll) check(action.direction == PhoneAction.Direction.DOWN)
        val before = clock.eventCount
        change.during?.let { frame = it }
        clock.schedule(change.readyMs, accessibility = false) { frame = change.next }
        change.eventsMs.forEach { clock.schedule(it, type = change.eventType) }
        change.noiseEventsMs.forEach { clock.schedule(it, type = "content_changed", fixtureNoise = true) }
        clock.advance(change.dispatchMs, "dispatch")
        actions++
        return before
    }

    override fun perform(action: PhoneAction): ActionResult {
        check(screen == PhoneScreen.MAIN) { "Background action timing is not modeled" }
        val previous = checkNotNull(latest)
        // Native plan keys are global and use s0, while numbered actions still
        // require the current observation. MainScreenDriver.key has no target id.
        check(action.screenId == previous.id || action is PhoneAction.Key && action.screenId == "s0") {
            "Model used an old snapshot"
        }
        val tool = when (action) {
            is PhoneAction.Tap -> PhoneToolCatalog.TAP
            is PhoneAction.Type -> PhoneToolCatalog.TYPE
            is PhoneAction.Scroll -> PhoneToolCatalog.SCROLL
            is PhoneAction.Key -> PhoneToolCatalog.KEY
            is PhoneAction.TapXY -> error("Coordinate input is outside this fixture")
        }
        val elementId = when (action) {
            is PhoneAction.Tap -> action.elementId
            is PhoneAction.Type -> action.elementId
            is PhoneAction.Scroll -> action.elementId
            else -> null
        }
        var element = elementId?.let { checkNotNull(previous.formatted.element(it)) }
        // MainScreenDriver resolves again immediately before each element action, after consent.
        var dispatchFrame: DeviceFrame? = null
        if (element != null) {
            val expected = element
            while (true) {
                val request = runtimeWaits.current()?.request
                if (request?.remainingMs()?.let { it <= 0 } == true)
                    return ActionResult(false, "Action deadline reached", deadlineReached = true)
                val captured = capture()
                dispatchFrame = captured
                val selected = when (val matched = select(captured, expected)) {
                    is DispatchTargetMatch.Result.Found -> matched.target
                    else -> {
                        targetChangeRefusals++
                        return ActionResult(false, DispatchTargetMatch.refusal(matched, expected.label), snapshot(publish(captured)), targetMatchRefused = true,
                            targetMatchAmbiguous = matched is DispatchTargetMatch.Result.Ambiguous,
                            targetMatchCandidates = (matched as? DispatchTargetMatch.Result.Ambiguous)?.candidates.orEmpty())
                    }
                }
                element = selected.element
                val actual = info(action.screenId, element.id, element).copy(
                    selectorRecordable = selected.recordable,
                    selectorResolved = selected.resolved, selectorResolvedRecordable = selected.resolvedRecordable,
                    selectorReadPackages = selected.readPackages)
                when (request?.onDispatchTarget?.invoke(actual)) {
                    DispatchTargetAdmission.RECHECK -> continue
                    DispatchTargetAdmission.REFUSE -> return ActionResult(false, "Actual target was not authorized", snapshot(publish(captured)))
                    else -> {
                        request?.onDispatchTargetObserved?.invoke(actual)
                        break
                    }
                }
            }
        }
        runtimeWaits.current()?.request?.onBeforeDispatch?.let { accept ->
            // Element actions reuse their real final target capture. Global
            // actions take the same extra on-demand baseline as the platform.
            accept(runtimeCapture(dispatchFrame ?: capture()))
        }
        if (dispatchFrame != null) {
            val observed = runtimeCapture(dispatchFrame)
            runtimeWaits.current()?.request?.onExistingDispatchCapture?.invoke(observed)
            if (screen != PhoneScreen.MAIN || action !is PhoneAction.Type || !action.submit && element?.focused == true)
                runtimeWaits.current()?.request?.onDispatchObservation?.invoke(observed)
        }
        val since = begin(tool, element, action)
        val captured = if (waitPolicy == BenchmarkWaitPolicy.RUNTIME) {
            // Global keys have no dispatch capture in MainScreenDriver; do not borrow a stale screen.
            val observations = ActionObservations(previous.frame.observation(), dispatchFrame?.observation())
            waitCapture(since, observations.waitBaseline, 1_500, 300,
                previousPoorTree = observations.previousPoorTree, unfinishedMs = 1_600)
        } else {
            clock.settle(since)
            var next = capture()
            var retries = 0
            while (retries++ < 4 && (next.windows.isEmpty() ||
                    ScreenFormat.textCount(next.windows) < ScreenFormat.POOR_TREE && !previous.formatted.poorTree)) {
                clock.waitFor(400)
                next = capture()
            }
            next
        }
        val current = publish(captured)
        val before = previous.frame.observation()
        val after = current.frame.observation()
        val comparable = after.comparableTo(before)
        val changed = after.changedFrom(before)
        val note = ScreenVerdict.note(comparable, changed, after.keyboardChange(before),
            action is PhoneAction.Scroll, clock.eventCount != since)
        // Like MainScreenDriver, private plan captures cannot become the caller's delta baseline.
        val text = if (runtimeWaits.current()?.request?.fullResultScreen == true) current.formatted.text
            else ScreenDigest.text(previous.id, previous.formatted, current.id, current.formatted,
                comparable && after.sameContext(before) && captured.keyboard == previous.frame.keyboard, changed)
        // Keep the synthetic receipt explicit; character counts are for this fixture's output.
        return ActionResult(true, "Fixture $tool accepted. $note", snapshot(current, text), screenChanged = changed)
    }

    /** MAIN open is routed by real PhoneCore through SystemApi, then [awaitRuntime]. */
    fun launch() { begin(PhoneToolCatalog.OPEN, null) }

    fun afterUser(next: DeviceFrame?) { next?.let { frame = it } }

    override fun open(target: PhoneAppIdentity): ActionResult = error("Use the main-screen SystemApi")
    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult =
        collect(screenId, listElementId, maxPages, until, { true }, { true }, { true })

    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                         allowed: () -> Boolean, canRead: (String?) -> Boolean,
                         scrollSourcesAllowed: (Set<String>) -> Boolean): CollectResult {
        val previous = checkNotNull(latest)
        check(screenId == previous.id)
        var selected = checkNotNull(previous.formatted.element(listElementId))
        if (selected.kind != ElementKind.LIST) selected =
            checkNotNull(selected.listId?.let(previous.formatted::element))
        val pages = maxPages.coerceIn(1, 30)
        val wanted = until?.trim()?.takeIf { it.isNotEmpty() }
        val source = DeviceFrame.PACKAGE
        check(allowed() && canRead(source)) { "Fixture collection was refused" }
        val published = ScreenFormat.index(previous.frame.windows)
        val initial = published.singleOrNull { it.windowId == selected.windowId && it.ref == selected.ref &&
            it.kind == ElementKind.LIST && it.fingerprint == selected.fingerprint }
            ?: return CollectResult(emptyList(), 0, "无法确认仍是原列表（界面变了）", null, setOf(source))
        if (screen == PhoneScreen.BACKGROUND) {
            check(pages == 1) { "Only BackgroundDisplay's cached single-page path is modeled" }
            val items = initial.itemTexts.distinct()
            // BackgroundDisplay's max_pages=1 path uses its last observation, with no new capture.
            return CollectResult(items, 1,
                if (until != null && items.any { it.contains(until) }) "untilMatched" else "pageLimit",
                null, setOf(source))
        }
        val items = CollectedItems()
        val sources = linkedSetOf<String>()
        val deadline = clock.now + 100_000
        var read = 0
        var misses = 0
        val follower = ScreenFormat.ListFollower(initial, published, selected.dispatchCaptureComplete)
        var sourceDenied = false
        var pending: DeviceFrame? = null
        val stop: String
        // MainScreenDriver.collect's ordinary complete-list path. Native node liveness,
        // truncated captures, actuator rejection and cancellation races are outside this adapter.
        while (true) {
            if (!allowed()) { stop = "本任务已暂停或停止"; break }
            val captured = pending ?: capture()
            pending = null
            if (captured.windows.isEmpty()) { stop = "这一屏读不到内容（可能受敏感视图策略限制）"; break }
            val list = follower.follow(ScreenFormat.index(captured.windows), captured.targetComplete && captured.windows.all { it.root != null })
            if (list == null) { stop = "无法确认仍是原列表（界面变了）"; break }
            if (!canRead(source)) { sourceDenied = true; stop = "本页内容不允许读取"; break }
            sources += source
            val page = items.readPage(list.itemTexts, wanted, incomplete = false)
            if (list.itemTexts.isNotEmpty()) read++
            if (page.stopReason != null) { stop = page.stopReason; break }
            if (list.itemTexts.isEmpty()) { stop = "列表没有可读条目，无法确认是否到底"; break }
            if (page.found) { stop = "找到了「$wanted」"; break }
            if (items.chars > 60_000) { stop = "内容太多，先停在这里"; break }
            if (read > 1 && page.added == 0) {
                if (++misses >= 2) { stop = "没有读到更多条目，可能已经到底"; break }
            } else misses = 0
            if (read >= pages) { stop = "达到页数上限（$pages 页）"; break }
            if (!allowed()) { stop = "本任务已暂停或停止"; break }
            if (!canRead(source) || !scrollSourcesAllowed(captured.windows.mapNotNull { it.packageName }.toSet())) {
                sourceDenied = true; stop = "当前页面来源不允许滚动"; break
            }
            if (clock.now > deadline) { stop = "超时"; break }
            val since = begin(PhoneToolCatalog.SCROLL, selected)
            if (waitPolicy == BenchmarkWaitPolicy.RUNTIME) {
                val wait = CollectionWaitPolicy(misses > 0)
                pending = waitCapture(since, captured.observation(), wait.firstMs, wait.quietMs,
                    timeoutMs = wait.timeoutMs, allowEarlyStable = wait.allowEarlyStable, runtimeCondition = false)
            } else {
                clock.settle(since, firstMs = 1_200, quietMs = 350, maxMs = 3_000)
                if (misses > 0) clock.waitFor(800)
            }
        }
        return CollectResult(items.list(), read, stop,
            if (!sourceDenied && allowed()) observe(false, false) else null, sources)
    }

    fun assertFinished() = check(transitions.isEmpty()) { "${transitions.size} device transitions were not executed" }
}
