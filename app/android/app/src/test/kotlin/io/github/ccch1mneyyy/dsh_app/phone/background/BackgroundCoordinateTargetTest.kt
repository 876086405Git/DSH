package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ImageGeometry
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ImageObservation
import io.github.ccch1mneyyy.dsh_app.phone.a11y.VisualFrame
import org.junit.Assert.*
import org.junit.Test

class BackgroundCoordinateTargetTest {
    private val app = PhoneAppIdentity("example.app", 10123)
    private val viewport = VisualBounds(0, 0, 100, 100)
    private val payBounds = VisualBounds(60, 60, 90, 90)
    private val ordinaryBounds = VisualBounds(5, 5, 35, 35)
    private fun pay(index: Int = 301, bounds: VisualBounds = payBounds) =
        BackgroundCoordinateTarget.from(index, bounds, viewport, "支付", null, null, null)!!
    private fun state(targets: List<BackgroundCoordinateTarget> = listOf(pay())) =
        BackgroundCoordinateImage().apply {
            publishScope("b1", true, "owner", app)
            candidate("b1", BackgroundCoordinateImage.Receipt("nonce", 100, 100),
                mapOf(1 to ordinaryBounds), sensitiveTargets = targets)
        }

    @Test fun aSensitiveElementElsewhereDoesNotRemoveTheReceiptOrOrdinaryPoint() {
        val image = ImageObservation(ImageGeometry(0, 0, 1f, 1f, 100, 100), 100,
            VisualFrame.capture(100, 100) { _, row -> row.fill(0xff303030.toInt()) })
        val observed = BackgroundCoordinateObservation.create("nonce",
            BackgroundCoordinateObservation.Scope(Any(), "owner", app),
            BackgroundVisualObservation.Window(7, 0, 0, 100, 100), "tree-includes-pay", image, true, false, 100)
        assertNotNull(observed)
        val state = state()
        state.accept("b1")
        assertEquals(1, state.targetAt("b1", 10, 10))
        assertNull(state.sensitiveTargetAt("b1", 10, 10))
        assertEquals("支付", state.sensitiveTargetAt("b1", 70, 70)?.word)
        assertNotNull(state.take("b1"))
    }

    @Test fun knownActionFactsReachTheRealGateOnlyAtTheirOwnPoint() {
        val state = state().apply { accept("b1") }
        var time = 100L
        var questions = 0
        val tasks = PhoneTasks(clock = { time }).apply { begin(); approve(app.packageName) }
        val gate = SafetyGate({ PhonePolicies() }, tasks, {
            object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision {
                    questions++; time += 1000; return Decision.ALLOW_ONCE
                }
                override fun handoff(reason: String, timeoutMs: Long) = error("unexpected handoff")
                override fun status(text: String?) {}
            }
        })
        val clock = SerialWorker.Scope { time }
        fun write(x: Int, y: Int): SafetyGate.Verdict {
            val scope = state.scope("b1")!!
            val target = state.sensitiveTargetAt("b1", x, y)?.target("b1", app.packageName)
                ?: TargetInfo("b1", state.targetAt("b1", x, y)!!, "按钮", "Next", app.packageName, null,
                    false, false, false)
            val action = PhoneAction.TapXY("b1", x, y)
            return gate.checkWrite(WriteKind.TAP_XY, target, app.packageName, null, point = x to y,
                coordinate = action, screen = PhoneScreen.BACKGROUND, visual = VisualTarget(scope, target))
        }
        assertSame(SafetyGate.Verdict.Allow, write(10, 10))
        assertEquals(0, questions)
        assertTrue(gate.resolve(write(70, 70), clock) is SafetyGate.Result.Go)
        assertEquals(1, questions)
        assertEquals(1000L, clock.waited.get())
    }

    @Test fun theFullNativeIndexSurvivesAOneElementPrintedPrefix() {
        val decoded = BackgroundCoordinateTarget.parse(intArrayOf(301), intArrayOf(60, 60, 90, 90),
            arrayOf("支付"), 100, 100)
        val state = state(decoded).apply { accept("b1") }
        val target = state.sensitiveTargetAt("b1", 70, 70)!!.target("b1", app.packageName)
        assertEquals(301, target.elementId)
        assertEquals("支付", target.label)
        assertEquals(app.packageName, target.packageName)
        assertNull(state.sensitiveTargetAt("b1", 90, 90))
    }

    @Test fun actionDescriptionAndResourceIdArePreservedWithoutCopyingPrivateFieldText() {
        val fromDescription = BackgroundCoordinateTarget.from(1, payBounds, viewport, "Continue", "确认删除", null, null)!!
        assertEquals("删除", fromDescription.word)
        val fromId = BackgroundCoordinateTarget.from(2, payBounds, viewport, "Continue", null, null, "example:id/payButton")!!
        assertEquals("pay", fromId.word)
        assertNull(BackgroundCoordinateTarget.from(3, payBounds, viewport, "Next", null, null, "example:id/next"))
        assertNull(BackgroundCoordinateTarget.from(4, VisualBounds(101, 0, 120, 20), viewport, "支付", null, null, null))
        val clipped = pay(bounds = VisualBounds(-10, 60, 90, 110))
        assertEquals(VisualBounds(0, 60, 90, 100), clipped.bounds)
    }

    @Test fun overlappingActionsUseTheHitElementAndNeverInventAnOrdinaryVisualTarget() {
        val parent = pay(1, VisualBounds(0, 0, 100, 100))
        val child = BackgroundCoordinateTarget(2, payBounds, "删除")
        val state = state(listOf(parent, child)).apply { accept("b1") }
        assertEquals("删除", state.sensitiveTargetAt("b1", 70, 70)?.word)
        assertEquals("支付", state.sensitiveTargetAt("b1", 50, 50)?.word)
        assertNull(state.targetAt("b1", 70, 70))
    }

    @Test fun removedConsumedAndDifferentImagesCannotReuseTargetFacts() {
        val state = state()
        assertNull(state.sensitiveTargetAt("b1", 70, 70))
        state.accept("b1")
        assertNotNull(state.sensitiveTargetAt("b1", 70, 70))
        assertNull(state.sensitiveTargetAt("b2", 70, 70))
        state.take("b1")
        assertNull(state.sensitiveTargetAt("b1", 70, 70))
        state.candidate("b1", BackgroundCoordinateImage.Receipt("new", 100, 100))
        state.accept("b1")
        assertNull(state.sensitiveTargetAt("b1", 70, 70))
    }

    @Test fun malformedOptionalActionFactsCannotBecomeATargetOrDiscardTheImage() {
        val box = intArrayOf(60, 60, 90, 90)
        for (decoded in listOf(
            BackgroundCoordinateTarget.parse(null, box, arrayOf("支付"), 100, 100),
            BackgroundCoordinateTarget.parse(intArrayOf(1), box, arrayOf<Any>(1), 100, 100),
            BackgroundCoordinateTarget.parse(intArrayOf(601), box, arrayOf("支付"), 100, 100),
            BackgroundCoordinateTarget.parse(intArrayOf(1), box, arrayOf("Next"), 100, 100),
            BackgroundCoordinateTarget.parse(intArrayOf(1), intArrayOf(-1, 0, 20, 20), arrayOf("支付"), 100, 100),
            BackgroundCoordinateTarget.parse(intArrayOf(1, 1), box + box, arrayOf("支付", "删除"), 100, 100),
        )) {
            assertTrue(decoded.isEmpty())
            val state = state(decoded).apply { accept("b1") }
            assertNull(state.sensitiveTargetAt("b1", 70, 70))
            assertNotNull(state.take("b1"))
        }
    }
}
