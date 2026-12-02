package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import org.junit.Assert.*
import org.junit.Test

class ScreenDigestOcrTest {
    private fun native(id: String): FormattedScreen {
        val box = Box(0, 0, 100, 200)
        val nodes = (1..3).map { i -> UiNode(className = "android.widget.Button", text = "Native $i",
            bounds = Box(0, i * 10, 20, i * 10 + 8), clickable = true) }
        val window = UiWindow(1, WindowKind.APP, "sample.app", "Sample", box, UiNode(bounds = box, children = nodes))
        return ScreenFormat.format(ScreenInput(id, "Sample", "sample.app", 100, 200, false, listOf(window)))
    }

    private fun ocr(screen: FormattedScreen, labels: List<String>, readOnly: String? = null): FormattedScreen {
        val lines = labels.mapIndexed { i, label -> LocalOcrResult.Line(label, 0, 50 + i * 10, 20, 58 + i * 10) } +
            listOfNotNull(readOnly?.let { LocalOcrResult.Line(it, -1, 0, 1, 1) })
        return LocalOcrVisual.format(LocalOcrResult.Recognized(lines), 100, 200,
            VisualBounds(0, 0, 100, 200), ImageGeometry(0, 0, 1f, 1f, 100, 200))
            .numbered(screen.elements.size + 1, 1, "sample.app").appendTo(screen)
    }

    @Test fun readOnlyOcrChangesRemainVisibleWhenEveryNumberedElementIsUnchanged() {
        val before = ocr(native("s7"), listOf("Choice"), "Old caption")
        val after = ocr(native("s8"), listOf("Choice"), "New caption")
        assertEquals(before.elements.map { it.observationKey }, after.elements.map { it.observationKey })
        val text = ScreenDigest.text("s7", before, "s8", after)
        assertTrue(text, text.contains("New caption"))
        assertFalse(text, text.contains("Old caption"))
        assertFalse(text, text.contains("编号不变）"))
    }

    @Test fun removingSomeOrAllOcrRegionsReplacesThePreviousNumberedScreen() {
        val before = ocr(native("s7"), listOf("Kept", "Removed"))
        for (after in listOf(ocr(native("s8"), listOf("Kept")), native("s8"))) {
            val text = ScreenDigest.text("s7", before, "s8", after)
            assertEquals(after.text, text)
            assertFalse(text, text.contains("Removed"))
            assertFalse(text, text.contains("编号不变）"))
        }
    }

    @Test fun reorderedOcrRegionsIncludeAllCurrentRowsAndCurrentIds() {
        val before = ocr(native("s7"), listOf("First", "Second", "Third"))
        val after = ocr(native("s8"), listOf("Second", "First", "Third"))
        val text = ScreenDigest.text("s7", before, "s8", after)
        assertEquals(after.text, text)
        assertTrue(text, text.contains("[4] 文字区域 \"Second\""))
        assertTrue(text, text.contains("[5] 文字区域 \"First\""))
        assertTrue(text, text.contains("[6] 文字区域 \"Third\""))
    }
}
