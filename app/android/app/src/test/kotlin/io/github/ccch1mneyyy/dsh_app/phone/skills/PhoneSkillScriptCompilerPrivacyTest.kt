package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillScriptCompilerPrivacyTest {
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val observed = PlanCondition.App("example.app")
    private val frame = Box(0, 0, 400, 900)

    private fun compile(run: PhoneSkillScriptCompiler.Run): PhoneSkillScriptCompiler.Result {
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), run.plan.steps.map { step ->
            PhoneTaskTrace.Step(if (step.action is PlanAction.Type) PhoneTaskTrace.Action.TYPE else PhoneTaskTrace.Action.TAP,
                PhoneScreen.MAIN, if (step.action is PlanAction.Type) PhoneTaskTrace.Role.INPUT else PhoneTaskTrace.Role.BUTTON,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true)
        }, ended = true, eligible = true, gap = null)
        return PhoneSkillScriptCompiler.compile(trace, listOf(run))
    }

    private fun ready(run: PhoneSkillScriptCompiler.Run): PhoneSkillScript {
        val result = compile(run)
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    private fun typed(value: String, target: PlanSelector.Literal = input, expect: PlanCondition = observed,
        label: String = "Query"): PhoneSkillScriptCompiler.Run {
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(mapOf("do" to "type", "text" to value, "on" to target.toJson()))))
        return PhoneSkillScriptCompiler.Run(plan,
            PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, "type", target, textParameter = label))),
            mapOf(1 to PhoneSkillScriptCompiler.Observation(observedExpect = expect)))
    }

    private fun followedByTap(value: String, target: PlanSelector.Literal): PhoneSkillScriptCompiler.Run {
        val first = typed(value)
        val tap = PhonePlanParser.parse(mapOf("steps" to listOf(mapOf("do" to "tap", "on" to target.toJson()))))
        return first.copy(plan = PhonePlan(first.plan.steps + tap.steps),
            result = first.result.copy(steps = first.result.steps + PlanStepResult(2, "tap", target)),
            observations = first.observations + (2 to PhoneSkillScriptCompiler.Observation(observedExpect = observed)))
    }

    private fun button(text: String, y: Int, ref: Int) = UiNode(ref = ref, className = "android.widget.Button",
        text = text, clickable = true, bounds = Box(20, y, 300, y + 30))

    private fun row(text: String, y: Int, ref: Int, labels: List<String>) = UiNode(ref = ref, text = text,
        clickable = true, bounds = Box(0, y, 400, y + 180),
        children = labels.mapIndexed { index, label -> button(label, y + 45 + index * 40, ref + index + 1) })

    private fun screen(vararg children: UiNode) = ScreenFormat.format(ScreenInput("s1", "Example", "example.app",
        frame.width, frame.height, false, listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame,
            UiNode(bounds = frame, children = children.toList())))))

    private fun target(screen: FormattedScreen, ref: Int): SelectorResolution.Found {
        val element = screen.elements.single { it.ref == ref }
        return PhoneSelector.resolve(PlanSelector.Id("s1", element.id), screen, "s1") as SelectorResolution.Found
    }

    private fun compiledTap(value: String, resolved: PlanSelector.Literal): PlanSelector.Literal {
        val script = ready(followedByTap(value, resolved))
        val plan = script.bind(mapOf(script.parameters.single().name to value))
        return (plan.steps.last().action as PlanAction.Tap).on as PlanSelector.Literal
    }

    @Test fun caseVariantTextEqualsDoesNotPersistOrPretendToEqualTheTypedValue() {
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
            compile(typed("alice@example.test", expect = PlanCondition.TextEquals(input, "ALICE@EXAMPLE.TEST"))))
    }

    @Test fun caseVariantLiteralAttributesAreRemovedIncludingWithin() {
        val echoed = "ALICE@EXAMPLE.TEST"
        val target = input.copy(text = echoed, desc = "Account $echoed", viewId = "example:id/$echoed",
            within = PlanSelector.Literal(text = "Scope $echoed", role = "list"))
        val script = ready(typed("alice@example.test", target))
        assertFalse(Json.write(script.toMap()).contains(echoed))
        assertEquals(mapOf("role" to "input", "in" to mapOf("role" to "list")), script.steps.single()["on"])
    }

    @Test fun caseVariantParameterLabelUsesAGenericName() {
        val echoed = "ALICE@EXAMPLE.TEST"
        val script = ready(typed("alice@example.test", label = "Account $echoed"))
        assertEquals(listOf(PhoneSkillScript.Parameter("input_1", "input_1")), script.parameters)
        assertFalse(Json.write(script.toMap()).contains(echoed))
    }

    @Test fun removingAPrivateAttributeCannotRetargetTheOriginalIndex() {
        val value = "private-query-417"
        val screen = screen(button("Unrelated", 100, 11), button("Results for $value", 200, 22),
            button("Results for $value", 300, 33))
        val original = target(screen, 33)
        assertEquals(1, original.resolved.index)
        val compiled = compiledTap(value, original.resolved)
        val replay = PhoneSelector.resolve(compiled, screen)
        assertTrue("A reduced selector must stop as ambiguous, not select ${(replay as? SelectorResolution.Found)?.element?.ref}",
            replay is SelectorResolution.Ambiguous)
        assertNull(compiled.index)
    }

    @Test fun removingAPrivateScopeCannotRetargetItsIndexOrTheOuterIndex() {
        val value = "private-query-417"
        val labels = listOf("Open", "Open")
        val screen = screen(row("Unrelated group", 50, 10, labels), row("Group $value", 300, 20, labels),
            row("Group $value", 550, 30, labels))
        val original = target(screen, 32)
        assertEquals(1, original.resolved.index)
        assertEquals(1, (original.resolved.within as PlanSelector.Literal).index)
        val compiled = compiledTap(value, original.resolved)
        val replay = PhoneSelector.resolve(compiled, screen)
        assertTrue("A reduced scope must stop, not select ${(replay as? SelectorResolution.Found)?.element?.ref}",
            replay is SelectorResolution.Ambiguous && replay.scope)
        assertNull(compiled.index)
        assertNull((compiled.within as PlanSelector.Literal).index)
    }

    @Test fun anUnchangedLiteralKeepsItsIndexAndTarget() {
        val screen = screen(button("Open", 100, 11), button("Open", 200, 22))
        val original = target(screen, 22)
        val compiled = compiledTap("private-query-417", original.resolved)
        assertEquals(original.resolved.index, compiled.index)
        assertEquals(22, (PhoneSelector.resolve(compiled, screen) as SelectorResolution.Found).element.ref)
    }

    @Test fun anExactParameterReferenceKeepsItsIndexAndOriginalMatches() {
        val value = "private-query-417"
        val screen = screen(button("Unrelated", 100, 11), button(value, 200, 22), button(value, 300, 33))
        val original = target(screen, 33)
        val compiled = compiledTap(value, original.resolved)
        assertEquals(1, compiled.index)
        assertEquals(33, (PhoneSelector.resolve(compiled, screen) as SelectorResolution.Found).element.ref)
    }

    @Test fun reducingAChildDoesNotDiscardAnUnchangedAncestorIndex() {
        val value = "private-query-417"
        val labels = listOf("Unrelated", "Result $value", "Result $value")
        val screen = screen(row("Group", 50, 10, labels), row("Group", 350, 20, labels))
        val original = target(screen, 23)
        val compiled = compiledTap(value, original.resolved)
        assertNull(compiled.index)
        assertEquals(1, (compiled.within as PlanSelector.Literal).index)
        val replay = PhoneSelector.resolve(compiled, screen)
        assertTrue(replay is SelectorResolution.Ambiguous && !replay.scope)
    }
}
