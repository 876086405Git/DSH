package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import org.junit.Assert.*
import org.junit.Test

/** Real copied nodes and formatter; no platform object or alternate selector implementation. */
class PartialConditionsTest {
    private val screen = Box(0, 0, 400, 800)
    private val status = Box(20, 20, 380, 70)

    private fun text(value: String, bounds: Box = status) = UiNode(
        className = "android.widget.TextView", text = value, bounds = bounds)

    private fun frame(vararg nodes: UiNode, complete: Boolean = false,
                      packageName: String = "sample.app", window: Int = 7,
                      budget: Int = 3000): RuntimeFrame {
        val windows = listOf(UiWindow(window, WindowKind.APP, packageName, null, screen,
            UiNode(className = "android.widget.FrameLayout", bounds = screen, children = nodes.toList())))
        val formatted = ScreenFormat.format(ScreenInput("s1", "Sample", packageName,
            400, 800, false, windows, charBudget = budget))
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Sample", packageName),
            formatted, ScreenFormat.observationKeys(windows), complete)
    }

    private fun changed(before: RuntimeFrame, current: RuntimeFrame) =
        RuntimeConditions.check(PlanCondition.Changed, current, before)

    @Test fun aReadStatusValueCanChangeWhileAnUnrelatedBranchIsPartial() {
        val incomplete = UiNode(bounds = Box(0, 200, 400, 800), rawChildCount = 2,
            children = listOf(text("prefix", Box(20, 200, 380, 250))))
        val before = frame(text("Loading"), incomplete)
        val current = frame(text("Ready"), incomplete)
        assertFalse(before.complete)
        assertFalse(current.complete)
        assertEquals(ConditionCheck.Met, changed(before, current))
    }

    @Test fun aDirectInputValueCanChangeOnPartialFrames() {
        fun input(value: String) = UiNode(className = "android.widget.EditText", editable = true,
            hint = "Search", text = value, bounds = status)
        val before = frame(input("old"))
        val current = frame(input("new"))
        assertEquals("old", before.formatted.elements.single().value)
        assertEquals("new", current.formatted.elements.single().value)
        assertEquals(ConditionCheck.Met, changed(before, current))
    }

    @Test fun aDirectCheckedValueCanChangeOnPartialFrames() {
        fun check(checked: Boolean) = UiNode(className = "android.widget.CheckBox", text = "Enable",
            checkable = true, checked = checked, clickable = true, bounds = status)
        assertEquals(ConditionCheck.Met, changed(frame(check(false)), frame(check(true))))
    }

    @Test fun aShorterCapturedPrefixDoesNotProveContentChanged() {
        val shared = text("same")
        val tail = text("unread later", Box(20, 200, 380, 250))
        assertEquals(ConditionCheck.Pending, changed(frame(shared, tail), frame(shared)))
    }

    @Test fun anAggregatedLabelLosingAnUnreadChildIsNotAChangedValue() {
        val first = text("A", Box(20, 20, 100, 70))
        val second = text("B", Box(100, 20, 200, 70))
        fun row(children: List<UiNode>) = UiNode(className = "android.widget.FrameLayout",
            clickable = true, bounds = status, rawChildCount = 2, children = children)
        val before = frame(row(listOf(first, second)))
        val current = frame(row(listOf(first)))
        assertNotEquals(before.formatted.elements.single().label, current.formatted.elements.single().label)
        assertEquals(ConditionCheck.Pending, changed(before, current))
    }

    @Test fun CompletenessAndPageBudgetChangesAreNotElementValueChanges() {
        val nodes = arrayOf(text("same"), text("a long omitted tail ".repeat(5), Box(20, 200, 380, 250)))
        val before = frame(*nodes, complete = true)
        val current = frame(*nodes, budget = 180)
        assertTrue(current.formatted.hidden > 0)
        assertEquals(ConditionCheck.Pending, changed(before, current))
    }

    @Test fun overlappingDuplicateRegionsDoNotInventAComparablePair() {
        val before = frame(text("A"), text("B"))
        val current = frame(text("A"), text("C"))
        assertEquals(ConditionCheck.Pending, changed(before, current))
    }

    @Test fun unrelatedNativeWindowsOrPackagesAreNotComparablePartialValues() {
        val before = frame(text("Loading"))
        assertEquals(ConditionCheck.Pending, changed(before, frame(text("Ready"), window = 8)))
        assertEquals(ConditionCheck.Pending, changed(before, frame(text("Ready"), packageName = "other.app")))
    }
}
