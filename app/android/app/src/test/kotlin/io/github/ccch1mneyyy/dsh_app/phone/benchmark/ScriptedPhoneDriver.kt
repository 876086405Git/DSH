package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*

internal data class DeviceFrame(val windows: List<UiWindow>, val keyboard: Boolean = false) {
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
)

/**
 * Android-free PhoneDriver. Core, policy, formatting, fingerprints and text deltas remain real.
 * The device capture and baseline waiting adapter are simulated; no Binder/OCR/IME is exercised.
 */
internal class ScriptedPhoneDriver(
    private val clock: BenchmarkClock,
    initial: DeviceFrame,
    transitions: List<DeviceTransition>,
    private val afterAction: (Long) -> Unit = { clock.settle(it); Unit },
) : PhoneDriver {
    override val screen = PhoneScreen.MAIN
    private val transitions = ArrayDeque(transitions)
    private var frame = initial
    private var serial = 0
    private data class Published(val id: String, val formatted: FormattedScreen, val frame: DeviceFrame)
    private var latest: Published? = null
    var screenReads = 0
        private set
    var actions = 0
        private set

    override fun availability() = Availability(true)
    override fun foregroundPackage() = DeviceFrame.PACKAGE

    private fun capture(): DeviceFrame {
        screenReads++
        clock.advance(5)
        return frame
    }

    private fun publish(frame: DeviceFrame, detail: Boolean = false): Published {
        val id = "s${++serial}"
        val formatted = ScreenFormat.format(ScreenInput(id, DeviceFrame.LABEL, DeviceFrame.PACKAGE,
            400, 800, frame.keyboard, frame.windows, detail, previousKeys = latest?.formatted?.keys))
        return Published(id, formatted, frame).also { latest = it }
    }

    private fun snapshot(published: Published, text: String = published.formatted.text) = ScreenSnapshot(
        published.id, text, DeviceFrame.LABEL, DeviceFrame.PACKAGE, poorTree = published.formatted.poorTree,
        readPackages = setOf(DeviceFrame.PACKAGE),
    )

    override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
        check(!image) { "Image capture is outside this fixture" }
        return snapshot(publish(capture(), detail))
    }

    override fun target(screenId: String, elementId: Int): TargetInfo? {
        val old = latest?.takeIf { it.id == screenId } ?: return null
        val element = old.formatted.element(elementId) ?: return null
        if (!matches(capture(), element)) return null
        return TargetInfo(screenId, elementId, element.role, element.label, element.packageName,
            DeviceFrame.LABEL, element.password, element.secret, element.editable, element.viewId)
    }

    private fun matches(frame: DeviceFrame, element: ScreenElement): Boolean =
        ScreenFormat.index(frame.windows).count { it.fingerprint == element.fingerprint } == 1

    private fun begin(tool: String, element: ScreenElement?, action: PhoneAction? = null): Long {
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
        change.eventsMs.forEach { clock.schedule(it) }
        clock.advance(change.dispatchMs)
        actions++
        return before
    }

    override fun perform(action: PhoneAction): ActionResult {
        val previous = checkNotNull(latest)
        check(action.screenId == previous.id) { "Model used an old snapshot" }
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
        val element = elementId?.let { checkNotNull(previous.formatted.element(it)) }
        // MainScreenDriver resolves again immediately before each element action, after consent.
        if (element != null && !matches(capture(), element)) {
            return ActionResult(false, "Fixture target changed", staleSnapshot = true)
        }
        val since = begin(tool, element, action)
        afterAction(since)
        var captured = capture()
        var retries = 0
        while (retries++ < 4 && (captured.windows.isEmpty() ||
                ScreenFormat.textCount(captured.windows) < ScreenFormat.POOR_TREE && !previous.formatted.poorTree)) {
            clock.waitFor(400)
            captured = capture()
        }
        val current = publish(captured)
        val before = previous.frame.observation()
        val after = current.frame.observation()
        val comparable = after.comparableTo(before)
        val changed = after.changedFrom(before)
        val note = ScreenVerdict.note(comparable, changed, after.keyboardChange(before),
            action is PhoneAction.Scroll, clock.eventCount != since)
        val text = ScreenDigest.text(previous.id, previous.formatted, current.id, current.formatted,
            comparable && after.sameContext(before) && captured.keyboard == previous.frame.keyboard, changed)
        // Keep the synthetic receipt explicit; character counts are for this fixture's output.
        return ActionResult(true, "Fixture $tool accepted. $note", snapshot(current, text), screenChanged = changed)
    }

    /** MAIN open is routed by real PhoneCore through SystemApi, followed by its own env.sleep. */
    fun launch() { begin(PhoneToolCatalog.OPEN, null) }

    override fun open(target: PhoneAppIdentity): ActionResult = error("Use the main-screen SystemApi")
    override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult =
        error("No collect script in the first ten scenarios")

    fun assertFinished() = check(transitions.isEmpty()) { "${transitions.size} device transitions were not executed" }
}
