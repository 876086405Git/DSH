package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanParser
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhoneSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.SelectorResolution
import org.junit.Assert.*
import org.junit.Test

class ScreenFormatEncodingTest {
    private fun format(vararg nodes: UiNode, budget: Int = 3000, detail: Boolean = false): FormattedScreen {
        val bounds = Box(0, 0, 400, 800)
        return ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false,
            listOf(UiWindow(1, WindowKind.APP, "example.app", null, bounds,
                UiNode(bounds = bounds, children = nodes.toList()))), charBudget = budget, detail = detail))
    }

    private fun button(text: String, selected: Boolean = false, bounds: Box = Box(0, 100, 300, 150)) = UiNode(
        className = "android.widget.Button", text = text, clickable = true, selected = selected,
        bounds = bounds)

    private fun field(label: String, value: String? = null, focused: Boolean = false,
        showingHint: Boolean = false, password: Boolean = false) = UiNode(
        className = "android.widget.EditText", desc = label, text = value, editable = true,
        focused = focused, showingHint = showingHint, password = password, bounds = Box(0, 100, 300, 150))

    @Test fun literalStateTailAndActualStateHaveDifferentPublishedText() {
        val literal = format(button("Draft · 已选"))
        val selected = format(button("Draft", selected = true))
        assertNotEquals("Published text must distinguish the two actual native labels", literal.text, selected.text)
        assertEquals("Draft · 已选", literal.elements.single().label)
        assertEquals("Draft", selected.elements.single().label)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = "Draft", role = "button"), literal)
            is SelectorResolution.NotFound)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = "Draft", role = "button"), selected)
            is SelectorResolution.Found)
    }

    @Test fun literalRolePrefixAndNativeRoleHaveDifferentPublishedText() {
        val layout = UiNode(className = "android.widget.FrameLayout", text = "按钮 Draft", clickable = true,
            bounds = Box(0, 100, 300, 150), children = listOf(UiNode(bounds = Box(0, 100, 300, 150))))
        val literal = format(layout)
        val native = format(button("Draft"))
        assertEquals("", literal.elements.single().role)
        assertEquals("按钮 Draft", literal.elements.single().label)
        assertEquals("按钮", native.elements.single().role)
        assertNotEquals("Role text inside a label must not turn into a native button role", literal.text, native.text)
    }

    @Test fun literalInputQuoteAndActualValueHaveDifferentPublishedText() {
        val literal = format(field("Search \"alpha\" 已聚焦"))
        val value = format(field("Search", "alpha", focused = true))
        assertNotEquals(literal.text, value.text)
        assertNull(literal.elements.single().value)
        assertFalse(literal.elements.single().focused)
        assertEquals("alpha", value.elements.single().value)
        assertTrue(value.elements.single().focused)
    }

    @Test fun emptyInputNameCannotBeConfusedWithAQuotedName() {
        val contentOnly = format(field("", "alpha"))
        val labelOnly = format(field("\"alpha\""))
        assertNotEquals(contentOnly.text, labelOnly.text)
        assertEquals("", contentOnly.elements.single().label)
        assertEquals("alpha", contentOnly.elements.single().value)
        assertEquals("\"alpha\"", labelOnly.elements.single().label)
        assertNull(labelOnly.elements.single().value)
    }

    @Test fun literalQuotesAndBackslashesStayInsideOneEncodedLabel() {
        val raw = "Draft \"A\" \\ path"
        val screen = format(button(raw))
        assertTrue(screen.text, screen.text.lines().first().endsWith("共 1 项（歧义原文加引号）"))
        assertTrue(screen.text, screen.text.contains("[1] 按钮 \"Draft \\\"A\\\" \\\\ path\""))
        val element = screen.elements.single()
        assertEquals(raw, element.label)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = raw, role = "button"), screen)
            is SelectorResolution.Found)
    }

    @Test fun clippingPrecedesEscapingAndDoesNotHideSensitiveMetadata() {
        val raw = "\\\"".repeat(35) + " 发送"
        val screen = format(button(raw))
        val element = screen.elements.single()
        assertEquals(ScreenFormat.clip(raw, ScreenFormat.LABEL_CAP), element.label)
        assertEquals(60, element.label.length)
        assertEquals("发送", element.sensitiveWord)
        assertTrue(screen.text, screen.text.contains("⚠[1] 按钮 \""))
        assertTrue(element.fullText.contains("发送"))
    }

    @Test fun aClippedUnicodeLabelCanBeCopiedFromUtf8OutputIntoALiteralSelector() {
        val raw = "甲".repeat(58) + "\uD83D\uDE00" + "乙"
        val screen = format(button(raw))
        val received = Json.parse(String(Json.write(screen.text).toByteArray(Charsets.UTF_8),
            Charsets.UTF_8)) as String
        val rowPrefix = "[1] 按钮 "
        val label = received.lines().map { it.trimStart() }.single { it.startsWith(rowPrefix) }.removePrefix(rowPrefix)
        val request = Json.write(mapOf("steps" to listOf(mapOf(
            "do" to "tap", "on" to mapOf("text" to label, "role" to "button"),
        ))))
        val plan = PhonePlanParser.parse(String(request.toByteArray(Charsets.UTF_8), Charsets.UTF_8))
        val action = plan.steps.single().action as PlanAction.Tap
        val resolution = PhoneSelector.resolve(action.on, screen)
        assertTrue("The label actually received over UTF-8 must resolve to its source element",
            resolution is SelectorResolution.Found)
        assertEquals(screen.elements.single().id, (resolution as SelectorResolution.Found).element.id)
        assertEquals("甲".repeat(58) + "…", label)
    }

    @Test fun encodedInputKeepsUnknownEmptyAndSecretValuesDistinct() {
        val unknown = format(field("Search"))
        val empty = format(field("Search", "Search", showingHint = true))
        val secret = format(field("密码", "never-visible-\\\"secret", focused = true, password = true))
        assertNull(unknown.elements.single().value)
        assertEquals("", empty.elements.single().value)
        assertNull(secret.elements.single().value)
        assertTrue(secret.elements.single().password)
        assertFalse(secret.text.contains("never-visible"))
        assertFalse(unknown.text.contains("= \"\""))
        assertTrue(empty.text.contains(" · 空"))
    }

    @Test fun actualEscapedLengthParticipatesInThePageBudget() {
        val nodes = (0..39).map { index ->
            button("x\\\"".repeat(19) + index, bounds = Box(0, 10 + index * 16, 300, 24 + index * 16))
        }
        val screen = format(*nodes.toTypedArray(), budget = 600)
        assertTrue(screen.hidden > 0)
        assertTrue("Budget uses visible encoded text: ${screen.text.length}", screen.text.length <= 600)
        assertEquals((1..screen.elements.size).toList(), screen.elements.map { it.id })
        for (element in screen.elements) {
            assertTrue(screen.text.contains("[${element.id}] 按钮 \""))
            assertTrue(PhoneSelector.resolve(PlanSelector.Id("s1", element.id), screen, "s1")
                is SelectorResolution.Found)
        }
    }

    @Test fun detailCoordinatesDoNotBecomePartOfTheLabel() {
        val screen = format(button("Draft @150,125"), detail = true)
        assertEquals("Draft @150,125", screen.elements.single().label)
        assertTrue(screen.text, screen.text.contains("[1] 按钮 \"Draft @150,125\" @150,125"))
    }

    @Test fun separatorTailsCannotAcquireSyntaxWhenAStateIsAppended() {
        val dot = format(button("Draft ·", selected = true))
        val equal = format(field("Search =", "alpha"))
        assertTrue(dot.text, dot.text.contains("[1] 按钮 \"Draft ·\" · 已选"))
        assertTrue(equal.text, equal.text.contains("[1] 输入框 \"Search =\" = \"alpha\""))
    }

    @Test fun unambiguousNormalLabelsKeepTheirExistingConsumerSpelling() {
        val button = format(button("Draft", selected = true))
        val input = format(field("草稿", "alpha"))
        assertTrue(button.text, button.text.contains("[1] 按钮 Draft · 已选"))
        assertTrue(input.text, input.text.contains("[1] 输入框 草稿 = \"alpha\""))
    }

    @Test fun anOpenInputRolePrefixCannotCloseInsideAStateDescription() {
        val node = UiNode(className = "android.widget.FrameLayout", text = "输入框(", stateDesc = ") Draft",
            clickable = true, bounds = Box(0, 100, 300, 150),
            children = listOf(UiNode(bounds = Box(0, 100, 300, 150))))
        val screen = format(node)
        assertEquals("", screen.elements.single().role)
        assertEquals("输入框(", screen.elements.single().label)
        assertTrue(screen.text, screen.text.contains("[1] \"输入框(\" · ) Draft"))
    }

    @Test fun fallbackInputNamesKeepWhitespaceWithoutForgingAJoinedElement() {
        val name = " Search   [2] 按钮 Next "
        val screen = format(UiNode(className = "android.widget.EditText", viewId = "example.app:id/$name",
            editable = true, bounds = Box(0, 100, 300, 150)))
        assertEquals(name, screen.elements.single().label)
        assertTrue(screen.text, screen.text.contains("[1] 输入框 \" Search \\u0020 [2] 按钮 Next \""))
        assertFalse(screen.text, screen.text.contains("   [2]"))
    }

    @Test fun aStateDescriptionMayItselfLookLikeDetailCoordinates() {
        val node = UiNode(className = "android.widget.Button", text = "A", stateDesc = "@1,2",
            clickable = true, bounds = Box(0, 100, 300, 150))
        val compact = format(node)
        val detail = format(node, detail = true)
        assertEquals("A", compact.elements.single().label)
        assertTrue(compact.text, compact.text.contains("[1] 按钮 A · @1,2"))
        assertTrue(detail.text, detail.text.contains("[1] 按钮 A · @1,2 @150,125"))
    }

    @Test fun fallbackInputNamesKeepTheBomThatNormalDescriptionsClean() {
        val name = "\uFEFFA"
        val fallback = format(UiNode(className = "android.widget.EditText", viewId = "example.app:id/$name",
            editable = true, bounds = Box(0, 100, 300, 150)))
        assertEquals(name, fallback.elements.single().label)
        assertTrue(fallback.text, fallback.text.contains("[1] 输入框 $name"))
        assertEquals("A", format(field(name)).elements.single().label)
    }
}
