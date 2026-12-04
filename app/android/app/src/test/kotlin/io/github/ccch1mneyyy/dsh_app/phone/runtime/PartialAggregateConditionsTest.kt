package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import org.junit.Assert.*
import org.junit.Test

class PartialAggregateConditionsTest {
    private val screen = Box(0, 0, 400, 800)
    private val row = Box(0, 0, 400, 150)
    private val first = Box(20, 20, 180, 70)
    private val second = Box(200, 20, 380, 70)
    private fun text(value: String, bounds: Box = first) = UiNode(className = "Text", text = value,
        bounds = bounds, subtreeReadComplete = SubtreeRead(0).complete)
    private fun frame(vararg children: UiNode, own: String? = null): RuntimeFrame {
        val slots = SubtreeRead(children.size + 1).apply { children.forEach { child(it.subtreeReadComplete) } }
        val copied = UiNode(className = "Row", clickable = true, text = own, bounds = row,
            rawChildCount = children.size + 1, children = children.toList(), subtreeReadComplete = slots.complete)
        val windows = listOf(UiWindow(7, WindowKind.APP, "example.app", null, screen, copied))
        val formatted = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false, windows))
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Example", "example.app"), formatted,
            ScreenFormat.observationKeys(windows), complete = false)
    }
    private fun changed(before: RuntimeFrame, after: RuntimeFrame) = RuntimeConditions.check(PlanCondition.Changed, after, before)

    @Test fun aReadTextContributingToAnIncompleteAggregateCanReallyChange() {
        val before = frame(text("A"))
        val after = frame(text("C"))
        assertEquals("A", before.formatted.elements.single().label)
        assertEquals("C", after.formatted.elements.single().label)
        assertEquals(ConditionCheck.Met, changed(before, after))
    }

    @Test fun anActuallyReadAbsorbedCheckCanChangeWithoutACompleteRow() {
        fun check(checked: Boolean) = UiNode(className = "CheckBox", checkable = true, checked = checked,
            bounds = second, subtreeReadComplete = SubtreeRead(0).complete)
        val before = frame(check(false), own = "Enable")
        val after = frame(check(true), own = "Enable")
        assertNotEquals(before.snapshot.text, after.snapshot.text)
        assertEquals(ConditionCheck.Met, changed(before, after))
    }

    @Test fun aReadTextInsideAnAbsorbedCheckCanChangeWithoutACompleteRow() {
        fun check(value: String) = UiNode(className = "CheckBox", checkable = true,
            bounds = first, rawChildCount = 1, children = listOf(text(value)),
            subtreeReadComplete = SubtreeRead(1).apply { child(true) }.complete)
        val before = frame(check("A"))
        val after = frame(check("C"))
        assertEquals("A", before.formatted.elements.single().label)
        assertEquals("C", after.formatted.elements.single().label)
        assertEquals(ConditionCheck.Met, changed(before, after))
    }

    @Test fun losingAnUnreadContributorDoesNotChangeTheValuesThatWereRead() {
        assertEquals(ConditionCheck.Pending, changed(frame(text("A"), text("B", second)), frame(text("A"))))
    }

    @Test fun losingAnUnreadAbsorbedCheckCannotProveAStateChange() {
        val check = UiNode(className = "CheckBox", checkable = true, checked = true,
            bounds = second, subtreeReadComplete = SubtreeRead(0).complete)
        assertEquals(ConditionCheck.Pending, changed(frame(check, own = "Enable"), frame(own = "Enable")))
    }
}
