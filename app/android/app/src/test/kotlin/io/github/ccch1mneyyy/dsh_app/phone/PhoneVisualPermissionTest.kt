package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

/** Core + real ledger, Tasks and SafetyGate. No Android screenshot or device is simulated as real. */
class PhoneVisualPermissionTest {
    private class Fixture(val phoneScreen: PhoneScreen = PhoneScreen.BACKGROUND) : AutoCloseable {
        val tasks = PhoneTasks()
        val ledger = PhoneTaskObservations(tasks)
        var scope: VisualScope? = if (phoneScreen == PhoneScreen.MAIN) VisualScope.Main(Any(), Any(), 1, "example.app")
            else VisualScope.Background("display-a", PhoneAppIdentity("example.app", 10123), Any())
        var nativeNodes: List<UiNode>? = null
        var pointWindows: List<UiWindow>? = null
        var ocrLines = emptyList<LocalOcrResult.Line>()
        var knownTarget = true
        var accepted = false
        var nextId = 0
        var id = "${phoneScreen.prefix}0"
        var image: ByteArray? = byteArrayOf(1)
        var textCoordinates = false
        var coordinateCandidate = false
        var afterText: String? = null
        var afterImage: ByteArray? = null
        var afterCoordinates = false
        var imageRequest: Pair<Boolean, Boolean>? = null
        var screenText = "Details"
        var policy = PhonePolicies(confirmMode = ConfirmMode.ASK)
        var decision: (ConfirmRequest) -> Decision = { if (it.visualScope != null) Decision.ALLOW_VISUAL_FOR_TASK else Decision.ALLOW_APP_FOR_TASK }
        val asks = mutableListOf<ConfirmRequest>()
        var actions = 0
        var onAsk: () -> Unit = {}
        val target get() = TargetInfo(id, 1, "button", "Details", "example.app", "Example", false, false, false)
        private val physical = object : PhoneDriver {
            override val screen = phoneScreen
            override fun availability() = Availability(true)
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                id = "${phoneScreen.prefix}${++nextId}"; accepted = false
                coordinateCandidate = this@Fixture.image != null || textCoordinates
                return ScreenSnapshot(id, screenText, "Example", "example.app", image = this@Fixture.image)
            }
            override fun observe(detail: Boolean, image: Boolean, automaticImage: Boolean): ScreenSnapshot {
                imageRequest = image to automaticImage
                return observe(detail, image)
            }
            override fun visualScope(screenId: String) = scope.takeIf { screenId == id }
            override fun acceptVisualObservation(screenId: String) { if (screenId == id && coordinateCandidate) accepted = true }
            override fun coordinateTarget(action: PhoneAction.TapXY): VisualTarget? {
                if (!accepted || !knownTarget || action.screenId != id) return null
                val nodes = nativeNodes ?: if (pointWindows == null) return scope?.let { VisualTarget(it, target) } else emptyList()
                val box = Box(0, 0, 400, 800)
                val root = UiNode(className = "android.widget.FrameLayout", bounds = box, children = nodes, rawChildCount = nodes.size)
                val window = UiWindow(1, WindowKind.APP, "example.app", null, box, root)
                val windows = pointWindows ?: listOf(window)
                val formatted = ScreenFormat.format(ScreenInput(id, "Example", "example.app", 400, 800, false, windows))
                val ocr = if (ocrLines.isEmpty()) null else LocalOcrVisual.format(LocalOcrResult.Recognized(ocrLines),
                    400, 800, VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, 1f, 1f, 400, 800))
                    .numbered((formatted.elements.maxOfOrNull { it.id } ?: 0) + 1, window.id, window.packageName).appendTo(formatted)
                mainCoordinateSafetyTarget(id, formatted.elements, action.x, action.y, ocr)?.let { return VisualTarget(null, it) }
                if (pointWindows == null) return null
                val pkg = ScreenObservation("example.app", windows, box, false, false, false,
                    ScreenFormat.observationKeys(windows)).packageAt(action.x, action.y)
                return VisualTarget(null, target.copy(packageName = pkg, appLabel = pkg))
            }
            override fun target(screenId: String, elementId: Int): TargetInfo? = null
            override fun perform(action: PhoneAction): ActionResult {
                if (!accepted) return ActionResult(false, "no image")
                accepted = false; actions++
                val text = afterText ?: return ActionResult(true, "test action")
                id = "${phoneScreen.prefix}${++nextId}"
                coordinateCandidate = afterCoordinates || afterImage != null
                return ActionResult(true, "test action", ScreenSnapshot(id, text, "Example", "example.app", image = afterImage))
            }
            override fun foregroundPackage() = "example.app"
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
            override fun open(target: PhoneAppIdentity) = error("unused")
        }
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = policy
            override fun isLocked() = false
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision {
                    asks += request; onAsk(); return decision(request)
                }
                override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("unused")
                override fun status(text: String?) {}
            }
            override fun driver(screen: PhoneScreen) = physical.takeIf { screen == phoneScreen }
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) =
                if (screen == phoneScreen) ledger.bind(physical, owner) else null
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "unavailable"
            override fun system(): SystemApi = error("unused")
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
            override fun sleep(ms: Long) {}
        }, tasks, ActionLog())
        fun read(image: Boolean = true) = core.call(PhoneToolCatalog.SCREEN,
            mapOf("background" to (phoneScreen == PhoneScreen.BACKGROUND), "image" to image))
        fun tap(gesture: String = "tap") = core.call(PhoneToolCatalog.TAP_XY,
            mapOf("observation" to id, "x" to 30, "y" to 40, "action" to gesture))
        override fun close() { core.worker.shutdown() }
    }

    @Test fun appRoundConsentCoversTheVisualQuestionAndLaterImages() {
        Fixture().use { f ->
            f.read(); assertFalse(f.tap().isError)
            assertEquals(1, f.asks.size)
            assertTrue(f.asks[0].firstInApp); assertNull(f.asks[0].visualScope)
            f.read(); assertFalse(f.tap().isError)
            assertEquals(1, f.asks.size); assertEquals(2, f.actions)
        }
    }
    @Test fun ordinaryAlwaysSkipsVisualConfirmationWithoutRecordingGrants() {
        Fixture().use { f ->
            f.policy = PhonePolicies(confirmMode = ConfirmMode.ALWAYS)
            f.decision = { Decision.ALLOW_ONCE }
            repeat(2) { f.read(); assertFalse(f.tap().isError) }
            assertTrue(f.asks.isEmpty())
            assertFalse(f.tasks.isApproved("example.app")); assertFalse(f.tasks.isWaived)
        }
    }
    @Test fun textOnlyVisualPointsHonorWaiverForUnknownTargets() {
        Fixture().use { f ->
            f.image = null; f.textCoordinates = true; f.knownTarget = false
            f.screenText = "V1 \"Details\" box=[20,30,50,60) point=(30,40)"
            f.policy = PhonePolicies(confirmMode = ConfirmMode.ALWAYS)
            f.decision = { Decision.ALLOW_ONCE }
            repeat(2) {
                assertFalse(f.read(image = false).isError)
                assertTrue(f.accepted)
                assertFalse(f.tap().isError)
            }
            assertEquals(2, f.actions); assertTrue(f.asks.isEmpty())
            assertFalse(f.tasks.isApproved("example.app")); assertFalse(f.tasks.isWaived)
            assertFalse(f.tasks.hasVisualGrant(f.tasks.activeOwner()!!, f.scope!!))
        }
    }
    @Test fun imagePresenceModesReachTheDriverWithoutSkippingTheTaskObservationLedger() {
        val cases = listOf(
            emptyMap<String, Any?>() to (false to true),
            mapOf<String, Any?>("image" to false) to (false to false),
            mapOf<String, Any?>("image" to true) to (true to false),
            mapOf<String, Any?>("image" to null) to (false to false),
            mapOf<String, Any?>("image" to "true") to (false to false),
            mapOf<String, Any?>("image" to "yes") to (false to false),
            mapOf<String, Any?>("image" to 1) to (false to false),
        )
        for ((args, expected) in cases) Fixture().use { f ->
            f.image = null; f.textCoordinates = true
            val result = f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true) + args)
            assertFalse(result.isError)
            assertEquals(expected, f.imageRequest)
            // accept reaches the physical driver only when the wrapper remembered this owner/id.
            assertTrue(f.accepted)
        }
    }
    @Test fun textOnlyScreenWithoutDriverCandidateCannotAuthorizeCoordinates() {
        Fixture().use { f ->
            f.image = null; f.knownTarget = false; f.decision = { Decision.ALLOW_ONCE }
            assertFalse(f.read(image = false).isError)
            assertFalse(f.accepted)
            assertTrue(f.tap().isError); assertEquals(0, f.actions)
        }
    }
    @Test fun finalReadRefusalDoesNotAcceptEvenAnAvailableTextCandidate() {
        Fixture().use { f ->
            f.image = null; f.textCoordinates = true
            f.policy = PhonePolicies(denyPackages = listOf("example.app"))
            assertTrue(f.read(image = false).isError)
            assertFalse(f.accepted); assertEquals(0, f.actions)
        }
    }
    @Test fun returnedTextCandidateIsAcceptedOnlyAfterTheActionAndHonorsWaiver() {
        Fixture().use { f ->
            f.image = null; f.textCoordinates = true; f.knownTarget = false
            f.afterText = "V1 \"Next\" box=[20,30,50,60) point=(30,40)"; f.afterCoordinates = true
            f.policy = PhonePolicies(confirmMode = ConfirmMode.ALWAYS)
            f.decision = { Decision.ALLOW_ONCE }
            f.read(image = false)
            val before = f.id
            assertFalse(f.tap().isError)
            assertNotEquals(before, f.id); assertTrue(f.accepted)
            assertFalse(f.tap().isError)
            assertEquals(2, f.actions); assertTrue(f.asks.isEmpty())
            assertFalse(f.tasks.hasVisualGrant(f.tasks.activeOwner()!!, f.scope!!))
        }
    }
    @Test fun filteredPostActionImageKeepsTheActionFactButDoesNotAcceptItsCandidate() {
        Fixture().use { f ->
            f.knownTarget = false; f.decision = { Decision.ALLOW_ONCE }
            f.afterText = "«银行卡 ****1234»"; f.afterImage = byteArrayOf(1); f.afterCoordinates = true
            f.read()
            val result = f.tap()
            assertFalse(result.isError); assertEquals(1, f.actions)
            assertNull(result.image); assertFalse(f.accepted)
            assertTrue(f.tap().isError); assertEquals(1, f.actions)
        }
    }
    @Test fun roundConsentCoversUnknownTapsWhileLongTapStillAsks() {
        Fixture().use { f ->
            f.read(); f.tap(); f.asks.clear(); f.decision = { Decision.ALLOW_ONCE }
            f.knownTarget = false; f.read(); f.tap()
            f.knownTarget = true; f.read(); f.tap("long")
            f.policy = PhonePolicies(confirmMode = ConfirmMode.ALWAYS, confirmEveryWritePackages = listOf("example.app"))
            f.read(); f.tap()
            assertEquals(1, f.asks.size); assertTrue(f.asks.all { it.visualScope == null })
        }
    }
    @Test fun appRoundGrantSurvivesVisualScopeTransitionsInTheSamePackage() {
        Fixture().use { f ->
            f.read(); f.tap(); val a = f.scope
            f.scope = VisualScope.Background("display-b", PhoneAppIdentity("example.app", 1010123), Any()); f.image = null; f.read()
            f.scope = a; f.image = byteArrayOf(1); f.read(); f.tap()
            assertEquals(1, f.asks.size)
            f.scope = null; f.read(); f.scope = a; f.read(); f.tap()
            assertEquals(1, f.asks.size)
        }
    }

    @Test fun unknownCoordinateRoundConsentAsksOnceButAllowOnceAsksAgain() {
        for (decision in listOf(Decision.ALLOW_APP_FOR_TASK, Decision.ALLOW_ONCE)) Fixture().use { f ->
            f.knownTarget = false
            f.decision = { decision }
            repeat(2) { f.read(); assertFalse(f.tap().isError) }
            assertEquals(if (decision == Decision.ALLOW_APP_FOR_TASK) 1 else 2, f.asks.size)
            assertEquals(2, f.actions)
        }
    }

    @Test fun ordinaryAllowOnceCoversOnlyTheCurrentCoordinateAction() {
        Fixture().use { f ->
            f.decision = { Decision.ALLOW_ONCE }
            repeat(2) { index ->
                f.read(); assertFalse(f.tap().isError)
                assertEquals(index + 1, f.asks.size)
                assertEquals(index + 1, f.actions)
                assertTrue(f.asks.all { it.visualScope == null })
                assertFalse(f.tasks.isApproved("example.app"))
                assertFalse(f.tasks.isWaived)
                assertFalse(f.tasks.hasVisualGrant(checkNotNull(f.tasks.activeOwner()), checkNotNull(f.scope)))
            }
        }
    }

    @Test fun nativeSensitiveCoordinateAsksOncePerActionWithoutASecondVisualQuestion() {
        Fixture(PhoneScreen.MAIN).use { f ->
            f.read(); assertFalse(f.tap().isError)
            assertEquals(1, f.asks.size)
            f.nativeNodes = listOf(UiNode(className = "android.widget.Button", text = "立即支付",
                bounds = Box(20, 30, 100, 80), clickable = true, actionClick = true, rawChildCount = 0))
            for (scope in listOf(f.scope, null)) {
                f.scope = scope
                f.read(); assertFalse(f.tap().isError)
            }
            assertEquals(3, f.actions)
            assertEquals(3, f.asks.size)
            assertTrue(f.asks.all { it.visualScope == null })
        }
    }

    @Test fun nativeSecretCoordinateStillRefusesAfterAppRoundConsent() {
        Fixture(PhoneScreen.MAIN).use { f ->
            f.read(); assertFalse(f.tap().isError)
            f.nativeNodes = listOf(UiNode(className = "android.widget.EditText", hint = "验证码",
                editable = true, bounds = Box(20, 30, 100, 80)))
            for (gesture in listOf("tap", "long")) {
                f.scope = null
                f.read(); assertTrue(f.tap(gesture).isError)
            }
            assertEquals(1, f.actions)
            assertEquals(1, f.asks.size)
        }
    }

    @Test fun coordinateWindowAttributionDoesNotBorrowTheForegroundGrant() {
        for (pkg in listOf("second.app", null)) Fixture(PhoneScreen.MAIN).use { f ->
            f.read(); assertFalse(f.tap().isError)
            assertTrue(f.tasks.isApproved("example.app"))
            f.decision = { Decision.ALLOW_ONCE }
            f.scope = null
            f.pointWindows = listOf(
                UiWindow(1, WindowKind.APP, "example.app", null, Box(200, 0, 400, 800), null),
                UiWindow(2, WindowKind.APP, pkg, null, Box(0, 0, 200, 800), null))
            f.read(); assertFalse(f.tap().isError)
            assertEquals(2, f.actions); assertEquals(2, f.asks.size)
            assertEquals(pkg, f.asks.last().packageName)
            assertNull(f.asks.last().visualScope)
        }
    }

    @Test fun directCoordinatesStillAskForKnownOcrOutgoingAndPaymentActions() {
        Fixture(PhoneScreen.MAIN).use { f ->
            f.read(); assertFalse(f.tap().isError)
            f.nativeNodes = listOf(UiNode(className = "android.view.SurfaceView", bounds = Box(0, 0, 400, 800), rawChildCount = 0))
            f.decision = { Decision.ALLOW_ONCE }
            for (word in listOf("发送", "支付")) {
                f.ocrLines = listOf(LocalOcrResult.Line(word, 20, 30, 100, 80))
                f.read(); assertFalse(f.tap().isError)
            }
            assertEquals(3, f.actions); assertEquals(3, f.asks.size)
            assertTrue(f.asks.all { it.visualScope == null })
        }
    }
    @Test fun filteredImageStillRefusesAndWaiverSkipsConfirmationCallback() {
        Fixture().use { f ->
            f.screenText = "«银行卡 ****1234»"; f.read()
            assertFalse(f.accepted); f.decision = { Decision.ALLOW_ONCE }
            assertTrue(f.tap().isError); assertEquals(0, f.actions)
        }
        Fixture().use { f ->
            f.policy = PhonePolicies(confirmMode = ConfirmMode.ALWAYS); f.read()
            f.onAsk = { f.tasks.stop("stop"); f.tasks.clearStop(); f.tasks.begin() }
            assertFalse(f.tap().isError); assertEquals(1, f.actions)
            assertTrue(f.asks.isEmpty())
        }
    }
    @Test fun waivedVisualDoesNotAskForAnAppGrant() {
        Fixture().use { f ->
            f.policy = PhonePolicies(confirmMode = ConfirmMode.ALWAYS)
            f.decision = { Decision.ALLOW_APP_FOR_TASK }; f.read()
            assertFalse(f.tap().isError); assertEquals(1, f.actions)
            assertTrue(f.asks.isEmpty())
            assertFalse(f.tasks.isApproved("example.app"))
        }
    }
    @Test fun alwaysAllowCannotSkipTheIndependentVisualConfirmation() {
        Fixture().use { f ->
            f.policy = PhonePolicies(alwaysAllowEnabled = true, alwaysAllowPackages = listOf("example.app"))
            f.read(); assertFalse(f.tap().isError)
            // 普通首问被「始终允许」豁免，但视觉 scope 仍必须单独确认一次。
            assertEquals(1, f.asks.size)
            assertNotNull(f.asks.single().visualScope)
            assertFalse(f.asks.single().allowRound)
            assertTrue(f.tasks.hasVisualGrant(f.tasks.activeOwner()!!, f.scope!!))
        }
    }
    @Test fun policyChangedToAlwaysDuringOrdinaryConfirmationSkipsVisualQuestion() {
        Fixture().use { f ->
            f.decision = { Decision.ALLOW_ONCE }
            f.onAsk = {
                if (f.asks.size == 1) f.policy = PhonePolicies(confirmMode = ConfirmMode.ALWAYS,
                    confirmEveryWritePackages = listOf("example.app"))
            }
            f.read(); assertFalse(f.tap().isError)
            assertEquals(1, f.asks.size)
            assertTrue(f.asks.all { it.visualScope == null })
            assertTrue(f.asks.last().allowRound)
            assertEquals(1, f.actions)
            val owner = f.tasks.activeOwner()!!
            assertFalse(f.tasks.hasVisualGrant(owner, f.scope!!))
        }
    }
}
