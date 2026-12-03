package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import org.junit.Assert.*
import org.junit.Test

/** ADD05: every recognized secret label needs its own covered value before an image is retained. */
class LocalOcrSecretValuesTest {
    private fun line(text: String, left: Int, top: Int, right: Int, bottom: Int) =
        LocalOcrResult.Line(text, left, top, right, bottom)
    private fun recognized(vararg lines: LocalOcrResult.Line) = LocalOcrResult.Recognized(
        lines.toList() + line("Continue", 220, 200, 295, 230))
    private fun masks(result: LocalOcrResult) = LocalOcrVisual.redactions(result, 300, 240, 300, 240)
    private fun output(result: LocalOcrResult) = LocalOcrVisual.format(result, 300, 240,
        VisualBounds(0, 0, 300, 240), ImageGeometry(0, 0, 1f, 1f, 300, 240)).numbered(1, 7, "sample.app")

    @Test fun wifiPasswordInAnotherBlockIsPrivateInPixelsTextAndPoints() {
        val result = recognized(line("Wi-Fi 密码", 10, 20, 95, 40), line("Cafe-river-47!", 110, 20, 250, 40))
        val mask = masks(result)
        assertFalse(mask.omitImage)
        assertEquals(listOf(Box(10, 20, 95, 40), Box(110, 20, 250, 40)), mask.secretBounds)
        assertEquals(mask.secretBounds, mask.redactedBounds)
        val rendered = output(result)
        assertFalse(rendered.text.contains("Cafe-river-47!"))
        assertEquals(listOf("Continue"), rendered.elements.map { it.label })
    }

    @Test fun passwordValueOnTheImmediateNextLineIsMasked() {
        val result = recognized(line("password", 10, 20, 100, 40), line("Blue-Key 9", 15, 45, 130, 65))
        assertFalse(masks(result).omitImage)
        assertEquals(listOf(Box(10, 20, 100, 40), Box(15, 45, 130, 65)), masks(result).secretBounds)
        assertFalse(output(result).text.contains("Blue-Key 9"))
        assertEquals(listOf("Continue"), output(result).elements.map { it.label })
    }

    @Test fun everyPasswordClassLabelRequiresAValue() {
        for (label in listOf("密码", "支付密码", "password", "passcode", "安全码", "CVV", "CVC")) {
            val result = recognized(line(label, 10, 20, 100, 40))
            assertTrue(label, masks(result).omitImage)
            assertFalse(output(result).hasPoints)
            assertTrue(output(result).elements.isEmpty())
        }
    }

    @Test fun ordinaryButtonsCannotStandInForAMissingPassword() {
        for (button in listOf("Continue", "下一步", "确定", "取消", "Show", "Copy", "Back")) {
            val result = recognized(line("密码", 10, 20, 60, 40), line(button, 80, 20, 180, 40))
            assertTrue(button, masks(result).omitImage)
            assertFalse(output(result).hasPoints)
        }
    }

    @Test fun recognizedPasswordDotsAreAlsoCoveredAsTheValue() {
        val result = recognized(line("密码", 10, 20, 60, 40), line("••••••", 80, 20, 180, 40))
        assertFalse(masks(result).omitImage)
        assertEquals(listOf(Box(10, 20, 60, 40), Box(80, 20, 180, 40)), masks(result).secretBounds)
        assertEquals(listOf("Continue"), output(result).elements.map { it.label })
    }

    @Test fun oneNearbyCodeCannotResolveTwoLabelsInOneOcrBlock() {
        val result = recognized(line("OTP: 验证码:", 10, 20, 140, 40), line("123456", 160, 20, 250, 40))
        assertTrue(masks(result).omitImage)
        assertFalse(output(result).text.contains("123456"))
        assertTrue(output(result).elements.isEmpty())
    }

    @Test fun oneNearbyValueCannotResolveTwoSeparateSecretLabels() {
        val result = recognized(line("密码", 10, 20, 60, 40), line("OTP", 80, 20, 120, 40),
            line("123456", 140, 20, 230, 40))
        assertTrue(masks(result).omitImage)
        assertFalse(output(result).text.contains("123456"))
        assertTrue(output(result).elements.isEmpty())
    }

    @Test fun anEarlierMissingLabelCannotBorrowTheLastLabelsOutsideValue() {
        val result = recognized(line("OTP: 验证码: 123456", 10, 20, 180, 40), line("654321", 200, 20, 290, 40))
        assertTrue(masks(result).omitImage)
        assertFalse(output(result).text.contains("654321"))
        assertTrue(output(result).elements.isEmpty())
    }

    @Test fun independentFieldsWithTheirOwnValuesRemainUsable() {
        val result = recognized(line("密码", 10, 20, 60, 40), line("Cedar-9", 80, 20, 180, 40),
            line("passcode", 10, 90, 100, 110), line("7821", 120, 90, 180, 110))
        assertFalse(masks(result).omitImage)
        assertEquals(4, masks(result).secretBounds.size)
        assertFalse(output(result).text.contains("Cedar-9"))
        assertFalse(output(result).text.contains("7821"))
        assertEquals(listOf("Continue"), output(result).elements.map { it.label })
    }

    @Test fun multiplePlausibleValueBlocksWithholdTheImageAndHideTheirText() {
        val result = recognized(line("密码", 10, 20, 60, 40), line("Cedar", 80, 20, 140, 40),
            line("River", 160, 20, 220, 40))
        assertTrue(masks(result).omitImage)
        assertFalse(output(result).text.contains("Cedar"))
        assertFalse(output(result).text.contains("River"))
        assertTrue(output(result).elements.isEmpty())
    }

    @Test fun eachInlineFieldOwnsOnlyTheTextBeforeTheNextSecretLabel() {
        val good = recognized(line("password: Cedar-9  OTP: 123456", 10, 20, 280, 40))
        assertFalse(masks(good).omitImage)
        assertEquals(listOf("Continue"), output(good).elements.map { it.label })
        assertFalse(output(good).text.contains("Cedar-9"))
        val missing = recognized(line("password:  OTP: 123456", 10, 20, 280, 40))
        assertTrue(masks(missing).omitImage)
        assertTrue(output(missing).elements.isEmpty())
    }

    @Test fun aResolvedInlineFieldAndLastLabelsUniqueOutsideValueRemainUsable() {
        val result = recognized(line("OTP: 123456  密码:", 10, 20, 180, 40), line("Cedar-9", 200, 20, 290, 40))
        assertFalse(masks(result).omitImage)
        assertFalse(output(result).text.contains("Cedar-9"))
        assertEquals(listOf("Continue"), output(result).elements.map { it.label })
    }
}
