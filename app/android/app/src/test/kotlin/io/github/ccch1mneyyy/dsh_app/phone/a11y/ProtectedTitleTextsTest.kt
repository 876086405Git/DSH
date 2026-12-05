package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtectedTitleTextsTest {
    private val top = Box(0, 0, 10, 10)

    @Test fun reachingTheTitleLimitStopsAtEveryAncestor() {
        var reads = 0
        val title = UiNode(bounds = top, text = "Privacy")
        fun siblings(first: UiNode) = object : AbstractList<UiNode>() {
            override val size = 500
            override fun get(index: Int): UiNode {
                reads++
                return if (index == 0) first else title
            }
        }
        val root = UiNode(bounds = top, children = siblings(UiNode(bounds = top, children = siblings(title))))
        assertEquals(emptyList<String>(), ProtectedPages.titleTexts(root, 100, 0))
        assertEquals(emptyList<String>(), ProtectedPages.titleTexts(root, 100, -1))
        assertEquals(0, reads)
        assertEquals(listOf("Privacy"), ProtectedPages.titleTexts(root, 100, 1))
        assertEquals(2, reads)
    }

    @Test fun duplicateTitlesConsumeSlotsAndOnlyHeadingsQualifyInsideScrollingContent() {
        val scroll = UiNode(bounds = top, scrollable = true, desc = "General", children = listOf(
            UiNode(bounds = top, text = "Security"),
            UiNode(bounds = top, scrollable = true, children = listOf(
                UiNode(bounds = Box(0, 24, 10, 26), text = "General", heading = true),
                UiNode(bounds = Box(0, 29, 10, 31), text = "Security", heading = true))),
        ))
        val root = UiNode(bounds = top, children = listOf(scroll,
            UiNode(bounds = top, text = "Privacy", editable = true),
            UiNode(bounds = top, text = "", desc = "Security"),
            UiNode(bounds = Box(0, 19, 10, 21), text = "Security"),
            UiNode(bounds = top, desc = "Privacy")))
        val prefix = ProtectedPages.titleTexts(root, 100, 2)
        assertEquals(listOf("General", "General"), prefix)
        assertFalse(ProtectedPages.isProtected("com.android.settings", prefix))
        val all = ProtectedPages.titleTexts(root, 100)
        assertEquals(listOf("General", "General", "Privacy"), all)
        assertTrue(ProtectedPages.isProtected("com.android.settings", all))
    }
}
