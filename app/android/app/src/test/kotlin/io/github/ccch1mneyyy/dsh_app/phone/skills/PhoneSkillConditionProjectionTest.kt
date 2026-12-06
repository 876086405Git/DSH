package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillConditionProjectionTest {
    private val value = "private-token-937"
    private val pkg = "example.evidence"
    private val app = PlanCondition.App(pkg)
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")

    private fun button(text: String, ref: Int, y: Int, desc: String? = null, viewId: String? = null) = UiNode(
        ref = ref, className = "android.widget.Button", text = text, desc = desc, viewId = viewId,
        clickable = true, bounds = Box(40, y, 350, y + 40))

    private fun group(text: String, ref: Int, y: Int, children: List<UiNode>) = UiNode(
        ref = ref, text = text, clickable = true, bounds = Box(20, y, 460, y + 500), children = children)

    private fun frame(vararg children: UiNode): RuntimeFrame {
        val entry = UiNode(ref = 900, className = "android.widget.EditText", text = value,
            hint = "Query", viewId = input.viewId, editable = true, focused = true,
            bounds = Box(20, 1800, 460, 1850))
        val formatted = ScreenFormat.format(ScreenInput("s1", "Evidence", pkg, 500, 2000, false,
            listOf(UiWindow(1, WindowKind.APP, pkg, null, Box(0, 0, 500, 2000),
                UiNode(bounds = Box(0, 0, 500, 2000), children = children.toList() + entry))), charBudget = 20000))
        assertEquals(0, formatted.hidden)
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Evidence", pkg), formatted,
            formatted.elements.map { it.observationKey }, complete = true)
    }

    private fun raw(condition: PlanCondition): Map<String, Any?> = when (condition) {
        is PlanCondition.Exists -> mapOf("exists" to condition.selector.toJson())
        is PlanCondition.Gone -> mapOf("gone" to condition.selector.toJson())
        is PlanCondition.App -> mapOf("app" to condition.packageName)
        PlanCondition.Changed -> mapOf("changed" to true)
        is PlanCondition.TextEquals -> mapOf("text_equals" to mapOf("on" to condition.selector.toJson(), "text" to condition.text))
        is PlanCondition.AnyOf -> mapOf("any" to condition.conditions.map(::raw))
        is PlanCondition.AllOf -> mapOf("all" to condition.conditions.map(::raw))
    }

    private fun compile(current: RuntimeFrame, condition: PlanCondition, wait: Boolean = false,
        inputFirst: Boolean? = null, legacy: Boolean = false): PhoneSkillScriptCompiler.Result {
        assertEquals("The original condition must have a real witness in this frame", ConditionCheck.Met,
            RuntimeConditions.check(condition, current, null))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(app, current, null))
        val typed = mapOf("do" to "type", "on" to input.toJson(), "text" to value)
        val observed = if (wait) mapOf("do" to "wait", "until" to raw(condition))
            else mapOf("do" to "read", "expect" to raw(condition))
        val calls = when (inputFirst) {
            null -> listOf(listOf(typed, observed))
            true -> listOf(listOf(typed), listOf(observed))
            false -> listOf(listOf(observed), listOf(typed))
        }
        val resolved = (PhoneSelector.resolve(input, current.formatted) as SelectorResolution.Found).resolved
        val runs = calls.map { steps ->
            val plan = PhonePlanParser.parse(mapOf("steps" to steps))
            val result = PhonePlanResult(PlanOutcome.DONE, steps = plan.steps.mapIndexed { index, step ->
                val typing = step.action is PlanAction.Type
                PlanStepResult(index + 1, step.action.name, if (typing) resolved else null,
                    if (typing) "text_1" else null, packageAfter = pkg, satisfiedExpect = step.expect ?: app)
            })
            PhoneSkillScriptCompiler.Run(plan, result, result.steps.associate {
                it.step to PhoneSkillScriptCompiler.Observation(it.packageAfter, it.satisfiedExpect)
            })
        }
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), listOf(
            PhoneTaskTrace.Step(PhoneTaskTrace.Action.TYPE, PhoneScreen.MAIN, PhoneTaskTrace.Role.INPUT,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true)),
            ended = true, eligible = true, gap = null)
        if (legacy) return PhoneSkillScriptCompiler.compile(trace, runs)
        val prepared = runs.fold(emptyList<PhoneSkillScriptCompiler.PreparedRun>()) { previous, run ->
            PhoneSkillScriptCompiler.appendPrepared(previous, PhoneSkillScriptCompiler.prepareRun(run.plan, run.result))
        }
        val retained = Json.write(prepared.map {
            mapOf("result" to it.record.result.toJson(), "script" to it.record.script?.toMap())
        })
        assertFalse(retained.contains(value))
        if (prepared.any { it.record.rejection != null }) {
            assertTrue(prepared.all { it.record.script == null && it.inputs.isEmpty() })
        }
        return PhoneSkillScriptCompiler.compilePrepared(trace, prepared.map { it.record })
    }

    private fun rejected(current: RuntimeFrame, condition: PlanCondition, wait: Boolean = false,
        inputFirst: Boolean? = null, legacy: Boolean = false) {
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
            compile(current, condition, wait, inputFirst, legacy))
    }

    private fun retained(current: RuntimeFrame, condition: PlanCondition, legacy: Boolean = false): PlanCondition {
        val result = compile(current, condition, legacy = legacy)
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        val script = (result as PhoneSkillScriptCompiler.Result.Ready).script
        assertFalse(Json.write(script.toMap()).contains(value))
        val plan = script.bind(script.parameters.associate { it.name to value })
        val projected = checkNotNull(plan.steps.single { it.action == PlanAction.Read }.expect)
        assertEquals("A retained condition must still be supported by its original frame and inputs", ConditionCheck.Met,
            RuntimeConditions.check(projected, current, null))
        return projected
    }

    private fun rejectsExistsThatWouldAcceptAnUnrelatedLaterControl(wait: Boolean, legacy: Boolean) {
        for (viewId in listOf(null, "example:id/result")) {
            val current = frame(button("Result $value", 10, 100, viewId = viewId))
            val later = frame(button("Continue", 10, 100, viewId = viewId))
            val target = PlanSelector.Literal(text = "Result $value", viewId = viewId, role = "button", index = 0)
            val original = PlanCondition.Exists(target)
            val weakened = PlanCondition.Exists(target.copy(text = null, index = null))
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(original, current, null))
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(original, later, null))
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(weakened, later, null))
            for (inputFirst in listOf<Boolean?>(null, true, false))
                rejected(current, original, wait = wait, inputFirst = inputFirst, legacy = legacy)
        }
    }

    @Test fun preparedExpectExistsCannotAcceptAnUnrelatedLaterControl() {
        rejectsExistsThatWouldAcceptAnUnrelatedLaterControl(wait = false, legacy = false)
    }

    @Test fun preparedUntilExistsCannotAcceptAnUnrelatedLaterControl() {
        rejectsExistsThatWouldAcceptAnUnrelatedLaterControl(wait = true, legacy = false)
    }

    @Test fun legacyExpectExistsCannotAcceptAnUnrelatedLaterControl() {
        rejectsExistsThatWouldAcceptAnUnrelatedLaterControl(wait = false, legacy = true)
    }

    @Test fun legacyUntilExistsCannotAcceptAnUnrelatedLaterControl() {
        rejectsExistsThatWouldAcceptAnUnrelatedLaterControl(wait = true, legacy = true)
    }

    @Test fun goneCannotDropAnyLiteralAttributeIncludingInsideAllOrAny() {
        val current = frame(button("Continue", 10, 100))
        val selectors = listOf(
            PlanSelector.Literal(text = "Missing $value", role = "button"),
            PlanSelector.Literal(desc = "Missing $value", role = "button"),
            PlanSelector.Literal(viewId = "example:id/$value", role = "button"))
        val missing = PlanCondition.Exists(PlanSelector.Literal(text = "Never present", role = "button"))
        for (selector in selectors) {
            val gone = PlanCondition.Gone(selector)
            for (condition in listOf(gone, PlanCondition.AllOf(listOf(app, gone)), PlanCondition.AnyOf(listOf(missing, gone)))) {
                rejected(current, condition)
            }
        }
    }

    @Test fun successfulWaitCannotWeakenItsUntilCondition() {
        val current = frame(button("Continue", 10, 100))
        rejected(current, PlanCondition.Gone(PlanSelector.Literal(text = "Missing $value", role = "button")), wait = true)
    }

    @Test fun textEqualsCannotDiscardItsUniqueTargetPredicate() {
        val current = frame(button("Done", 10, 100, "Status $value"), button("Done", 11, 300, "Public status"))
        val selector = PlanSelector.Literal(text = "Done", desc = "Status $value", role = "button", index = 0)
        rejected(current, PlanCondition.TextEquals(selector, "Done"))
    }

    @Test fun existsCannotWeakenAnyLevelOfItsUniqueScope() {
        for (nested in listOf(false, true)) {
            fun children(ref: Int, y: Int): List<UiNode> = if (nested)
                listOf(group("Panel", ref, y, listOf(button("Open", ref + 1, y + 80))))
                else listOf(button("Open", ref + 1, y + 80))
            val current = frame(group("Group $value", 10, 50, children(11, 100)),
                group("Other group", 20, 750, children(21, 800)))
            val outer = PlanSelector.Literal(text = "Group $value", role = "item", index = 0)
            val scope = if (nested) PlanSelector.Literal(text = "Panel", role = "item", within = outer, index = 0) else outer
            rejected(current, PlanCondition.Exists(PlanSelector.Literal(text = "Open", role = "button", within = scope)))
        }
    }

    @Test fun existsCannotDropLocalAttributesEvenWithAnUnchangedScope() {
        val current = frame(group("Public group", 10, 50, listOf(
            button("Result $value", 11, 150, "Status $value", "example:id/$value"), button("Continue", 12, 300))))
        val scope = PlanSelector.Literal(text = "Public group", role = "item", index = 0)
        val selectors = listOf(
            PlanSelector.Literal(text = "Result $value", role = "button", index = 0),
            PlanSelector.Literal(desc = "Status $value", role = "button", index = 0),
            PlanSelector.Literal(viewId = "example:id/$value", role = "button", index = 0))
        val missing = PlanCondition.Exists(PlanSelector.Literal(text = "Never present", role = "button"))
        for (parent in listOf(null, scope)) for (selector in selectors) {
            val exists = PlanCondition.Exists(selector.copy(within = parent))
            for (condition in listOf(exists, PlanCondition.AllOf(listOf(app, exists)), PlanCondition.AnyOf(listOf(missing, exists))))
                for (legacy in listOf(false, true)) rejected(current, condition, legacy = legacy)
        }
    }

    @Test fun unchangedAndExactConditionsKeepTheirOrdinalsAndWitnesses() {
        val current = frame(button(value, 10, 100), button(value, 11, 300),
            button("Done", 12, 500), button("Done", 13, 700))
        val conditions = listOf(
            PlanCondition.Exists(PlanSelector.Literal(text = value, role = "button", index = 1)),
            PlanCondition.Exists(PlanSelector.Literal(text = "Done", role = "button", index = 1)),
            PlanCondition.Gone(PlanSelector.Literal(text = "Missing", role = "button", index = 0)),
            PlanCondition.Gone(PlanSelector.Literal(text = value, role = "button", index = 2)),
            PlanCondition.TextEquals(PlanSelector.Literal(text = value, role = "button", index = 1), value),
            PlanCondition.TextEquals(PlanSelector.Literal(text = "Done", role = "button", index = 1), "Done"))
        for (condition in conditions) assertEquals(condition, retained(current, condition))
    }

    @Test fun taskWideRescanRejectsUnprovedConditionsInBothTimeDirections() {
        val current = frame(button("Continue", 10, 100))
        val condition = PlanCondition.Gone(PlanSelector.Literal(text = "Missing $value", role = "button"))
        for (inputFirst in listOf(true, false)) rejected(current, condition, inputFirst = inputFirst)
    }

    @Test fun legacyCompilerRejectsTheSameUnprovedConditions() {
        val public = frame(button("Continue", 10, 100))
        val gone = PlanCondition.Gone(PlanSelector.Literal(text = "Missing $value", role = "button"))
        rejected(public, gone, legacy = true)
        rejected(public, gone, wait = true, legacy = true)
        val valued = frame(button("Done", 10, 100, "Status $value"), button("Done", 11, 300, "Public status"))
        rejected(valued, PlanCondition.TextEquals(PlanSelector.Literal(text = "Done", desc = "Status $value",
            role = "button", index = 0), "Done"), legacy = true)
        val scoped = frame(group("Group $value", 10, 50, listOf(button("Open", 11, 150))),
            group("Other group", 20, 750, listOf(button("Open", 21, 850))))
        rejected(scoped, PlanCondition.Exists(PlanSelector.Literal(text = "Open", role = "button",
            within = PlanSelector.Literal(text = "Group $value", role = "item", index = 0))), legacy = true)
    }

    @Test fun legacyCompilerRejectsReducedExistsAndKeepsExactConditions() {
        val current = frame(button("Result $value", 10, 100), button(value, 11, 300), button("Continue", 12, 500))
        val positive = PlanCondition.Exists(PlanSelector.Literal(text = "Result $value", role = "button", index = 0))
        rejected(current, positive, legacy = true)
        for (condition in listOf(
            PlanCondition.Exists(PlanSelector.Literal(text = value, role = "button", index = 0)),
            PlanCondition.Exists(PlanSelector.Literal(text = "Continue", role = "button", index = 0)),
            PlanCondition.Gone(PlanSelector.Literal(text = value, role = "button", index = 1)),
            PlanCondition.TextEquals(PlanSelector.Literal(text = value, role = "button", index = 0), value))) {
            assertEquals(condition, retained(current, condition, legacy = true))
        }
    }

    @Test fun emptyConditionSelectorsKeepTheExistingRejectionReason() {
        val current = frame(button("Result $value", 10, 100))
        val conditions = listOf(
            PlanCondition.Exists(PlanSelector.Literal(text = "Result $value")),
            PlanCondition.Gone(PlanSelector.Literal(text = "Missing $value")))
        for (condition in conditions) assertEquals(
            PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR), compile(current, condition))
    }
}
