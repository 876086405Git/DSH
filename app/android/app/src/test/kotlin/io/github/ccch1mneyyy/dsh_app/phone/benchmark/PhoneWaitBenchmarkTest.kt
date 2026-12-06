package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaiter
import io.github.ccch1mneyyy.dsh_app.phone.runtime.WaitedFor
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PhoneWaitBenchmarkTest {
    @Test fun runtimeReportsMatchReviewedCounters() {
        val rows = PhoneDeviceBenchmarks.scenarios().map { PhoneDeviceBenchmarks.run(it, BenchmarkWaitPolicy.RUNTIME) }
        val report = PhoneDeviceBenchmarks.report(rows)
        val events = PhoneDeviceBenchmarks.eventReport(rows)
        val root = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .first { File(it, "docs/phone-eval").isDirectory }
        File(root, "app/build/reports/phone-benchmark/core-runtime.tsv").apply {
            parentFile.mkdirs()
            writeText(report)
        }
        File(root, "app/build/reports/phone-benchmark/core-runtime-events.tsv").writeText(events)
        assertEquals("Review actual wait-policy counter changes before updating the fixture",
            checkNotNull(javaClass.getResource("/phone/benchmark-core-runtime.tsv")).readText(), report)
        assertEquals("Review event delivery changes before updating the fixture",
            checkNotNull(javaClass.getResource("/phone/benchmark-core-runtime-events.tsv")).readText(), events)
    }

    @Test fun bothPoliciesCompleteTheSameScriptsWithTheSameActionsAndHumanDecisions() {
        for (scenario in PhoneDeviceBenchmarks.scenarios()) {
            // run() validates every target, input and model-visible postcondition before returning.
            val before = PhoneDeviceBenchmarks.run(scenario)
            val after = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME)
            assertEquals(scenario.id, before.modelCalls, after.modelCalls)
            assertEquals(scenario.id, before.dispatches, after.dispatches)
            assertEquals(scenario.id, before.confirmations, after.confirmations)
            assertEquals(scenario.id, before.handoffs, after.handoffs)
            assertEquals(scenario.id, before.userWaitMs, after.userWaitMs)
            assertEquals(scenario.id, before.ocrCalls, after.ocrCalls)
            for (row in listOf(before, after)) {
                assertEquals(scenario.id,
                    scenario.model.sumOf { it.thinkMs } + scenario.transitions.sumOf { it.dispatchMs } +
                        row.screenReads * 5L + row.waitMs + row.userWaitMs,
                    row.elapsedMs)
            }
        }
    }

    @Test fun runtimeReportsAreIndependentOfScenarioOrder() {
        val scenarios = PhoneDeviceBenchmarks.scenarios()
        val forward = scenarios.map { PhoneDeviceBenchmarks.run(it, BenchmarkWaitPolicy.RUNTIME) }
        val reverse = scenarios.reversed().map { PhoneDeviceBenchmarks.run(it, BenchmarkWaitPolicy.RUNTIME) }
        assertEquals(PhoneDeviceBenchmarks.report(forward), PhoneDeviceBenchmarks.report(reverse))
        assertEquals(PhoneDeviceBenchmarks.eventReport(forward), PhoneDeviceBenchmarks.eventReport(reverse))
    }

    @Test fun aSilentFrameUpdateCannotWakeTheRuntimeClock() {
        val clock = BenchmarkClock()
        var frameReady = false
        clock.schedule(50, accessibility = false) { frameReady = true }
        clock.awaitChange(0, 301) { false }
        assertTrue(frameReady)
        assertEquals(301L, clock.nowMs())
        assertEquals(300L, clock.waitMs)
        assertEquals(0L, clock.stamp().count)
        clock.schedule(20, type = "window_changed")
        clock.awaitChange(0, 500) { false }
        assertEquals(321L, clock.nowMs())
        assertEquals(321L, clock.stamp().atMs) // Absolute clock, not the report's relative event time.
        assertEquals(320L, clock.deliveredEvents().single().atMs)
    }

    @Test fun cancellationAndAnExpiredDeadlineDoNotConsumeAnotherWait() {
        val clock = BenchmarkClock()
        var cancelled = false
        clock.schedule(20, accessibility = false) { cancelled = true }
        clock.awaitChange(0, 501) { cancelled }
        assertEquals(20L, clock.waitMs)
        clock.awaitChange(0, 1) { false }
        assertEquals(21L, clock.nowMs())
        assertEquals(20L, clock.waitMs)
    }

    @Test fun anEventDeliveredDuringCaptureIsNotLostAndCaptureTimeIsNotCountedTwice() {
        val clock = BenchmarkClock()
        val reads = mutableListOf<Long>()
        clock.schedule(3)
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = { clock.advance(5); reads += clock.now; "unchanged" },
            ready = { true }, same = { a, b -> a == b }, changed = { false })
        assertEquals(listOf(6L, 11L, 309L), reads)
        assertEquals(293L, clock.waitMs)
        assertEquals(clock.waitMs + reads.size * 5L, result.waitMs)
        assertEquals(WaitedFor.STABLE, result.waitedFor)
    }
}
