package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.ToolOutput
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PhoneDeviceBenchmarkTest {
    @Test fun baselineMatches() {
        val rows = PhoneDeviceBenchmarks.scenarios().map(PhoneDeviceBenchmarks::run)
        val report = PhoneDeviceBenchmarks.report(rows)
        val events = PhoneDeviceBenchmarks.eventReport(rows)
        val root = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .first { File(it, "docs/phone-eval").isDirectory }
        File(root, "app/build/reports/phone-benchmark/core-baseline.tsv").apply {
            parentFile.mkdirs()
            writeText(report)
        }
        File(root, "app/build/reports/phone-benchmark/core-baseline-events.tsv").writeText(events)
        val expected = checkNotNull(javaClass.getResource("/phone/benchmark-core-baseline.tsv"))
            .readText()
        assertEquals("Review counter changes before updating the fixture baseline", expected, report)
        assertEquals("Review event observations before updating the fixture baseline",
            checkNotNull(javaClass.getResource("/phone/benchmark-core-baseline-events.tsv")).readText(), events)
    }

    @Test fun independentRunsAndScenarioOrderProduceTheSameReport() {
        val scenarios = PhoneDeviceBenchmarks.scenarios()
        assertEquals(25, scenarios.size)
        assertEquals(scenarios.size, scenarios.map { it.id }.toSet().size)
        val forwards = scenarios.map(PhoneDeviceBenchmarks::run)
        val backwards = scenarios.reversed().map(PhoneDeviceBenchmarks::run)
        assertEquals(PhoneDeviceBenchmarks.report(forwards), PhoneDeviceBenchmarks.report(backwards))
        assertEquals(PhoneDeviceBenchmarks.eventReport(forwards), PhoneDeviceBenchmarks.eventReport(backwards))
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

    @Test fun refusalsDispatchNothingAndHandoffsReturnAnObservedScreen() {
        val rows = PhoneDeviceBenchmarks.scenarios().filter {
            it.id in setOf("gate-send-denied", "gate-delete-denied", "login-code-refused-handoff", "login-wall-handoff")
        }.map(PhoneDeviceBenchmarks::run).associateBy { it.scenario }
        assertTrue(rows.values.all { it.dispatches == 0 && it.waitMs == 0L })
        assertEquals(1, rows.getValue("gate-send-denied").confirmations)
        assertEquals(1, rows.getValue("gate-delete-denied").confirmations)
        assertEquals(0, rows.getValue("login-code-refused-handoff").confirmations)
        assertEquals(1, rows.getValue("login-code-refused-handoff").handoffs)
        assertEquals(700L, rows.getValue("login-code-refused-handoff").userWaitMs)
        assertEquals(2, rows.getValue("login-wall-handoff").screenReads)
    }

    @Test fun collectUsesNativeListFormattingAndBackgroundSinglePageKeepsItsCache() {
        val rows = PhoneDeviceBenchmarks.scenarios().filter { "collect" in it.id }
            .map(PhoneDeviceBenchmarks::run).associateBy { it.scenario }
        val until = rows.getValue("collect-until")
        val repeated = rows.getValue("collect-repeat-stop")
        assertEquals(2, until.modelCalls)
        assertEquals(2, until.dispatches)
        assertEquals(5, until.screenReads)
        assertEquals(until.waitMs + 800, repeated.waitMs)
        val cached = rows.getValue("background-collect-one")
        assertEquals(2, cached.modelCalls)
        assertEquals(1, cached.screenReads)
        assertEquals(0, cached.dispatches)
        assertEquals(0L, cached.waitMs)
    }

    @Test fun noiseExtendsTheSameQuietPredicateButDoesNotAddAnActionOrRead() {
        val noisy = PhoneDeviceBenchmarks.scenarios().single { it.id == "web-page-two" }
        val quiet = noisy.copy(transitions = noisy.transitions.map { it.copy(noiseEventsMs = emptyList()) })
        val withNoise = PhoneDeviceBenchmarks.run(noisy)
        val withoutNoise = PhoneDeviceBenchmarks.run(quiet)
        assertEquals(withoutNoise.waitMs + 500, withNoise.waitMs)
        assertEquals(withoutNoise.dispatches, withNoise.dispatches)
        assertEquals(withoutNoise.screenReads, withNoise.screenReads)
        assertEquals(3, withNoise.events.count { it.fixtureNoise && it.duringWait && it.type == "content_changed" })
        val busy = PhoneDeviceBenchmarks.run(PhoneDeviceBenchmarks.scenarios().single { it.id == "continuous-feed" })
        assertEquals(30, busy.events.size) // Ten scheduled future events have not happened at task completion.
    }

    @Test fun eventBucketsDistinguishDispatchFromWaitAndTheModelCannotUseOcrNumbersAsNativeIds() {
        val clock = BenchmarkClock()
        clock.schedule(5, type = "window_changed")
        clock.schedule(1_000, type = "text_changed", fixtureNoise = true)
        clock.advance(5)
        clock.waitFor(995)
        assertEquals(listOf(BenchmarkClock.Delivered(5, "window_changed", false, false),
            BenchmarkClock.Delivered(1_000, "text_changed", true, true)), clock.deliveredEvents())
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "visual-text-fallback" }
        val driver = ScriptedPhoneDriver(BenchmarkClock(), scenario.initial, emptyList())
        val model = ScriptedPhoneModel()
        model.receive(ToolOutput(driver.observe(false, false).text), scenario.model.single())
        assertThrows(IllegalStateException::class.java) { model.request(ModelStep("tap", "Maple pier 8")) }
        assertEquals(1, driver.ocrCalls)
        assertEquals(1L, driver.captureNodes)
    }
}
