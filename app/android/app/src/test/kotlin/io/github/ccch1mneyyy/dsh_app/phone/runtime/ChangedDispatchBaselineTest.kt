package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenInput
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiNode
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiWindow
import io.github.ccch1mneyyy.dsh_app.phone.a11y.WindowKind
import org.junit.Assert.*
import org.junit.Test

class ChangedDispatchBaselineTest {
    private fun frame(id: String, content: String): RuntimeFrame {
        val bounds = Box(0, 0, 400, 800)
        val nodes = listOf(
            UiNode(text = "next", clickable = true, bounds = Box(20, 20, 380, 70)),
            UiNode(text = content, bounds = Box(20, 100, 380, 150)),
        )
        val windows = listOf(UiWindow(1, WindowKind.APP, "example.app", null, bounds,
            UiNode(bounds = bounds, children = nodes)))
        val formatted = ScreenFormat.format(ScreenInput(id, "Example", "example.app", 400, 800, false, windows))
        return RuntimeFrame(ScreenSnapshot(id, formatted.text, "Example", "example.app"), formatted,
            ScreenFormat.observationKeys(windows), complete = true)
    }

    private class Clock(private val eventAt: Long?) : RuntimeWaitClock {
        var now = 0L
        var count = 0L
        override fun nowMs() = now
        override fun stamp() = RuntimeWaitClock.Stamp(count, if (count > 0) eventAt!! else 0)
        override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
            check(!cancelled())
            if (eventAt != null && count == since && count == 0L && eventAt <= deadlineMs) {
                now = eventAt
                count++
            } else now = deadlineMs
        }
    }

    private class Host(
        val published: RuntimeFrame,
        private val atDispatch: RuntimeFrame,
        private val response: RuntimeFrame? = null,
        private val reportedBaseline: RuntimeFrame? = atDispatch,
        private val reportBaseline: Boolean = true,
    ) : RuntimeHost {
        val clock = Clock(if (response == null) null else RESPONSE_AT)
        var reads = 0
        var dispatches = 0
        var awaits = 0
        var callbackPresent = false
        var dispatchedFrame: RuntimeFrame? = null
        override fun nowMs() = clock.now
        override fun check(): RuntimeStop? = null
        override fun observe() = RuntimeDispatch(frame = published)
        override fun reference(screenId: String) = published.takeIf { screenId == it.snapshot.id }
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
            dispatches++
            dispatchedFrame = frame
            callbackPresent = wait.onBeforeDispatch != null
            if (reportBaseline) wait.onBeforeDispatch?.invoke(reportedBaseline)
            return capture(wait)
        }
        override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
            awaits++
            callbackPresent = wait.onBeforeDispatch != null
            return capture(wait)
        }
        private fun capture(wait: RuntimeWait): RuntimeDispatch {
            val result = RuntimeWaiter(clock).await(clock.stamp().count, 1_500, 300,
                minOf(wait.timeoutMs ?: TIMEOUT_MS, wait.remainingMs()), cancelled = { false },
                read = {
                    reads++
                    if (response != null && clock.now >= RESPONSE_AT) response else atDispatch
                }, ready = { true }, same = { a, b -> a.observationKeys == b.observationKeys },
                changed = { it.observationKeys != atDispatch.observationKeys },
                expect = { wait.condition!!.invoke(it) != ConditionCheck.Pending })
            return RuntimeDispatch(frame = result.value, waitMs = result.waitMs, waitedFor = result.waitedFor)
        }
        fun run(condition: PlanCondition, waitOnly: Boolean = false): PhonePlanResult {
            val action = if (waitOnly) PlanAction.Wait(condition)
                else PlanAction.Tap(PlanSelector.Literal(text = "next"))
            val step = PlanStep(action, if (waitOnly) null else condition, timeoutMs = TIMEOUT_MS)
            return PhoneInterpreter(this).run(PhonePlan(listOf(step)), { 2_000 - clock.now })
        }
        companion object {
            const val RESPONSE_AT = 40L
            const val TIMEOUT_MS = 1_000L
        }
    }

    @Test fun aChangeBeforeDispatchCannotSatisfyChangedForAnUnresponsiveAction() {
        val published = frame("s1", "page A")
        val before = frame("s2", "page B")
        val host = Host(published, before)
        val result = host.run(PlanCondition.Changed)
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(1, host.dispatches)
        assertSame(published, host.dispatchedFrame)
        assertTrue(host.callbackPresent)
        assertEquals(1_000L, result.steps.single().waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.steps.single().waitedFor)
        assertEquals(2, host.reads)
        assertNull(result.steps.single().satisfiedExpect)
    }

    @Test fun theFreshBaselineIsUsedByBothWaitingAndFinalVerification() {
        // Returning to the old published C is a real change from dispatch-time B.
        // Rechecking against the old C after the wait would incorrectly fail.
        val published = frame("s1", "page C")
        val before = frame("s2", "page B")
        val response = frame("s3", "page C")
        val host = Host(published, before, response)
        val result = host.run(PlanCondition.Changed)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(40L, result.steps.single().waitMs)
        assertEquals(WaitedFor.EXPECT, result.steps.single().waitedFor)
        assertEquals(PlanCondition.Changed, result.steps.single().satisfiedExpect)
        assertEquals(2, host.reads)
        assertEquals(response.snapshot.text, result.screen)
    }

    @Test fun aMissingBaselineCallbackDoesNotFallBackToThePublishedFrame() {
        val host = Host(frame("s1", "page A"), frame("s2", "page B"), reportBaseline = false)
        val result = host.run(PlanCondition.Changed)
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(1_000L, result.steps.single().waitMs)
        assertEquals(2, host.reads)
    }

    @Test fun missingDispatchEvidenceCannotProveChanged() {
        val before = frame("s2", "page B")
        val withoutNativeRead = with(before.formatted) {
            FormattedScreen(text, elements, textNodes, poorTree, keys, hidden, readOnlyOcrTexts)
        }
        val unknown = before.copy(complete = false, formatted = withoutNativeRead)
        for (baseline in listOf(null, unknown)) {
            val host = Host(frame("s1", "page A"), before, frame("s3", "page C"), reportedBaseline = baseline)
            val result = host.run(PlanCondition.Changed)
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertEquals(1_000L, result.steps.single().waitMs)
            assertNull(result.steps.single().satisfiedExpect)
            assertEquals(3, host.reads)
        }
    }

    @Test fun aComparableValueInAPartialDispatchBaselineCanProveChanged() {
        val before = frame("s2", "page B")
        val response = frame("s3", "page C")
        val host = Host(frame("s1", "page A"), before, response, reportedBaseline = before.copy(complete = false))
        val result = host.run(PlanCondition.Changed)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(40L, result.steps.single().waitMs)
        assertEquals(WaitedFor.EXPECT, result.steps.single().waitedFor)
        assertEquals(PlanCondition.Changed, result.steps.single().satisfiedExpect)
        assertEquals(2, host.reads)
        assertEquals(response.snapshot.text, result.screen)
    }

    @Test fun nestedAllAndAnyConditionsUseTheSameDispatchBaseline() {
        val expected = PlanCondition.AllOf(listOf(
            PlanCondition.App("example.app"),
            PlanCondition.AnyOf(listOf(PlanCondition.Changed,
                PlanCondition.Exists(PlanSelector.Literal(text = "missing")))),
        ))
        val published = frame("s1", "page C")
        val before = frame("s2", "page B")
        val unchanged = Host(published, before)
        assertEquals(PlanOutcome.EXPECT_FAILED, unchanged.run(expected).outcome)
        val changed = Host(published, before, frame("s3", "page C"))
        val result = changed.run(expected)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(40L, result.steps.single().waitMs)
        assertEquals(expected, result.steps.single().satisfiedExpect)
    }

    @Test fun anotherAnyBranchCanSucceedWithoutAChangedBaseline() {
        val expected = PlanCondition.AnyOf(listOf(PlanCondition.Changed, PlanCondition.App("example.app")))
        val host = Host(frame("s1", "page A"), frame("s2", "page B"), reportedBaseline = null)
        val result = host.run(expected)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(0L, result.steps.single().waitMs)
        assertEquals(expected, result.steps.single().satisfiedExpect)
    }

    @Test fun aPureWaitUsesItsInitialObservationWithoutADispatchCallback() {
        val before = frame("s1", "page A")
        val host = Host(before, before, frame("s2", "page B"))
        val result = host.run(PlanCondition.Changed, waitOnly = true)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(0, host.dispatches)
        assertEquals(1, host.awaits)
        assertFalse(host.callbackPresent)
        assertEquals(40L, result.steps.single().waitMs)
        assertNull(result.steps.single().satisfiedExpect)
    }
}
