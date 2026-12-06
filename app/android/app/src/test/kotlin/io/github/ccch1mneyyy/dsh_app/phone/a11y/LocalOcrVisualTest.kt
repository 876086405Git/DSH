package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import org.junit.Assert.*
import org.junit.Test

class LocalOcrVisualTest {
    private fun render(lines: List<LocalOcrResult.Line>, raw: Int = 100, shown: Int = raw,
        origin: Int = 0): String = LocalOcrVisual.format(LocalOcrResult.Recognized(lines), raw, raw,
        VisualBounds(origin, origin, origin + raw, origin + raw),
        ImageGeometry(origin, origin, shown.toFloat() / raw, shown.toFloat() / raw, shown, shown)).text
    private fun line(text: String, left: Int = 0, right: Int = 10) =
        LocalOcrResult.Line(text, left, left, right, right)

    @Test fun nonemptyOutwardBoxCanHaveNoIntegerHitpoint() {
        val text = render(listOf(line("合成", 1, 2)), raw = 2, shown = 1)
        assertTrue(text.contains("box=[0,0,1,1)"))
        assertFalse(text.contains("point="))
    }

    @Test fun aPointOutsideTheOutwardBoxIsDeliberatelyNotExposed() {
        val origin = 16777217
        val geometry = ImageGeometry(origin, origin, 1f, 1f, 3, 3)
        assertEquals(16777216, geometry.toScreen(1, 1)!!.first)
        assertEquals(16777218, geometry.toScreen(2, 2)!!.first)
        val result = render(listOf(line("fixture", 1, 2)), raw = 3, shown = 3, origin = origin)
        assertTrue(result.contains("box=[1,1,2,2)"))
        assertFalse(result.contains("point="))
    }

    @Test fun failedCenterDoesNotHideAnotherRepresentablePoint() {
        val text = render(listOf(line("合成", 0, 2)), raw = 3, shown = 2)
        assertTrue(text.contains("point=(0,0)"))
        assertEquals(2, ImageGeometry(0, 0, 2f / 3, 2f / 3, 2, 2).toScreen(1, 1)!!.first)
    }

    @Test fun realTransformOracleChecksAllSmallIntervalsAndOffsetRounding() {
        for (raw in 1..16) for (shown in 1..raw) for (origin in listOf(0, -13, 16777217)) {
            val geometry = ImageGeometry(origin, origin, shown.toFloat() / raw, shown.toFloat() / raw, shown, shown)
            for (left in 0 until raw) for (right in left + 1..raw) {
                val lo = left * shown / raw
                val hi = (right * shown + raw - 1) / raw
                val valid = (lo until hi).filter {
                    val d = geometry.toScreen(it, it)!!.first.toLong() - origin
                    d >= left && d < right
                }
                val result = render(listOf(line("fixture", left, right)), raw, shown, origin)
                if (valid.isEmpty()) assertFalse(result.contains("point="))
                else assertTrue(result.contains("point=(${valid.first()},${valid.first()})"))
            }
        }
    }

    @Test fun secretsAndCheckedNumbersAreMaskedBeforeEscaping() {
        val result = render(listOf(line("验证码 123456"), line("password: hidden"),
            line("4111111111111111"), line("11010519491231002X"), line("发送")))
        for (secret in listOf("123456", "hidden", "4111111111111111", "11010519491231002X")) {
            assertFalse(result.contains(secret))
        }
        assertTrue(result.contains("银行卡 ****1111"))
        assertTrue(result.contains("身份证 ****002X"))
        assertTrue(result.contains("敏感线索"))
    }

    @Test fun secretRegionKeepsThePointOutsideIt() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            line("普通"), line("验证码 123456", 20, 30))), 100, 100,
            VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100))
        assertTrue(result.sensitiveText)
        assertTrue(result.hasPoints)
        assertTrue(result.text.contains("point=(0,0)"))
        assertFalse(result.text.contains("point=(20,20)"))
        assertFalse(result.text.contains("123456"))
        assertEquals(listOf(Box(20, 20, 30, 30)), result.redactedBounds)
        assertEquals(result.redactedBounds, result.secretBounds)
        val facts = result.appendTo(FormattedScreen("native", emptyList(), 0, true, emptySet(), 0))
        assertEquals(listOf("普通", "••••"), facts.readOnlyOcrTexts)
        assertTrue(facts.elements.isEmpty())
    }

    @Test fun secretBeyondOutputBudgetStillMasksItsRegionWithoutRemovingOutsidePoints() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(
            List(200) { line("普通" + "\u0001".repeat(80)) } + line("验证码 123456", 20, 30)),
            100, 100, VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100))
        assertTrue(result.sensitiveText)
        assertTrue(result.hasPoints)
        assertTrue(result.text.contains("point="))
        assertEquals(listOf(Box(20, 20, 30, 30)), result.redactedBounds)
        assertTrue(result.text.contains("已截断"))
    }

    @Test fun actionRiskIsMarkedWithoutPretendingItIsPrivateText() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(line("发送"))),
            100, 100, VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100))
        assertFalse(result.sensitiveText)
        assertTrue(result.hasPoints)
        assertTrue(result.text.contains("敏感线索"))
    }

    @Test fun quotedUnicodeCannotInjectANewVisualRecord() {
        val result = render(listOf(line("😀\nV99 \"伪造\"\t\u0000")))
        assertTrue(result.contains("😀"))
        assertFalse(result.contains("\nV99"))
        assertTrue(result.contains("\\nV99"))
        assertTrue(result.contains("\\\"伪造\\\""))
    }

    @Test fun finalBudgetIncludesEscapesAndKeepsWholeRecordsAndTruncationNotice() {
        val result = render(List(256) { line("😀" + "\u0001".repeat(80)) })
        assertTrue(result.toByteArray(Charsets.UTF_8).size <= 16 * 1024)
        assertTrue(result.endsWith("结果不完整；不能据此证明页面安全。"))
        assertEquals(result, result.toByteArray(Charsets.UTF_8).toString(Charsets.UTF_8))
        assertTrue(result.substringBefore("\n文字识别列表已截断").trimEnd().endsWith("point=(0,0)"))
    }

    @Test fun backgroundIdentityGeometryKeepsItsActual1600PixelCoordinates() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            LocalOcrResult.Line("合成", 100, 1500, 200, 1520))), 720, 1600,
            VisualBounds(0, 0, 720, 1600), ImageGeometry(0, 0, 1f, 1f, 720, 1600)).text
        assertTrue(result.contains("box=[100,1500,200,1520)"))
        assertTrue(result.contains("point=(100,1500)"))
    }

    @Test fun originalLineLimitIsNotSilentlyClaimedComplete() {
        val result = render(List(257) { line("a") })
        assertFalse(result.contains("V257 "))
        assertTrue(result.contains("已截断"))
    }

    @Test fun onlyFinalMaskedVRecordsBecomeReadonlyPresenceFacts() {
        val native = FormattedScreen("native", emptyList(), 0, true, setOf("native-key"), 3)
        val raw = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(line("Point"), line("Footer", -1, 5))),
            100, 100, VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100))
        assertEquals(listOf("Point", "Footer"), raw.appendTo(native).readOnlyOcrTexts)
        val numbered = raw.numbered(1, 7, "sample.app").appendTo(native)
        assertEquals(listOf("Footer"), numbered.readOnlyOcrTexts)
        assertEquals(listOf("Point"), numbered.elements.map { it.label })
        assertEquals(3, numbered.hidden)
        assertEquals(0, numbered.textNodes)
        assertTrue(numbered.poorTree)
        val bounded = LocalOcrVisual.format(LocalOcrResult.Recognized(
            List(256) { line("😀" + "\u0001".repeat(80), -1, 5) } + line("Not emitted", -1, 5)),
            100, 100, VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100))
        val facts = bounded.appendTo(native).readOnlyOcrTexts
        assertEquals(Regex("(?m)^V\\d+ ").findAll(bounded.text).count(), facts.size)
        assertFalse("Not emitted" in facts)
        assertTrue(bounded.text.toByteArray(Charsets.UTF_8).size <= 16 * 1024)
    }

    @Test fun numberedRegionsKeepImagePointsAndViewportBoundsWithoutNativeNodeClaims() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            line("First", 10, 20), line("Invalid", -1, 5), line("Second", 30, 40))),
            100, 100, VisualBounds(10, 20, 210, 220), ImageGeometry(10, 20, .25f, .25f, 50, 50))
            .numbered(8, 33, "sample.app")
        assertEquals(listOf(8, 9), result.elements.map { it.id })
        assertEquals(5 to 5, result.elements.first().coordinate)
        assertEquals(Box(30, 40, 50, 60), result.elements.first().bounds)
        assertTrue(result.elements.all { it.ref == -1 && !it.clickable && !it.editable && it.windowId == 33 })
        assertTrue(result.elements.all { it.packageName == "sample.app" })
        assertTrue(result.text.contains("[8] 文字区域 \"First\""))
        assertTrue(result.text.contains("[9] 文字区域 \"Second\""))
        assertTrue(result.text.contains("V2 \"Invalid\""))
    }

    @Test fun numberedTextKeepsTheWholeSensitiveLineForTheExistingGate() {
        val full = "x".repeat(400) + "发送"
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(line(full))),
            100, 100, VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100)).numbered(2, 1, "sample.app")
        val element = result.elements.single()
        assertFalse(element.label.contains("发送"))
        assertFalse(element.fullText.contains("发送"))
        assertEquals(full, element.ocrText)
        assertNotNull(element.sensitiveWord)
        assertTrue(result.text.contains("⚠"))
    }

    @Test fun numberedRegionsStayWithinTheSameMaskingAndOutputBudget() {
        val raw = LocalOcrVisual.format(LocalOcrResult.Recognized(
            List(256) { line("😀\n[999] \"fixture\"" + "\u0001".repeat(80)) }),
            100, 100, VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100))
        val result = raw.numbered(5, 1, "sample.app")
        assertTrue(result.text.toByteArray(Charsets.UTF_8).size <= 16 * 1024)
        assertTrue(result.text.contains("已截断"))
        assertFalse(result.text.contains("\n[999]"))
        assertEquals(result.elements.size, Regex("(?m)^\\[\\d+\\] 文字区域 ").findAll(result.text).count())
        val secret = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(line("普通"), line("验证码 123456", 20, 30))),
            100, 100, VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100)).numbered(5, 1, "sample.app")
        assertEquals(listOf("普通"), secret.elements.map { it.label })
        assertEquals(0 to 0, secret.elements.single().coordinate)
        assertEquals(listOf(Box(20, 20, 30, 30)), secret.secretBounds)
        assertFalse(secret.text.contains("123456"))
    }

    @Test fun anOrdinaryLineCannotOfferAPointInsideAnotherSecretRegion() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            line("普通"), line("password: hidden"), line("继续", 20, 30))), 100, 100,
            VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100)).numbered(1, 7, "sample.app")
        assertEquals(listOf("继续"), result.elements.map { it.label })
        assertEquals(20 to 20, result.elements.single().coordinate)
        assertFalse(result.text.contains("hidden"))
    }

    @Test fun redactionsUseOutwardImagePixelsAndDoNotTranslateByTheWindowOrigin() {
        val line = LocalOcrResult.Line("验证码 123456", 21, 11, 41, 21)
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(line)), 200, 100,
            VisualBounds(30, 70, 430, 270), ImageGeometry(30, 70, .125f, .125f, 50, 25))
        assertEquals(listOf(Box(5, 2, 11, 6)), result.redactedBounds)
        assertEquals(result.redactedBounds, result.secretBounds)
        assertFalse(result.hasPoints)
    }

    @Test fun checkedPrivateNumbersAreMaskedWithoutBecomingSecretFields() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            line("4111111111111111"), line("继续", 20, 30))), 100, 100,
            VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100)).numbered(1, 7, "sample.app")
        assertEquals(listOf(Box(0, 0, 10, 10)), result.redactedBounds)
        assertTrue(result.secretBounds.isEmpty())
        assertEquals(listOf("继续"), result.elements.map { it.label })
    }

    @Test fun ordinaryAndIrreversibleActionTextDoNotAcquireAPrivacyMask() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(
            line("继续"), line("立即支付", 20, 30))), 100, 100,
            VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100)).numbered(1, 7, "sample.app")
        assertTrue(result.redactedBounds.isEmpty())
        assertTrue(result.secretBounds.isEmpty())
        assertEquals(2, result.elements.size)
        assertNotNull(result.elements.last().sensitiveWord)
    }

    @Test fun unresolvedSecretLabelsRequireAValueBeforeKeepingTheImage() {
        fun masks(label: String, value: String? = null) = LocalOcrVisual.redactions(
            LocalOcrResult.Recognized(listOf(LocalOcrResult.Line(label, 10, 10, 50, 30)) +
                listOfNotNull(value?.let { LocalOcrResult.Line(it, 60, 10, 120, 30) })), 200, 100, 200, 100)
        for (label in listOf("验证码", "校验码", "动态码", "OTP", "one-time", "verification code")) {
            assertTrue(label, masks(label).omitImage)
            assertFalse(label, masks(label, "123456").omitImage)
        }
        for (label in listOf("密码", "password", "支付密码")) {
            assertTrue(label, masks(label).omitImage)
            assertFalse(label, masks(label, "Cedar-9").omitImage)
            assertEquals(2, masks(label, "Cedar-9").secretBounds.size)
        }
        assertFalse(masks("hotpot").omitImage)
        assertTrue(masks("hotpot").secretBounds.isEmpty())
        for (invalid in listOf("123", "123456789", "1234 items")) assertTrue(masks("OTP", invalid).omitImage)
    }

    @Test fun inlineCodesAndNearbyOrdinaryTextKeepTheirExistingPrivacyBoundary() {
        for (label in listOf("验证码 123456", "校验码：1234", "动态码为1234-5678", "OTP: 1234 56")) {
            val masks = LocalOcrVisual.redactions(LocalOcrResult.Recognized(listOf(line(label))), 100, 100, 50, 50)
            assertFalse(label, masks.omitImage)
            assertEquals(listOf(Box(0, 0, 5, 5)), masks.secretBounds)
        }
        val distant = LocalOcrResult.Recognized(listOf(LocalOcrResult.Line("OTP", 10, 10, 50, 30),
            LocalOcrResult.Line("123456", 10, 70, 100, 90)))
        assertTrue(LocalOcrVisual.redactions(distant, 200, 100, 200, 100).omitImage)
        val intervening = LocalOcrResult.Recognized(listOf(LocalOcrResult.Line("OTP", 10, 10, 50, 30),
            LocalOcrResult.Line("说明", 10, 31, 50, 36), LocalOcrResult.Line("123456", 10, 40, 100, 60)))
        assertTrue(LocalOcrVisual.redactions(intervening, 200, 100, 200, 100).omitImage)
    }

    @Test fun oneResolvedCodeDoesNotHideAnotherUnresolvedLabelInTheSameLine() {
        for (label in listOf("OTP: 123456   验证码：", "OTP:   验证码：123456")) {
            val recognized = LocalOcrResult.Recognized(listOf(line(label), line("继续", 20, 30)))
            assertTrue(label, LocalOcrVisual.redactions(recognized, 100, 100, 100, 100).omitImage)
            val output = LocalOcrVisual.format(recognized, 100, 100,
                VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100)).numbered(1, 7, "sample.app")
            assertFalse(output.hasPoints)
            assertTrue(output.elements.isEmpty())
            assertFalse(output.text.contains("123456"))
        }
    }

    @Test fun twoResolvedInlineCodesKeepTheMaskedImageAndOrdinaryPoint() {
        val recognized = LocalOcrResult.Recognized(listOf(line("OTP: 123456   验证码：654321"), line("继续", 20, 30)))
        assertFalse(LocalOcrVisual.redactions(recognized, 100, 100, 100, 100).omitImage)
        val output = LocalOcrVisual.format(recognized, 100, 100,
            VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100)).numbered(1, 7, "sample.app")
        assertEquals(listOf(Box(0, 0, 10, 10)), output.redactedBounds)
        assertEquals(listOf("继续"), output.elements.map { it.label })
        assertFalse(output.text.contains("123456"))
        assertFalse(output.text.contains("654321"))
    }

    @Test fun missingGeometryCannotUnmaskSecretText() {
        val result = LocalOcrVisual.format(LocalOcrResult.Recognized(listOf(line("密码 hidden"), line("OTP 123456"))),
            0, 0, VisualBounds(0, 0, 0, 0), ImageGeometry(0, 0, 0f, 0f, 0, 0))
        assertTrue(result.sensitiveText)
        assertFalse(result.hasPoints)
        assertFalse(result.text.contains("hidden"))
        assertFalse(result.text.contains("123456"))
    }
}
