package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenDigestTest {
    private fun screen(vararg labels: String, id: String = "s7", pkg: String = "example.app", windowId: Int = 1): FormattedScreen {
        val frame = Box(0, 0, 400, 800)
        val nodes = labels.mapIndexed { i, text ->
            UiNode(className = "android.widget.Button", text = text, bounds = Box(0, 100 + i * 60, 400, 150 + i * 60), clickable = true)
        }
        val window = UiWindow(windowId, WindowKind.APP, pkg, "示例", frame, UiNode(bounds = frame, children = nodes))
        return ScreenFormat.format(ScreenInput(id, "示例", pkg, 400, 800, false, listOf(window)))
    }

    private fun digest(previousId: String?, previous: FormattedScreen?, currentId: String, current: FormattedScreen) =
        ScreenDigest.text(previousId, previous, currentId, current)

    @Test fun noPreviousScreenSendsEverything() {
        val now = screen("甲", "乙")
        assertEquals(now.text, digest(null, null, "s8", now))
    }

    @Test fun anIdenticalScreenCollapsesToOneLine() {
        val before = screen("甲", "乙")
        val after = screen("甲", "乙", id = "s8")
        val text = digest("s7", before, "s8", after)
        assertTrue(text, text.contains("（与 s7 相同，编号不变）"))
        assertFalse(text, text.contains("[1]"))
        assertTrue(text, text.contains("屏幕 s8"))
    }

    @Test fun onlyChangedLinesComeBackWhenTheIdsStillLineUp() {
        val before = screen("甲", "乙", "丙", "丁")
        val after = screen("甲", "乙2", "丙", "丁", id = "s8")
        val text = ScreenDigest.text("s7", before, "s8", after, observationChanged = true)
        assertTrue(text, text.contains("乙2"))
        assertFalse(text, text.contains("甲"))
        assertTrue(text, text.contains("（变化摘要：其余 3 项与 s7 相同，编号不变）"))
    }

    @Test fun aDifferentElementCountSendsTheWholeScreen() {
        val before = screen("甲", "乙")
        val after = screen("甲", "乙", "丙", id = "s8")
        assertEquals(after.text, digest("s7", before, "s8", after))
    }

    @Test fun whenMostLinesChangedTheWholeScreenIsCheaperToRead() {
        val before = screen("甲", "乙", "丙")
        val after = screen("甲2", "乙2", "丙2", id = "s8")
        assertEquals(after.text, digest("s7", before, "s8", after))
    }

    @Test fun emptyScreensNeverClaimToMatch() {
        val after = screen(id = "s8")
        for (before in listOf(screen(), screen("甲"))) {
            val text = digest("s7", before, "s8", after)
            assertEquals(after.text, text)
            assertTrue(text.contains("没有可读的元素"))
            assertFalse(text.contains("相同，编号不变"))
        }
    }

    @Test fun differentAppsOrWindowsSendEverything() {
        val before = screen("甲", "乙")
        for (after in listOf(screen("甲", "乙", id = "s8", pkg = "another.app"), screen("甲", "乙", id = "s8", windowId = 2))) {
            assertEquals(after.text, digest("s7", before, "s8", after))
        }
    }

    @Test fun bracketedNumbersInLabelsCannotOverflowElementIds() {
        val label = "Stable [99999999999999999999]"
        val before = screen(label, "Before", "Stable 2", "Stable 3")
        val after = screen(label, "After", "Stable 2", "Stable 3", id = "s8")
        val text = digest("s7", before, "s8", after)
        assertTrue(text, text.contains("After"))
        assertFalse(text, text.contains(label))
        assertTrue(text, text.contains("变化摘要"))
    }

    @Test fun aChangedContextCannotReuseThePreviousText() {
        val before = screen("甲", "乙")
        val after = screen("甲", "乙", id = "s8")
        assertEquals(after.text, ScreenDigest.text("s7", before, "s8", after, canReuse = false))
    }

    private fun zonedScreen(changed: Int? = null, appended: Boolean = false, id: String): FormattedScreen {
        val frame = Box(0, 0, 400, 1000)
        val tops = listOf(30, 110, 320, 500, 880, 920) + if (appended) listOf(960) else emptyList()
        val nodes = tops.mapIndexed { index, top ->
            UiNode(className = "android.widget.Button", text = if (index == changed) "更新$index" else "项目$index",
                bounds = Box(0, top, 400, top + 30), clickable = true)
        }
        val window = UiWindow(1, WindowKind.APP, "example.app", "示例", frame, UiNode(bounds = frame, children = nodes))
        return ScreenFormat.format(ScreenInput(id, "示例", "example.app", 400, 1000, false, listOf(window)))
    }

    @Test fun aDeltaOnlyKeepsZonesContainingReturnedElements() {
        val before = zonedScreen(id = "s7")
        for ((changed, zone) in listOf(0 to "顶部", 2 to "中部", 4 to "底部")) {
            val after = zonedScreen(changed = changed, id = "s8")
            val text = digest("s7", before, "s8", after)
            assertEquals(listOf(zone), text.lines().filter { it in setOf("顶部", "中部", "底部") })
            assertTrue(text, text.contains("[${changed + 1}] 按钮 更新$changed"))
            assertTrue(text, text.endsWith("（变化摘要：其余 5 项与 s7 相同，编号不变）"))
            assertEquals(after.text, ScreenDigest.text("s7", before, "s8", after, canReuse = false))
        }
    }

    @Test fun anAppendedDeltaKeepsTheNewElementsZoneAndExistingIds() {
        val before = zonedScreen(id = "s7")
        val after = zonedScreen(appended = true, id = "s8")
        val text = digest("s7", before, "s8", after)
        assertEquals(listOf("底部"), text.lines().filter { it in setOf("顶部", "中部", "底部") })
        assertTrue(text, text.contains("[7] 按钮 项目6"))
        assertFalse(text, text.contains("[1]"))
        assertTrue(text, text.endsWith("（变化摘要：其余 6 项与 s7 相同，编号不变）"))
    }

    @Test fun aMiddleListDoesNotInheritAnOmittedTopZone() {
        fun withList(changed: Boolean, id: String): FormattedScreen {
            val frame = Box(0, 0, 400, 1000)
            val rows = (0..3).map { index ->
                UiNode(className = "android.widget.Button", text = if (changed && index == 0) "更新项目" else "项目$index",
                    bounds = Box(0, 350 + index * 100, 400, 400 + index * 100), clickable = true)
            }
            val nodes = listOf(
                UiNode(className = "android.widget.Button", text = "固定顶部", bounds = Box(0, 30, 400, 80), clickable = true),
                UiNode(className = "androidx.recyclerview.widget.RecyclerView", bounds = Box(0, 300, 400, 800),
                    scrollable = true, children = rows),
                UiNode(className = "android.widget.Button", text = "固定底部", bounds = Box(0, 920, 400, 970), clickable = true),
            )
            val window = UiWindow(1, WindowKind.APP, "example.app", "示例", frame, UiNode(bounds = frame, children = nodes))
            return ScreenFormat.format(ScreenInput(id, "示例", "example.app", 400, 1000, false, listOf(window)))
        }
        val before = withList(false, "s7")
        val after = withList(true, "s8")
        val text = digest("s7", before, "s8", after)
        assertTrue(after.text, after.text.lines().any { it.startsWith("列表 [") })
        assertTrue(text, text.lines().contains(after.text.lines().single { it.startsWith("列表 [") }))
        assertTrue(text, text.contains("更新项目"))
        assertTrue(text, text.contains("变化摘要"))
        assertFalse(text, text.lines().contains("顶部"))
        assertFalse(text, text.lines().contains("底部"))
    }

    @Test fun changedChildrenKeepTheirWholeStableAncestorChain() {
        val before = nestedScreen("s7", listOf("旧名称甲", "旧名称乙"))
        val after = nestedScreen("s8", listOf("新名称甲", "新名称乙"))
        assertEquals(before.elements.map { Triple(it.id, it.parentId, it.listId) },
            after.elements.map { Triple(it.id, it.parentId, it.listId) })
        val text = digest("s7", before, "s8", after)
        for (label in listOf("候选清单", "附近结果", "分组项目", "新名称甲", "新名称乙")) {
            val element = after.elements.single { it.label == label }
            val line = after.text.lines().single { it.contains("[${element.id}]") }
            assertEquals(text, 1, text.lines().count { it == line })
        }
        assertFalse(text, text.contains("固定项目"))
        assertTrue(text, text.endsWith("（变化摘要：其余 ${after.elements.size - 2} 项与 s7 相同，编号不变）"))
    }

    @Test fun appendedChildrenKeepTheSameAncestorContextAndExistingIds() {
        val before = nestedScreen("s7", listOf("原有目标"))
        val after = nestedScreen("s8", listOf("原有目标", "新增目标"))
        for (element in before.elements) {
            val current = after.element(element.id)!!
            assertEquals(element.observationKey, current.observationKey)
            assertEquals(element.parentId, current.parentId)
            assertEquals(element.listId, current.listId)
        }
        val text = digest("s7", before, "s8", after)
        for (label in listOf("候选清单", "附近结果", "分组项目", "新增目标")) {
            val element = after.elements.single { it.label == label }
            val line = after.text.lines().single { it.contains("[${element.id}]") }
            assertEquals(text, 1, text.lines().count { it == line })
        }
        assertFalse(text, text.contains("固定项目"))
        assertFalse(text, text.contains("原有目标"))
        assertTrue(text, text.endsWith("（变化摘要：其余 ${before.elements.size} 项与 s7 相同，编号不变）"))
    }

    @Test fun aChangedLeafWhoseAncestorsFillTheScreenUsesTheShorterFullSnapshot() {
        val before = nestedSwitchScreen(false, "s7")
        val after = nestedSwitchScreen(true, "s8")
        assertEquals(3, after.elements.size)
        assertEquals(before.elements.map { Triple(it.id, it.parentId, it.listId) },
            after.elements.map { Triple(it.id, it.parentId, it.listId) })
        assertEquals(2, after.element(3)!!.parentId)
        assertEquals(1, after.element(3)!!.listId)
        assertEquals(listOf(2), after.elements.indices.filter {
            before.elements[it].observationKey != after.elements[it].observationKey
        })
        val text = digest("s7", before, "s8", after)
        assertEquals(after.text, text)
        assertFalse(text, text.contains("变化摘要"))
    }

    private fun nestedSwitchScreen(checked: Boolean, id: String): FormattedScreen {
        val frame = Box(0, 0, 400, 800)
        val control = UiNode(className = "android.widget.Switch", text = "通知", clickable = true,
            checkable = true, checked = checked, bounds = Box(200, 300, 380, 350))
        val row = UiNode(className = "android.widget.LinearLayout", text = "设置项目", clickable = true,
            bounds = Box(10, 250, 390, 400), children = listOf(control))
        val list = UiNode(className = "android.widget.ScrollView", desc = "通知设置", scrollable = true,
            scroll = Scroll.FORWARD, bounds = Box(0, 200, 400, 600), children = listOf(row))
        return ScreenFormat.format(ScreenInput(id, "示例", "example.app", 400, 800, false,
            listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, UiNode(bounds = frame, children = listOf(list))))))
    }

    private fun nestedScreen(id: String, labels: List<String>): FormattedScreen {
        val frame = Box(0, 0, 400, 1400)
        val fixed = (0..8).map { index -> UiNode(className = "android.widget.Button",
            text = "固定项目$index：保持不变的详细说明", clickable = true,
            bounds = Box(0, 100 + index * 80, 400, 150 + index * 80)) }
        val children = labels.mapIndexed { index, label -> UiNode(className = "android.widget.Button",
            text = label, clickable = true, bounds = Box(40, 1120 + index * 80, 360, 1170 + index * 80)) }
        val parent = UiNode(className = "android.widget.Button", text = "分组项目", clickable = true,
            bounds = Box(20, 1060, 380, 1320), children = children)
        val group = UiNode(className = "android.widget.Button", text = "附近结果", clickable = true,
            bounds = Box(0, 1000, 400, 1360), children = listOf(parent))
        val list = UiNode(className = "android.widget.ScrollView", desc = "候选清单", scrollable = true,
            scroll = Scroll.FORWARD, bounds = Box(0, 80, 400, 1380), children = fixed + group)
        return ScreenFormat.format(ScreenInput(id, "示例", "example.app", 400, 1400, false,
            listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, UiNode(bounds = frame, children = listOf(list))))))
    }
}
