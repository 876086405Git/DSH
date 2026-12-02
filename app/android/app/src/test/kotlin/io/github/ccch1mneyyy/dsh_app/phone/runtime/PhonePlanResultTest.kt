package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.*
import org.junit.Test

class PhonePlanResultTest {
    @Test fun finalSourceRefusalNeverChangesThePublicResultSchema() {
        for (outcome in PlanOutcome.entries) {
            val result = PhonePlanResult(outcome, stoppedAt = 1, screen = "屏幕 s4",
                steps = listOf(PlanStepResult(1, "collect")), sourceReadDenied = true)
            assertEquals(result.copy(sourceReadDenied = false).toJson(), result.toJson())
            assertFalse(Json.write(result.toJson()).contains("sourceReadDenied"))
            assertFalse(Json.write(result.toJson()).contains("source_read_denied"))
        }
    }

    @Test fun allEightOutcomesHaveStableWireValues() {
        val values = listOf("done", "expect_failed", "not_found", "ambiguous", "denied", "sensitive", "stopped", "timeout")
        assertEquals(values.size, PlanOutcome.entries.size)
        for ((outcome, wire) in PlanOutcome.entries.zip(values)) {
            val record = PhonePlanResult(outcome, if (outcome == PlanOutcome.DONE) null else 2,
                screen = "屏幕 s4", message = "状态说明").toJson()
            assertEquals(wire, record["outcome"])
            assertEquals(if (outcome == PlanOutcome.DONE) null else 2, record["stopped_at"])
            assertEquals("屏幕 s4", record["screen"])
            assertEquals("状态说明", record["message"])
            assertTrue(Json.parse(Json.write(record)) is Map<*, *>)
        }
    }

    @Test fun resultsKeepResolvedLiteralsTimingsAndParameterNames() {
        val target = PlanSelector.Literal(text = "搜索", role = "input", viewId = "com.example:id/search",
            within = PlanSelector.Literal(role = "list", index = 0))
        val step = PlanStepResult(3, "type", target, "text_3", 2, 30, 40, WaitedFor.EXPECT)
        val json = step.toJson()
        assertEquals(mapOf("text" to "搜索", "role" to "input", "view_id" to "com.example:id/search",
            "in" to mapOf("role" to "list", "index" to 0)), json["resolved"])
        assertEquals(3, json["step"])
        assertEquals("type", json["do"])
        assertEquals("text_3", json["text_parameter"])
        assertEquals(2L, json["resolve_ms"])
        assertEquals(30L, json["act_ms"])
        assertEquals(40L, json["wait_ms"])
        assertEquals("expect", json["waited_for"])
        assertEquals(false, json["skipped"])
        assertFalse(json.containsKey("completed"))
        assertFalse(json.containsKey("elapsed_ms"))
        assertFalse(json.containsKey("text"))
        assertFalse(json.containsKey("output"))
    }

    @Test fun interruptedDispatchesKeepNullTimingsAndAnExplicitIncompleteMarker() {
        val step = PlanStepResult(2, "type", PlanSelector.Literal(role = "input"), "text_2",
            resolveMs = 4, actMs = null, waitMs = null, completed = false)
        val json = step.toJson()
        assertEquals(false, json["completed"])
        assertTrue(json.containsKey("act_ms"))
        assertTrue(json.containsKey("wait_ms"))
        assertNull(json["act_ms"])
        assertNull(json["wait_ms"])
        assertEquals(4L, json["resolve_ms"])
        assertEquals("text_2", json["text_parameter"])
        assertFalse(json.containsKey("elapsed_ms"))
        val parsed = Json.parse(Json.write(json)) as Map<*, *>
        assertEquals(false, parsed["completed"])
        assertTrue(parsed.containsKey("act_ms"))
        assertNull(parsed["act_ms"])
    }

    @Test fun skippedAndFailedStepsKeepTheirOriginalPositions() {
        val result = PhonePlanResult(PlanOutcome.AMBIGUOUS, 3,
            candidates = listOf(PlanCandidate(4, "确定", "按钮", "窗口2 · 中部"), PlanCandidate(8, "确定", "按钮", "窗口1 · 底部")),
            steps = listOf(PlanStepResult(1, "read"), PlanStepResult(2, "tap", skipped = true), PlanStepResult(3, "tap", resolveMs = 2)))
        val json = result.toJson()
        val steps = json["steps"] as List<*>
        assertEquals(listOf(1, 2, 3), steps.map { (it as Map<*, *>)["step"] })
        assertEquals(true, (steps[1] as Map<*, *>)["skipped"])
        assertEquals("none", (steps[2] as Map<*, *>)["waited_for"])
        val candidates = json["candidates"] as List<*>
        assertEquals(mapOf("id" to 4, "text" to "确定", "role" to "按钮", "region" to "窗口2 · 中部"), candidates[0])
        assertFalse(json.containsKey("message"))
    }

    @Test fun waitReasonsAndCollectionOutputAreNotLost() {
        assertEquals(listOf("expect", "stable", "timeout", "none"), WaitedFor.entries.map {
            PlanStepResult(1, "wait", waitedFor = it).toJson()["waited_for"]
        })
        val json = PlanStepResult(5, "collect", output = "第一页的条目\n第二页的条目").toJson()
        assertEquals("第一页的条目\n第二页的条目", json["output"])
        assertFalse(json.containsKey("text_parameter"))
    }

    @Test fun nativeMeasurementsAndVerifiedContextNeverEnterPublicJson() {
        val expected = PlanCondition.Exists(PlanSelector.Literal(text = "internal expected target"))
        for (completed in listOf(true, false)) {
            val step = PlanStepResult(1, "tap", completed = completed,
                waitEventCount = 123, treeNodeVisits = 456, packageAfter = "internal.package",
                satisfiedExpect = expected, targetSensitive = false, inputLabel = "internal input name", satisfiedUntil = expected,
                expectMetAtDispatch = true)
            assertEquals(123L, step.waitEventCount)
            assertEquals(456L, step.treeNodeVisits)
            assertEquals("internal.package", step.packageAfter)
            assertEquals(expected, step.satisfiedExpect)
            assertEquals(expected, step.satisfiedUntil)
            assertEquals(true, step.expectMetAtDispatch)
            val publicOnly = step.copy(waitEventCount = null, treeNodeVisits = null,
                packageAfter = null, satisfiedExpect = null, targetSensitive = null, inputLabel = null, satisfiedUntil = null, expectMetAtDispatch = null)
            assertEquals(publicOnly.toJson(), step.toJson())
            val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(step)).toJson()
            val publicResult = PhonePlanResult(PlanOutcome.DONE, steps = listOf(publicOnly)).toJson()
            assertEquals(publicResult, result)
            val json = Json.write(result)
            for (field in listOf("waitEventCount", "wait_event_count", "treeNodeVisits", "tree_node_visits",
                "packageAfter", "package_after", "satisfiedExpect", "satisfied_expect", "satisfiedUntil", "satisfied_until",
                "targetSensitive", "target_sensitive", "inputLabel", "input_label",
                "expectMetAtDispatch", "expect_met_at_dispatch")) {
                assertFalse(field, json.contains(field))
            }
            assertFalse(json.contains("internal.package"))
            assertFalse(json.contains("internal expected target"))
            assertFalse(json.contains("internal input name"))
        }
    }
}
