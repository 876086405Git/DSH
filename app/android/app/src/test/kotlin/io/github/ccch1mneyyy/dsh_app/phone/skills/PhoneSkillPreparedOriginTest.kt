package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillPreparedOriginTest {
    private data class Step(val raw: Map<String, Any?>, val target: PlanSelector.Literal?, val parameter: String? = null)
    private val first = PlanSelector.Literal(viewId = "example:id/first", role = "input")
    private val second = PlanSelector.Literal(viewId = "example:id/second", role = "input")
    private val done = mapOf("app" to "example.app")
    private val value = "shared-private-value-962"

    private fun textEquals(target: PlanSelector.Literal): Map<String, Any?> =
        mapOf("text_equals" to mapOf("on" to target.toJson(), "text" to value))

    private fun type(target: PlanSelector.Literal, parameter: String = "text_1",
        expect: Map<String, Any?> = done, text: String = value) = Step(
        mapOf("do" to "type", "text" to text, "on" to target.toJson(), "expect" to expect), target, parameter)

    private fun prepare(vararg inputs: Step): PhoneSkillScriptCompiler.PreparedRun {
        val plan = PhonePlanParser.parse(mapOf("steps" to inputs.map { it.raw }))
        val result = PhonePlanResult(PlanOutcome.DONE, steps = plan.steps.mapIndexed { index, step ->
            PlanStepResult(index + 1, step.action.name, inputs[index].target, inputs[index].parameter,
                packageAfter = "example.app", satisfiedExpect = step.expect)
        })
        return PhoneSkillScriptCompiler.prepareRun(plan, result)
    }

    private fun append(vararg values: PhoneSkillScriptCompiler.PreparedRun): List<PhoneSkillScriptCompiler.PreparedRun> =
        values.fold(emptyList()) { records, next -> PhoneSkillScriptCompiler.appendPrepared(records, next) }

    private fun compile(records: List<PhoneSkillScriptCompiler.PreparedRun>): PhoneSkillScriptCompiler.Result {
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), records.flatMap { it.record.result.steps }.map {
            PhoneTaskTrace.Step(if (it.action == "type") PhoneTaskTrace.Action.TYPE else PhoneTaskTrace.Action.OPEN_APP,
                PhoneScreen.MAIN, if (it.action == "type") PhoneTaskTrace.Role.INPUT else PhoneTaskTrace.Role.UNKNOWN,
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

    private fun ambiguous(records: List<PhoneSkillScriptCompiler.PreparedRun>) {
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER),
            compile(records))
        assertTrue(records.all { it.record.rejection == PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER &&
            it.record.script == null && it.inputs.isEmpty() })
        assertFalse(retained(records).contains(value))
    }

    @Test fun aCallPositionCannotAttributeAnObservationAcrossEqualInputDomains() {
        for ((firstExpect, secondExpect) in listOf(done to textEquals(first), textEquals(second) to done)) {
            ambiguous(append(prepare(type(first, expect = firstExpect)), prepare(type(second, expect = secondExpect))))
        }
    }

    @Test fun aStepPositionCannotAttributeAnObservationAcrossEqualInputDomains() {
        ambiguous(append(prepare(type(first), type(second, "text_2", textEquals(first)))))
    }

    @Test fun explicitTypeSlotsRemainIndependentAcrossCallsAndWithinACall() {
        val separate = append(prepare(type(first)), prepare(type(second)))
        val together = append(prepare(type(first), type(second, "text_2")))
        for (records in listOf(separate, together)) {
            val script = ready(records)
            assertEquals(2, script.parameters.size)
            val firstName = (script.steps[0]["text"] as Map<*, *>)["parameter"] as String
            val secondName = (script.steps[1]["text"] as Map<*, *>)["parameter"] as String
            assertNotEquals(firstName, secondName)
            val plan = script.bind(mapOf(firstName to "new-first", secondName to "new-second"))
            assertEquals(PlanAction.Type("new-first", first), plan.steps[0].action)
            assertEquals(PlanAction.Type("new-second", second), plan.steps[1].action)
            assertTrue(plan.steps.all { it.expect == PlanCondition.App("example.app") })
            assertFalse(retained(records).contains(value))
        }
    }

    @Test fun aRepeatedIdentityWithinOneCallStillUsesOneParameter() {
        val records = append(prepare(type(first, "Shared", textEquals(first)), type(second, "Shared", textEquals(second))))
        val script = ready(records)
        assertEquals(1, script.parameters.size)
        val plan = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals(listOf("replacement", "replacement"), plan.steps.map { (it.action as PlanAction.Type).text })
        assertEquals(listOf("replacement", "replacement"), plan.steps.map { (it.expect as PlanCondition.TextEquals).text })
        assertFalse(retained(records).contains(value))
    }

    @Test fun explicitUrlAndTextSlotsWithTheSameValueRemainIndependent() {
        val url = "https://example.test/query?q=private-962"
        val records = append(prepare(Step(mapOf("do" to "open", "url" to url, "expect" to done), null)),
            prepare(type(first, text = url)))
        val script = ready(records)
        assertEquals(2, script.parameters.size)
        val urlName = (script.steps[0]["url"] as Map<*, *>)["parameter"] as String
        val textName = (script.steps[1]["text"] as Map<*, *>)["parameter"] as String
        assertNotEquals(urlName, textName)
        val plan = script.bind(mapOf(urlName to "https://example.test/replacement", textName to "different text"))
        assertEquals(OpenTarget.Url("https://example.test/replacement"), (plan.steps[0].action as PlanAction.Open).target)
        assertEquals("different text", (plan.steps[1].action as PlanAction.Type).text)
        assertFalse(retained(records).contains(url))
    }
}
