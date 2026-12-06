package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import org.junit.Assert.*
import org.junit.Test

class MainVisualEvidenceTest {
    private val screen = Box(0, 0, 400, 800)
    private fun button(action: Boolean = true, rawChildren: Int = 0) = UiNode(
        className = "android.widget.Button", text = "Continue", bounds = Box(20, 40, 180, 100),
        clickable = true, actionClick = action, rawChildCount = rawChildren)
    private fun evidence(child: UiNode = button(), others: List<UiNode> = emptyList(), complete: Boolean = true,
                         occlusions: List<Box> = emptyList()): MainVisualEvidence {
        val children = listOf(child) + others
        val root = UiNode(className = "android.widget.FrameLayout", bounds = screen,
            children = children, rawChildCount = children.size)
        return MainVisualEvidence(UiWindow(1, WindowKind.APP, "example.app", null, screen, root), screen, complete, occlusions)
    }
    @Test fun rawClickAndChildFactsDriveTheSameActualClassifier() {
        assertNotNull(evidence().target(50, 60))
        assertNull(evidence(button(action = false)).target(50, 60))
        assertNull(evidence(button(rawChildren = 1)).target(50, 60))
        assertNull(evidence(complete = false).target(50, 60))
    }
    @Test fun nonAncestorContainerAndSystemChromeCannotBeIgnored() {
        val cover = UiNode(className = "android.widget.FrameLayout", bounds = Box(0, 0, 200, 200),
            rawChildCount = 0)
        assertNull(evidence(others = listOf(cover)).target(50, 60))
        assertNull(evidence(occlusions = listOf(Box(0, 0, 400, 70))).target(50, 60))
        assertNotNull(evidence(occlusions = listOf(Box(0, 0, 400, 20))).target(50, 60))
    }
    @Test fun changedNativeActionCannotMatchTheOldOrdinaryTarget() {
        val old = evidence().target(50, 60)
        val fresh = evidence(button(action = false)).target(50, 60)
        assertNotNull(old); assertNull(fresh); assertNotEquals(old, fresh)
    }

    private fun formatted(vararg nodes: UiNode): FormattedScreen {
        val root = UiNode(className = "android.widget.FrameLayout", bounds = screen,
            children = nodes.toList(), rawChildCount = nodes.size)
        val window = UiWindow(1, WindowKind.APP, "example.app", null, screen, root)
        return ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false, listOf(window)))
    }

    @Test fun sensitiveNativeTargetSurvivesTheOrdinaryVisualClassifier() {
        val sensitive = UiNode(className = "android.widget.Button", text = "立即支付",
            bounds = Box(20, 40, 180, 100), clickable = true, actionClick = true, rawChildCount = 0)
        assertNull(evidence(sensitive).target(50, 60))
        val target = mainCoordinateSafetyTarget("s1", formatted(sensitive).elements, 50, 60)!!
        assertEquals("example.app", target.packageName)
        assertEquals("立即支付", target.label)
        assertNotNull(SafetyRules.sensitiveWord(target.label, target.viewId))
    }

    @Test fun clippedDisplayLabelDoesNotDiscardKnownSensitiveFacts() {
        val sensitive = UiNode(className = "android.widget.Button", text = "查看详情".repeat(20) + "支付",
            bounds = Box(20, 40, 180, 100), clickable = true, actionClick = true, rawChildCount = 0)
        val formatted = formatted(sensitive)
        assertFalse(formatted.elements.single().label.contains("支付"))
        val target = mainCoordinateSafetyTarget("s1", formatted.elements, 50, 60)!!
        assertEquals("支付", SafetyRules.sensitiveWord(target.label, target.viewId))
    }

    @Test fun nativeDescriptionCannotDisappearBehindAnOrdinaryVisibleLabel() {
        val sensitive = UiNode(className = "android.widget.Button", text = "继续", desc = "支付",
            bounds = Box(20, 40, 180, 100), clickable = true, actionClick = true, rawChildCount = 0)
        assertNull(evidence(sensitive).target(50, 60))
        val target = mainCoordinateSafetyTarget("s1", formatted(sensitive).elements, 50, 60)!!
        assertEquals("支付", SafetyRules.sensitiveWord(target.label, target.viewId))
    }

    @Test fun secretAtThePointTakesPrecedenceOverAnOverlappingSensitiveButton() {
        val sensitive = UiNode(className = "android.widget.Button", text = "支付", bounds = Box(20, 40, 180, 100),
            clickable = true, actionClick = true, rawChildCount = 0)
        val secret = UiNode(className = "android.widget.EditText", hint = "验证码", text = "123456",
            editable = true, bounds = Box(20, 40, 180, 100))
        val target = mainCoordinateSafetyTarget("s1", formatted(sensitive, secret).elements, 50, 60)!!
        assertTrue(SafetyRules.isSecretTarget(target))
        assertFalse(target.label.contains("123456"))
    }

    @Test fun offTargetSensitiveTextDoesNotTurnAnOrdinaryOrUnknownPointIntoASensitiveTarget() {
        val sensitive = UiNode(className = "android.widget.Button", text = "支付", bounds = Box(20, 140, 180, 200),
            clickable = true, actionClick = true, rawChildCount = 0)
        val formatted = formatted(button(), sensitive)
        assertNull(mainCoordinateSafetyTarget("s1", formatted.elements, 50, 60))
        assertNull(mainCoordinateSafetyTarget("s1", formatted.elements, 300, 300))
        assertNull(mainCoordinateSafetyTarget("s1", formatted.elements, 180, 160))
    }

    private fun ocr(native: FormattedScreen, text: String): FormattedScreen = LocalOcrVisual.format(
        LocalOcrResult.Recognized(listOf(LocalOcrResult.Line(text, 20, 40, 180, 100))), 400, 800,
        VisualBounds(0, 0, 400, 800), ImageGeometry(0, 0, 1f, 1f, 400, 800))
        .numbered((native.elements.maxOfOrNull { it.id } ?: 0) + 1, 1, "example.app").appendTo(native)

    @Test fun directCoordinatesKeepSameImageOcrActionRisksAtTheActualPoint() {
        val native = formatted()
        for (word in listOf("发送", "支付")) {
            val recognized = ocr(native, word)
            assertTrue(recognized.text.contains("⚠"))
            val target = mainCoordinateSafetyTarget("s1", native.elements, 50, 60, recognized)!!
            assertEquals(word, SafetyRules.sensitiveWord(target.label, target.viewId))
            assertNull(mainCoordinateSafetyTarget("s1", native.elements, 200, 60, recognized))
        }
    }

    @Test fun ordinaryOcrCannotReplaceNativeSensitiveOrSecretFacts() {
        val sensitive = UiNode(className = "android.widget.Button", text = "支付",
            bounds = Box(20, 40, 180, 100), clickable = true, actionClick = true, rawChildCount = 0)
        val native = formatted(sensitive)
        val target = mainCoordinateSafetyTarget("s1", native.elements, 50, 60, ocr(native, "Continue"))!!
        assertEquals("支付", SafetyRules.sensitiveWord(target.label, target.viewId))
        val secret = formatted(UiNode(className = "android.widget.EditText", hint = "验证码",
            editable = true, bounds = Box(20, 40, 180, 100)))
        assertTrue(SafetyRules.isSecretTarget(mainCoordinateSafetyTarget("s1", secret.elements, 50, 60, ocr(secret, "Continue"))))
    }
}
