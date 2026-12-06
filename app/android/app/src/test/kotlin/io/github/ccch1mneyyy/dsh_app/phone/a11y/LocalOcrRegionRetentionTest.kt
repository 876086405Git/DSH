package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import org.junit.Assert.*
import org.junit.Test

/** Behavioral comparison also compiles against the previous all-or-nothing OCR formatter. */
class LocalOcrRegionRetentionTest {
    private fun format(secret: String) = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
        LocalOcrResult.Line("返回", 0, 0, 20, 10),
        LocalOcrResult.Line(secret, 30, 30, 70, 40),
        LocalOcrResult.Line("继续", 80, 80, 100, 100))), 100, 100,
        VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100)).numbered(1, 7, "sample.app")

    @Test fun codeRegionKeepsBothNeighboringPoints() {
        val result = format("验证码 123456")
        assertEquals(listOf("返回", "继续"), result.elements.map { it.label })
        assertEquals(listOf(0 to 0, 80 to 80), result.elements.map { it.coordinate })
        assertFalse(result.text.contains("123456"))
    }

    @Test fun passwordRegionKeepsBothNeighboringPoints() {
        val result = format("password: hidden")
        assertEquals(2, result.elements.size)
        assertTrue(result.hasPoints)
        assertFalse(result.text.contains("hidden"))
        assertFalse(result.text.contains("point=(30,30)"))
    }

    @Test fun anOrdinaryMiddleRegionRetainsAllThreePoints() {
        val result = format("详情")
        assertEquals(listOf("返回", "详情", "继续"), result.elements.map { it.label })
        assertEquals(3, result.elements.size)
    }

    @Test fun anIrreversibleActionKeepsItsPointAndConfirmationFact() {
        val result = format("立即支付")
        assertEquals(3, result.elements.size)
        assertNotNull(result.elements[1].sensitiveWord)
    }
}
