package io.github.ccch1mneyyy.dsh_app.phone

import java.time.ZoneId
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

/** Real Core, Gate and owner ledger; the driver port records input and source-check order. */
class PhoneCoordinateSourceReceiptTest {
    private val tasks = PhoneTasks()
    private val ledger = PhoneTaskObservations(tasks)
    @Volatile private var policies = PhonePolicies()
    private var confirmations = 0
    private var sourceChecks = 0
    private val main = Driver(PhoneScreen.MAIN)
    private val background = Driver(PhoneScreen.BACKGROUND)
    private val core = PhoneCore(object : PhoneEnv {
        override fun enabled() = true
        override fun policies() = policies
        override fun isLocked() = false
        override fun gate() = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision { confirmations++; return Decision.ALLOW_ONCE }
            override fun handoff(reason: String, timeoutMs: Long) = error("unexpected handoff")
            override fun status(text: String?) {}
        }
        override fun driver(screen: PhoneScreen) = if (screen == PhoneScreen.MAIN) main else background
        override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) = ledger.bind(driver(screen), owner)
        override fun a11yState() = A11yState.CONNECTED
        override fun backgroundUnavailable() = "unavailable"
        override fun zone() = ZoneId.of("UTC")
        override fun notifyFix(kind: String) {}
        override fun sleep(ms: Long) {}
        override fun system(): SystemApi = error("unused")
    }, tasks, ActionLog())

    private class Driver(override val screen: PhoneScreen) : PhoneDriver {
        var writes = 0
        var execute: ((PhoneAction, () -> Boolean, (Set<String>) -> Boolean) -> ActionResult)? = null
        private val scope = VisualScope.Main(Any(), Any(), 1, "example.app")
        override fun availability() = Availability(true)
        override fun foregroundPackage() = "example.app"
        override fun observe(detail: Boolean, image: Boolean) =
            ScreenSnapshot("${screen.prefix}1", "screen", "Example", "example.app")
        override fun target(screenId: String, elementId: Int) = TargetInfo(screenId, elementId,
            "button", "ordinary", "example.app", "Example", false, false, false)
        override fun visualScope(screenId: String) = scope.takeIf { screen == PhoneScreen.MAIN }
        override fun coordinateTarget(action: PhoneAction.TapXY) = VisualTarget(
            visualScope(action.screenId)?.takeIf { action.gesture == PhoneAction.CoordinateGesture.TAP },
            target(action.screenId, 1))
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult = error("unused")
        override fun open(target: PhoneAppIdentity): ActionResult = error("unused")
        override fun perform(action: PhoneAction): ActionResult = error("missing admission")
        override fun perform(action: PhoneAction, allowed: () -> Boolean,
                             coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                             actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult =
            checkNotNull(execute)(action, allowed, actionSourcesAllowed)
    }

    private fun observe(background: Boolean = false) {
        assertFalse(core.call(PhoneToolCatalog.SCREEN, mapOf("background" to background)).isError)
    }
    private fun coordinate(gesture: PhoneAction.CoordinateGesture = PhoneAction.CoordinateGesture.TAP,
                           background: Boolean = false): ToolOutput {
        val args = mutableMapOf<String, Any>("observation" to if (background) "b1" else "s1",
            "x" to 2, "y" to 3, "action" to gesture.name.lowercase())
        if (gesture == PhoneAction.CoordinateGesture.SWIPE) { args["x2"] = 5; args["y2"] = 6 }
        return core.call(PhoneToolCatalog.TAP_XY, args)
    }
    @After fun close() = core.worker.shutdown()

    @Test fun mainCoordinateSourceRefusalKeepsItsReasonWithoutSuggestingAWrite() {
        val caller = Executors.newSingleThreadExecutor()
        try {
            for (gesture in PhoneAction.CoordinateGesture.values()) {
                policies = PhonePolicies()
                observe()
                val owner = checkNotNull(tasks.activeOwner())
                val asked = confirmations
                val checked = sourceChecks
                main.execute = { action, allowed, sourcesAllowed ->
                    assertEquals(gesture, (action as PhoneAction.TapXY).gesture)
                    assertTrue(allowed())
                    val accepted = caller.submit<Boolean> {
                        policies = policies.copy(denyPackages = listOf("cover.app"))
                        sourceChecks++
                        sourcesAllowed(setOf("example.app", "cover.app"))
                    }.get(3, TimeUnit.SECONDS)
                    if (accepted) main.writes++
                    ActionResult(accepted, "coordinate not sent")
                }
                val result = coordinate(gesture)
                assertTrue(result.isError)
                assertEquals(0, main.writes)
                assertEquals(checked + 1, sourceChecks)
                assertEquals(asked + 1, confirmations)
                assertTrue(result.text, result.text.contains(SafetyGate.denied("cover.app")))
                assertFalse(result.text, result.text.contains("可能已有部分效果"))
                assertEquals("refused:deny-list", core.log.last()!!.decision)
                assertTrue(tasks.isCurrent(owner)); assertFalse(tasks.isStopped())
            }
        } finally { caller.shutdownNow() }
    }

    @Test fun anUnrelatedSourceChangeKeepsOneCoordinateWrite() {
        observe()
        main.execute = { _, allowed, sourcesAllowed ->
            assertTrue(allowed())
            policies = policies.copy(denyPackages = listOf("unrelated.app"))
            sourceChecks++
            val accepted = sourcesAllowed(setOf("example.app", "cover.app"))
            if (accepted) main.writes++
            ActionResult(accepted, "done")
        }
        val result = coordinate()
        assertFalse(result.text, result.isError)
        assertEquals(1, main.writes); assertEquals(1, sourceChecks); assertEquals(1, confirmations)
    }

    @Test fun anElementSourceRefusalAfterInputKeepsThePartialEffectReceipt() {
        for (tool in listOf(PhoneToolCatalog.TAP, PhoneToolCatalog.SCROLL)) {
            policies = PhonePolicies()
            observe()
            val before = main.writes
            main.execute = { _, allowed, sourcesAllowed ->
                assertTrue(allowed())
                main.writes++ // A Core contract port with an already accepted first input.
                policies = policies.copy(denyPackages = listOf("cover.app"))
                assertFalse(sourcesAllowed(setOf("example.app", "cover.app")))
                ActionResult(false, "first input accepted")
            }
            val args = mutableMapOf<String, Any>("screen" to "s1", "id" to 1)
            if (tool == PhoneToolCatalog.SCROLL) args["direction"] = "down"
            val result = core.call(tool, args)
            assertTrue(result.isError); assertEquals(before + 1, main.writes)
            assertTrue(result.text, result.text.contains("可能已有部分效果"))
            assertTrue(result.text, result.text.contains("不要自动重试"))
        }
    }

    @Test fun aBackgroundCoordinateSourceRefusalDoesNotClaimThatNothingWasSent() {
        observe(background = true)
        background.execute = { _, allowed, sourcesAllowed ->
            assertTrue(allowed())
            background.writes++ // The Main-only ordering guarantee does not cover this port.
            policies = policies.copy(denyPackages = listOf("cover.app"))
            assertFalse(sourcesAllowed(setOf("example.app", "cover.app")))
            ActionResult(false, "first input accepted")
        }
        val result = coordinate(background = true)
        assertTrue(result.isError); assertEquals(1, background.writes)
        assertTrue(result.text, result.text.contains("可能已有部分效果"))
        assertTrue(result.text, result.text.contains("不要自动重试"))
    }
}
