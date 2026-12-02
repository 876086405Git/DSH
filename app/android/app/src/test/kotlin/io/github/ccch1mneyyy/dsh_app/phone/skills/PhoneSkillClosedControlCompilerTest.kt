package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

/** Native receipt fixtures through the real compiler; no claim that Core produced these objects. */
class PhoneSkillClosedControlCompilerTest {
    private val app = "example.shop"
    private val popup = "example.popup"
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val next = PlanSelector.Literal(viewId = "example:id/next")
    private val expect = PlanCondition.App(app)
    private fun close(label: String = "Skip", index: Int = 1) = LocalActionResult(label, PlanOutcome.DONE, true,
        PlanSelector.Literal(text = label, role = "button"), popup, index)
    private fun fixture(actions: List<PlanAction>, locals: Map<Int, List<LocalActionResult>> = emptyMap(),
        outcome: PlanOutcome = PlanOutcome.DONE): Pair<PhonePlan, PhonePlanResult> {
        val plan = PhonePlan(actions.map { PlanStep(it, expect) })
        val result = PhonePlanResult(outcome, if (outcome == PlanOutcome.DONE) null else 1,
            steps = actions.mapIndexed { index, action ->
                val target = when (action) { is PlanAction.Type -> action.on; is PlanAction.Tap -> action.on; else -> null }
                PlanStepResult(index + 1, action.name, target as? PlanSelector.Literal,
                    if (action is PlanAction.Type) "text_${index + 1}" else null,
                    packageAfter = app, satisfiedExpect = expect, localActions = locals[index + 1].orEmpty())
            })
        return plan to result
    }
    private fun prepared(actions: List<PlanAction> = listOf(PlanAction.Tap(next)),
        locals: Map<Int, List<LocalActionResult>> = emptyMap(), outcome: PlanOutcome = PlanOutcome.DONE) =
        fixture(actions, locals, outcome).let { PhoneSkillScriptCompiler.prepareRun(it.first, it.second) }
    private fun append(vararg runs: PhoneSkillScriptCompiler.PreparedRun) = runs.fold(
        emptyList<PhoneSkillScriptCompiler.PreparedRun>()) { old, value -> PhoneSkillScriptCompiler.appendPrepared(old, value) }
    private fun ready(records: List<PhoneSkillScriptCompiler.PreparedRun>): PhoneSkillScript {
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), records.flatMap { record ->
            record.record.result.steps.map { PhoneTaskTrace.Step(PhoneTaskTrace.Action.TAP, PhoneScreen.MAIN,
                PhoneTaskTrace.Role.BUTTON, null, PhoneTaskTrace.Receipt.RETURNED_OK, packageName = app) }
        }, true, true, null)
        val result = PhoneSkillScriptCompiler.compilePrepared(trace, records.map { it.record })
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }
    private fun sameBusiness(control: List<PhoneSkillScriptCompiler.PreparedRun>, actual: List<PhoneSkillScriptCompiler.PreparedRun>) {
        assertEquals(control.map { it.record.script?.toMap() }, actual.map { it.record.script?.toMap() })
        assertEquals(control.map { it.record.result }, actual.map { it.record.result })
        assertEquals(control.map { it.inputs }, actual.map { it.inputs })
        assertEquals(control.map { it.record.rejection }, actual.map { it.record.rejection })
        assertEquals(ready(control).toMap(), ready(actual).toMap())
    }

    @Test fun onlyVerifiedCloseSourcesProduceMinimalImmutableFacts() {
        val local = close()
        val invalid = listOf(local.copy(resolved = null), local.copy(closed = false), local.copy(closed = null),
            local.copy(outcome = PlanOutcome.EXPECT_FAILED), local.copy(outcome = null), local.copy(packageName = null),
            local.copy(packageName = "../private"), local.copy(traceIndex = null), local.copy(traceIndex = -1),
            local.copy(traceIndex = PhoneTaskTrace.MAX_STEPS), local.copy(label = " "))
        val (plan, native) = fixture(listOf(PlanAction.Tap(next)), mapOf(1 to invalid + listOf(local, local)))
        val original = native.copy(steps = native.steps.toList())
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, native)
        assertEquals(listOf(PhoneSkillScriptCompiler.ClosedControl(popup, "Skip", 1)), prepared.record.closedControls)
        assertFalse(prepared.record.knowledgeLimited)
        assertTrue(prepared.record.result.steps.single().localActions.isEmpty())
        assertEquals(original, native)
        assertSame(local, native.steps.single().localActions.last())
        assertThrows(UnsupportedOperationException::class.java) {
            (prepared.record.closedControls as MutableList).clear()
        }
        val script = ready(append(prepared))
        assertEquals(1, script.steps.size)
        assertFalse(script.bind(emptyMap()).steps.single().optional)
        assertEquals(expect, script.bind(emptyMap()).steps.single().expect)
    }

    @Test fun allInputsInOneCallRemoveWholeLabelsInEitherTemporalOrder() {
        for ((value, label) in listOf("Skip" to "Skip", "SKIP" to "Skip", "Ｓｋｉｐ" to "Skip", "ki" to "Skip",
            "not now" to "Not now", "  Skip  " to "Skip")) {
            for (inputFirst in listOf(true, false)) {
                val actions = if (inputFirst) listOf(PlanAction.Type(value, input), PlanAction.Tap(next))
                    else listOf(PlanAction.Tap(next), PlanAction.Type(value, input))
                val actual = prepared(actions, mapOf((if (inputFirst) 2 else 1) to listOf(close(label))))
                assertTrue("$value / $label / $inputFirst", actual.record.closedControls.isEmpty())
                assertFalse(actual.record.knowledgeLimited)
                sameBusiness(append(prepared(actions)), append(actual))
            }
        }
    }

    @Test fun laterAndEarlierCallsAreRescannedWithTheWholeTaskInputSet() {
        for (value in listOf("Skip", "SKIP", "Ｓｋｉｐ", "ki")) {
            val typed = prepared(listOf(PlanAction.Type(value, input)))
            val closed = prepared(locals = mapOf(1 to listOf(close())))
            assertEquals("Skip", closed.record.closedControls.single().label)
            for (inputFirst in listOf(true, false)) {
                val actual = if (inputFirst) append(typed, closed) else append(closed, typed)
                val control = if (inputFirst) append(typed, prepared()) else append(prepared(), typed)
                assertTrue(actual.all { it.record.closedControls.isEmpty() && !it.record.knowledgeLimited })
                sameBusiness(control, actual)
            }
        }
    }

    @Test fun syntheticUnicodeEchoesReuseTheExistingComparisonWithoutChangingExactInputs() {
        // Scanner boundaries only: these labels are not Core's eight close-control candidates.
        for ((value, label) in listOf("straße-937" to "STRASSE-937", "STRASSE-937" to "straße-937",
            "STRAẞE-937" to "STRASSE-937", "Ａｌｉｃｅ" to "Alice", "\uD801\uDC28" to "\uD801\uDC00")) {
            val actual = append(prepared(listOf(PlanAction.Type(value, input))), prepared(locals = mapOf(1 to listOf(close(label)))))
            assertTrue(actual.all { it.record.closedControls.isEmpty() })
            val script = ready(actual)
            val rebound = script.bind(mapOf(script.parameters.single().name to value))
            assertEquals(value, (rebound.steps.first().action as PlanAction.Type).text)
        }
    }

    @Test fun businessFailureClearsEarlierAndLaterCloseKnowledge() {
        for (failedFirst in listOf(true, false)) {
            val closed = prepared(locals = mapOf(1 to listOf(close())))
            val stopped = prepared(locals = mapOf(1 to listOf(close("Not now"))), outcome = PlanOutcome.STOPPED)
            val records = if (failedFirst) append(stopped, closed) else append(closed, stopped)
            assertTrue(records.all { it.record.script == null && it.record.rejection == PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN })
            assertTrue(records.all { it.record.closedControls.isEmpty() && it.record.result.steps.all { step -> step.localActions.isEmpty() } })
        }
    }

    @Test fun closeScanningUsesOnlyTheRemainingBudgetAndCannotCancelTheScript() {
        // Synthetic pressure: hashing 300-character windows of this label exceeds the shared scan budget,
        // while the label itself and the original prepared script fit the retained-byte limit.
        val action = PlanAction.Type("q".repeat(300), input)
        val pressure = prepared(listOf(action), mapOf(1 to listOf(close("x".repeat(8_000)))))
        val control = prepared(listOf(action))
        assertNotNull(pressure.record.script)
        assertNull(pressure.record.rejection)
        assertTrue(pressure.record.knowledgeLimited)
        assertTrue(pressure.record.closedControls.isEmpty())
        val actual = append(pressure, prepared(locals = mapOf(1 to listOf(close()))))
        val expected = append(control, prepared())
        sameBusiness(expected, actual)
        assertTrue(actual.all { it.record.knowledgeLimited && it.record.closedControls.isEmpty() })
    }

    @Test fun aCloseThatExceedsRetainedCapacityDoesNotChangeOriginalPreparation() {
        val pressure = prepared(locals = mapOf(1 to listOf(close("x".repeat(PhoneTaskTrace.MAX_BYTES)))))
        assertTrue(pressure.record.knowledgeLimited)
        assertTrue(pressure.record.closedControls.isEmpty())
        sameBusiness(append(prepared()), append(pressure))
    }

    @Test fun aggregateCapacityAccountsForNewTriplesAndClearsTheWholeCloseTable() {
        val first = prepared(locals = mapOf(1 to listOf(close("x".repeat(16_000), 1))))
        val second = prepared(locals = mapOf(1 to listOf(close("y".repeat(16_000), 2))))
        assertFalse(first.record.knowledgeLimited); assertFalse(second.record.knowledgeLimited)
        assertEquals(1, first.record.closedControls.size); assertEquals(1, second.record.closedControls.size)
        val actual = append(first, second)
        sameBusiness(append(prepared(), prepared()), actual)
        assertTrue(actual.all { it.record.knowledgeLimited && it.record.closedControls.isEmpty() })
    }

    @Test fun aLabelThatFitsAloneUsesTheBudgetLeftByEveryScript() {
        // Measured retained size with this fact is 27,067 bytes, below 32 KiB. Only the joint
        // scan exceeds its budget; a fresh scanner for knowledge would incorrectly keep the fact.
        val typed = listOf(PlanAction.Type("q".repeat(100), input))
        val target = next.copy(text = "x".repeat(300), desc = "y".repeat(300))
        val actions = typed + List(8) { PlanAction.Tap(target) }
        val fact = close("z".repeat(18_000)).copy(resolved = PlanSelector.Literal(text = "Skip"))
        val alone = prepared(typed, mapOf(1 to listOf(fact)))
        assertFalse(alone.record.knowledgeLimited)
        assertEquals(1, alone.record.closedControls.size)
        val business = prepared(actions)
        val together = prepared(actions, mapOf(actions.size to listOf(fact)))
        assertNull(together.record.rejection)
        assertTrue(together.record.knowledgeLimited)
        sameBusiness(append(business), append(together))

        // All later scripts must finish scanning before an earlier call's close label uses the remainder.
        val actual = append(prepared(locals = mapOf(1 to listOf(fact))), business)
        sameBusiness(append(prepared(), business), actual)
        assertTrue(actual.all { it.record.knowledgeLimited && it.record.closedControls.isEmpty() })
    }
}
