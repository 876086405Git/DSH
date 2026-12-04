package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Bundle
import android.os.SystemClock
import android.test.AndroidTestCase
import io.github.ccch1mneyyy.dsh_app.phone.A11yState
import io.github.ccch1mneyyy.dsh_app.phone.ActionLog
import io.github.ccch1mneyyy.dsh_app.phone.ConfirmRequest
import io.github.ccch1mneyyy.dsh_app.phone.Decision
import io.github.ccch1mneyyy.dsh_app.phone.HandoffResult
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.PhoneCore
import io.github.ccch1mneyyy.dsh_app.phone.PhoneEnv
import io.github.ccch1mneyyy.dsh_app.phone.PhonePolicies
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTaskObservations
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.PhoneToolCatalog
import io.github.ccch1mneyyy.dsh_app.phone.UserGate
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import java.time.ZoneId
import junit.framework.Assert.*

/** Real Android Bundles and host driver/IO/envelopes; controlled peer replies, no physical input. */
@Suppress("DEPRECATION")
class BackgroundDisplayDeadlineTest : AndroidTestCase() {
    fun testOpenCapturesTheAbsoluteDeadlineBeforeEnteringItsIoThread() {
        val f = Fixture()
        try {
            val result = f.withDeadline { f.display.open(f.target) }
            assertTrue(result.ok)
            assertFalse(result.deadlineReached)
            assertEquals(listOf(Proto.OP_PROBE, Proto.OP_LAUNCH), f.operations())
            assertFalse(f.requests[0].containsKey(Proto.ACTION_DEADLINE_ELAPSED_MS))
            assertEquals(DEADLINE, f.requests[1].get(Proto.ACTION_DEADLINE_ELAPSED_MS))
        } finally { f.close() }
    }

    fun testEveryOrdinaryRequestKeepsTheSameDeadlineWithoutAnExtraObservation() {
        val actions = listOf(
            PhoneAction.Tap("b7", 1) to Proto.OP_TAP,
            PhoneAction.Tap("b7", 1, long = true) to Proto.OP_TAP,
            PhoneAction.Type("b7", 1, "value", submit = false) to Proto.OP_TEXT,
            PhoneAction.Type("b7", 1, "value", submit = true) to Proto.OP_TEXT,
            PhoneAction.Scroll("b7", 1, PhoneAction.Direction.DOWN) to Proto.OP_SCROLL,
            PhoneAction.Scroll("b7", null, PhoneAction.Direction.DOWN) to Proto.OP_SCROLL,
            PhoneAction.Key("b7", PhoneAction.GlobalKey.BACK) to Proto.OP_KEY,
        )
        for ((action, op) in actions) {
            val f = Fixture()
            try {
                f.ready()
                val result = f.withDeadline { f.display.perform(action) }
                assertTrue(action.toString(), result.ok)
                assertEquals(listOf(op), f.operations())
                assertEquals(DEADLINE, f.requests.single().get(Proto.ACTION_DEADLINE_ELAPSED_MS))
            } finally { f.close() }
        }
    }

    fun testAnExistingWaitWithoutAnAbsoluteDeadlineKeepsTheOriginalRequestShape() {
        val f = Fixture()
        try {
            f.ready()
            val result = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 1000L })) {
                f.display.perform(PhoneAction.Tap("b7", 1))
            }.value
            assertTrue(result.ok)
            assertFalse(result.deadlineReached)
            assertEquals(listOf(Proto.OP_TAP), f.operations())
            assertFalse(f.requests.single().containsKey(Proto.ACTION_DEADLINE_ELAPSED_MS))
        } finally { f.close() }
    }

    fun testDetailedPreparationTapRetainsThePeerBoundsAndOrdinaryTapStaysCompact() {
        val detailed = tapResultFrame(preparing = true)
        assertTrue(detailed.complete)
        assertEquals(10, detailed.formatted.elements.single().bounds.left)
        assertFalse(detailed.snapshot.text.contains("@["))
        val ordinary = tapResultFrame(preparing = false)
        assertFalse(ordinary.complete)
        assertEquals(ordinary.snapshot.text, detailed.snapshot.text)
    }

    fun testDetailedPreparationCannotCompleteAMissingBoundPartialOrHiddenFrame() {
        assertFalse(tapResultFrame(preparing = true, bounds = false).complete)
        assertFalse(tapResultFrame(preparing = true, complete = false).complete)
        val omitted = tapResultFrame(preparing = true, overflow = 1)
        assertFalse(omitted.complete)
        assertEquals(1, omitted.formatted.hidden)
        val hidden = tapResultFrame(preparing = true, secure = true)
        assertTrue(hidden.snapshot.hidden)
        assertFalse(hidden.complete)
        assertFalse(hidden.snapshot.text.contains("row1"))
    }

    fun testPreparationCannotUseRowsBeyondTheCompactPublicPrefix() {
        val preparing = tapResultFrame(preparing = true, rows = 121)
        val ordinary = tapResultFrame(preparing = false, rows = 121)
        assertEquals(120, preparing.formatted.elements.size)
        assertEquals(ordinary.snapshot.text, preparing.snapshot.text)
        assertFalse(preparing.snapshot.text.contains("row121"))
        assertFalse(preparing.complete)
        assertFalse(ordinary.complete)
    }

    private fun tapResultFrame(preparing: Boolean, bounds: Boolean = true, complete: Boolean = true,
                               secure: Boolean = false, overflow: Int = 0, rows: Int = 1): RuntimeFrame {
        val f = Fixture()
        try {
            f.respond = { request -> f.ack(request).apply {
                when (request.getString(Proto.OP)) {
                    Proto.OP_PROBE -> putInt(Proto.RUNTIME_WAIT, 1)
                    Proto.OP_TAP, Proto.OP_OBSERVE -> {
                        putInt(Proto.COUNT, rows)
                        putStringArray(Proto.A_ROLE, Array(rows) { "文本" })
                        putStringArray(Proto.A_LABEL, Array(rows) { "row${it + 1}" })
                        putIntArray(Proto.A_FLAGS, IntArray(rows))
                        putIntArray(Proto.A_INDENT, IntArray(rows))
                        putBoolean(Proto.SECURE, secure)
                        putBoolean(Proto.TREE_COMPLETE, complete)
                        putInt(Proto.ELEMENT_OVERFLOW, overflow)
                        if (bounds) putIntArray(Proto.A_BOUNDS, IntArray(rows * 4) { 10 + it % 4 * 10 })
                    }
                }
            } }
            f.ready()
            val result = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 1L }, fullResultScreen = true, preparingInput = preparing)) {
                f.display.perform(PhoneAction.Tap("b7", 1))
            }.value
            assertTrue(result.message, result.ok)
            assertEquals(1, f.requests.count { it.getString(Proto.OP) == Proto.OP_TAP && it.get(Proto.RUNTIME_WAIT) == 1 })
            val frame = checkNotNull(f.display.runtimeFrame(checkNotNull(result.screen).id))
            assertEquals(setOf(f.target.packageName), frame.snapshot.readPackages)
            return frame
        } finally { f.close() }
    }

    fun testACoordinateRequestRetainsItsOriginalNonceAndCarriesTheSameDeadline() {
        val f = Fixture()
        try {
            f.ready()
            f.coordinates()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_COORDINATE) f.coordinateReply(this)
            } }
            val result = f.withDeadline { f.display.perform(PhoneAction.TapXY("b7", 4, 5)) }
            assertTrue(result.ok)
            assertFalse(result.deadlineReached)
            assertEquals(listOf(Proto.OP_COORDINATE), f.operations())
            val request = f.requests.single()
            assertEquals(DEADLINE, request.get(Proto.ACTION_DEADLINE_ELAPSED_MS))
            assertEquals("original-nonce", request.getString(Proto.COORDINATE_OBSERVATION))
            assertFalse(request.containsKey(Proto.RUNTIME_WAIT))
        } finally { f.close() }
    }

    fun testAValidCoordinateDeadlineReceiptStaysDistinctFromAnUnconfirmedReply() {
        for (validReceipt in listOf(true, false)) {
            val f = Fixture()
            try {
                f.ready()
                f.coordinates()
                f.respond = { request -> f.ack(request).apply {
                    if (request.getString(Proto.OP) == Proto.OP_COORDINATE) {
                        f.coordinateReply(this)
                        putBoolean(Proto.OK, false)
                        putString(Proto.ERROR, "deadlineReached")
                        putBoolean(Proto.ACTION_ATTEMPTED, false)
                        if (!validReceipt) putString(Proto.COORDINATE_OBSERVATION, "different-nonce")
                    }
                } }
                val result = f.withDeadline { f.display.perform(PhoneAction.TapXY("b7", 4, 5)) }
                assertFalse(result.ok)
                assertEquals(validReceipt, result.deadlineReached)
                assertEquals(listOf(Proto.OP_COORDINATE), f.operations())
            } finally { f.close() }
        }
    }

    fun testCollectingKeepsItsRowsAndPagesWhenAnInternalScrollMeetsTheDeadline() {
        val f = Fixture()
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                when (request.getString(Proto.OP)) {
                    Proto.OP_OBSERVE -> {
                        putInt(Proto.COUNT, 2)
                        putStringArray(Proto.A_ROLE, arrayOf("列表", "文本"))
                        putStringArray(Proto.A_LABEL, arrayOf("", "row-one"))
                        putIntArray(Proto.A_FLAGS, intArrayOf(Proto.FLAG_SCROLLABLE, 0))
                        putIntArray(Proto.A_INDENT, intArrayOf(0, 1))
                    }
                    Proto.OP_SCROLL -> {
                        putBoolean(Proto.OK, false)
                        putString(Proto.ERROR, "deadlineReached")
                        putBoolean(Proto.ACTION_ATTEMPTED, false)
                    }
                }
            } }
            val result = f.withDeadline { f.display.collect("b7", 1, 2, null) }
            assertEquals(listOf("row-one"), result.items)
            assertEquals(1, result.pages)
            assertTrue(result.deadlineReached)
            assertNull(result.rejection)
            assertEquals(listOf(Proto.OP_OBSERVE, Proto.OP_SCROLL), f.operations())
            val scroll = f.requests.last()
            assertEquals(DEADLINE, scroll.get(Proto.ACTION_DEADLINE_ELAPSED_MS))
            assertFalse(scroll.containsKey(Proto.RUNTIME_WAIT))
            assertFalse(scroll.containsKey(Proto.CAPTURE_DISPATCH_OBSERVATION))
        } finally { f.close() }
    }

    fun testADeadlineAfterAcceptedTextRetainsItsPartialEffectReceipt() {
        val f = Fixture()
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_TEXT) {
                    putBoolean(Proto.OK, false)
                    putString(Proto.ERROR, "deadlineReached")
                    putBoolean(Proto.ACTION_ATTEMPTED, true)
                    putBoolean(Proto.ACCEPTED, true)
                    putString(Proto.READBACK, "private-value")
                }
            } }
            val result = f.withDeadline { f.display.perform(PhoneAction.Type("b7", 1, "private-value", submit = true)) }
            assertFalse(result.ok)
            assertTrue(result.deadlineReached)
            assertTrue(result.message, result.message.contains("已接受文字请求"))
            assertFalse(result.message, result.message.contains("尚未开始执行"))
            assertFalse(result.message, result.message.contains("private-value"))
            assertEquals(listOf(Proto.OP_TEXT), f.operations())
        } finally { f.close() }
    }

    fun testFocusOnlyAndNoAttemptDeadlineRepliesKeepDifferentFacts() {
        for (attempted in listOf(false, true)) {
            val f = Fixture()
            try {
                f.ready()
                f.respond = { request -> f.ack(request).apply {
                    if (request.getString(Proto.OP) == Proto.OP_TEXT) {
                        putBoolean(Proto.OK, false)
                        putString(Proto.ERROR, "deadlineReached")
                        putBoolean(Proto.ACTION_ATTEMPTED, attempted)
                    }
                } }
                val result = f.withDeadline { f.display.perform(PhoneAction.Type("b7", 1, "value", submit = true)) }
                assertFalse(result.ok)
                assertTrue(result.deadlineReached)
                assertEquals(!attempted, result.message.contains("尚未开始执行"))
                assertEquals(attempted, result.message.contains("部分效果"))
                assertFalse(result.message.contains("已接受文字请求"))
                assertEquals(listOf(Proto.OP_TEXT), f.operations())
            } finally { f.close() }
        }
    }

    fun testADeadlineReplyMissingItsAttemptFactDoesNotInventAnUnexecutedAction() {
        val f = Fixture()
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_TEXT) {
                    putBoolean(Proto.OK, false)
                    putString(Proto.ERROR, "deadlineReached")
                }
            } }
            val result = f.withDeadline { f.display.perform(PhoneAction.Type("b7", 1, "value", submit = true)) }
            assertFalse(result.ok)
            assertFalse(result.deadlineReached)
            assertFalse(result.message, result.message.contains("尚未开始执行"))
            assertEquals(listOf(Proto.OP_TEXT), f.operations())
        } finally { f.close() }
    }

    fun testABaselineReadCrossingTheParentDeadlineStopsBeforeTheTapWithoutInterruptingTheCaller() {
        var now = 98L
        val f = Fixture(clock = { now })
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_OBSERVE) {
                    f.frameReply(this)
                    now = 102L
                }
            } }
            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                deadlineElapsedMs = 100L, onBeforeDispatch = {})) {
                f.display.perform(PhoneAction.Tap("b7", 1))
            }
            assertEquals(102L, now)
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertFalse(observed.value.ok)
            assertTrue(observed.value.deadlineReached)
            assertNull(observed.value.screen)
            assertFalse(Thread.currentThread().isInterrupted)
            assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
        } finally { Thread.interrupted(); f.close() }
    }

    fun testAnExpiredCollectionBaselineIsNotReportedAsReadPermissionRefusal() {
        var now = 98L
        val f = Fixture(clock = { now })
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_OBSERVE) {
                    f.frameReply(this)
                    now = 102L
                }
            } }
            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                deadlineElapsedMs = 100L, onBeforeDispatch = {})) {
                f.display.collect("b7", 1, 2, null)
            }
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertTrue(observed.value.deadlineReached)
            assertNull(observed.value.rejection)
            assertTrue(observed.value.items.isEmpty())
            assertEquals(0, observed.value.pages)
            assertFalse(Thread.currentThread().isInterrupted)
            assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
        } finally { Thread.interrupted(); f.close() }
    }

    fun testAnAcceptedTapKeepsItsAckWhenTheConditionReadFindsTheParentDeadline() {
        var now = 98L
        val f = Fixture(clock = { now })
        try {
            f.ready()
            f.respond = { request -> f.ack(request).apply {
                if (request.getString(Proto.OP) == Proto.OP_TAP) {
                    f.frameReply(this)
                    now = 102L // The original peer accepted the tap before its reply arrived.
                }
            } }
            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                deadlineElapsedMs = 100L, condition = { ConditionCheck.Pending })) {
                f.display.perform(PhoneAction.Tap("b7", 1))
            }
            assertEquals(102L, now)
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertTrue(observed.value.ok)
            assertEquals("已在后台屏执行", observed.value.message)
            assertFalse(observed.value.deadlineReached)
            assertNull(observed.value.screen)
            assertFalse(Thread.currentThread().isInterrupted)
            assertEquals(listOf(Proto.OP_TAP), f.operations())
        } finally { Thread.interrupted(); f.close() }
    }

    fun testAParentPostReadDeadlineRetiresOldNumbersBeforeTheNextCoreTap() {
        var now = 98L
        val f = Fixture(clock = { now })
        val tasks = PhoneTasks()
        val observations = PhoneTaskObservations(tasks)
        var confirmations = 0
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = PhonePolicies()
            override fun isLocked() = false
            override fun driver(screen: PhoneScreen) = f.display.takeIf { screen == PhoneScreen.BACKGROUND }
            override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) =
                driver(screen)?.let { observations.bind(it, owner) }
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { confirmations++; return Decision.ALLOW_ONCE }
                override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
                override fun status(text: String?) {}
            }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "background unavailable"
            override fun system() = error("no system launch")
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
        }, tasks, ActionLog())
        try {
            f.respond = { request -> f.ack(request).apply {
                when (request.getString(Proto.OP)) {
                    Proto.OP_PROBE -> putInt(Proto.RUNTIME_WAIT, 1)
                    Proto.OP_OBSERVE -> f.frameReply(this)
                    Proto.OP_TAP -> {
                        f.frameReply(this)
                        now = 102L // The peer accepted the write; only its post-read is out of time.
                    }
                }
            } }
            f.ready()
            val first = core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true))
            assertFalse(first.text, first.isError)
            val oldId = checkNotNull(Regex("屏幕 (b[0-9]+)").find(first.text)).groupValues[1]
            assertNotNull(f.display.target(oldId, 1))
            f.requests.clear()

            val observed = f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                deadlineElapsedMs = 100L, condition = { ConditionCheck.Pending })) {
                f.display.perform(PhoneAction.Tap(oldId, 1))
            }
            assertEquals(102L, now)
            assertEquals(PlanOutcome.TIMEOUT, observed.stop?.outcome)
            assertTrue(observed.value.ok)
            assertEquals("已在后台屏执行", observed.value.message)
            assertFalse(observed.value.deadlineReached)
            assertNull(observed.value.screen)
            assertFalse(Thread.currentThread().isInterrupted)
            assertEquals(listOf(Proto.OP_OBSERVE, Proto.OP_TAP), f.operations())
            assertEquals(1, f.requests.last().getInt(Proto.RUNTIME_WAIT))
            val oldTarget = f.display.target(oldId, 1)
            val oldFrame = f.display.runtimeFrame(oldId)

            val next = core.call(PhoneToolCatalog.TAP, mapOf("screen" to oldId, "id" to 1))
            assertTrue(next.text, next.isError)
            assertTrue(next.text, next.text.contains("屏幕 $oldId 已经过期"))
            assertEquals("stale", core.log.last()?.decision)
            assertNull(oldTarget)
            assertNull(oldFrame)
            assertEquals(0, confirmations)
            // Core's existing stale path refreshes once, without submitting another numbered tap.
            assertEquals(listOf(Proto.OP_OBSERVE, Proto.OP_TAP, Proto.OP_OBSERVE), f.operations())
        } finally { Thread.interrupted(); core.worker.shutdown(); f.close() }
    }

    fun testCancellationAlreadyObservedAfterAReadIsNotReclassifiedByALaterDeadline() {
        for (interrupt in listOf(false, true)) {
            var now = 98L
            var usable = true
            val caller = Thread.currentThread()
            val f = Fixture(clock = { now }, canUse = { usable })
            try {
                f.ready()
                f.respond = { request -> f.ack(request).apply {
                    if (request.getString(Proto.OP) == Proto.OP_OBSERVE) {
                        f.frameReply(this)
                        if (interrupt) caller.interrupt() else usable = false
                        now = 102L
                    }
                } }
                assertInterrupted {
                    f.display.withRuntimeWait(RuntimeWait(remainingMs = { 100L - now },
                        deadlineElapsedMs = 100L, onBeforeDispatch = {})) {
                        f.display.perform(PhoneAction.Tap("b7", 1))
                    }
                }
                assertTrue(caller.isInterrupted)
                assertEquals(listOf(Proto.OP_OBSERVE), f.operations())
            } finally { Thread.interrupted(); f.close() }
        }
    }

    fun testExhaustingOnlyTheOldDurationBudgetKeepsItsOriginalInterruptionBehavior() {
        for (absolute in listOf(null, 100L)) {
            val f = Fixture(clock = { 90L })
            try {
                f.ready()
                assertInterrupted {
                    f.display.withRuntimeWait(RuntimeWait(remainingMs = { 0L },
                        deadlineElapsedMs = absolute, onBeforeDispatch = {})) {
                        f.display.perform(PhoneAction.Tap("b7", 1))
                    }
                }
                assertTrue(Thread.currentThread().isInterrupted)
                assertTrue(f.requests.isEmpty())
            } finally { Thread.interrupted(); f.close() }
        }
    }

    private fun assertInterrupted(block: () -> Unit) {
        var failure: Throwable? = null
        try { block() } catch (error: Throwable) { failure = error }
        assertTrue("Expected InterruptedException, got $failure", failure is InterruptedException)
    }

    private class Fixture(clock: () -> Long = SystemClock::elapsedRealtime, canUse: () -> Boolean = { true }) {
        val target = PhoneAppIdentity("example.app", 10123)
        val requests = mutableListOf<Bundle>()
        var respond: (Bundle) -> Bundle = ::ack
        private val peer = object : PrivilegedChannel {
            override val backgroundLimit = 1
            override fun execute(request: Bundle, beforeSend: () -> Unit): Bundle {
                beforeSend()
                requests += Bundle(request)
                return respond(request)
            }
            override fun alive() = true
            override fun close() {}
        }
        val display = BackgroundDisplay(channelProvider = { peer }, mayUse = canUse,
            admitUse = { it(); true }, elapsedRealtime = clock)

        fun ack(request: Bundle) = Bundle().apply {
            putBoolean(Proto.OK, true)
            putInt(Proto.OWNER_SCOPE_VERSION, 1)
            putString(Proto.OWNER, request.getString(Proto.OWNER))
            putBoolean(Proto.SCOPE_ACCEPTED, true)
            putInt(Proto.TARGET_IDENTITY_VERSION, 1)
            putString(Proto.PKG, target.packageName)
            putInt(Proto.TARGET_UID, target.uid)
        }

        fun ready() {
            assertTrue(display.open(target).ok)
            set("lastScreenId", "b7")
            set("lastElements", listOf(Element(1, "输入框", "field", Region.MIDDLE,
                isEditable = true, isScrollable = true)))
            requests.clear()
        }

        fun coordinates() {
            set("coordinateSupported", true)
            val images = BackgroundDisplay::class.java.getDeclaredField("coordinateImage")
                .apply { isAccessible = true }.get(display) as BackgroundCoordinateImage
            images.publishScope("b7", true, display.ownerToken, target)
            images.candidate("b7", BackgroundCoordinateImage.Receipt("original-nonce", 40, 40))
            display.acceptVisualObservation("b7")
        }

        fun coordinateReply(reply: Bundle) = reply.apply {
            putInt(Proto.BACKGROUND_COORDINATES, 1)
            putString(Proto.COORDINATE_OBSERVATION, "original-nonce")
            putInt(Proto.COORDINATE_WIDTH, 40)
            putInt(Proto.COORDINATE_HEIGHT, 40)
            putBoolean(Proto.ACTION_ATTEMPTED, true)
        }

        fun frameReply(reply: Bundle) = reply.apply {
            putInt(Proto.COUNT, 1)
            putStringArray(Proto.A_ROLE, arrayOf("文本"))
            putStringArray(Proto.A_LABEL, arrayOf("ready"))
            putIntArray(Proto.A_FLAGS, intArrayOf(0))
            putIntArray(Proto.A_INDENT, intArrayOf(0))
        }

        fun <T> withDeadline(block: () -> T): T = display.withRuntimeWait(
            RuntimeWait(remainingMs = { 1000L }, deadlineElapsedMs = DEADLINE), block).value

        fun operations(): List<String?> = requests.map { it.getString(Proto.OP) }
        fun close() { assertTrue(display.release()) }
        private fun set(name: String, value: Any?) {
            BackgroundDisplay::class.java.getDeclaredField(name).apply { isAccessible = true }.set(display, value)
        }
    }

    companion object {
        private const val DEADLINE = 123_456L
    }
}
