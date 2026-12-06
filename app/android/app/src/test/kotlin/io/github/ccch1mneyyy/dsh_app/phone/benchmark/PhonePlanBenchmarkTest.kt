package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PhonePlanBenchmarkTest {
    private fun run(scenario: BenchmarkScenario) = PhoneDeviceBenchmarks.run(scenario,
        BenchmarkWaitPolicy.RUNTIME, PhonePlanRequests.batch(scenario.model))

    private fun save(name: String, report: String) {
        val root = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .first { File(it, "docs/phone-eval").isDirectory }
        File(root, "app/build/reports/phone-benchmark/$name").apply {
            parentFile.mkdirs()
            writeText(report)
        }
    }

    @Test fun planReportsMatchTheExecutedCounters() {
        val rows = PhoneDeviceBenchmarks.scenarios().map(::run)
        val report = PhoneDeviceBenchmarks.report(rows)
        val events = PhoneDeviceBenchmarks.eventReport(rows)
        save("plan-runtime.tsv", report)
        save("plan-runtime-events.tsv", events)
        assertEquals("Review actual plan execution before changing the fixture",
            checkNotNull(javaClass.getResource("/phone/benchmark-plan-runtime.tsv")).readText(), report)
        assertEquals("Review actual event delivery before changing the fixture",
            checkNotNull(javaClass.getResource("/phone/benchmark-plan-runtime-events.tsv")).readText(), events)
    }

    @Test fun bothRequestStrategiesKeepEveryActionAndHumanDecision() {
        for (scenario in PhoneDeviceBenchmarks.scenarios()) {
            val before = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME)
            val requests = PhonePlanRequests.batch(scenario.model)
            var emitted = 0
            val after = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME, requests) { _, _, _ -> emitted++ }
            assertEquals(scenario.id, emitted, after.modelCalls)
            assertEquals(scenario.id, before.dispatches, after.dispatches)
            assertEquals(scenario.id, before.confirmations, after.confirmations)
            assertEquals(scenario.id, before.confirmationRequests, after.confirmationRequests)
            assertEquals(scenario.id, before.userWaitMs, after.userWaitMs)
            assertEquals(scenario.id, before.handoffs, after.handoffs)
            assertEquals(scenario.id, before.handoffRequests, after.handoffRequests)
            assertEquals(scenario.id, before.ocrCalls, after.ocrCalls)
            assertEquals(scenario.id, requests.sumOf { it.steps.first().thinkMs } +
                scenario.transitions.sumOf { it.dispatchMs } + after.screenReads * 5L + after.waitMs + after.userWaitMs,
                after.elapsedMs)
        }
    }

    @Test fun theFormActuallyEmitsOneThreeActionRunAndCountsItsAdditionalRead() {
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "form-submit" }
        val before = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME)
        val sent = mutableListOf<Pair<String, Map<String, Any?>>>()
        val after = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME,
            PhonePlanRequests.batch(scenario.model)) { tool, args, output ->
            sent += tool to args
            if (tool == "run") {
                val result = checkNotNull(output.nativePlanResult)
                assertEquals(PlanOutcome.DONE, result.outcome)
                assertEquals(listOf("type", "type", "tap"), result.steps.map { it.action })
                assertTrue(result.steps.all { it.completed })
            }
        }
        assertEquals(listOf("screen", "run"), sent.map { it.first })
        assertEquals(mapOf("steps" to listOf(
            mapOf("do" to "type", "on" to mapOf("text" to "Name", "role" to "input"), "text" to "Alice"),
            mapOf("do" to "type", "on" to mapOf("text" to "City", "role" to "input"), "text" to "Shanghai"),
            mapOf("do" to "tap", "on" to mapOf("text" to "提交")),
        )), sent.last().second)
        assertEquals(4, before.modelCalls)
        assertEquals(2, after.modelCalls)
        assertEquals(before.screenReads + 1, after.screenReads)
        assertEquals(before.waitMs, after.waitMs)
        assertEquals(before.elapsedMs - 2 * 200 + 5, after.elapsedMs)
    }

    @Test fun aOneActionRunStillWaitsForAndHonorsARefusal() {
        val singles = mutableListOf<BenchmarkRow>()
        val plans = mutableListOf<BenchmarkRow>()
        for (scenario in PhoneDeviceBenchmarks.scenarios().filter { it.id in setOf("gate-send-denied", "gate-delete-denied") }) {
            val before = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME)
            val requests = listOf(BenchmarkRequest.Single(scenario.model.first()),
                BenchmarkRequest.Plan(listOf(scenario.model.last())))
            var denied = false
            val after = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME, requests) { tool, _, output ->
                if (tool == "run") {
                    val result = checkNotNull(output.nativePlanResult)
                    denied = result.outcome == PlanOutcome.DENIED
                    assertEquals(1, result.stoppedAt)
                }
            }
            assertTrue(denied)
            assertEquals(0, after.dispatches)
            assertEquals(before.modelCalls, after.modelCalls)
            assertEquals(before.confirmations, after.confirmations)
            assertEquals(before.confirmationRequests, after.confirmationRequests)
            assertEquals(before.userWaitMs, after.userWaitMs)
            assertEquals(before.screenReads + 1, after.screenReads)
            singles += before
            plans += after
        }
        save("plan-refusal-single.tsv", PhoneDeviceBenchmarks.report(singles))
        save("plan-refusal-run.tsv", PhoneDeviceBenchmarks.report(plans))
    }

    @Test fun responseAssertionsCannotDisappearInsideAPlan() {
        val first = ModelStep("tap", "First")
        val last = ModelStep("tap", "Last", expect = "Done")
        for (checked in listOf(first.copy(expect = "Loading"),
                first.copy(expectInOrder = listOf("A", "B")), first.copy(expectError = true))) {
            assertThrows(IllegalArgumentException::class.java) { BenchmarkRequest.Plan(listOf(checked, last)) }
            assertTrue(PhonePlanRequests.batch(listOf(checked, last)).all { it is BenchmarkRequest.Single })
        }
        assertTrue(PhonePlanRequests.batch(listOf(first, last.copy(expectError = true)))
            .all { it is BenchmarkRequest.Single })
    }

    @Test fun keyboardHandoffCollectionAndDuplicateTargetsKeepTheirOriginalRequests() {
        val separate = setOf("keyboard-obscures", "slow-navigation", "paged-list", "duplicate-buttons",
            "login-wall-handoff", "login-code-refused-handoff", "collect-until", "collect-repeat-stop",
            "background-collect-one", "visual-empty-handoff", "gate-send-denied", "gate-delete-denied")
        for (scenario in PhoneDeviceBenchmarks.scenarios().filter { it.id in separate }) {
            assertEquals(scenario.id, PhonePlanRequests.single(scenario.model), PhonePlanRequests.batch(scenario.model))
        }
        val draft = PhoneDeviceBenchmarks.scenarios().single { it.id == "draft-save" }
        val plan = PhonePlanRequests.batch(draft.model).filterIsInstance<BenchmarkRequest.Plan>().single()
        assertEquals(mapOf("text" to "草稿", "role" to "input"), PhonePlanRequests.action(plan.steps.first())["on"])
    }

    @Test fun planReportsAreIndependentOfScenarioOrder() {
        val scenarios = PhoneDeviceBenchmarks.scenarios()
        val forwards = scenarios.map(::run)
        val backwards = scenarios.reversed().map(::run)
        assertEquals(PhoneDeviceBenchmarks.report(forwards), PhoneDeviceBenchmarks.report(backwards))
        assertEquals(PhoneDeviceBenchmarks.eventReport(forwards), PhoneDeviceBenchmarks.eventReport(backwards))
    }
}
