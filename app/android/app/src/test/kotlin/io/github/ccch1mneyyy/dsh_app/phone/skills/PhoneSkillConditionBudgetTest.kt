package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillConditionBudgetTest {
    private val pkg = "example.conditionbudget"
    private val app = mapOf<String, Any?>("app" to pkg)

    /** Each all contributes one node in addition to its children. */
    private fun condition(nodes: Int): Map<String, Any?> {
        if (nodes == 1) return app
        val children = mutableListOf<Map<String, Any?>>()
        var remaining = nodes - 1
        while (remaining > PhonePlanParser.MAX_CONDITION_ITEMS) {
            children += mapOf("all" to List(PhonePlanParser.MAX_CONDITION_ITEMS) { app })
            remaining -= PhonePlanParser.MAX_CONDITION_ITEMS + 1
        }
        repeat(remaining) { children += app }
        return mapOf("all" to children)
    }

    private fun read(nodes: Int) = mapOf("do" to "read", "expect" to condition(nodes))

    private fun compile(calls: List<List<Map<String, Any?>>>, observed: Boolean,
                        prepared: Boolean): PhoneSkillScriptCompiler.Result {
        val plans = calls.map { PhonePlanParser.parse(mapOf("steps" to it)) }
        val runs = plans.map { plan -> PhoneSkillScriptCompiler.Run(plan,
            PhonePlanResult(PlanOutcome.DONE, steps = plan.steps.mapIndexed { index, step ->
                PlanStepResult(index + 1, step.action.name, packageAfter = pkg,
                    satisfiedExpect = step.expect, satisfiedUntil = (step.action as? PlanAction.Wait)?.until,
                    observedPostconditions = if (observed && index == 0) listOf(PlanCondition.Changed) else emptyList())
            })) }
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1),
            List(plans.sumOf { it.steps.size }) { PhoneTaskTrace.Step(PhoneTaskTrace.Action.TAP,
                PhoneScreen.MAIN, PhoneTaskTrace.Role.BUTTON, null, PhoneTaskTrace.Receipt.RETURNED_OK,
                postObservationAvailable = true) }, ended = true, eligible = true, gap = null)
        if (!prepared) return PhoneSkillScriptCompiler.compile(trace, runs)
        val records = runs.fold(emptyList<PhoneSkillScriptCompiler.PreparedRun>()) { previous, run ->
            PhoneSkillScriptCompiler.appendPrepared(previous,
                PhoneSkillScriptCompiler.prepareRun(run.plan, run.result))
        }
        return PhoneSkillScriptCompiler.compilePrepared(trace, records.map { it.record })
    }

    private fun ready(result: PhoneSkillScriptCompiler.Result): PhoneSkillScript {
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    private fun preservesFullBudget(calls: List<List<Map<String, Any?>>>, prepared: Boolean) {
        val steps = calls.flatten()
        val admitted = PhonePlanParser.parse(mapOf("steps" to steps))
        // The same concatenation is exactly at the parser boundary, not merely valid per call.
        assertThrows(PlanParseException::class.java) {
            PhonePlanParser.parse(mapOf("steps" to steps + read(1)))
        }
        assertEquals(admitted.steps, ready(compile(calls, false, prepared)).bind(emptyMap()).steps)
        assertEquals(admitted.steps, ready(compile(calls, true, prepared)).bind(emptyMap()).steps)
    }

    @Test fun directKeepsAnExplicitConditionAtTheFullPlanLimit() =
        preservesFullBudget(listOf(listOf(read(256))), prepared = false)

    @Test fun preparedKeepsAnExplicitConditionAtTheFullPlanLimit() =
        preservesFullBudget(listOf(listOf(read(256))), prepared = true)

    private fun waitAndRead() = listOf(
        mapOf("do" to "wait", "until" to condition(127), "expect" to condition(128)), read(1))

    @Test fun directCountsWaitUntilAndOtherStepExpectations() =
        preservesFullBudget(listOf(waitAndRead()), prepared = false)

    @Test fun preparedCountsWaitUntilAndOtherStepExpectations() =
        preservesFullBudget(listOf(waitAndRead()), prepared = true)

    @Test fun directCountsTheFinalConcatenationAcrossCalls() =
        preservesFullBudget(listOf(listOf(read(128)), listOf(read(128))), prepared = false)

    @Test fun preparedCountsTheFinalConcatenationAcrossCalls() =
        preservesFullBudget(listOf(listOf(read(128)), listOf(read(128))), prepared = true)

    @Test fun anObservedFactStillFitsWhenTheWholePlanHasOneNodeLeft() {
        val calls = listOf(listOf(read(255)))
        val original = PhonePlanParser.parse(mapOf("steps" to calls.single())).steps.single().expect as PlanCondition.AllOf
        for (prepared in listOf(false, true)) {
            val script = ready(compile(calls, true, prepared))
            assertEquals(original.copy(conditions = original.conditions + PlanCondition.Changed),
                script.bind(emptyMap()).steps.single().expect)
        }
    }

    @Test fun optionalFactProvenanceDoesNotConsumeAnAlreadyLegalRunAllowance() {
        val selector = PlanSelector.Literal(viewId = "$pkg:id/" + "a".repeat(220), role = "text")
        val explicit = mapOf("all" to List(4) { mapOf("all" to List(25) {
            mapOf("exists" to selector.toJson())
        }) })
        val calls = listOf(listOf(mapOf("do" to "read", "expect" to explicit)))
        val required = PhonePlanParser.parse(mapOf("steps" to calls.single())).steps.single().expect as PlanCondition.AllOf
        val baseline = ready(compile(calls, false, prepared = true))
        assertTrue(Json.write(baseline.toMap()).toByteArray(Charsets.UTF_8).size > 28_000)
        val observed = ready(compile(calls, true, prepared = true)).bind(emptyMap()).steps.single().expect
        assertTrue(observed == required || observed == required.copy(conditions = required.conditions + PlanCondition.Changed))
    }

    @Test fun appendedBudgetRollbackKeepsRenamedAndLaterProjectedParameterIdentity() {
        val value = "condition-budget-input-417"
        val replacement = "replacement-value"
        fun explicit(text: String) = mapOf("all" to listOf(condition(253), mapOf("text_equals" to mapOf(
            "on" to mapOf("view_id" to "$pkg:id/value"), "text" to text))))
        for (inputFirst in listOf(true, false)) {
            val steps = listOf(
                mapOf("do" to if (inputFirst) "type" else "read", "expect" to explicit(value)) +
                    if (inputFirst) mapOf("text" to value) else emptyMap(),
                mapOf("do" to if (inputFirst) "read" else "type", "expect" to app) +
                    if (inputFirst) emptyMap() else mapOf("text" to value))
            val script = ready(compile(steps.map { listOf(it) }, observed = true, prepared = true))
            val bound = script.bind(mapOf(script.parameters.single().name to replacement))
            val expected = PhonePlanParser.parse(mapOf("steps" to listOf(mapOf("do" to "read", "expect" to explicit(replacement)))))
                .steps.single().expect
            assertEquals(expected, bound.steps.first().expect)
            assertEquals(replacement, (bound.steps[if (inputFirst) 0 else 1].action as PlanAction.Type).text)
            assertFalse(Json.write(script.toMap()).contains(value))
        }
    }

    @Test fun anOversizedMandatoryConcatenationStillRejectsWithoutWeakeningItsConditions() {
        val calls = listOf(listOf(read(129)), listOf(read(128)))
        for (prepared in listOf(false, true)) for (observed in listOf(false, true)) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.INVALID_INPUT),
                compile(calls, observed, prepared))
        }
    }
}
