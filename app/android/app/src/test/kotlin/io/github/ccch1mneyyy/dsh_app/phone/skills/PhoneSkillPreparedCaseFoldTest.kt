package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillPreparedCaseFoldTest {
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val otherInput = PlanSelector.Literal(viewId = "example:id/other", role = "input")
    private val status = PlanSelector.Literal(viewId = "example:id/status", role = "button")
    private val done = mapOf("app" to "example.app")

    private fun textEquals(target: PlanSelector.Literal, value: String): Map<String, Any?> =
        mapOf("text_equals" to mapOf("on" to target.toJson(), "text" to value))

    private fun prepare(raw: Map<String, Any?>, target: PlanSelector.Literal,
        expect: Map<String, Any?> = done): PhoneSkillScriptCompiler.PreparedRun {
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(raw + ("expect" to expect))))
        val action = plan.steps.single().action
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, action.name, target,
            textParameter = if (action is PlanAction.Type) "text_1" else null,
            packageAfter = "example.app", satisfiedExpect = plan.steps.single().expect)))
        return PhoneSkillScriptCompiler.prepareRun(plan, result)
    }

    private fun typed(value: String, target: PlanSelector.Literal = input, expect: Map<String, Any?> = done) =
        prepare(mapOf("do" to "type", "text" to value, "on" to target.toJson()), target, expect)

    private fun tap(target: PlanSelector.Literal, expect: Map<String, Any?> = done) =
        prepare(mapOf("do" to "tap", "on" to target.toJson()), target, expect)

    private fun append(vararg values: PhoneSkillScriptCompiler.PreparedRun): List<PhoneSkillScriptCompiler.PreparedRun> =
        values.fold(emptyList()) { records, value -> PhoneSkillScriptCompiler.appendPrepared(records, value) }

    private fun compile(records: List<PhoneSkillScriptCompiler.PreparedRun>): PhoneSkillScriptCompiler.Result {
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), records.flatMap { it.record.result.steps }.map {
            val typing = it.action == "type"
            PhoneTaskTrace.Step(if (typing) PhoneTaskTrace.Action.TYPE else PhoneTaskTrace.Action.TAP, PhoneScreen.MAIN,
                if (typing) PhoneTaskTrace.Role.INPUT else PhoneTaskTrace.Role.BUTTON,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true)
        }, ended = true, eligible = true, gap = null)
        return PhoneSkillScriptCompiler.compilePrepared(trace, records.map { it.record })
    }

    private fun ready(records: List<PhoneSkillScriptCompiler.PreparedRun>): PhoneSkillScript {
        val result = compile(records)
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    private fun retained(records: List<PhoneSkillScriptCompiler.PreparedRun>): String = Json.write(records.map {
        mapOf("result" to it.record.result.toJson(), "script" to it.record.script?.toMap(), "reason" to it.record.rejection?.name)
    })

    @Test fun caseVariantTextEqualsCannotBeRetainedWithinOrAcrossCalls() {
        val value = "alice@example.test"
        val echo = "ALICE@EXAMPLE.TEST"
        val expect = textEquals(input, echo)
        for (records in listOf(append(typed(value, expect = expect)),
            append(typed(value), tap(status, expect)), append(tap(status, expect), typed(value)))) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                compile(records))
            assertTrue(records.all { it.record.script == null && it.inputs.isEmpty() })
            assertFalse(retained(records).contains(value)); assertFalse(retained(records).contains(echo))
        }
    }

    @Test fun caseVariantSelectorAttributesAreRemovedInBothDirectionsAfterNormalization() {
        val cases = listOf("alice@example.test" to "ALICE@EXAMPLE.TEST",
            "  alice@example.test  " to "ALICE@EXAMPLE.TEST",
            "ＡＬＩＣＥ＠ＥＸＡＭＰＬＥ．ＴＥＳＴ" to "alice@example.test")
        for ((value, echo) in cases) {
            val target = PlanSelector.Literal(text = echo, desc = "Account $echo", viewId = "example:id/$echo",
                role = "button", index = 1,
                within = PlanSelector.Literal(text = "Group $echo", role = "list", index = 1))
            val observed = mapOf("exists" to target.toJson())
            for (expect in listOf(done, observed)) {
                for (records in listOf(append(typed(value), tap(target, expect)), append(tap(target, expect), typed(value)))) {
                    assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR),
                        compile(records))
                    assertFalse(retained(records).contains(value)); assertFalse(retained(records).contains(echo))
                }
            }
            val stable = target.copy(viewId = "example:id/stable")
            for (records in listOf(append(typed(value), tap(stable)), append(tap(stable), typed(value)))) {
                val script = ready(records)
                val step = script.bind(mapOf(script.parameters.single().name to "replacement"))
                    .steps.single { it.action is PlanAction.Tap }
                val cleaned = PlanSelector.Literal(viewId = "example:id/stable", role = "button",
                    within = PlanSelector.Literal(role = "list"))
                assertEquals(cleaned, (step.action as PlanAction.Tap).on)
                assertEquals(PlanCondition.App("example.app"), step.expect)
                assertFalse(retained(records).contains(value)); assertFalse(retained(records).contains(echo))
            }
            for (records in listOf(append(typed(value), tap(stable, observed)), append(tap(stable, observed), typed(value)))) {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                    compile(records))
                assertFalse(retained(records).contains(value)); assertFalse(retained(records).contains(echo))
            }
        }
    }

    @Test fun caseDistinctExactInputsKeepSeparateParameters() {
        val lower = "alice@example.test"
        val upper = "ALICE@EXAMPLE.TEST"
        val target = PlanSelector.Literal(text = upper, role = "button", index = 1)
        val records = append(typed(lower, expect = textEquals(input, lower)),
            typed(upper, otherInput, textEquals(otherInput, upper)), tap(target))
        val script = ready(records)
        assertEquals(2, script.parameters.size)
        val first = (script.steps[0]["text"] as Map<*, *>)["parameter"] as String
        val second = (script.steps[1]["text"] as Map<*, *>)["parameter"] as String
        assertNotEquals(first, second)
        val plan = script.bind(mapOf(first to "new-first", second to "new-second"))
        assertEquals("new-first", (plan.steps[0].expect as PlanCondition.TextEquals).text)
        assertEquals("new-second", (plan.steps[1].expect as PlanCondition.TextEquals).text)
        assertEquals(target.copy(text = "new-second"), (plan.steps[2].action as PlanAction.Tap).on)
        assertFalse(retained(records).contains(lower)); assertFalse(retained(records).contains(upper))
    }

    @Test fun unrelatedPublicLiteralsAndOrdinalsArePreserved() {
        val target = PlanSelector.Literal(text = "Other account", desc = "Public action", viewId = "example:id/result",
            role = "button", index = 2, within = PlanSelector.Literal(text = "Contacts", role = "list", index = 1))
        val records = append(typed("alice@example.test"), tap(target, mapOf("exists" to target.toJson())))
        val script = ready(records)
        val plan = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals(target, (plan.steps.last().action as PlanAction.Tap).on)
        assertEquals(PlanCondition.Exists(target), plan.steps.last().expect)
    }
}
