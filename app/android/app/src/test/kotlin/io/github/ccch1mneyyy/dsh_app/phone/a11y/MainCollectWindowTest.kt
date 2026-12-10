package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.*
import org.junit.Test

class MainCollectWindowTest {
    private val area = Box(0, 0, 400, 800)

    private fun window(id: Int, pkg: String?) = UiWindow(id, WindowKind.APP, pkg, null, area,
        UiNode(className = "ScrollView", viewId = "list", scrollable = true, bounds = area,
            children = listOf(UiNode(text = "row", bounds = area))))

    private fun list(pkg: String? = "one.app", complete: Boolean = true) = ScreenFormat.format(
        ScreenInput("s1", "Example", pkg, 400, 800, false, listOf(window(7, pkg)), captureComplete = complete)
    ).elements.single { it.kind == ElementKind.LIST }

    private fun capture(vararg windows: UiWindow, alsoShown: List<Int> = emptyList(),
                        offscreen: List<Int> = emptyList()) = Capture(
        windows.toList(), emptyList(), false, area, "two.app", false, false, false, takenAt = 0,
        imageWindows = (windows.map { it.id } + alsoShown).map { CapturedImageWindow(it, 1, null) },
        allWindowIds = (windows.map { it.id } + alsoShown + offscreen).toIntArray(),
    )

    @Test fun aClosedWindowReportsAbsenceToAnOptionalNumberedCollect() {
        val current = capture(window(9, "two.app"))
        var missing = 0
        assertFalse(current.checkListSource(list(), true) { missing++ })
        assertEquals(1, missing)
        assertFalse(current.checkListSource(list(), true, null))
    }

    @Test fun omittedReplacedAndUnverifiedSourcesDoNotReportAbsence() {
        var missing = 0
        val current = capture(window(9, "two.app"))
        assertFalse(current.checkListSource(list(), false) { missing++ })
        assertFalse(current.checkListSource(list(complete = false), true) { missing++ })
        assertFalse(current.checkListSource(list(pkg = null), true) { missing++ })
        assertFalse(capture(window(9, "two.app"), alsoShown = listOf(7)).checkListSource(list(), true) { missing++ })
        assertFalse(capture(window(9, "two.app"), offscreen = listOf(7)).checkListSource(list(), true) { missing++ })
        assertFalse(capture(window(7, "two.app")).checkListSource(list(), true) { missing++ })
        assertFalse(capture(window(7, null)).checkListSource(list(), true) { missing++ })
        assertTrue(capture(window(7, "one.app")).checkListSource(list(), true) { missing++ })
        assertEquals(0, missing)
    }
}
