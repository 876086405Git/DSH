package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.PhoneToolCatalog
import io.github.ccch1mneyyy.dsh_app.phone.ToolOutput
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.ModelStep
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.ScriptedPhoneModel
import org.junit.Assert.*
import org.junit.Test

class ScreenDigestAlignmentTest {
    private val frame = Box(0, 0, 400, 1400)
    private fun label(i: Int) = "条目 $i：用于核对目标的固定详细说明，文字内容保持不变"
    private fun node(i: Int, text: String = label(i), top: Int = 100 + i * 80, enabled: Boolean = true) =
        UiNode(className = "android.widget.Button", text = text, clickable = true, enabled = enabled,
            bounds = Box(0, top, 400, top + 40))
    private fun nodes() = (1..12).map { node(it) }
    private fun screen(nodes: List<UiNode>, id: String, pkg: String = "example.app", windowId: Int = 1, budget: Int = 3000, previousKeys: Set<String>? = null): FormattedScreen =
        ScreenFormat.format(ScreenInput(id, "示例", pkg, 400, 1400, false,
            listOf(UiWindow(windowId, WindowKind.APP, pkg, null, frame, UiNode(bounds = frame, children = nodes))), charBudget = budget, previousKeys = previousKeys))
    private fun digest(before: FormattedScreen, after: FormattedScreen) = ScreenDigest.text("s7", before, "s8", after, observationChanged = true)

    /** Check the existing unchanged-id claim against the actual current element table. */
    private fun assertStableIds(before: FormattedScreen, after: FormattedScreen, text: String) {
        val printed = text.lines().flatMap { line ->
            val first = Regex("""^\s*(?:列表\s+|[+⚠]*)\[(\d+)]""").find(line)?.groupValues?.get(1)?.toIntOrNull()
            listOfNotNull(first) + Regex(""" {3}[+⚠]*\[(\d+)]""").findAll(line).map { it.groupValues[1].toInt() }.toList()
        }.toSet()
        for (old in before.elements) assertEquals(text, old.key, after.element(old.id)!!.key)
        for (current in after.elements.filter { it.id !in printed }) {
            val old = before.element(current.id)!!
            assertEquals(text, old.observationKey, current.observationKey)
            assertEquals(text, old.listId, current.listId)
            assertEquals(text, old.parentId, current.parentId)
            assertEquals(text, old.sensitiveWord, current.sensitiveWord)
        }
        assertTrue(text, text.endsWith("编号不变）"))
        assertFalse(text, text.contains("旧→新"))
        assertTrue(text, text.length < after.text.length)
    }

    @Test fun sameCountParentRelationshipChangeIsNotAnIdenticalScreen() =
        compareSameCountParentRelationship(moved = true)

    @Test fun sameCountUnchangedParentRelationshipStillUsesTheCompactDigest() =
        compareSameCountParentRelationship(moved = false)

    private fun compareSameCountParentRelationship(moved: Boolean) {
        val child = node(99, "子控件目标", top = 130)
        fun parent(children: List<UiNode>) = UiNode(className = "android.widget.Button", text = "父行",
            clickable = true, bounds = Box(0, 80, 400, 170), children = children)
        val beforeNodes = listOf(parent(listOf(child))) + nodes()
        val afterNodes = if (moved) listOf(parent(emptyList()), child) + nodes() else beforeNodes
        val before = screen(beforeNodes, "s7")
        val after = screen(afterNodes, "s8")
        fun observation(nodes: List<UiNode>): ScreenObservation {
            val windows = listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame,
                UiNode(bounds = frame, children = nodes)))
            return ScreenObservation("example.app", windows, frame, false, false, false,
                ScreenFormat.observationKeys(windows))
        }
        val oldObservation = observation(beforeNodes)
        val newObservation = observation(afterNodes)
        val canReuse = newObservation.comparableTo(oldObservation) && newObservation.sameContext(oldObservation) &&
            newObservation.keyboardShown == oldObservation.keyboardShown
        val changed = newObservation.changedFrom(oldObservation)
        assertTrue(canReuse)
        assertFalse(changed)
        assertEquals(before.elements.size, after.elements.size)
        assertEquals(before.elements.map { it.id to it.windowId }, after.elements.map { it.id to it.windowId })
        assertEquals(before.keys, after.keys)
        assertEquals(before.elements.map { it.observationKey }, after.elements.map { it.observationKey })
        assertEquals(1, before.element(2)!!.parentId)
        assertEquals(if (moved) null else 1, after.element(2)!!.parentId)
        val oldLine = before.text.lines().single { it.contains("[2] 按钮 子控件目标") }
        val currentLine = after.text.lines().single { it.contains("[2] 按钮 子控件目标") }
        val text = ScreenDigest.text("s7", before, "s8", after,
            canReuse = canReuse, observationChanged = changed)
        val diagnostic = "moved=$moved, count=${after.elements.size}, canReuse=$canReuse, changed=$changed, " +
            "parent=${before.element(2)!!.parentId}->${after.element(2)!!.parentId}\n" +
            "before=$oldLine\nafter=$currentLine\ndigest=$text"
        if (moved) {
            assertNotEquals(oldLine, currentLine)
            assertTrue(diagnostic, text.lines().contains(currentLine))
            assertFalse(diagnostic, text.contains("（与 s7 相同，编号不变）"))
            assertEquals(diagnostic, after.text, text)
        } else {
            assertEquals(oldLine, currentLine)
            assertTrue(diagnostic, text.contains("（与 s7 相同，编号不变）"))
            assertFalse(diagnostic, text.contains("子控件目标"))
        }
    }

    @Test fun onlyAnAppendCanReuseOldIdsWhileOtherInsertionPositionsSendTheFullScreen() {
        val before = screen(nodes(), "s7")
        for (gap in 0..12) {
            val added = node(99, "新增目标：当前屏幕中的独立按钮", top = 140 + gap * 80)
            val after = screen(nodes() + added, "s8", previousKeys = before.keys)
            val text = digest(before, after)
            assertTrue(text, text.contains("+[${gap + 1}] 按钮 新增目标"))
            if (gap == 12) {
                assertFalse(text, text.contains(label(1)))
                assertStableIds(before, after, text)
            } else assertEquals(after.text, text)
        }
    }

    @Test fun removalAlwaysSendsTheFullScreenInsteadOfRetainingStaleTargets() {
        val before = screen(nodes(), "s7")
        for (removed in 1..12) {
            val after = screen((1..12).filter { it != removed }.map { node(it) }, "s8")
            val text = digest(before, after)
            assertFalse(text, text.contains(label(removed)))
            assertEquals(after.text, text)
        }
    }

    @Test fun sameKeyWithChangedStateIsPrintedInsteadOfReused() {
        val before = screen(nodes(), "s7")
        val after = screen((1..12).map { node(it, enabled = it != 6) } + node(99, "新增目标", top = 1100), "s8")
        val text = digest(before, after)
        assertEquals(before.element(6)!!.key, after.element(6)!!.key)
        assertNotEquals(before.element(6)!!.observationKey, after.element(6)!!.observationKey)
        assertTrue(text, text.contains("[6] 按钮 ${label(6)} · 不可用"))
        assertStableIds(before, after, text)
    }

    @Test fun clippedKeyCannotHideDifferentFullContent() {
        val prefix = "固定内容".repeat(20)
        val before = screen(nodes().drop(1) + node(1, prefix + "甲"), "s7")
        val after = screen(nodes().drop(1) + node(1, prefix + "乙") + node(99, "新增目标", top = 1100), "s8")
        assertEquals(before.element(1)!!.key, after.element(1)!!.key)
        val text = digest(before, after)
        assertTrue(text, text.contains("[1] 按钮 ${after.element(1)!!.label}"))
        assertStableIds(before, after, text)
    }

    @Test fun movedGeometryIsNotReusedJustBecauseTheKeyMatches() {
        val before = screen(nodes(), "s7")
        val after = screen((1..12).map { node(it, top = 120 + it * 80) } + node(99, "新增目标", top = 1200), "s8")
        assertEquals(after.text, digest(before, after))
    }

    @Test fun duplicateKeysOnEitherSideRequireTheFullScreen() {
        val ordinary = nodes()
        val duplicate = ordinary.drop(1) + node(1, label(2))
        val added = node(99, "新增目标", top = 1100)
        for ((oldNodes, newNodes) in listOf(duplicate to ordinary + added, ordinary to duplicate + added)) {
            val before = screen(oldNodes, "s7")
            val after = screen(newNodes, "s8")
            assertEquals(after.text, digest(before, after))
        }
    }

    @Test fun changedContextAndUnavailableComparisonStillSendTheFullScreen() {
        val before = screen(nodes(), "s7")
        val newNodes = nodes() + node(99, "新增目标", top = 1100)
        for (after in listOf(screen(newNodes, "s8", pkg = "another.app"), screen(newNodes, "s8", windowId = 2))) {
            assertEquals(after.text, digest(before, after))
        }
        val after = screen(newNodes, "s8")
        assertEquals(after.text, ScreenDigest.text("s7", before, "s8", after, canReuse = false, observationChanged = true))
    }

    @Test fun severalWindowsDoNotUseSingleWindowAlignment() {
        fun format(extra: List<UiNode>, id: String) = ScreenFormat.format(ScreenInput(id, "示例", "example.app", 400, 1400, false,
            listOf(UiWindow(2, WindowKind.APP, "example.app", "弹层", frame, UiNode(bounds = frame, children = extra)),
                UiWindow(1, WindowKind.APP, "example.app", null, frame, UiNode(bounds = frame, children = nodes())))))
        val before = format(listOf(node(98, "原弹层目标", top = 40)), "s7")
        val after = format(listOf(node(98, "原弹层目标", top = 40), node(99, "新增目标", top = 100)), "s8")
        assertEquals(after.text, digest(before, after))
    }

    @Test fun bracketedTextCannotStandInForAnUnprintedCurrentElement() {
        val labelled = nodes().drop(1) + node(1, "标签内的 [13] 和 [99999999999999999999] 不是元素编号")
        val before = screen(labelled, "s7")
        val after = screen(labelled + node(99, "新增目标", top = 1100), "s8")
        assertStableIds(before, after, digest(before, after))
    }

    @Test fun hiddenBudgetIsNotMistakenForElementsAppearingOrDisappearing() {
        val all = nodes()
        for ((oldBudget, newBudget) in listOf(250 to 3000, 3000 to 250)) {
            val before = screen(all, "s7", budget = oldBudget)
            val after = screen(all + node(99, "新增目标", top = 1100), "s8", budget = newBudget)
            assertNotEquals(before.elements.size, after.elements.size)
            assertTrue(before.hidden > 0 || after.hidden > 0)
            assertEquals(after.text, digest(before, after))
        }
    }

    @Test fun secretFieldsKeepTheFullScreenAndExistingMasking() {
        for ((password, hint) in listOf(true to "Password", false to "验证码")) {
            val secret = UiNode(className = "android.widget.EditText", hint = hint, text = "never-expose-secret",
                editable = true, password = password, bounds = Box(0, 20, 400, 60))
            val before = screen(nodes() + secret, "s7")
            val after = screen(nodes() + secret + node(99, "新增目标", top = 1100), "s8")
            assertEquals(after.text, digest(before, after))
            assertFalse(after.text.contains("never-expose-secret"))
        }
    }

    @Test fun newListChildIncludesItsCurrentListHeader() {
        fun list(children: List<UiNode>) = UiNode(className = "android.widget.ScrollView", desc = "候选清单", bounds = frame,
            scrollable = true, scroll = Scroll.FORWARD, children = children)
        val before = screen(listOf(list(nodes())), "s7")
        val after = screen(listOf(list(nodes() + node(99, "新增目标", top = 500))), "s8")
        val text = digest(before, after)
        assertTrue(text, text.contains("列表 [1] 候选清单 · 可下滑"))
        assertTrue(text, text.contains("新增目标"))
        assertStableIds(before, after, text)
    }

    @Test fun changedParentAndMovedNumbersCannotReuseAChildWithTheSameFingerprint() {
        val child = node(99, "子控件目标", top = 130)
        fun parent(name: String, children: List<UiNode>) = UiNode(className = "android.widget.Button", text = name,
            clickable = true, bounds = Box(0, 80, 400, 170), children = children)
        val before = screen(listOf(parent("父行甲", listOf(child)), parent("父行乙", emptyList())) + nodes(), "s7")
        val after = screen(listOf(parent("父行甲", emptyList()), parent("父行乙", listOf(child))) + nodes() + node(98, "新增目标", top = 1100), "s8")
        val oldChild = before.elements.single { it.label == "子控件目标" }
        val newChild = after.elements.single { it.label == "子控件目标" }
        assertEquals(oldChild.observationKey, newChild.observationKey)
        assertNotEquals(before.element(oldChild.parentId!!)!!.key, after.element(newChild.parentId!!)!!.key)
        val text = digest(before, after)
        assertEquals(after.text, text)
    }

    @Test fun mergedNewRowsKeepEveryCurrentNumberAndWarning() {
        val left = UiNode(className = "android.widget.Button", text = "左侧", clickable = true, bounds = Box(0, 1100, 150, 1140))
        val right = UiNode(className = "android.widget.Button", text = "发送", clickable = true, bounds = Box(220, 1100, 400, 1140))
        val before = screen(nodes() + left, "s7")
        val after = screen(nodes() + left + right, "s8")
        val text = digest(before, after)
        assertTrue(text, text.contains("[13] 按钮 左侧   ⚠[14] 按钮 发送"))
        assertStableIds(before, after, text)
    }

    @Test fun aChangedParentRelationshipIsPrintedEvenWhenTheNumberAndFingerprintStayTheSame() {
        val child = node(99, "子控件目标", top = 130)
        fun parent(children: List<UiNode>) = UiNode(className = "android.widget.Button", text = "父行",
            clickable = true, bounds = Box(0, 80, 400, 170), children = children)
        val before = screen(listOf(parent(listOf(child))) + nodes(), "s7")
        val after = screen(listOf(parent(emptyList()), child) + nodes() + node(98, "新增目标", top = 1100), "s8")
        assertEquals(before.element(2)!!.observationKey, after.element(2)!!.observationKey)
        assertEquals(1, before.element(2)!!.parentId)
        assertNull(after.element(2)!!.parentId)
        val text = digest(before, after)
        assertTrue(text, text.contains("[2] 按钮 子控件目标"))
        assertStableIds(before, after, text)
    }

    @Test fun existingTextConsumerCanSelectRetainedChangedAndAppendedTargets() {
        val before = screen(nodes(), "s7")
        val after = screen((1..12).map { node(it, enabled = it != 6) } + node(99, "新增目标", top = 1100), "s8", previousKeys = before.keys)
        val text = digest(before, after)
        assertStableIds(before, after, text)
        assertFalse(text, text.contains(label(1)))
        val model = ScriptedPhoneModel()
        model.receive(ToolOutput(before.text), ModelStep(PhoneToolCatalog.SCREEN))
        model.receive(ToolOutput(text), ModelStep(PhoneToolCatalog.TAP))
        for ((label, expectedId) in listOf(label(1) to 1, "不可用" to 6, "新增目标" to 13)) {
            val request = model.request(ModelStep(PhoneToolCatalog.TAP, label = label))
            assertEquals("s8", request["screen"])
            assertEquals(after.element(expectedId)!!.id, request["id"])
        }
    }

    @Test fun sameCountNewlyActionableControlPublishesItsCurrentWarning() =
        compareWarning(beforeClickable = false, afterClickable = true)

    @Test fun sameCountNoLongerActionableControlPublishesItsUnmarkedLine() =
        compareWarning(beforeClickable = true, afterClickable = false)

    @Test fun unchangedWarningsKeepTheCompactDigest() {
        compareWarning(beforeClickable = false, afterClickable = false)
        compareWarning(beforeClickable = true, afterClickable = true)
    }

    private fun compareWarning(beforeClickable: Boolean, afterClickable: Boolean) {
        fun tab(clickable: Boolean) = UiNode(className = "android.widget.TabView", text = "发送", selected = true,
            clickable = clickable, bounds = Box(0, 20, 400, 60))
        val beforeNodes = nodes() + tab(beforeClickable)
        val afterNodes = nodes() + tab(afterClickable)
        val before = screen(beforeNodes, "s7")
        val after = screen(afterNodes, "s8")
        fun observation(nodes: List<UiNode>): ScreenObservation {
            val windows = listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame,
                UiNode(bounds = frame, children = nodes)))
            return ScreenObservation("example.app", windows, frame, false, false, false,
                ScreenFormat.observationKeys(windows))
        }
        val oldObservation = observation(beforeNodes)
        val newObservation = observation(afterNodes)
        val canReuse = newObservation.comparableTo(oldObservation) && newObservation.sameContext(oldObservation) &&
            newObservation.keyboardShown == oldObservation.keyboardShown
        val changed = newObservation.changedFrom(oldObservation)
        assertTrue(canReuse)
        assertFalse(changed)
        assertEquals(before.elements.size, after.elements.size)
        assertEquals(before.elements.map { it.id to it.windowId }, after.elements.map { it.id to it.windowId })
        assertEquals(before.keys, after.keys)
        assertEquals(before.elements.map { it.observationKey }, after.elements.map { it.observationKey })
        assertEquals(if (beforeClickable) "发送" else null, before.element(1)!!.sensitiveWord)
        assertEquals(if (afterClickable) "发送" else null, after.element(1)!!.sensitiveWord)
        val oldLine = before.text.lines().single { it.contains("[1] 标签 发送 · 已选") }
        val currentLine = after.text.lines().single { it.contains("[1] 标签 发送 · 已选") }
        val text = ScreenDigest.text("s7", before, "s8", after,
            canReuse = canReuse, observationChanged = changed)
        val diagnostic = "clickable=$beforeClickable->$afterClickable, count=${after.elements.size}, " +
            "canReuse=$canReuse, changed=$changed\nbefore=$oldLine\nafter=$currentLine\ndigest=$text"
        if (beforeClickable != afterClickable) {
            assertNotEquals(oldLine, currentLine)
            assertTrue(diagnostic, text.lines().contains(currentLine))
            assertFalse(diagnostic, text.lines().contains(oldLine))
            assertFalse(diagnostic, text.lines().contains("（与 s7 相同，编号不变）"))
        } else {
            assertEquals(oldLine, currentLine)
            assertTrue(diagnostic, text.lines().contains("（与 s7 相同，编号不变）"))
            assertFalse(diagnostic, text.lines().contains(currentLine))
        }
    }

    @Test fun newlyActionableSensitiveTextMustShowItsCurrentWarning() {
        fun tab(clickable: Boolean) = UiNode(className = "android.widget.TabView", text = "发送", selected = true,
            clickable = clickable, bounds = Box(0, 20, 400, 60))
        val before = screen(nodes() + tab(false), "s7")
        val after = screen(nodes() + tab(true) + node(99, "新增目标", top = 1100), "s8")
        assertEquals(before.element(1)!!.key, after.element(1)!!.key)
        assertEquals(before.element(1)!!.observationKey, after.element(1)!!.observationKey)
        assertNull(before.element(1)!!.sensitiveWord)
        assertEquals("发送", after.element(1)!!.sensitiveWord)
        val text = digest(before, after)
        assertTrue(text, text.contains("⚠[1] 标签 发送 · 已选"))
        assertStableIds(before, after, text)
    }
}
