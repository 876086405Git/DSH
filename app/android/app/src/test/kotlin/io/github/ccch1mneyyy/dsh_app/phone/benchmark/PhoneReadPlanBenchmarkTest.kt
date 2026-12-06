package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.WaitedFor
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PhoneReadPlanBenchmarkTest {
    private val strategy = BenchmarkPlanStrategy.READS_AND_ACTIONS
    private fun requests(scenario: BenchmarkScenario) = PhonePlanRequests.batch(scenario.model, strategy)
    private fun run(scenario: BenchmarkScenario) =
        PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME, requests(scenario))

    @Test fun readPlansKeepTheOriginalActionsHumanDecisionsAndFinalChecks() {
        val rows = PhoneDeviceBenchmarks.scenarios().map { scenario ->
            val before = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME)
            var emitted = 0
            val after = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME, requests(scenario)) { _, _, _ -> emitted++ }
            assertEquals(scenario.id, emitted, after.modelCalls)
            assertEquals(scenario.id, before.dispatches, after.dispatches)
            assertEquals(scenario.id, before.confirmationRequests, after.confirmationRequests)
            assertEquals(scenario.id, before.confirmations, after.confirmations)
            assertEquals(scenario.id, before.userWaitMs, after.userWaitMs)
            assertEquals(scenario.id, before.handoffRequests, after.handoffRequests)
            assertEquals(scenario.id, before.handoffs, after.handoffs)
            assertEquals(scenario.id, before.ocrCalls, after.ocrCalls)
            assertEquals(scenario.id, requests(scenario).sumOf { it.steps.first().thinkMs } +
                scenario.transitions.sumOf { it.dispatchMs } + after.screenReads * 5L + after.waitMs + after.userWaitMs,
                after.elapsedMs)
            after
        }
        val report = PhoneDeviceBenchmarks.report(rows)
        val root = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .first { File(it, "docs/phone-eval").isDirectory }
        File(root, "app/build/reports/phone-benchmark/read-plan-runtime.tsv").apply {
            parentFile.mkdirs()
            writeText(report)
        }
        assertEquals("Review actual execution before updating the read-plan fixture",
            checkNotNull(javaClass.getResource("/phone/benchmark-read-plan-runtime.tsv")).readText(), report)
    }

    @Test fun realPlansUseReadAndKeepTheOriginalDuplicateAndListTargets() {
        val actions = mapOf(
            "form-submit" to listOf("read", "type", "type", "tap"),
            "duplicate-buttons" to listOf("read", "tap"),
            "continuous-feed" to listOf("read", "scroll"),
        )
        for (scenario in PhoneDeviceBenchmarks.scenarios().filter { it.id in actions }) {
            var sent: Map<String, Any?>? = null
            val row = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME, requests(scenario)) { tool, args, output ->
                assertEquals("run", tool)
                val result = checkNotNull(output.nativePlanResult)
                assertEquals(PlanOutcome.DONE, result.outcome)
                assertEquals(actions[scenario.id], result.steps.map { it.action })
                assertTrue(result.steps.all { it.completed })
                sent = args
            }
            assertEquals(1, row.modelCalls)
            val steps = checkNotNull(sent)["steps"] as List<*>
            assertEquals(mapOf("do" to "read"), steps.first())
            if (scenario.id == "duplicate-buttons") assertEquals(
                mapOf("do" to "tap", "on" to mapOf("text" to "Details", "index" to 1)), steps.last())
            if (scenario.id == "continuous-feed") assertEquals(
                mapOf("do" to "scroll", "on" to mapOf("role" to "list"), "dir" to "down"), steps.last())
            // ScriptedPhoneDriver.begin checks the original viewId, action, text and submit flag;
            // run() also checks South details / Page 2 item 5 / Completed in the returned screen.
        }
    }

    @Test fun readPlanReturnsUnchangedElementsFromItsFinalScreen() {
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "toggle-setting" }
        val row = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME, requests(scenario)) { tool, _, output ->
            assertEquals("run", tool)
            // The initial read stays inside this call; the caller has never received its stable rows.
            assertTrue(output.text, "Fixture detail 1" in output.text)
        }
        assertEquals(1, row.modelCalls)
    }

    @Test fun nativePlanKeepsAnUnsettledFrameAfterASuccessfulAction() {
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "slow-navigation" }
        val fixture = PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME)
        try {
            fixture.clock.advance(200)
            val output = fixture.core.call("run", mapOf("steps" to listOf(
                mapOf("do" to "read"),
                mapOf("do" to "tap", "on" to mapOf("text" to "Next page")),
            )))
            val result = checkNotNull(output.nativePlanResult)
            assertFalse(output.isError)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertNull(result.stoppedAt)
            assertEquals(WaitedFor.TIMEOUT, result.steps.last().waitedFor)
            assertTrue(result.steps.last().completed)
            assertTrue(output.text, "屏幕还在变化" in output.text)
            assertTrue(output.text, "Loading" in output.text)
            assertFalse(output.text, "Search results" in output.text)
            assertEquals(1, fixture.driver.actions)
        } finally { fixture.close() }
    }

    @Test fun intermediateResponseStaysVisibleBeforeTheFinalReadRegardlessOfScenarioName() {
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "slow-navigation" }
            .copy(id = "intermediate-response-regression")
        val returned = mutableListOf<Pair<String, String>>()
        val row = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME, requests(scenario)) { tool, _, output ->
            returned += tool to output.text
        }
        assertEquals(listOf("screen", "tap", "screen"), returned.map { it.first })
        assertTrue(returned[1].second, "Loading" in returned[1].second)
        assertFalse(returned[1].second, "Search results" in returned[1].second)
        assertTrue(returned[2].second, "Search results" in returned[2].second)
        assertEquals(3, row.modelCalls)
        assertEquals(1, row.dispatches)
    }

    @Test fun intermediateChecksRefusalsAndDifferentThinkTimeStillSplitRequests() {
        val scenarios = PhoneDeviceBenchmarks.scenarios().associateBy { it.id }
        val keyboard = requests(scenarios.getValue("keyboard-obscures"))
        assertEquals(listOf(listOf("screen", "type"), listOf("key"), listOf("tap")),
            keyboard.map { it.steps.map { step -> step.tool } })
        val slow = requests(scenarios.getValue("slow-navigation"))
        assertEquals(listOf(listOf("screen"), listOf("tap"), listOf("screen")),
            slow.map { it.steps.map { step -> step.tool } })
        assertEquals(500L, slow.last().steps.single().thinkMs)
        val paged = requests(scenarios.getValue("paged-list"))
        assertEquals(listOf("Page 2 item 5", "Page 3 item 5", "Page 4 item 5"),
            paged.map { it.steps.last().expect })
        for (id in listOf("gate-send-denied", "gate-delete-denied", "login-code-refused-handoff",
                "login-wall-handoff", "collect-until", "collect-repeat-stop", "background-collect-one",
                "background-read", "visual-empty-handoff", "visual-text-fallback")) {
            val scenario = scenarios.getValue(id)
            assertEquals(id, PhonePlanRequests.single(scenario.model), requests(scenario))
        }
        val first = ModelStep("screen")
        val last = ModelStep("tap", "Done", expect = "Completed")
        for (checked in listOf(first.copy(expect = "Loading"),
                first.copy(expectInOrder = listOf("A", "B")), first.copy(expectError = true))) {
            assertThrows(IllegalArgumentException::class.java) {
                BenchmarkRequest.Plan(listOf(checked, last), strategy)
            }
        }
    }

    @Test fun anExhaustedActionQueueWithTheWrongFinalScreenCannotProduceARow() {
        val original = PhoneDeviceBenchmarks.scenarios().single { it.id == "form-submit" }
        // Fault control only: the reported 25 scenarios above never use this altered device.
        val wrongLastFrame = original.copy(transitions = original.transitions.dropLast(1) +
            original.transitions.last().copy(next = original.initial))
        val failure = assertThrows(IllegalStateException::class.java) { run(wrongLastFrame) }
        assertTrue(failure.message.orEmpty(), failure.message.orEmpty().startsWith("Expected 'Completed'"))
    }
}
