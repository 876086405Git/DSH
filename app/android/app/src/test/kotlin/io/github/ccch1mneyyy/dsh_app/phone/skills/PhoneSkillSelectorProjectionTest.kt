package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillSelectorProjectionTest {
    private val value = "orchard path ".repeat(30).trim()
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val area = Box(0, 0, 400, 900)

    private fun button(text: String, ref: Int, y: Int) = UiNode(ref = ref,
        className = "android.widget.Button", text = text, desc = "Execute", viewId = "example:id/open",
        clickable = true, bounds = Box(20, y, 300, y + 35))

    private fun group(text: String, ref: Int, y: Int, duplicate: Boolean) = UiNode(ref = ref,
        className = "android.widget.LinearLayout", text = text, viewId = "example:id/group",
        clickable = true, bounds = Box(0, y, 400, y + 200), children =
            listOf(button("Open", ref + 1, y + 50)) + if (duplicate) listOf(button("Open", ref + 2, y + 110)) else emptyList())

    private fun frame(vararg nodes: UiNode): RuntimeFrame {
        val formatted = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", area.width, area.height,
            false, listOf(UiWindow(1, WindowKind.APP, "example.app", null, area,
                UiNode(bounds = area, children = nodes.toList())))))
        assertEquals(0, formatted.hidden)
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Example", "example.app"), formatted,
            formatted.elements.map { it.observationKey }, true)
    }

    private fun compile(target: PlanSelector.Literal, facts: List<Int>, reverse: Boolean,
        direct: Boolean): PhoneSkillScriptCompiler.Result {
        val calls = listOf(
            mapOf("do" to "type", "on" to input.toJson(), "text" to value) to input,
            mapOf("do" to "tap", "on" to target.toJson()) to target,
        ).let { if (reverse) it.reversed() else it }.map { (action, resolved) ->
            val plan = PhonePlanParser.parse(mapOf("steps" to listOf(action + ("expect" to mapOf("app" to "example.app")))))
            val type = plan.steps.single().action is PlanAction.Type
            val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1,
                plan.steps.single().action.name, resolved, textParameter = if (type) "text_1" else null,
                packageAfter = "example.app", satisfiedExpect = PlanCondition.App("example.app"),
                projectionConflicts = if (type) emptyList() else facts)))
            plan to result
        }
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), calls.map { (plan, _) ->
            val type = plan.steps.single().action is PlanAction.Type
            PhoneTaskTrace.Step(if (type) PhoneTaskTrace.Action.TYPE else PhoneTaskTrace.Action.TAP,
                PhoneScreen.MAIN, if (type) PhoneTaskTrace.Role.INPUT else PhoneTaskTrace.Role.BUTTON,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true)
        }, ended = true, eligible = true, gap = null)
        if (direct) return PhoneSkillScriptCompiler.compile(trace, calls.map { (plan, result) ->
            PhoneSkillScriptCompiler.Run(plan, result, mapOf(1 to PhoneSkillScriptCompiler.Observation(
                "example.app", PlanCondition.App("example.app"))))
        })
        var prepared = emptyList<PhoneSkillScriptCompiler.PreparedRun>()
        for ((plan, result) in calls) {
            val next = PhoneSkillScriptCompiler.prepareRun(plan, result)
            if (plan.steps.single().action is PlanAction.Tap) {
                assertEquals(facts, next.record.result.steps.single().projectionConflicts)
                assertFalse(next.record.result.toJson().toString().contains("projectionConflicts"))
            }
            prepared = PhoneSkillScriptCompiler.appendPrepared(prepared, next)
        }
        return PhoneSkillScriptCompiler.compilePrepared(trace, prepared.map { it.record })
    }

    private fun rejected(target: PlanSelector.Literal, facts: List<Int>) {
        for (reverse in listOf(false, true)) for (direct in listOf(false, true)) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION),
                compile(target, facts, reverse, direct))
        }
    }

    @Test fun dispatchConflictSurvivesPreparationUntilALaterInputIsKnown() {
        val before = frame(button(value, 1, 50))
        val target = before.formatted.elements.single { it.ref == 1 }
        val selector = PlanSelector.Literal(text = target.label, viewId = target.viewId, role = "button")
        val fresh = frame(button(value, 1, 50), button("Another result", 2, 150))
        assertTrue(PhoneSelector.resolve(selector, fresh.formatted) is SelectorResolution.Found)
        val facts = PhoneSkillSelectorProjection.observe(selector, target, fresh)
        rejected(selector, facts)
        for (direct in listOf(false, true)) {
            assertTrue(compile(selector, emptyList(), false, direct) is PhoneSkillScriptCompiler.Result.Ready)
            val unique = PhoneSkillSelectorProjection.observe(selector, target, before)
            assertTrue(compile(selector, unique, false, direct) is PhoneSkillScriptCompiler.Result.Ready)
        }
    }

    @Test fun anAmbiguousReducedAncestorCannotBeSavedInEitherTaskOrder() {
        val frame = frame(group(value, 10, 30, false), group("Other group", 20, 350, false))
        val region = frame.formatted.elements.single { it.ref == 10 }
        val selector = PlanSelector.Literal(text = "Open", viewId = "example:id/open", role = "button",
            within = PlanSelector.Literal(text = region.label, viewId = region.viewId))
        val target = (PhoneSelector.resolve(selector, frame.formatted) as SelectorResolution.Found).element
        rejected(selector, PhoneSkillSelectorProjection.observe(selector, target, frame))
    }

    @Test fun aReducedUniqueAncestorStillClearsTheChildIndex() {
        val frame = frame(group(value, 10, 30, true))
        val region = frame.formatted.elements.single { it.ref == 10 }
        val selector = PlanSelector.Literal(text = "Open", desc = "Execute", viewId = "example:id/open", role = "button",
            index = 1, within = PlanSelector.Literal(text = region.label, viewId = region.viewId))
        val target = (PhoneSelector.resolve(selector, frame.formatted) as SelectorResolution.Found).element
        val facts = PhoneSkillSelectorProjection.observe(selector, target, frame)
        assertTrue(facts.first() and (1 shl 7) != 0)
        rejected(selector, facts)
    }

    @Test fun missingIncompleteOrDifferentTargetObservationsStayUnknown() {
        val frame = frame(button(value, 1, 50), button("Other result", 2, 150))
        val target = frame.formatted.elements.single { it.ref == 1 }
        val selector = PlanSelector.Literal(text = target.label, viewId = target.viewId, role = "button")
        assertTrue(PhoneSkillSelectorProjection.observe(selector, target, null).isEmpty())
        assertTrue(PhoneSkillSelectorProjection.observe(selector, target, frame.copy(complete = false)).isEmpty())
        assertTrue(PhoneSkillSelectorProjection.observe(selector,
            frame.formatted.elements.single { it.ref == 2 }, frame).isEmpty())
    }

    @Test fun clippingMarkersInsideAnyAncestorOrEncodedFieldAreObserved() {
        for (marker in listOf("…", "%e2%80%a6")) {
            val parent = PlanSelector.Literal(desc = "prefix ${marker} suffix", viewId = "example:id/group")
            assertTrue(PhoneSkillSelectorProjection.mayBeClipped(input.copy(within = parent)))
        }
        assertFalse(PhoneSkillSelectorProjection.mayBeClipped(input))
    }
}
