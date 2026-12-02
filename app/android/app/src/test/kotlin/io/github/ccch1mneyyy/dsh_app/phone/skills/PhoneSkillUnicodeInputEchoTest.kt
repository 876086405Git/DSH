package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillUnicodeInputEchoTest {
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val otherInput = PlanSelector.Literal(viewId = "example:id/other", role = "input")
    private val status = PlanSelector.Literal(viewId = "example:id/status", role = "button")
    private val done = mapOf("app" to "example.app")
    private val supplementary = listOf("𐐨-937" to "𐐀-937", "𐐀-937" to "𐐨-937")
    private val compatibility = listOf("ADA" to "ＡＤＡ", "ＡＤＡ" to "ADA")
    private val expanding = listOf("straße-937" to "STRASSE-937", "STRASSE-937" to "straße-937",
        "straße-937" to "STRAẞE-937", "STRAẞE-937" to "straße-937",
        "STRAẞE-937" to "STRASSE-937", "STRASSE-937" to "STRAẞE-937")
    private val cases = supplementary + compatibility + expanding

    private data class Call(val plan: PhonePlan, val result: PhonePlanResult)

    private fun call(action: Map<String, Any?>, target: PlanSelector.Literal,
        expect: Map<String, Any?> = done, label: String? = null): Call {
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(action + ("expect" to expect))))
        val step = plan.steps.single()
        return Call(plan, PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1,
            step.action.name, target, textParameter = if (step.action is PlanAction.Type) "text_1" else null,
            packageAfter = "example.app", satisfiedExpect = step.expect, inputLabel = label))))
    }

    private fun typed(value: String, target: PlanSelector.Literal = input, label: String? = null,
        expect: Map<String, Any?> = done) =
        call(mapOf("do" to "type", "text" to value, "on" to target.toJson()), target, expect, label)

    private fun tap(target: PlanSelector.Literal, expect: Map<String, Any?> = done) =
        call(mapOf("do" to "tap", "on" to target.toJson()), target, expect)

    private fun equals(target: PlanSelector.Literal, value: String): Map<String, Any?> =
        mapOf("text_equals" to mapOf("on" to target.toJson(), "text" to value))

    private fun trace(calls: List<Call>) = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), calls.map {
        val typing = it.plan.steps.single().action is PlanAction.Type
        PhoneTaskTrace.Step(if (typing) PhoneTaskTrace.Action.TYPE else PhoneTaskTrace.Action.TAP,
            PhoneScreen.MAIN, if (typing) PhoneTaskTrace.Role.INPUT else PhoneTaskTrace.Role.BUTTON,
            null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true)
    }, ended = true, eligible = true, gap = null)

    private fun prepared(calls: List<Call>) = calls.fold(emptyList<PhoneSkillScriptCompiler.PreparedRun>()) { old, call ->
        PhoneSkillScriptCompiler.appendPrepared(old, PhoneSkillScriptCompiler.prepareRun(call.plan, call.result))
    }

    private fun compile(calls: List<Call>, legacy: Boolean = false): PhoneSkillScriptCompiler.Result = if (legacy) {
        PhoneSkillScriptCompiler.compile(trace(calls), calls.map { call ->
            PhoneSkillScriptCompiler.Run(call.plan, call.result, call.result.steps.associate {
                it.step to PhoneSkillScriptCompiler.Observation(it.packageAfter, it.satisfiedExpect, inputLabel = it.inputLabel)
            })
        })
    } else PhoneSkillScriptCompiler.compilePrepared(trace(calls), prepared(calls).map { it.record })

    private fun ready(calls: List<Call>, legacy: Boolean = false): PhoneSkillScript {
        val result = compile(calls, legacy)
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    private fun assertNotRetained(calls: List<Call>, value: String, echo: String) {
        val records = prepared(calls)
        val retained = Json.write(records.map {
            mapOf("result" to it.record.result.toJson(), "script" to it.record.script?.toMap())
        })
        assertFalse(retained, retained.contains(value))
        assertFalse(retained, retained.contains(echo))
        if (records.any { it.record.rejection != null }) {
            assertTrue(records.all { it.record.script == null && it.inputs.isEmpty() })
        }
    }

    private fun selectorEchoes(cases: List<Pair<String, String>>, legacy: Boolean = false) {
        for ((value, echo) in cases) {
            val target = PlanSelector.Literal(text = echo, desc = "Account $echo", viewId = "example:id/result",
                role = "button", index = 1, within = PlanSelector.Literal(desc = "Group $echo",
                    viewId = "example:id/group", role = "list", index = 1))
            val cleaned = PlanSelector.Literal(viewId = "example:id/result", role = "button",
                within = PlanSelector.Literal(viewId = "example:id/group", role = "list"))
            for (calls in listOf(listOf(typed(value), tap(target)), listOf(tap(target), typed(value)))) {
                val script = ready(calls, legacy)
                val plan = script.bind(script.parameters.associate { it.name to "replacement" })
                assertEquals(cleaned, (plan.steps.single { it.action is PlanAction.Tap }.action as PlanAction.Tap).on)
                assertEquals(PlanCondition.App("example.app"), plan.steps.single { it.action is PlanAction.Tap }.expect)
                assertFalse(Json.write(script.toMap()).contains(echo))
                if (!legacy) assertNotRetained(calls, value, echo)
            }
        }
    }

    @Test fun supplementaryCaseEchoesAreRemovedInBothTaskOrders() = selectorEchoes(supplementary)

    @Test fun compatibilityEchoesAreRemovedInBothTaskOrders() = selectorEchoes(compatibility)

    @Test fun expandingCaseEchoesAreRemovedInBothTaskOrders() = selectorEchoes(expanding)

    @Test fun transformedEchoesCannotLeaveRoleOnlyActionTargets() {
        for ((value, echo) in cases) {
            val target = PlanSelector.Literal(text = echo, desc = "Account $echo", viewId = "example:id/$echo",
                role = "button", index = 1, within = PlanSelector.Literal(desc = "Group $echo", role = "list", index = 1))
            for (calls in listOf(listOf(typed(value), tap(target)), listOf(tap(target), typed(value)))) {
                for (legacy in listOf(false, true)) {
                    assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR),
                        compile(calls, legacy))
                }
                assertNotRetained(calls, value, echo)
            }
        }
    }

    @Test fun actualInputLabelsAreCleanedBeforeAndAfterTheirSourceInput() {
        for ((value, echo) in cases) {
            val label = "Result $echo"
            val labeled = typed("secondary-730", otherInput, label)
            val sequences = listOf(listOf(typed(value, label = label)),
                listOf(typed(value), labeled), listOf(labeled, typed(value)))
            for (calls in sequences) {
                val script = ready(calls)
                assertTrue(script.parameters.all { it.label == it.name })
                assertNotRetained(calls, value, echo)
            }
        }
    }

    @Test fun transformedTextEqualsValuesAreRejectedInsteadOfBecomingParameters() {
        for ((value, echo) in cases) {
            val expect = equals(input, echo)
            for (calls in listOf(listOf(typed(value, expect = expect)),
                listOf(typed(value), tap(status, expect)), listOf(tap(status, expect), typed(value)))) {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL), compile(calls))
                assertNotRetained(calls, value, echo)
            }
        }
    }

    @Test fun newlyRecognizedEchoesKeepTheExistingConditionProjectionRules() {
        for ((value, echo) in cases) {
            val target = PlanSelector.Literal(desc = "Account $echo", viewId = "example:id/result", role = "button", index = 1)
            val scoped = status.copy(within = PlanSelector.Literal(desc = "Group $echo", role = "list", index = 1))
            val reject = listOf(mapOf("gone" to target.toJson()), equals(target, "Done"), mapOf("exists" to scoped.toJson()))
            for (expect in reject) {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                    compile(listOf(typed(value), tap(status, expect))))
            }
            val script = ready(listOf(typed(value), tap(status, mapOf("exists" to target.toJson()))))
            val condition = script.bind(script.parameters.associate { it.name to "replacement" }).steps.last().expect
            assertEquals(PlanCondition.Exists(PlanSelector.Literal(viewId = "example:id/result", role = "button")), condition)
        }
    }

    @Test fun distinctOriginalStringsKeepIndependentExactParameterIdentities() {
        for ((first, second) in cases) {
            val calls = listOf(typed(first, expect = equals(input, first)),
                typed(second, otherInput, expect = equals(otherInput, second)))
            for (legacy in listOf(false, true)) {
                val script = ready(calls, legacy)
                assertEquals(2, script.parameters.size)
                val names = script.steps.map { (it["text"] as Map<*, *>)["parameter"] as String }
                assertNotEquals(names[0], names[1])
                val plan = script.bind(mapOf(names[0] to "first-new", names[1] to "second-new"))
                assertEquals("first-new", (plan.steps[0].action as PlanAction.Type).text)
                assertEquals("second-new", (plan.steps[1].action as PlanAction.Type).text)
                assertEquals("first-new", (plan.steps[0].expect as PlanCondition.TextEquals).text)
                assertEquals("second-new", (plan.steps[1].expect as PlanCondition.TextEquals).text)
            }
        }
    }

    @Test fun legacyCompilerRemovesTheSameUnicodeSelectors() = selectorEchoes(cases, legacy = true)

    @Test fun legacyCompilerCleansLabelsAndRejectsTransformedTextEquals() {
        for ((value, echo) in cases) {
            val script = ready(listOf(typed(value, label = "Result $echo")), legacy = true)
            assertFalse(Json.write(script.toMap()).contains(echo))
            assertTrue(script.parameters.single().label.startsWith("input_"))
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                compile(listOf(typed(value, expect = equals(input, echo))), legacy = true))
        }
    }

    @Test fun unrelatedUnicodeLiteralsArePreservedWithoutNormalizationOrOrdinalChanges() {
        val target = PlanSelector.Literal(text = "ＢＯＢ", desc = "Account 𐐩-937", viewId = "example:id/result",
            role = "button", index = 2, within = PlanSelector.Literal(text = "ＰＵＢＬＩＣ", role = "list", index = 1))
        val calls = listOf(typed("ADA"), tap(target, mapOf("exists" to target.toJson())))
        for (legacy in listOf(false, true)) {
            val script = ready(calls, legacy)
            val plan = script.bind(script.parameters.associate { it.name to "replacement" })
            assertEquals(target, (plan.steps.last().action as PlanAction.Tap).on)
            assertEquals(PlanCondition.Exists(target), plan.steps.last().expect)
        }
    }
}
