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
    private fun frame(vararg children: UiNode, own: String? = null, checkable: Boolean = false): RuntimeFrame {
        val slots = SubtreeRead(children.size + 1).apply { children.forEach { child(it.subtreeReadComplete) } }
        val copied = UiNode(className = "Row", clickable = true, checkable = checkable, text = own, bounds = row,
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

    @Test fun aCheckableRowObservesAnAbsorbedCheckboxLabelOnlyWhenItContributes() {
        fun check(label: String, checked: Boolean = false) = UiNode(className = "CheckBox", checkable = true, text = label, checked = checked,
            bounds = first, subtreeReadComplete = true)
        val before = frame(check("Alpha"), checkable = true)
        val after = frame(check("Beta"), checkable = true)
        assertEquals("Alpha", before.formatted.elements.single().label)
        assertEquals("Beta", after.formatted.elements.single().label)
        assertEquals(ConditionCheck.Met, changed(before, after))
        fun hinted(label: String) = frame(UiNode(className = "CheckBox", checkable = true, hint = label,
            bounds = first, subtreeReadComplete = true), checkable = true)
        assertEquals(ConditionCheck.Met, changed(hinted("Alpha"), hinted("Beta")))
        val checked = frame(check("Alpha", checked = true), checkable = true)
        assertEquals(before.snapshot.text, checked.snapshot.text)
        assertEquals(ConditionCheck.Pending, changed(before, checked))
        assertEquals(ConditionCheck.Pending, changed(frame(check("Alpha"), own = "Parent", checkable = true),
            frame(check("Beta"), own = "Parent", checkable = true)))
    }

    @Test fun anAbsorbedCheckObservesThePublicDescriptionOrHintThatNamesIt() {
        fun check(description: String? = null, hint: String? = null) =
            frame(UiNode(className = "CheckBox", checkable = true, desc = description, hint = hint,
                bounds = first, subtreeReadComplete = true), checkable = true)

        val show = check(description = "Show password")
        val hide = check(description = "Hide password")
        assertEquals("Show password", show.formatted.elements.single().label)
        assertEquals("Hide password", hide.formatted.elements.single().label)
        assertEquals(ConditionCheck.Met, changed(show, hide))
        assertEquals(ConditionCheck.Met, changed(check(hint = "显示验证码"), check(hint = "隐藏验证码")))
    }

    @Test fun unusedInputKeywordsDoNotChangeAnAbsorbedChecksDisplayedText() {
        fun check(description: String, password: Boolean = false) =
            frame(UiNode(className = "CheckBox", checkable = true, text = "Details", desc = description,
                password = password, bounds = first, subtreeReadComplete = true), checkable = true)

        val before = check("Preview")
        val after = check("Show password")
        assertEquals(before.snapshot.text, after.snapshot.text)
        assertEquals(ConditionCheck.Pending, changed(before, after))
        assertEquals(ConditionCheck.Pending, changed(after, before))
        // Password-marked text in one observation is insufficient for a comparison.
        assertEquals(ConditionCheck.Pending, changed(check("Preview", password = true), before))
    }

    @Test fun absorbedLabelObservationsKeepSecretInputContentsOutOfChanged() {
        fun input(value: String, password: Boolean, hint: String) = frame(
            UiNode(className = "EditText", editable = true, password = password, text = value, hint = hint,
                bounds = second, subtreeReadComplete = true), checkable = true)

        for ((password, hint) in listOf(true to "Account", false to "Verification code")) {
            val before = input("fake-input-A", password, hint)
            val after = input("fake-input-B", password, hint)
            assertFalse(before.snapshot.text.contains("fake-input-A"))
            assertFalse(after.snapshot.text.contains("fake-input-B"))
            assertEquals(ConditionCheck.Pending, changed(before, after))
        }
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
