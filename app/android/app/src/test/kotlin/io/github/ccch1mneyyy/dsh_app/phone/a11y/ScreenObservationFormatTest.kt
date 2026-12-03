package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.*
import org.junit.Test

class ScreenObservationFormatTest {
    private val frame = Box(0, 0, 400, 800)

    private fun windows(text: String, focused: Boolean = false, password: Boolean = false, hint: String = "Search"): List<UiWindow> {
        val input = UiNode(className = "android.widget.EditText", hint = hint, text = text, focused = focused,
            editable = true, password = password, bounds = Box(0, 100, 400, 150))
        val buttons = (1..3).map { i -> UiNode(className = "android.widget.Button", text = "Button $i", clickable = true,
            bounds = Box(0, 200 + i * 60, 400, 250 + i * 60)) }
        return listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, UiNode(bounds = frame, children = listOf(input) + buttons)))
    }

    private fun format(windows: List<UiWindow>, id: String, keyboard: Boolean? = false) =
        ScreenFormat.format(ScreenInput(id, "Example", "example.app", 400, 800, keyboard, windows))

    @Test fun inputTextChangesTheObservationButNotTheTargetIdentity() {
        val beforeWindows = windows("old value")
        val afterWindows = windows("new value")
        val before = format(beforeWindows, "s1")
        val after = format(afterWindows, "s2")
        assertEquals(before.elements.first().fingerprint, after.elements.first().fingerprint)
        assertNotEquals(before.elements.first().observationKey, after.elements.first().observationKey)
        assertNotEquals(ScreenFormat.observationKeys(beforeWindows), ScreenFormat.observationKeys(afterWindows))
        val text = ScreenDigest.text("s1", before, "s2", after)
        assertTrue(text, text.contains("new value"))
        assertFalse(text, text.contains("（与 s1 相同，编号不变）"))
        assertFalse(text, text.contains("Button 1"))
    }

    @Test fun focusAndInputTextPastTheDisplayCapAreStillObservationChanges() {
        val text = "a".repeat(80)
        val before = format(windows(text), "s1")
        val after = format(windows(text + "b", focused = true), "s2")
        assertEquals(before.elements.first().fingerprint, after.elements.first().fingerprint)
        assertNotEquals(before.elements.first().observationKey, after.elements.first().observationKey)
        assertTrue(ScreenDigest.text("s1", before, "s2", after).contains("已聚焦"))
        val contentOnly = format(windows(text + "b"), "s2")
        assertNotEquals(before.elements.first().observationKey, contentOnly.elements.first().observationKey)
    }

    @Test fun aSelectedStateCannotBeHiddenByASeparatorInTheDescription() {
        assertStateDescriptionTransition(false, "已选|忙", true, "忙")
    }

    @Test fun clearingSelectedStateCannotBeHiddenByASeparatorInTheDescription() {
        assertStateDescriptionTransition(true, "忙", false, "已选|忙")
    }

    @Test fun unchangedStateDescriptionsKeepTheCompactDigest() {
        for ((selected, description) in listOf(false to "已选|忙", true to "忙")) {
            val beforeWindows = stateWindows(selected, description)
            val afterWindows = stateWindows(selected, description)
            val before = format(beforeWindows, "s1")
            val after = format(afterWindows, "s2")
            val beforeObservation = observation(beforeWindows)
            val afterObservation = observation(afterWindows)
            val canReuse = afterObservation.comparableTo(beforeObservation) &&
                afterObservation.sameContext(beforeObservation) &&
                afterObservation.keyboardShown == beforeObservation.keyboardShown
            assertTrue(canReuse)
            assertFalse(afterObservation.changedFrom(beforeObservation))
            val text = ScreenDigest.text("s1", before, "s2", after,
                canReuse = canReuse, observationChanged = afterObservation.changedFrom(beforeObservation))
            assertTrue(text, text.contains("（与 s1 相同，编号不变）"))
            assertFalse(text, text.contains("[1]"))
        }
    }

    private fun assertStateDescriptionTransition(beforeSelected: Boolean, beforeDescription: String,
                                                afterSelected: Boolean, afterDescription: String) {
        val beforeWindows = stateWindows(beforeSelected, beforeDescription)
        val afterWindows = stateWindows(afterSelected, afterDescription)
        val before = format(beforeWindows, "s1")
        val after = format(afterWindows, "s2")
        val beforeRow = before.text.lines().single { it.trimStart().startsWith("[1] ") }
        val afterRow = after.text.lines().single { it.trimStart().startsWith("[1] ") }
        assertNotEquals(beforeRow, afterRow)
        val beforeObservation = observation(beforeWindows)
        val afterObservation = observation(afterWindows)
        val canReuse = afterObservation.comparableTo(beforeObservation) &&
            afterObservation.sameContext(beforeObservation) &&
            afterObservation.keyboardShown == beforeObservation.keyboardShown
        assertTrue(canReuse)
        val text = ScreenDigest.text("s1", before, "s2", after,
            canReuse = canReuse, observationChanged = afterObservation.changedFrom(beforeObservation))
        assertTrue(text, text.lines().contains(afterRow))
        assertFalse(text, text.contains("（与 s1 相同，编号不变）"))
        assertTrue(afterObservation.changedFrom(beforeObservation))
        assertFalse(text, text.contains("Stable 1"))
    }

    private fun stateWindows(selected: Boolean, description: String): List<UiWindow> {
        val button = UiNode(className = "android.widget.Button", text = "项目", clickable = true,
            selected = selected, stateDesc = description, bounds = Box(0, 100, 400, 150))
        val stable = (1..5).map { i -> UiNode(text = "Stable $i",
            bounds = Box(0, 200 + i * 60, 400, 250 + i * 60)) }
        return listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame,
            UiNode(bounds = frame, children = listOf(button) + stable)))
    }

    private fun observation(windows: List<UiWindow>) =
        ScreenObservation("example.app", windows, frame, false, false, false, ScreenFormat.observationKeys(windows))

    @Test fun passwordsAndCodesNeverEnterObservationSignatures() {
        for ((password, hint) in listOf(true to "Password", false to "验证码")) {
            val beforeWindows = windows("never-expose-secret-A", password = password, hint = hint)
            val afterWindows = windows("never-expose-secret-B", password = password, hint = hint)
            val before = format(beforeWindows, "s1")
            val after = format(afterWindows, "s2")
            assertEquals(before.elements.first().observationKey, after.elements.first().observationKey)
            assertEquals(ScreenFormat.observationKeys(beforeWindows), ScreenFormat.observationKeys(afterWindows))
            assertFalse(after.text.contains("never-expose-secret"))
            assertFalse(after.elements.any { it.observationKey.contains("never-expose-secret") })
        }
    }

    @Test fun observationSignaturesKeepExistingNumberMasking() {
        val screen = format(windows("4111111111111111"), "s1")
        assertFalse(screen.elements.first().observationKey.contains("4111111111111111"))
        assertTrue(screen.elements.first().observationKey.contains("«银行卡 ****1111»"))
    }

    @Test fun unknownKeyboardIsNotRenderedAsHidden() {
        val unknown = format(windows("value"), "s1", keyboard = null).text
        assertTrue(unknown.contains("键盘状态未知"))
        assertFalse(unknown.contains("键盘收起"))
        assertTrue(format(windows("value"), "s1", keyboard = true).text.contains("键盘弹出"))
    }

    @Test fun listScrollStateChangesAppearInTheDigest() {
        fun screen(scroll: Int, id: String): FormattedScreen {
            val children = (1..4).map { UiNode(text = "Item $it", bounds = Box(0, 200 + it * 60, 400, 250 + it * 60)) }
            val list = UiNode(className = "android.widget.ScrollView", bounds = frame, scrollable = true, scroll = scroll, children = children)
            return format(listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, list)), id)
        }
        val before = screen(Scroll.FORWARD, "s1")
        val after = screen(Scroll.BACKWARD, "s2")
        assertEquals(before.elements.first().fingerprint, after.elements.first().fingerprint)
        val text = ScreenDigest.text("s1", before, "s2", after)
        assertTrue(text, text.contains("列表 [1] \"\" · 可上滑"))
        assertFalse(text, text.contains("Item 1"))
    }

    @Test fun itemIdentitySeparatesItsLabelAndViewId() {
        assertIdentityBoundaryChanged(ElementKind.ITEM, "北|门", "card", "北", "门|card")
    }

    @Test fun inputIdentitySeparatesItsNameAndViewId() {
        assertIdentityBoundaryChanged(ElementKind.INPUT, "北|门", "card", "北", "门|card")
    }

    @Test fun listIdentitySeparatesItsViewIdAndDescription() {
        assertIdentityBoundaryChanged(ElementKind.LIST, "北", "card|门", "门|北", "card")
    }

    @Test fun aMissingViewIdDoesNotAliasTheLiteralNullTag() {
        for (kind in listOf(ElementKind.ITEM, ElementKind.INPUT, ElementKind.LIST)) {
            val before = format(identityWindows(kind, "北", null), "s1").elements.first()
            val after = ScreenFormat.index(identityWindows(kind, "北", "null"))
            assertNull("$kind matched a missing viewId to the literal null tag",
                after.firstOrNull { it.fingerprint == before.fingerprint })
        }
    }

    @Test fun unchangedIdentitiesKeepTheirTargetsAndCompactDigests() {
        for (kind in listOf(ElementKind.ITEM, ElementKind.INPUT, ElementKind.LIST)) {
            val beforeWindows = identityWindows(kind, "北", "card")
            val afterWindows = identityWindows(kind, "北", "card")
            val before = format(beforeWindows, "s1")
            val after = format(afterWindows, "s2")
            val target = before.elements.first()
            val match = ScreenFormat.index(afterWindows).single { it.fingerprint == target.fingerprint }
            assertEquals(target.fullText, match.fullText)
            val beforeObservation = identityObservation(beforeWindows)
            val afterObservation = identityObservation(afterWindows)
            val canReuse = afterObservation.comparableTo(beforeObservation) &&
                afterObservation.sameContext(beforeObservation) &&
                afterObservation.keyboardShown == beforeObservation.keyboardShown
            assertTrue(canReuse)
            assertFalse(afterObservation.changedFrom(beforeObservation))
            val text = ScreenDigest.text("s1", before, "s2", after,
                canReuse = canReuse, observationChanged = afterObservation.changedFrom(beforeObservation))
            assertTrue(text, text.contains("（与 s1 相同，编号不变）"))
            assertFalse(text, text.contains("[1]"))
        }
    }

    @Test fun aListCanStillBeFollowedWhenOnlyItsBoundsMove() {
        val before = format(identityWindows(ElementKind.LIST, "北", "card|门"), "s1").elements.first()
        val movedBounds = Box(0, 60, 400, 800)
        val fresh = ScreenFormat.index(identityWindows(ElementKind.LIST, "北", "card|门", movedBounds))
        assertNull(fresh.firstOrNull { it.fingerprint == before.fingerprint })
        val followed = ScreenFormat.followList(fresh, before.fingerprint, before.bounds)
        assertNotNull(followed)
        assertEquals(ElementKind.LIST, followed!!.kind)
        assertEquals(movedBounds, followed.bounds)
    }

    private fun assertIdentityBoundaryChanged(kind: ElementKind, beforeName: String, beforeViewId: String,
                                              afterName: String, afterViewId: String) {
        val beforeWindows = identityWindows(kind, beforeName, beforeViewId)
        val afterWindows = identityWindows(kind, afterName, afterViewId)
        val before = format(beforeWindows, "s1")
        val after = format(afterWindows, "s2")
        val prefix = if (kind == ElementKind.LIST) "列表 [1] " else "[1] "
        val beforeRow = before.text.lines().single { it.trimStart().startsWith(prefix) }
        val afterRow = after.text.lines().single { it.trimStart().startsWith(prefix) }
        assertNotEquals(beforeRow, afterRow)
        assertNull("$kind changed identity still matched its old fingerprint",
            ScreenFormat.index(afterWindows).firstOrNull { it.fingerprint == before.elements.first().fingerprint })
        val beforeObservation = identityObservation(beforeWindows)
        val afterObservation = identityObservation(afterWindows)
        val canReuse = afterObservation.comparableTo(beforeObservation) &&
            afterObservation.sameContext(beforeObservation) &&
            afterObservation.keyboardShown == beforeObservation.keyboardShown
        assertTrue(canReuse)
        assertTrue(afterObservation.changedFrom(beforeObservation))
        val text = ScreenDigest.text("s1", before, "s2", after,
            canReuse = canReuse, observationChanged = afterObservation.changedFrom(beforeObservation))
        assertTrue(text, text.lines().contains(afterRow))
        assertFalse(text, text.contains("（与 s1 相同，编号不变）"))
        assertFalse(text, text.contains("Stable 1"))
    }

    private fun identityWindows(kind: ElementKind, name: String, viewId: String?, listBounds: Box = frame): List<UiWindow> {
        val stable = (1..5).map { i -> UiNode(text = "Stable $i",
            bounds = Box(0, 200 + i * 60, 400, 250 + i * 60)) }
        val target = when (kind) {
            ElementKind.ITEM -> UiNode(className = "android.widget.Button", text = name, viewId = viewId,
                clickable = true, bounds = Box(0, 100, 400, 150))
            ElementKind.INPUT -> UiNode(className = "android.widget.EditText", desc = name, viewId = viewId,
                text = "draft value", editable = true, bounds = Box(0, 100, 400, 150))
            ElementKind.LIST -> UiNode(className = "android.widget.ScrollView", desc = name, viewId = viewId,
                scrollable = true, scroll = Scroll.FORWARD, bounds = listBounds, children = stable)
        }
        val root = if (kind == ElementKind.LIST) target else UiNode(bounds = frame, children = listOf(target) + stable)
        return listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, root))
    }

    private fun identityObservation(windows: List<UiWindow>) =
        ScreenObservation("example.app", windows, frame, false, false, false, ScreenFormat.observationKeys(windows))

    @Test fun budgetHiddenObservationChangeCannotClaimTheScreenIsIdentical() {
        fun capture(lastLabel: String): List<UiWindow> {
            val nodes = (1..12).map { i -> UiNode(text = if (i == 12) lastLabel else "Stable row $i with visible content",
                bounds = Box(0, 100 + i * 40, 400, 130 + i * 40)) }
            return listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, UiNode(bounds = frame, children = nodes)))
        }
        fun budgeted(windows: List<UiWindow>, id: String) =
            ScreenFormat.format(ScreenInput(id, "Example", "example.app", 400, 800, false, windows, charBudget = 250))
        val beforeWindows = capture("Hidden row before")
        val afterWindows = capture("Hidden row after")
        val before = budgeted(beforeWindows, "s1")
        val after = budgeted(afterWindows, "s2")
        assertTrue(before.hidden > 0)
        assertTrue(after.hidden > 0)
        assertTrue(before.elements.isNotEmpty())
        assertEquals(before.elements.map { it.observationKey }, after.elements.map { it.observationKey })
        assertFalse(after.text.contains("Hidden row after"))
        val beforeObservation = ScreenObservation("example.app", beforeWindows, frame, false, false, false, ScreenFormat.observationKeys(beforeWindows))
        val afterObservation = ScreenObservation("example.app", afterWindows, frame, false, false, false, ScreenFormat.observationKeys(afterWindows))
        assertTrue(afterObservation.changedFrom(beforeObservation))
        val text = ScreenDigest.text("s1", before, "s2", after, observationChanged = afterObservation.changedFrom(beforeObservation))
        assertEquals(after.text, text)
        assertTrue(text, text.contains("另有"))
        assertFalse(text, text.contains("（与 s1 相同，编号不变）"))
    }

    @Test fun mergedRowsKeepTheChangedSecondElement() {
        fun screen(changed: String, id: String): FormattedScreen {
            val nodes = listOf(
                UiNode(className = "android.widget.Button", text = "Left", clickable = true, bounds = Box(0, 100, 100, 150)),
                UiNode(className = "android.widget.Button", text = changed, clickable = true, bounds = Box(200, 100, 300, 150)),
                UiNode(text = "Stable 1", bounds = Box(0, 300, 400, 350)),
                UiNode(text = "Stable 2", bounds = Box(0, 400, 400, 450)),
            )
            return format(listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, UiNode(bounds = frame, children = nodes))), id)
        }
        val before = screen("Old", "s1")
        val after = screen("发送", "s2")
        val text = ScreenDigest.text("s1", before, "s2", after)
        assertTrue(text, text.contains("发送"))
        assertTrue(text, text.contains("⚠[2]"))
        assertFalse(text, text.contains("Stable 1"))
    }
}
