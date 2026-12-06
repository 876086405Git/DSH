package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneToolCatalog
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.io.File
import org.junit.Assert.*
import org.junit.Test

/** An attempted alternative, judged by the original public-response checks. */
private fun collectUntilAttempt(): Map<String, Any?> {
    val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "collect-until" }
    val original = scenario.model.last()
    check(scenario.model.size == 2 && scenario.model.first().tool == PhoneToolCatalog.SCREEN)
    check(original.tool == PhoneToolCatalog.COLLECT && original.label == "可下滑")
    check(scenario.model.map { it.thinkMs }.distinct().size == 1)
    var singleBody: String? = null
    val single = PhoneDeviceBenchmarks.run(scenario, BenchmarkWaitPolicy.RUNTIME,
        PhonePlanRequests.single(scenario.model)) { tool, _, output ->
        if (tool == PhoneToolCatalog.COLLECT) singleBody = output.text
    }
    // These are original script literals and the list role, not future device contents.
    val arguments = mapOf("steps" to listOf(mapOf("do" to "read"),
        mapOf("do" to "collect", "on" to mapOf("role" to "list")) + original.args))
    PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
        fixture.clock.advance(scenario.model.first().thinkMs)
        var calls = 0
        calls++
        val output = fixture.core.call(PhoneToolCatalog.RUN, arguments)
        val result = checkNotNull(output.nativePlanResult)
        val completed = !output.isError && result.outcome == PlanOutcome.DONE &&
            result.steps.size == scenario.model.size && result.steps.all { it.completed }
        // Count the actual returned text even when the original response check fails.
        val returnedChars = output.text.length.toLong()
        val assertionFailure = try {
            ScriptedPhoneModel().receive(output, original)
            null
        } catch (failure: IllegalStateException) { failure.message ?: failure.javaClass.name }
        // A separate check of the same public text: receive may fail before checking order.
        var after = 0
        val ordered = original.expectInOrder.map { text ->
            val found = output.text.indexOf(text, after)
            if (found >= 0) after = found + text.length
            mapOf("text" to text, "found_in_order" to (found >= 0))
        }
        val row = fixture.finish(calls, returnedChars)
        val collection = result.steps.lastOrNull()?.output
        return linkedMapOf(
            "format" to "phone-collect-until-attempt-v1",
            "scenario" to scenario.id,
            "request" to arguments,
            "single_tsv" to single.tsv(),
            "attempt_tsv" to row.tsv(),
            "native_outcome" to result.outcome.wire,
            "all_native_steps_completed" to completed,
            "driver_gate_handoff_checks_passed" to true,
            "public_is_error" to output.isError,
            "public_text" to output.text,
            "public_utf16_chars" to returnedChars,
            "original_expect" to original.expect,
            "original_expect_in_order" to original.expectInOrder,
            "public_assertion_failure" to assertionFailure,
            "additional_public_order_check" to ordered,
            "goal_verified" to (completed && assertionFailure == null),
            "native_collection_body" to collection,
            "native_collection_equals_single_body" to
                (collection == checkNotNull(singleBody).substringBefore("\n\n屏幕 ")),
        )
    }
}

class PhoneCollectUntilBenchmarkTest {
    @Test fun publicCollectionBodyPassesTheOriginalCountAndOrderChecks() {
        val report = collectUntilAttempt()
        val root = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .first { File(it, "docs/phone-eval").isDirectory }
        File(root, "app/build/reports/phone-benchmark/collect-until-attempt.json").apply {
            parentFile.mkdirs()
            writeText(Json.write(report) + "\n")
        }
        assertEquals(true, report["all_native_steps_completed"])
        assertEquals(true, report["native_collection_equals_single_body"])
        assertEquals(false, report["public_is_error"])
        assertEquals(true, report["goal_verified"])
        assertNull(report["public_assertion_failure"])
        assertTrue((report["additional_public_order_check"] as List<*>).all {
            (it as Map<*, *>)["found_in_order"] == true
        })
    }
}

/** Exit status describes execution; goal_verified in the report describes task equivalence. */
fun main() { println(Json.write(collectUntilAttempt())) }
