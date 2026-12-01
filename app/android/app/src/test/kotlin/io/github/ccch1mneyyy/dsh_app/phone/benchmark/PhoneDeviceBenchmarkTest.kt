package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.ToolOutput
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PhoneDeviceBenchmarkTest {
    @Test fun baselineMatches() {
        val report = PhoneDeviceBenchmarks.report()
        val root = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .first { File(it, "docs/phone-eval").isDirectory }
        File(root, "app/build/reports/phone-benchmark/current.tsv").apply {
            parentFile.mkdirs()
            writeText(report)
        }
        val expected = checkNotNull(javaClass.getResource("/phone/benchmark-baseline.tsv"))
            .readText()
        assertEquals("Review counter changes before updating the fixture baseline", expected, report)
    }

    @Test fun independentRunsAndScenarioOrderProduceTheSameReport() {
        val scenarios = PhoneDeviceBenchmarks.scenarios()
        val forwards = scenarios.map(PhoneDeviceBenchmarks::run)
        val backwards = scenarios.reversed().map(PhoneDeviceBenchmarks::run)
        assertEquals(PhoneDeviceBenchmarks.report(forwards), PhoneDeviceBenchmarks.report(backwards))
        for ((scenario, row) in scenarios.zip(forwards)) {
            assertEquals(scenario.id, scenario.model.sumOf { it.thinkMs } + scenario.transitions.sumOf { it.dispatchMs } +
                row.screenReads * 5L + row.waitMs + row.userWaitMs, row.elapsedMs)
        }
        val confirmation = forwards.single { it.scenario == "mid-task-confirmation" }
        assertEquals(2, confirmation.confirmations)
        assertEquals(700L, confirmation.userWaitMs)
    }

    @Test fun noEventUsesFirstDeadlineAndQuietGapsExtendTheWait() {
        val none = BenchmarkClock()
        assertFalse(none.settle(0))
        assertEquals(1_500L, none.waitMs)
        val quiet = BenchmarkClock()
        quiet.schedule(100)
        quiet.schedule(250)
        assertTrue(quiet.settle(0))
        assertEquals(550L, quiet.waitMs)
        assertEquals(2L, quiet.eventCount)
    }

    @Test fun continuousEventsStopAtTheCapAndTreeUpdatesAloneDoNotWakeWaits() {
        val busy = BenchmarkClock()
        (1..40).forEach { busy.schedule(it * 100L) }
        assertTrue(busy.settle(0))
        assertEquals(3_000L, busy.waitMs)
        val silent = BenchmarkClock()
        var ready = false
        silent.schedule(50, accessibility = false) { ready = true }
        assertFalse(silent.settle(0))
        assertTrue(ready)
        assertEquals(1_500L, silent.waitMs)
    }

    @Test fun eventsDeliveredDuringDispatchUseTheRemainingQuietInterval() {
        val clock = BenchmarkClock()
        clock.schedule(10)
        clock.advance(100)
        assertTrue(clock.settle(0))
        assertEquals(210L, clock.waitMs)
    }

    @Test fun theModelRequiresAnExplicitOccurrenceForDuplicateVisibleLabels() {
        val model = ScriptedPhoneModel()
        model.receive(ToolOutput("屏幕 s1\n  [1] 按钮 Details\n  [2] 按钮 Details"), ModelStep("screen"))
        assertThrows(IllegalStateException::class.java) { model.request(ModelStep("tap", "Details")) }
        assertEquals(mapOf("screen" to "s1", "id" to 2), model.request(ModelStep("tap", "Details", occurrence = 1)))
    }
}
