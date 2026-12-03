package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.*
import org.junit.Test

class ScreenFormatUnicodeTest {
    private fun format(text: String): FormattedScreen {
        val bounds = Box(0, 0, 400, 800)
        val button = UiNode(className = "android.widget.Button", text = text, clickable = true,
            bounds = Box(0, 100, 300, 150))
        return ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false,
            listOf(UiWindow(1, WindowKind.APP, "example.app", null, bounds,
                UiNode(bounds = bounds, children = listOf(button))))))
    }

    private fun assertPublishedLabel(raw: String, expected: String) {
        val screen = format(raw)
        val received = Json.parse(String(Json.write(screen.text).toByteArray(Charsets.UTF_8),
            Charsets.UTF_8)) as String
        assertEquals(expected, screen.elements.single().label)
        assertEquals(raw, screen.elements.single().fullText)
        assertEquals("Published screen text must survive UTF-8 without replacement", screen.text, received)
        assertTrue(received.contains("[1] 按钮 $expected"))
    }

    @Test fun clippingDoesNotSplitASupplementaryCharacterInAPublishedLabel() {
        val raw = "甲".repeat(58) + "\uD83D\uDE00" + "乙"
        assertPublishedLabel(raw, "甲".repeat(58) + "…")
    }

    @Test fun clippingKeepsBmpAndCompleteSupplementaryBoundariesUnchanged() {
        val emoji = "\uD83D\uDE00"
        val cases = listOf(
            "甲".repeat(61) to ("甲".repeat(59) + "…"),
            ("甲".repeat(58) + emoji) to ("甲".repeat(58) + emoji),
            ("甲".repeat(59) + emoji + "乙") to ("甲".repeat(59) + "…"),
            ("甲".repeat(57) + emoji + "乙丙") to ("甲".repeat(57) + emoji + "…"),
        )
        for ((raw, expected) in cases) assertPublishedLabel(raw, expected)
    }
}
