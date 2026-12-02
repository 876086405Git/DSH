package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhoneSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.SelectorResolution
import org.junit.Assert.*
import org.junit.Test

class LocalOcrDedupTest {
    private val box = Box(0, 0, 40, 30)
    private val target = LocalOcrVisual.NativeTarget(7, "sample.app", "Next", "Next", box)
    private fun recognized(vararg lines: LocalOcrResult.Line) = LocalOcrVisual.format(
        LocalOcrResult.Recognized(lines.toList()), 100, 100,
        VisualBounds(0, 0, 100, 100), ImageGeometry(0, 0, 1f, 1f, 100, 100))
    private fun line(text: String = "Next", bounds: Box = Box(5, 5, 25, 15)) =
        LocalOcrResult.Line(text, bounds.left, bounds.top, bounds.right, bounds.bottom)
    private fun native() = ScreenFormat.format(ScreenInput("s1", "Sample", "sample.app", 100, 100,
        false, listOf(UiWindow(7, WindowKind.APP, "sample.app", null, Box(0, 0, 100, 100),
            UiNode(ref = 0, className = "android.widget.Button", text = "Next", bounds = box,
                clickable = true, actionClick = true, rawChildCount = 0)))))

    @Test fun sameCapturedNativeControlRemainsALiteralTargetAfterOcr() {
        val native = native()
        val result = recognized(line()).numbered(2, 7, "sample.app", listOf(target))
        val combined = result.appendTo(native)
        val found = PhoneSelector.resolve(PlanSelector.Literal(text = "Next"), combined)
        assertTrue(found is SelectorResolution.Found)
        assertSame(native.elements.single(), (found as SelectorResolution.Found).element)
        assertTrue(result.elements.isEmpty())
        assertTrue(combined.readOnlyOcrTexts.isEmpty())
        assertFalse(result.text.contains("[2]"))
    }

    @Test fun onlyTheGeometricallyDuplicatedOccurrenceIsRemovedBeforeNumbering() {
        val result = recognized(line(), line(bounds = Box(60, 60, 80, 75)), line("Continue", Box(60, 80, 90, 95)))
            .numbered(2, 7, "sample.app", listOf(target))
        assertEquals(listOf(2, 3), result.elements.map { it.id })
        assertEquals(listOf("Next", "Continue"), result.elements.map { it.label })
        assertEquals(Box(60, 60, 80, 75), result.elements.first().bounds)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = "Next"), result.appendTo(native())) is SelectorResolution.Ambiguous)
        assertEquals(2, Regex("(?m)^\\[\\d+\\] 文字区域 ").findAll(result.text).count())
    }

    @Test fun missingGeometryDifferentWindowOrDifferentPackageNeverCollapsesATarget() {
        for (other in listOf(target.copy(bounds = Box(0, 0, 0, 0)), target.copy(windowId = 8),
            target.copy(packageName = "other.app"), target.copy(packageName = null),
            target.copy(bounds = Box(10, 5, 30, 20)))) {
            val result = recognized(line()).numbered(2, 7, "sample.app", listOf(other))
            assertEquals(1, result.elements.size)
        }
    }

    @Test fun overlappingNativeTargetsDoNotProveAUniqueControl() {
        val result = recognized(line()).numbered(3, 7, "sample.app", listOf(target, target.copy(bounds = Box(1, 1, 39, 29))))
        assertEquals(1, result.elements.size)
    }

    @Test fun clippedOrMergedNativeTextCannotHideTheWholeOcrSafetyText() {
        val full = "x".repeat(400) + "发送"
        val clipped = ScreenFormat.clip(full, ScreenFormat.LABEL_CAP)
        val candidates = listOf(target.copy(label = clipped, fullText = ScreenFormat.clip(full, ScreenFormat.FULL_CAP)),
            target.copy(label = "Next", fullText = "Next · Footer"))
        val result = recognized(line(full), line()).numbered(3, 7, "sample.app", candidates)
        assertEquals(2, result.elements.size)
        assertEquals(full, result.elements.first().ocrText)
        assertNotNull(result.elements.first().sensitiveWord)
        assertTrue(result.text.contains("⚠"))
    }

    @Test fun sensitiveShortLineIsRetainedEvenIfANativeCandidateClaimsTheSameText() {
        val result = recognized(line("发送")).numbered(2, 7, "sample.app",
            listOf(target.copy(label = "发送", fullText = "发送")))
        assertEquals("发送", result.elements.single().ocrText)
        assertNotNull(result.elements.single().sensitiveWord)
    }

    @Test fun removingTheLastDuplicateKeepsReadonlyVisualRecords() {
        val result = recognized(line(), line("Footer", Box(-1, 1, 20, 15)))
            .numbered(2, 7, "sample.app", listOf(target))
        assertTrue(result.elements.isEmpty())
        assertFalse(result.hasPoints)
        assertTrue(result.text.contains("V2 \"Footer\""))
        assertFalse(result.text.contains("[2]"))
        assertEquals(listOf("Footer"), result.appendTo(native()).readOnlyOcrTexts)
    }

    @Test fun anExactShortPrefixDoesNotEraseAnUnclippedLongOcrLine() {
        val full = "Next" + "x".repeat(60)
        val result = recognized(line(full)).numbered(2, 7, "sample.app",
            listOf(target.copy(label = ScreenFormat.clip(full, ScreenFormat.LABEL_CAP), fullText = full)))
        assertEquals(full, result.elements.single().ocrText)
    }
}
