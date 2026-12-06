package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillLocalActionReceiptTest {
    private val app = "example.notes"
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val local = LocalActionResult("Close private_customer_4821", PlanOutcome.DONE, true,
        PlanSelector.Literal(text = "private_customer_4821", desc = "Close private_customer_4821",
            viewId = "example:id/private_customer_4821", role = "button"), app, 1)

    private fun native(outcome: PlanOutcome): Pair<PhonePlan, PhonePlanResult> {
        val expect = PlanCondition.App(app)
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Type("private input", input), expect)))
        val result = PhonePlanResult(outcome, if (outcome == PlanOutcome.DONE) null else 1,
            steps = listOf(PlanStepResult(1, "type", input, "text_1", 3, 4, 5,
                packageAfter = app, satisfiedExpect = expect, localActions = listOf(local))))
        return plan to result
    }

    private fun nativeUnchanged(result: PhonePlanResult, original: PhonePlanResult) {
        assertEquals(original, result)
        assertSame(local, result.steps.single().localActions.single())
        assertEquals("Close private_customer_4821", result.steps.single().localActions.single().label)
        assertEquals("example:id/private_customer_4821", result.steps.single().localActions.single().resolved!!.viewId)
        assertEquals(app, result.steps.single().localActions.single().packageName)
        assertEquals(1, result.steps.single().localActions.single().traceIndex)
    }

    private fun receiptOnly(record: PhoneSkillScriptCompiler.RunRecord, outcome: PlanOutcome) {
        assertEquals(outcome, record.result.outcome)
        val step = record.result.steps.single()
        assertEquals(1, step.step)
        assertEquals("type", step.action)
        assertEquals(3L, step.resolveMs)
        assertEquals(4L, step.actMs)
        assertEquals(5L, step.waitMs)
        assertEquals(app, step.packageAfter)
        assertTrue("Local labels and selectors must not survive in the retained object", step.localActions.isEmpty())
    }

    @Test fun successfulPreparationDropsLocalActionTextWithoutChangingTheNativeResult() {
        val (plan, result) = native(PlanOutcome.DONE)
        val original = result.copy(steps = result.steps.toList())
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result)
        nativeUnchanged(result, original)
        assertNull(prepared.record.rejection)
        assertNotNull(prepared.record.script)
        receiptOnly(prepared.record, PlanOutcome.DONE)
    }

    @Test fun stoppedPreparationDropsLocalActionTextWithoutChangingTheNativeResult() {
        val (plan, result) = native(PlanOutcome.STOPPED)
        val original = result.copy(steps = result.steps.toList())
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result)
        nativeUnchanged(result, original)
        assertEquals(PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN, prepared.record.rejection)
        assertNull(prepared.record.script)
        assertEquals(1, prepared.record.result.stoppedAt)
        receiptOnly(prepared.record, PlanOutcome.STOPPED)
    }

    @Test fun successfulAppendKeepsEachReceiptFreeOfLocalActionText() {
        val (plan, result) = native(PlanOutcome.DONE)
        val original = result.copy(steps = result.steps.toList())
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result)
        val first = PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepared)
        val records = PhoneSkillScriptCompiler.appendPrepared(first, prepared)
        nativeUnchanged(result, original)
        assertEquals(2, records.size)
        assertEquals(listOf("run_1_input_1", "run_2_input_1"), records.map { it.record.result.steps.single().textParameter })
        for (record in records) {
            assertNull(record.record.rejection)
            receiptOnly(record.record, PlanOutcome.DONE)
        }
    }

    @Test fun rejectedAppendAlsoClearsBothEarlierAndLaterLocalActionReceipts() {
        for (outcomes in listOf(listOf(PlanOutcome.DONE, PlanOutcome.STOPPED),
            listOf(PlanOutcome.STOPPED, PlanOutcome.DONE))) {
            val calls = outcomes.map(::native)
            val originals = calls.map { it.second.copy(steps = it.second.steps.toList()) }
            val records = calls.fold(emptyList<PhoneSkillScriptCompiler.PreparedRun>()) { retained, (plan, result) ->
                PhoneSkillScriptCompiler.appendPrepared(retained, PhoneSkillScriptCompiler.prepareRun(plan, result))
            }
            calls.forEachIndexed { index, (_, result) -> nativeUnchanged(result, originals[index]) }
            assertEquals(2, records.size)
            records.forEachIndexed { index, prepared ->
                assertEquals(PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN, prepared.record.rejection)
                assertNull(prepared.record.script)
                assertTrue(prepared.inputs.isEmpty())
                receiptOnly(prepared.record, outcomes[index])
            }
        }
    }

    @Test fun aNativeCloseReceiptDoesNotCreateAnOptionalStepOrGoneCondition() {
        val (plan, result) = native(PlanOutcome.DONE)
        val records = PhoneSkillScriptCompiler.appendPrepared(emptyList(), PhoneSkillScriptCompiler.prepareRun(plan, result))
        val script = records.single().record.script!!
        val bound = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals(1, bound.steps.size)
        assertFalse(bound.steps.single().optional)
        assertEquals(PlanCondition.App(app), bound.steps.single().expect)
        assertEquals(PlanAction.Type("replacement", input), bound.steps.single().action)
        assertEquals(listOf(local), result.steps.single().localActions)
    }
}
