package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import org.junit.Assert.*
import org.junit.Test

/** The same four cases compile against the pre-ADD04 production formatter for the failure control. */
class LocalOcrCodeRegionsTest {
    private fun format(vararg lines: LocalOcrResult.Line) = LocalOcrVisual.format(
        LocalOcrResult.Recognized(lines.toList() + LocalOcrResult.Line("返回", 160, 160, 190, 180)),
        200, 200, VisualBounds(0, 0, 200, 200), ImageGeometry(0, 0, 1f, 1f, 200, 200))
        .numbered(1, 7, "sample.app")

    @Test fun labelAndDigitsInSeparateBlocksAreBothPrivate() {
        val result = format(LocalOcrResult.Line("验证码", 10, 20, 60, 40),
            LocalOcrResult.Line("123456", 70, 20, 130, 40))
        assertEquals(listOf(Box(10, 20, 60, 40), Box(70, 20, 130, 40)), result.secretBounds)
        assertEquals(result.secretBounds, result.redactedBounds)
        assertFalse(result.text.contains("123456"))
        assertEquals(listOf("返回"), result.elements.map { it.label })
    }

    @Test fun sameRowRightValueAllowsInteriorSpacesAndHyphens() {
        val result = format(LocalOcrResult.Line("OTP", 5, 21, 40, 39),
            LocalOcrResult.Line("12 34-56", 60, 20, 160, 40))
        assertEquals(listOf(Box(5, 21, 40, 39), Box(60, 20, 160, 40)), result.secretBounds)
        assertFalse(result.text.contains("12 34-56"))
        assertEquals(listOf("返回"), result.elements.map { it.label })
    }

    @Test fun immediatelyFollowingLineValueIsMaskedWithItsLabel() {
        val result = format(LocalOcrResult.Line("校验码", 10, 20, 80, 40),
            LocalOcrResult.Line("8765 4321", 15, 45, 120, 65))
        assertEquals(listOf(Box(10, 20, 80, 40), Box(15, 45, 120, 65)), result.secretBounds)
        assertFalse(result.text.contains("8765 4321"))
        assertEquals(listOf("返回"), result.elements.map { it.label })
    }

    @Test fun noCertainValueWithholdsTheImageAndAllOcrCoordinates() {
        val result = format(LocalOcrResult.Line("动态码", 10, 20, 80, 40),
            LocalOcrResult.Line("等待短信", 10, 45, 100, 65))
        assertFalse(result.hasPoints)
        assertTrue(result.elements.isEmpty())
        assertTrue(result.text.contains("已省略整张截图"))
        assertTrue(result.text.contains("等待短信"))
        assertTrue(result.text.contains("返回"))
    }
}
