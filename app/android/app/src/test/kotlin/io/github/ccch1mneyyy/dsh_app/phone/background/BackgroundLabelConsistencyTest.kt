package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhonePolicies
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.SafetyGate
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.SensitiveWords
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.WriteKind
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhoneSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCondition
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeConditions
import io.github.ccch1mneyyy.dsh_app.phone.runtime.SelectorResolution
import org.junit.Assert.*
import org.junit.Test

class BackgroundLabelConsistencyTest {
    @Test fun expandedRedactionStillNamesTheRenderedTarget() {
        assertRenderedTarget("x".repeat(47) + "1234567890123", "x".repeat(47) + "«银行卡 ****012…")
    }

    @Test fun shortLabelsKeepTheirRenderedName() {
        assertRenderedTarget("Alpha", "Alpha")
    }

    @Test fun longLabelsWithoutRedactionKeepTheirRenderedName() {
        assertRenderedTarget("x".repeat(100), "x".repeat(59) + "…")
    }

    @Test fun ordinaryLabelsKeepTheExistingPreRedactionWindow() {
        assertRenderedTarget("x".repeat(47) + "12345678901234", "x".repeat(47) + "123456789012…")
    }

    @Test fun inputNamesAlreadyCapExpandedRedaction() {
        val name = BackgroundTree.inputLabel("x".repeat(47) + "1234567890123", null, null, false, null)
        assertEquals("x".repeat(47) + "«银行卡 ****012…", name)
        assertEquals(BackgroundTree.LINE_CAP, name!!.length)
    }

    @Test fun aSensitiveSuffixStillRequiresItsExistingConfirmation() {
        val raw = "1234567890123" + "x".repeat(45) + "发送"
        val label = BackgroundTree.label(raw, "", filled = false, password = false, secret = false)
        val tasks = PhoneTasks().apply { begin(); approve("example.app") }
        val gate = SafetyGate({ PhonePolicies() }, tasks, { null })
        val target = TargetInfo("b1", 1, "按钮", label, "example.app", "Example", false, false, false)
        val verdict = gate.checkWrite(WriteKind.TAP, target, "example.app", "Example", screen = PhoneScreen.BACKGROUND)
        val reason = (verdict as? SafetyGate.Verdict.Confirm)?.reason
        val evidence = "label=${label.length}, hit=${SensitiveWords.confirmHit(label, null)}, verdict=${if (verdict === SafetyGate.Verdict.Allow) "Allow" else reason}"
        assertEquals(evidence, "sensitive:发送", reason)
    }

    private fun assertRenderedTarget(raw: String, expected: String) {
        val label = BackgroundTree.label(raw, "", filled = false, password = false, secret = false)
        val target = Element(1, "按钮", label, Region.MIDDLE,
            bounds = ElementBounds(0, 10, 100, 20), packageName = "example.app")
        val elements = listOf(target) + (2..5).map { id ->
            Element(id, "文本", "Other $id", Region.MIDDLE,
                bounds = ElementBounds(0, id * 10, 100, id * 10 + 10), packageName = "example.app")
        }
        val text = BackgroundTree.render("b1", "Example", true, false, elements,
            background = true, poorTree = false, overflow = 0, detailed = true, treeComplete = true)
        val prefix = "  [1] 按钮 "
        val suffix = " @[0,10,100,20]"
        val row = text.lineSequence().single { it.startsWith(prefix) }
        assertTrue(row.endsWith(suffix))
        val displayed = row.removePrefix(prefix).removeSuffix(suffix)
        val frame = BackgroundRuntime.frame(ScreenSnapshot("b1", text, "Example", "example.app"),
            elements.map { BackgroundRuntime.Fact(it, clickable = it.id == 1, longClickable = false, focused = false) },
            complete = true, hidden = 0, portrait = true, keyboardUp = false)
        val selector = PlanSelector.Literal(text = displayed)
        val resolution = PhoneSelector.resolve(selector, frame.formatted)
        val gone = RuntimeConditions.check(PlanCondition.Gone(selector), frame, null)
        val evidence = "label=${label.length}, displayed=${displayed.length}, resolution=$resolution, gone=$gone, complete=${frame.complete}"
        assertEquals(expected, displayed)
        assertTrue(frame.complete)
        assertEquals(label, frame.formatted.elements.first().fullText)
        assertEquals(evidence, displayed, frame.formatted.elements.first().label)
        assertTrue(evidence, resolution is SelectorResolution.Found)
        assertEquals(ConditionCheck.Pending, gone)
    }
}
