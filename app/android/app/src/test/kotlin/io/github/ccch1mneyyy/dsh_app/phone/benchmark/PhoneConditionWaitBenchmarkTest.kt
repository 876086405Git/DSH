package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneConditionWaitBenchmarkTest {
    private fun page(label: String): DeviceFrame {
        val nodes = (0..5).map { index -> UiNode(ref = index,
            className = if (index == 0) "android.widget.Button" else "android.widget.TextView",
            text = if (index == 0) label else "Detail $index",
            viewId = "${DeviceFrame.PACKAGE}:id/item$index", clickable = index == 0,
            bounds = Box(20, 40 + index * 80, 380, 100 + index * 80)) }
        return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
            DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = nodes))))
    }

    private val condition = PlanCondition.Exists(PlanSelector.Literal(text = "Ready"))

    private fun action(readyMs: Long, timeoutMs: Long? = null, expect: Boolean = true): Pair<PhonePlanResult, BenchmarkRow> {
        val scenario = BenchmarkScenario("condition-$readyMs-$timeoutMs-$expect", page("Start"),
            listOf(DeviceTransition(PhoneToolCatalog.TAP, "${DeviceFrame.PACKAGE}:id/item0", page("Ready"),
                readyMs = readyMs, eventsMs = listOf(readyMs))), emptyList())
        return PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val step = linkedMapOf<String, Any?>("do" to "tap", "on" to mapOf("text" to "Start"))
            if (expect) step["expect"] = mapOf("exists" to mapOf("text" to "Ready"))
            timeoutMs?.let { step["timeout_ms"] = it }
            val output = fixture.core.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(step)))
            val result = checkNotNull(output.nativePlanResult)
            val row = fixture.finish(1, output.text.length.toLong())
            println("R2_MAIN " + Json.write(mapOf("case" to scenario.id, "outcome" to result.outcome.wire,
                "wait_ms" to result.steps.single().waitMs, "waited_for" to result.steps.single().waitedFor.wire,
                "screen_reads" to row.screenReads, "actions" to row.dispatches,
                "confirmations" to row.confirmations, "clock_wait_ms" to row.waitMs)))
            assertEquals(1, row.dispatches)
            assertEquals(1, row.confirmations)
            result to row
        }
    }

    @Test fun anActionCanMeetItsDefaultConditionAfterThreeSeconds() {
        val (result, _) = action(4_000)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(WaitedFor.EXPECT, result.steps.single().waitedFor)
        assertTrue(checkNotNull(result.screen).contains("Ready"))
    }

    @Test fun aConditionAlreadyMetOnTheFirstActionCaptureDoesNotAddAWait() {
        val (result, row) = action(0)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(WaitedFor.EXPECT, result.steps.single().waitedFor)
        assertEquals(5L, result.steps.single().waitMs) // The existing capture cost, with no sleep.
        assertEquals(0L, row.waitMs)
    }

    @Test fun pendingActionConditionsKeepTheDefaultAndExplicitDeadlinesDistinct() {
        val (default, _) = action(9_000)
        assertEquals(PlanOutcome.EXPECT_FAILED, default.outcome)
        assertEquals(8_005L, default.steps.single().waitMs)
        val (short, _) = action(4_000, 1_000)
        assertEquals(PlanOutcome.EXPECT_FAILED, short.outcome)
        assertEquals(1_005L, short.steps.single().waitMs)
        val (long, _) = action(9_000, 10_000)
        assertEquals(PlanOutcome.DONE, long.outcome)
        assertEquals(WaitedFor.EXPECT, long.steps.single().waitedFor)
        assertTrue(checkNotNull(long.steps.single().waitMs) > 8_000)
    }

    @Test fun anActionWithoutAConditionKeepsItsOriginalSettlingWindow() {
        val (result, _) = action(4_000, expect = false)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(WaitedFor.STABLE, result.steps.single().waitedFor)
        assertEquals(1_505L, result.steps.single().waitMs)
    }

    private fun wait(clock: BenchmarkClock, timeoutMs: Long? = null, budgetMs: Long = 20_000) =
        RuntimeWait({ budgetMs - (clock.now - 1) }, timeoutMs,
            condition = { RuntimeConditions.check(condition, it, null) })

    @Test fun anExplicitWaitUsesTheConditionDefaultAndCanKeepALongerOverride() {
        for ((readyMs, timeoutMs) in listOf(4_000L to null, 9_000L to 10_000L)) {
            val clock = BenchmarkClock()
            val driver = ScriptedPhoneDriver(clock, page("Start"), emptyList(), BenchmarkWaitPolicy.RUNTIME)
            clock.schedule(readyMs) { driver.afterUser(page("Ready")) }
            val result = driver.awaitRuntime(wait(clock, timeoutMs))
            println("R2_MAIN_AWAIT ready=$readyMs timeout=$timeoutMs wait=${result.waitMs} reads=${driver.screenReads}")
            assertEquals(WaitedFor.EXPECT, result.waitedFor)
            assertEquals(readyMs + 5, result.waitMs)
            assertEquals(2, driver.screenReads)
            assertEquals(0, driver.actions)
        }
    }

    @Test fun repeatedWaitPhasesDeductTimeAlreadySpentFromTheExplicitTimeout() {
        val clock = BenchmarkClock()
        val driver = ScriptedPhoneDriver(clock, page("Start"), emptyList(), BenchmarkWaitPolicy.RUNTIME)
        val request = wait(clock, 1_000)
        clock.schedule(400) { driver.afterUser(page("Ready")) }
        val result = driver.withRuntimeWait(request) {
            val first = driver.awaitRuntime(request)
            assertEquals(405L, first.waitMs)
            assertEquals(WaitedFor.EXPECT, first.waitedFor)
            driver.afterUser(page("Start"))
            driver.awaitRuntime(request)
        }
        assertEquals(WaitedFor.TIMEOUT, result.value.waitedFor)
        assertEquals(600L, result.value.waitMs)
        assertEquals(1_005L, result.waitMs)
        assertEquals(4, driver.screenReads)
        assertEquals(0, driver.actions)
    }

    @Test fun theParentDeadlineStillStopsBeforeAnotherRead() {
        val clock = BenchmarkClock()
        val driver = ScriptedPhoneDriver(clock, page("Start"), emptyList(), BenchmarkWaitPolicy.RUNTIME)
        clock.schedule(4_000) { driver.afterUser(page("Ready")) }
        assertThrows(InterruptedException::class.java) { driver.awaitRuntime(wait(clock, budgetMs = 2_500)) }
        assertEquals(2_501L, clock.now)
        assertEquals(1, driver.screenReads)
        assertEquals(0, driver.actions)
    }

    @Test fun anUnconditionalLaunchWaitKeepsItsExistingFallback() {
        val clock = BenchmarkClock()
        val driver = ScriptedPhoneDriver(clock, page("Start"), emptyList(), BenchmarkWaitPolicy.RUNTIME)
        val result = driver.awaitRuntime(RuntimeWait({ 20_000 }))
        assertEquals(WaitedFor.STABLE, result.waitedFor)
        assertEquals(1_205L, result.waitMs)
        assertEquals(2, driver.screenReads)
        assertEquals(0, driver.actions)
    }
}
