package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillPreparedSelectorTest {
    private val value = "private-query-417"
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val observed = PlanCondition.App("example.app")
    private val frame = Box(0, 0, 400, 900)

    private fun compile(target: PlanSelector.Literal, expect: PlanCondition = observed): PhoneSkillScriptCompiler.Result {
        val calls = listOf(
            mapOf("do" to "type", "text" to value, "on" to input.toJson()) to input,
            mapOf("do" to "tap", "on" to target.toJson()) to target,
        )
        var records = emptyList<PhoneSkillScriptCompiler.PreparedRun>()
        for ((index, call) in calls.withIndex()) {
            val plan = PhonePlanParser.parse(mapOf("steps" to listOf(call.first)))
            val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1,
                plan.steps.single().action.name, call.second, if (index == 0) "text_1" else null,
                packageAfter = "example.app", satisfiedExpect = if (index == 0) observed else expect)))
            records = PhoneSkillScriptCompiler.appendPrepared(records, PhoneSkillScriptCompiler.prepareRun(plan, result))
        }
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), listOf(
            PhoneTaskTrace.Step(PhoneTaskTrace.Action.TYPE, PhoneScreen.MAIN, PhoneTaskTrace.Role.INPUT,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true),
            PhoneTaskTrace.Step(PhoneTaskTrace.Action.TAP, PhoneScreen.MAIN, PhoneTaskTrace.Role.BUTTON,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true),
        ), ended = true, eligible = true, gap = null)
        return PhoneSkillScriptCompiler.compilePrepared(trace, records.map { it.record })
    }

    private fun ready(target: PlanSelector.Literal, expect: PlanCondition = observed): PhoneSkillScript {
        val result = compile(target, expect)
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    private fun compiledTap(target: PlanSelector.Literal): PlanSelector.Literal {
        val script = ready(target)
        return (script.bind(mapOf(script.parameters.single().name to value)).steps.last().action as PlanAction.Tap)
            .on as PlanSelector.Literal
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

    @Test fun removingAPrivateAttributeCannotRetargetTheOriginalIndex() {
        val screen = screen(button("Unrelated", 100, 11), button("Result $value", 200, 22),
            button("Result $value", 300, 33))
        val original = target(screen, 33)
        assertEquals(1, original.resolved.index)
        val compiled = compiledTap(original.resolved)
        assertNull(compiled.index)
        val replay = PhoneSelector.resolve(compiled, screen)
        assertTrue("A reduced selector must be ambiguous, not select ${(replay as? SelectorResolution.Found)?.element?.ref}",
            replay is SelectorResolution.Ambiguous && !replay.scope)
    }

    @Test fun removingAPrivateScopeClearsItsIndexAndTheDependentOuterIndex() {
        val labels = listOf("Open", "Open")
        val screen = screen(row("Unrelated group", 50, 10, labels), row("Group $value", 300, 20, labels),
            row("Group $value", 550, 30, labels))
        val original = target(screen, 32)
        assertEquals(1, original.resolved.index)
        assertEquals(1, (original.resolved.within as PlanSelector.Literal).index)
        val compiled = compiledTap(original.resolved)
        assertNull(compiled.index)
        assertNull((compiled.within as PlanSelector.Literal).index)
        val replay = PhoneSelector.resolve(compiled, screen)
        assertTrue("A reduced scope must be ambiguous, not select ${(replay as? SelectorResolution.Found)?.element?.ref}",
            replay is SelectorResolution.Ambiguous && replay.scope)
    }

    @Test fun anUnchangedLiteralKeepsItsIndexAndTarget() {
        val screen = screen(button("Open", 100, 11), button("Open", 200, 22))
        val original = target(screen, 22)
        val compiled = compiledTap(original.resolved)
        assertEquals(original.resolved.index, compiled.index)
        assertEquals(22, (PhoneSelector.resolve(compiled, screen) as SelectorResolution.Found).element.ref)
    }

    @Test fun anExactParameterReferenceKeepsItsIndexAndOriginalMatches() {
        val screen = screen(button("Unrelated", 100, 11), button(value, 200, 22), button(value, 300, 33))
        val original = target(screen, 33)
        val compiled = compiledTap(original.resolved)
        assertEquals(1, compiled.index)
        assertEquals(33, (PhoneSelector.resolve(compiled, screen) as SelectorResolution.Found).element.ref)
    }

    @Test fun reducingAChildKeepsAnUnchangedAncestorIndex() {
        val labels = listOf("Unrelated", "Result $value", "Result $value")
        val screen = screen(row("Group", 50, 10, labels), row("Group", 350, 20, labels))
        val original = target(screen, 23)
        val compiled = compiledTap(original.resolved)
        assertNull(compiled.index)
        assertEquals(1, (compiled.within as PlanSelector.Literal).index)
        val replay = PhoneSelector.resolve(compiled, screen)
        assertTrue(replay is SelectorResolution.Ambiguous && !replay.scope)
    }

    @Test fun allLiteralAttributesAreRemovedInLocatorsAndNestedObservedConditions() {
        val contaminated = PlanSelector.Literal(text = "Result $value", desc = "Description $value",
            viewId = "example:id/$value", role = "button", index = 1,
            within = PlanSelector.Literal(text = "Group $value", desc = "Scope $value",
                viewId = "example:id/scope_$value", role = "list", index = 1))
        val expect = PlanCondition.AllOf(listOf(PlanCondition.Exists(contaminated), PlanCondition.AnyOf(listOf(
            PlanCondition.Gone(contaminated), PlanCondition.TextEquals(contaminated, "Done")))))
        val script = ready(contaminated, expect)
        assertFalse(Json.write(script.toMap()).contains(value))
        val step = script.bind(mapOf(script.parameters.single().name to "replacement")).steps.last()
        val cleaned = PlanSelector.Literal(role = "button", within = PlanSelector.Literal(role = "list"))
        assertEquals(cleaned, (step.action as PlanAction.Tap).on)
        assertEquals(PlanCondition.AllOf(listOf(PlanCondition.Exists(cleaned), PlanCondition.AnyOf(listOf(
            PlanCondition.Gone(cleaned), PlanCondition.TextEquals(cleaned, "Done"))))), step.expect)
    }

    @Test fun anEmptySelectorOrScopeRejectsWithoutDroppingTheScope() {
        val empty = PlanSelector.Literal(text = "Result $value", index = 1)
        for (target in listOf(empty, PlanSelector.Literal(role = "button", within = empty))) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR),
                compile(target))
        }
    }

    @Test fun aPartialTextEqualsValueStillRejectsTheCandidate() {
        val target = PlanSelector.Literal(role = "button")
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
            compile(target, PlanCondition.TextEquals(input, "Result $value")))
    }
}
