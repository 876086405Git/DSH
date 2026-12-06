package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import org.junit.Assert.*
import org.junit.Test

class LocalOcrSecretAnnotationsTest {
    private fun result(label: String, value: String? = null) = LocalOcrResult.Recognized(buildList {
        add(LocalOcrResult.Line(label, 10, 20, 180, 40))
        if (value != null) add(LocalOcrResult.Line(value, 200, 20, 290, 40))
        add(LocalOcrResult.Line("Continue", 200, 200, 290, 230))
    })
    private fun masks(result: LocalOcrResult) = LocalOcrVisual.redactions(result, 300, 240, 300, 240)
    private fun output(result: LocalOcrResult) = LocalOcrVisual.format(result, 300, 240,
        VisualBounds(0, 0, 300, 240), ImageGeometry(0, 0, 1f, 1f, 300, 240)).numbered(1, 7, "sample.app")

    @Test fun labelAnnotationsAndWordTailsDoNotProveAValueExists() {
        for (label in listOf("Password (required)", "密码（明文）", "passwords", "Password required")) {
            val result = result(label)
            assertTrue(label, masks(result).omitImage)
            assertTrue(output(result).elements.isEmpty())
        }
    }

    @Test fun annotationsCannotLeaveTheSeparateActualValueReadableOrClickable() {
        for (label in listOf("Password (required)", "密码（明文）", "passwords", "Password:")) {
            val result = result(label, "Cedar-9")
            assertFalse(label, masks(result).omitImage)
            assertEquals(label, listOf(Box(10, 20, 180, 40), Box(200, 20, 290, 40)), masks(result).secretBounds)
            assertFalse(label, output(result).text.contains("Cedar-9"))
            assertEquals(label, listOf("Continue"), output(result).elements.map { it.label })
        }
    }

    @Test fun anApparentInlineValueCannotSkipNearbyPrivateBlocks() {
        val result = result("Password: shown separately", "Cedar-9")
        assertTrue(masks(result).secretBounds.contains(Box(200, 20, 290, 40)))
        assertFalse(output(result).text.contains("Cedar-9"))
        assertFalse(output(result).elements.any { it.label == "Cedar-9" })
    }

    @Test fun connectionAndArrowButtonsAreNotPasswordValues() {
        for (button in listOf("Connect", "连接", "Join", "Continue ›", "Next >", "下一步 →")) {
            val result = result("Password:", button)
            assertTrue(button, masks(result).omitImage)
            assertTrue(output(result).elements.isEmpty())
        }
    }
}
