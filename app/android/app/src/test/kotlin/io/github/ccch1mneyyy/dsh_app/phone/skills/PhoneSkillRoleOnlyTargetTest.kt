package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillRoleOnlyTargetTest {
    private val privateValue = "private-value-417"
    private val app = "example.app"
    private val input = mapOf<String, Any?>("view_id" to "example:id/query", "role" to "input")
    private val echo = mapOf<String, Any?>("text" to "Result for $privateValue", "role" to "button", "index" to 1)

    private fun type(value: String = privateValue, on: Map<String, Any?> = input): Map<String, Any?> =
        mapOf("do" to "type", "text" to value, "on" to on)
    private fun tap(on: Map<String, Any?>): Map<String, Any?> = mapOf("do" to "tap", "on" to on)

    private fun run(vararg raw: Map<String, Any?>): PhoneSkillScriptCompiler.Run {
        val plan = PhonePlanParser.parse(mapOf("steps" to raw.map { it + ("expect" to mapOf("app" to app)) }))
        val receipts = plan.steps.mapIndexed { index, step ->
            val on = when (val action = step.action) {
                is PlanAction.Type -> action.on
                is PlanAction.Tap -> action.on
                is PlanAction.Scroll -> action.on
                else -> error("Unexpected fixture action")
            }
            PlanStepResult(index + 1, step.action.name, on as? PlanSelector.Literal,
                textParameter = if (step.action is PlanAction.Type) "text_${index + 1}" else null,
                packageAfter = app, satisfiedExpect = step.expect)
        }
        return PhoneSkillScriptCompiler.Run(plan, PhonePlanResult(PlanOutcome.DONE, steps = receipts),
            receipts.associate { it.step to PhoneSkillScriptCompiler.Observation(app, it.satisfiedExpect) })
    }

    private fun trace(runs: List<PhoneSkillScriptCompiler.Run>) = PhoneTaskTrace.Snapshot(
        PhoneTaskTrace.OwnerKey(1, 1), runs.flatMap { it.plan.steps }.map { step ->
            val (action, role) = when (step.action) {
                is PlanAction.Type -> PhoneTaskTrace.Action.TYPE to PhoneTaskTrace.Role.INPUT
                is PlanAction.Tap -> PhoneTaskTrace.Action.TAP to PhoneTaskTrace.Role.BUTTON
                is PlanAction.Scroll -> PhoneTaskTrace.Action.SCROLL_DOWN to PhoneTaskTrace.Role.LIST
                else -> error("Unexpected fixture action")
            }
            PhoneTaskTrace.Step(action, PhoneScreen.MAIN, role, null, PhoneTaskTrace.Receipt.RETURNED_OK,
                postObservationAvailable = true, packageName = app)
        }, ended = true, eligible = true, gap = null)

    private fun prepared(runs: List<PhoneSkillScriptCompiler.Run>): List<PhoneSkillScriptCompiler.PreparedRun> =
        runs.fold(emptyList()) { previous, run -> PhoneSkillScriptCompiler.appendPrepared(previous,
            PhoneSkillScriptCompiler.prepareRun(run.plan, run.result, run.observations)) }

    private fun results(runs: List<PhoneSkillScriptCompiler.Run>): List<PhoneSkillScriptCompiler.Result> = listOf(
        PhoneSkillScriptCompiler.compilePrepared(trace(runs), prepared(runs).map { it.record }),
        PhoneSkillScriptCompiler.compile(trace(runs), runs),
    )

    private fun rejected(vararg runs: PhoneSkillScriptCompiler.Run) {
        for (result in results(runs.toList())) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR), result)
            assertFalse((result as PhoneSkillScriptCompiler.Result.Rejected).message.contains(privateValue))
        }
        assertTrue(prepared(runs.toList()).all { it.record.script == null && it.inputs.isEmpty() })
    }

    private fun ready(vararg runs: PhoneSkillScriptCompiler.Run): List<PhoneSkillScript> = results(runs.toList()).map {
        assertTrue(it.toString(), it is PhoneSkillScriptCompiler.Result.Ready)
        (it as PhoneSkillScriptCompiler.Result.Ready).script.also { script ->
            assertFalse(Json.write(script.toMap()).contains(privateValue))
        }
    }

    private fun target(script: PhoneSkillScript): PlanSelector.Literal {
        val plan = script.bind(script.parameters.associate { it.name to "replacement-content" })
        return when (val action = plan.steps.last().action) {
            is PlanAction.Type -> action.on
            is PlanAction.Tap -> action.on
            is PlanAction.Scroll -> action.on
            else -> error("Unexpected fixture action")
        } as PlanSelector.Literal
    }

    private fun actionRuns(on: Map<String, Any?>) = listOf(run(type(), tap(on)),
        run(type(on = if (on.containsKey("role")) on + ("role" to "input") else on)))

    private fun requestedTarget(call: PhoneSkillScriptCompiler.Run): PlanSelector.Literal =
        when (val action = call.plan.steps.last().action) {
            is PlanAction.Type -> action.on
            is PlanAction.Tap -> action.on
            else -> error("Unexpected fixture action")
        } as PlanSelector.Literal

    @Test fun preparationRejectsATapReducedToRoleAfterRemovingPrivateText() {
        val call = run(type(), tap(echo))
        assertEquals(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR,
            PhoneSkillScriptCompiler.prepareRun(call.plan, call.result, call.observations).record.rejection)
        rejected(call)
    }

    @Test fun preparationRejectsATypeTargetReducedToRoleAfterRemovingPrivateText() {
        val call = run(type(on = echo + ("role" to "input")))
        assertEquals(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR,
            PhoneSkillScriptCompiler.prepareRun(call.plan, call.result, call.observations).record.rejection)
        rejected(call)
    }

    @Test fun taskRescanningRejectsTapAndTypeTargetsInEitherInputOrder() {
        val inputRun = run(type())
        val targets = listOf(run(tap(echo)), run(type("secondary-content-862", echo + ("role" to "input"))))
        for (targetRun in targets) {
            assertNotNull(PhoneSkillScriptCompiler.prepareRun(targetRun.plan, targetRun.result, targetRun.observations).record.script)
            rejected(inputRun, targetRun)
            rejected(targetRun, inputRun)
        }
    }

    @Test fun aSurvivingViewIdKeepsBothActionsAndDropsTheReducedTargetIndex() {
        val on = echo + ("view_id" to "example:id/result")
        for (call in actionRuns(on)) for (script in ready(call)) {
            assertEquals(PlanSelector.Literal(viewId = "example:id/result", role = requestedTarget(call).role), target(script))
        }
    }

    @Test fun aStableScopeKeepsTheTargetAndItsUnchangedScopeIndex() {
        val scope = mapOf("view_id" to "example:id/results", "role" to "list", "index" to 2)
        val on = echo + ("in" to scope)
        for (call in actionRuns(on)) for (script in ready(call)) {
            assertEquals(PlanSelector.Literal(role = requestedTarget(call).role, within =
                PlanSelector.Literal(viewId = "example:id/results", role = "list", index = 2)), target(script))
        }
    }

    @Test fun anAllRoleScopeTreeIsRejectedWhenAnyPrivatePartWasDeleted() {
        val scope = mapOf("text" to "Group $privateValue", "role" to "list", "index" to 2)
        for (on in listOf(echo + ("in" to scope), mapOf("role" to "button", "index" to 1, "in" to scope))) {
            for (call in actionRuns(on)) rejected(call)
        }
    }

    @Test fun aSurvivingTargetViewIdCanKeepAWeakenedRoleOnlyScope() {
        val on = mapOf("view_id" to "example:id/result", "role" to "button", "index" to 1,
            "in" to mapOf("text" to "Group $privateValue", "role" to "list", "index" to 2))
        for (call in actionRuns(on)) for (script in ready(call)) {
            assertEquals(PlanSelector.Literal(viewId = "example:id/result", role = requestedTarget(call).role,
                within = PlanSelector.Literal(role = "list")), target(script))
        }
    }

    @Test fun originalRoleOnlyTargetsAndIndicesAreNotNewlyRejected() {
        for (on in listOf(mapOf("role" to "button", "index" to 1),
            mapOf("role" to "button", "index" to 1, "in" to mapOf("role" to "list", "index" to 2)))) {
            for (call in actionRuns(on)) for (script in ready(call)) {
                assertEquals(requestedTarget(call), target(script))
            }
        }
    }

    @Test fun exactParameterTargetsKeepTheirFieldAndOriginalIndex() {
        val on = mapOf("text" to privateValue, "role" to "button", "index" to 1)
        for (call in actionRuns(on)) for (script in ready(call)) {
            assertEquals(PlanSelector.Literal(text = "replacement-content", role = requestedTarget(call).role, index = 1), target(script))
        }
    }

    @Test fun scrollTargetsAreOutsideTheNewTapTypeRule() {
        val call = run(type(), mapOf("do" to "scroll", "dir" to "down", "on" to (echo + ("role" to "list"))))
        for (script in ready(call)) assertEquals(PlanSelector.Literal(role = "list"), target(script))
    }

    @Test fun stablePublicTargetsKeepTheirOriginalIndices() {
        val on = mapOf("text" to "Public action", "role" to "button", "index" to 1,
            "in" to mapOf("text" to "Public group", "role" to "list", "index" to 2))
        for (call in actionRuns(on)) for (script in ready(call)) {
            assertEquals(PlanSelector.Literal(text = "Public action", role = requestedTarget(call).role, index = 1,
                within = PlanSelector.Literal(text = "Public group", role = "list", index = 2)), target(script))
        }
    }

    @Test fun aTargetWithOnlyDeletedTextKeepsTheExistingEmptySelectorResult() {
        for (call in actionRuns(mapOf("text" to "Result for $privateValue"))) rejected(call)
    }
}
