package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ImageGeometry
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ImageObservation
import io.github.ccch1mneyyy.dsh_app.phone.a11y.VisualFrame
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

/** Real Core, Gate, Tasks and observation ledger; the image and physical driver are test ports. */
class PhoneCoordinateOnceTest {
    private class Fixture(val which: PhoneScreen) : AutoCloseable {
        val tasks = PhoneTasks()
        val ledger = PhoneTaskObservations(tasks)
        var pkg: String? = "example.app"
        var scope: VisualScope? = newScope("example.app")
        var label = "Details"
        var secret = false
        var known = true
        var unreadable = false
        var poorTree = false
        var ocrLabel: String? = null
        var policy = PhonePolicies(confirmMode = ConfirmMode.ASK)
        var answer = Decision.ALLOW_ONCE
        var onAsk: () -> Unit = {}
        var now = 0L
        var reads = 0
        var actions = 0
        var received: PhoneAction? = null
        var id = "${which.prefix}0"
        val asks = mutableListOf<ConfirmRequest>()
        private var accepted = false
        private var captured: ImageObservation? = null
        private var capturedScope: VisualScope? = null
        private fun newScope(pkg: String): VisualScope = when (which) {
            PhoneScreen.MAIN -> VisualScope.Main(Any(), Any(), 1, pkg)
            PhoneScreen.BACKGROUND -> VisualScope.Background("display", PhoneAppIdentity(pkg, 10123), Any())
        }
        fun changeApp(pkg: String) { this.pkg = pkg; scope = newScope(pkg) }
        private val physical = object : PhoneDriver {
            override val screen = which
            override fun availability() = Availability(true)
            override fun foregroundPackage() = pkg
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                id = "${which.prefix}${++reads}"
                accepted = false; capturedScope = scope
                captured = ImageObservation(ImageGeometry(0, 0, 1f, 1f, 100, 100), now,
                    VisualFrame.capture(1, 1) { _, row -> row[0] = 0 })
                return ScreenSnapshot(id, "Details", "Example", pkg, poorTree = poorTree, image = byteArrayOf(1))
            }
            override fun visualScope(screenId: String) = scope.takeIf { screenId == id }
            override fun acceptVisualObservation(screenId: String) { if (screenId == id) accepted = true }
            override fun coordinateTarget(action: PhoneAction.TapXY) = scope?.takeIf {
                known && accepted && action.screenId == id
            }?.let { VisualTarget(it.takeUnless { unreadable },
                TargetInfo(id, 1, "button", label, pkg, "Example", secret, secret, secret), unreadable = unreadable) }
            override fun target(screenId: String, elementId: Int): TargetInfo? = ocrLabel?.takeIf { screenId == id }?.let {
                TargetInfo(id, elementId, "文字区域", it, pkg, "Example", false, false, false, coordinate = 30 to 40)
            }
            override fun perform(action: PhoneAction) = perform(action) { true }
            override fun perform(action: PhoneAction, allowed: () -> Boolean): ActionResult {
                received = action
                if (!allowed() || !accepted || captured?.isFresh(now) != true || scope != capturedScope)
                    return ActionResult(false, "not admitted")
                accepted = false; actions++
                return ActionResult(true, "test send")
            }
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
            override fun open(target: PhoneAppIdentity) = error("unused")
        }
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = policy
            override fun isLocked() = false
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { asks += request; onAsk(); return answer }
                override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("unused")
                override fun status(text: String?) {}
            }
            override fun driver(screen: PhoneScreen): PhoneDriver = physical
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) = ledger.bind(physical, owner)
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "unused"
            override fun system(): SystemApi = error("unused")
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
            override fun sleep(ms: Long) {}
        }, tasks, ActionLog())
        fun read() { assertFalse(core.call(PhoneToolCatalog.SCREEN, mapOf("background" to (which == PhoneScreen.BACKGROUND), "image" to true)).isError) }
        fun tap(gesture: String = "tap"): ToolOutput {
            val args = mutableMapOf<String, Any?>("observation" to id, "x" to 30, "y" to 40, "action" to gesture)
            if (gesture == "swipe") args.putAll(mapOf("x2" to 60, "y2" to 80, "duration_ms" to 400))
            return core.call(PhoneToolCatalog.TAP_XY, args)
        }
        fun noGrants() {
            pkg?.let { assertFalse(tasks.isApproved(it)) }
            assertFalse(tasks.isWaived)
            scope?.let { assertFalse(tasks.hasVisualGrant(checkNotNull(tasks.activeOwner()), it)) }
        }
        override fun close() = core.worker.shutdown()
    }

    private fun ordinaryOnce(which: PhoneScreen) {
        Fixture(which).use { f ->
            repeat(2) { index ->
                f.read(); assertFalse(f.tap().isError)
                assertEquals(index + 1, f.asks.size)
                assertEquals(index + 1, f.reads)
                assertEquals(index + 1, f.actions)
                f.noGrants()
            }
            assertTrue(f.asks.all { it.firstInApp && it.visualScope == null })
        }
    }

    @Test fun mainOnceCoversTheCurrentOrdinaryTapWithoutAuthorizingTheNextOne() = ordinaryOnce(PhoneScreen.MAIN)

    @Test fun backgroundOnceCoversTheCurrentOrdinaryTapWithoutAuthorizingTheNextOne() = ordinaryOnce(PhoneScreen.BACKGROUND)

    @Test fun anotherAppStillNeedsItsOwnOnceApproval() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.read(); assertFalse(f.tap().isError); f.noGrants()
            f.changeApp("other.app")
            f.read(); assertFalse(f.tap().isError); f.noGrants()
            assertEquals(listOf("example.app", "other.app"), f.asks.map { it.packageName })
            assertEquals(2, f.actions)
        }
    }

    @Test fun configuredAppConsentDoesNotTurnVisualOnceIntoATaskGrant() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.policy = f.policy.copy(alwaysAllowEnabled = true, alwaysAllowPackages = listOf("example.app"))
            f.read()
            repeat(2) { index ->
                if (index > 0) f.read()
                assertFalse(f.tap().isError)
                assertEquals(index + 1, f.asks.size)
                assertFalse(f.tasks.hasVisualGrant(checkNotNull(f.tasks.activeOwner()), checkNotNull(f.scope)))
            }
            assertTrue(f.asks.all { it.visualScope != null && !it.firstInApp })
        }
    }

    @Test fun sensitiveUnknownAndNonTapCoordinatesKeepTheirOwnConfirmations() {
        val cases = listOf("sensitive", "secret-unlocked", "unknown", "every-write", "long", "swipe")
        for (which in PhoneScreen.entries) for (case in cases) Fixture(which).use { f ->
            when (case) {
                "sensitive" -> f.label = "支付"
                "secret-unlocked" -> { f.secret = true; f.policy = f.policy.copy(unlocks = PhoneUnlocks(secretFields = true)) }
                "unknown" -> { f.known = false; f.pkg = null; f.scope = null }
                "every-write" -> f.policy = f.policy.copy(confirmEveryWritePackages = listOf("example.app"))
            }
            f.read(); assertFalse(f.tap(if (case in listOf("long", "swipe")) case else "tap").isError)
            assertEquals(1, f.asks.size)
            assertFalse(f.asks.single().firstInApp)
            assertNull(f.asks.single().visualScope)
            assertEquals(1, f.actions); f.noGrants()
        }
    }

    @Test fun secretFieldsRemainRefusedWithoutConfirmation() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.secret = true; f.read()
            assertTrue(f.tap().isError)
            assertTrue(f.asks.isEmpty()); assertEquals(0, f.actions)
        }
    }

    @Test fun aNonApprovalStillSendsNothing() {
        for (decision in listOf(Decision.DENY, Decision.TIMEOUT, Decision.STOP, Decision.UNAVAILABLE)) {
            Fixture(PhoneScreen.MAIN).use { f ->
                f.answer = decision; f.read()
                assertTrue(f.tap().isError)
                assertEquals(1, f.asks.size); assertEquals(0, f.actions)
            }
        }
    }

    @Test fun stoppingWhileTheOnceQuestionIsOpenStillSendsNothing() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.read(); f.onAsk = { f.tasks.stop("stop") }
            assertTrue(f.tap().isError)
            assertEquals(1, f.asks.size); assertEquals(0, f.actions)
        }
    }

    @Test fun aNewDenyPolicyStillBlocksAfterOnceApproval() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.read(); f.onAsk = { f.policy = f.policy.copy(denyPackages = listOf("example.app")) }
            assertTrue(f.tap().isError)
            assertEquals(1, f.asks.size); assertEquals(0, f.actions)
        }
    }

    @Test fun onceApprovalDoesNotRenewTheOriginalImage() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.read(); f.onAsk = { f.now = ImageObservation.TTL_MS + 1 }
            assertTrue(f.tap().isError)
            assertEquals(1, f.asks.size); assertEquals(0, f.actions)
            f.noGrants()
        }
    }

    @Test fun unreadableCoordinatesAskEveryTimeDespiteExistingConsent() {
        val grants = listOf("app", "task", "round", "configured", "always", "visual")
        for (which in PhoneScreen.entries) for (grant in grants) for (gesture in listOf("tap", "long", "swipe")) {
            Fixture(which).use { f ->
                f.unreadable = true
                f.policy = when (grant) {
                    "task" -> f.policy.copy(confirmMode = ConfirmMode.TASK)
                    "configured" -> f.policy.copy(alwaysAllowEnabled = true, alwaysAllowPackages = listOf("example.app"))
                    "always" -> f.policy.copy(confirmMode = ConfirmMode.ALWAYS)
                    else -> f.policy
                }
                f.read()
                val owner = checkNotNull(f.tasks.activeOwner())
                when (grant) {
                    "app" -> assertTrue(f.tasks.confirmIfCurrent(owner, pkg = "example.app"))
                    "task" -> assertTrue(f.tasks.confirmIfCurrent(owner, waiveTask = true))
                    "round" -> assertTrue(f.tasks.confirmIfCurrent(owner, grant = PhoneTasks.grantKey("example.app", "tap_xy")))
                    "visual" -> assertTrue(f.tasks.confirmVisualIfCurrent(owner, checkNotNull(f.scope)))
                }
                repeat(2) { index ->
                    if (index > 0) f.read()
                    assertFalse("$which / $grant / $gesture", f.tap(gesture).isError)
                    assertEquals(index + 1, f.asks.size)
                    assertEquals(index + 1, f.reads)
                    assertEquals(index + 1, f.actions)
                    val request = f.asks.last()
                    assertTrue(request.sentence.contains("读不到内容"))
                    assertFalse(request.firstInApp)
                    assertFalse(request.allowRound)
                    assertNull(request.visualScope)
                }
            }
        }
    }

    @Test fun unreadableOnceNeverCreatesReusableConsent() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.unreadable = true
            repeat(2) { index ->
                f.read(); assertFalse(f.tap().isError)
                assertEquals(index + 1, f.asks.size)
                assertEquals(index + 1, f.actions)
                f.noGrants()
                assertFalse(f.tasks.hasGrant("example.app", "tap_xy"))
            }
        }
    }

    @Test fun unreadableCardsRejectUnrequestedTaskOrVisualGrants() {
        for (which in PhoneScreen.entries) for (answer in listOf(Decision.ALLOW_APP_FOR_TASK, Decision.ALLOW_VISUAL_FOR_TASK)) {
            Fixture(which).use { f ->
                f.unreadable = true; f.answer = answer; f.read()
                assertTrue(f.tap().isError)
                assertEquals(1, f.asks.size); assertEquals(0, f.actions)
                f.noGrants()
            }
        }
    }

    @Test fun approvedReadablePagesKeepZeroCoordinateCardsEvenWithSparseText() {
        for (which in PhoneScreen.entries) Fixture(which).use { f ->
            f.poorTree = true; f.read()
            assertTrue(f.tasks.confirmIfCurrent(checkNotNull(f.tasks.activeOwner()), pkg = "example.app"))
            repeat(2) { index ->
                if (index > 0) f.read()
                assertFalse(f.tap().isError)
                assertTrue(f.asks.isEmpty())
                assertEquals(index + 1, f.reads)
                assertEquals(index + 1, f.actions)
            }
        }
    }

    @Test fun unreadableOcrCoordinatesKeepTheOnceCardWhenVisualScopeIsRemoved() {
        for (which in PhoneScreen.entries) for (label in listOf("继续", "支付")) Fixture(which).use { f ->
            f.unreadable = true; f.ocrLabel = label
            f.policy = f.policy.copy(confirmMode = ConfirmMode.ALWAYS)
            repeat(2) { index ->
                f.read()
                assertFalse(f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to f.id, "id" to 1)).isError)
                assertEquals(index + 1, f.asks.size)
                assertTrue(f.asks.last().sentence.contains("读不到内容"))
                assertFalse(f.asks.last().allowRound)
                assertEquals(index + 1, f.actions)
            }
        }
    }

    @Test fun nativeConfirmationCarriesTheOriginalMainScopeEvenIfTheAppChangesWhileWaiting() {
        Fixture(PhoneScreen.MAIN).use { f ->
            f.read()
            val original = f.scope
            f.onAsk = { f.changeApp("other.app") }
            assertTrue(f.tap().isError)
            assertSame(original, (f.received as PhoneAction.TapXY).originalMainScope)
            assertEquals(0, f.actions)
        }
    }

    @Test fun otherCoordinateRoutesDoNotCarryMainConfirmationRevalidation() {
        for (case in listOf("background", "long", "swipe", "ocr", "unknown", "unreadable")) {
            Fixture(if (case == "background") PhoneScreen.BACKGROUND else PhoneScreen.MAIN).use { f ->
                if (case == "ocr") f.ocrLabel = "Details"
                if (case == "unknown") f.known = false
                if (case == "unreadable") f.unreadable = true
                f.read()
                val out = if (case == "ocr") f.core.call(PhoneToolCatalog.TAP, mapOf("screen" to f.id, "id" to 1))
                    else f.tap(if (case == "long" || case == "swipe") case else "tap")
                assertFalse("$case: ${out.text}", out.isError)
                assertNull(case, (f.received as PhoneAction.TapXY).originalMainScope)
                assertEquals(1, f.actions)
            }
        }
    }
}
