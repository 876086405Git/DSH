package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class BackgroundTreeUnicodeTest {
    private fun utf8RoundTrip(text: String): String =
        Json.parse(String(Json.write(text).toByteArray(Charsets.UTF_8), Charsets.UTF_8)) as String

    @Test fun aClippedLabelCopiedFromUtf8OutputStillFindsItsBackgroundElement() {
        val raw = "甲".repeat(58) + "\uD83D\uDE00" + "乙"
        val label = BackgroundTree.label(raw, "", filled = true, password = false, secret = false)
        val elements = (1..5).map { id ->
            Element(id, "按钮", if (id == 1) label else "ordinary $id", Region.MIDDLE,
                packageName = "example.app")
        }
        val text = BackgroundTree.render("b1", "Example", true, false, elements,
            background = true, poorTree = false, overflow = 0, treeComplete = true)
        val frame = BackgroundRuntime.frame(ScreenSnapshot("b1", text, "Example", "example.app"),
            elements.map { BackgroundRuntime.Fact(it, clickable = true, longClickable = false, focused = false) },
            complete = true, hidden = 0, portrait = true, keyboardUp = false, singleWindow = true)
        assertTrue(frame.complete)
        assertEquals(5, frame.formatted.elements.size)
        val received = utf8RoundTrip(text)
        val rowPrefix = "[1] 按钮 "
        val copied = received.lineSequence().map(String::trimStart)
            .single { it.startsWith(rowPrefix) }.removePrefix(rowPrefix)
        val request = Json.write(mapOf("screen" to "background", "steps" to listOf(mapOf(
            "do" to "tap", "on" to mapOf("text" to copied, "role" to "button"),
        ))))
        val plan = PhonePlanParser.parse(String(request.toByteArray(Charsets.UTF_8), Charsets.UTF_8))
        val action = plan.steps.single().action as PlanAction.Tap
        val resolution = PhoneSelector.resolve(action.on, frame.formatted)
        val gone = RuntimeConditions.check(PlanCondition.Gone(action.on), frame, null)
        assertTrue("A copied label must still identify the visible row: $resolution; gone=$gone",
            resolution is SelectorResolution.Found)
        assertEquals(1, (resolution as SelectorResolution.Found).element.id)
        assertEquals(ConditionCheck.Pending, gone)
        assertEquals("甲".repeat(58) + "…", copied)
        assertEquals(label, copied)
        assertEquals(text, received)
        assertEquals(copied, BackgroundTree.inputLabel(raw, null, null, false, null))
    }

    @Test fun normalClippingBoundariesKeepTheirExistingLabelsAndUtf16Budget() {
        val emoji = "\uD83D\uDE00"
        val cases = listOf(
            "甲".repeat(57) + emoji + "乙乙" to "甲".repeat(57) + emoji + "…",
            "甲".repeat(59) + emoji + "乙" to "甲".repeat(59) + "…",
            "甲".repeat(61) to "甲".repeat(59) + "…",
            "甲".repeat(58) + emoji to "甲".repeat(58) + emoji,
        )
        for ((raw, expected) in cases) {
            val label = BackgroundTree.label(raw, "", filled = true, password = false, secret = false)
            assertEquals(expected, label)
            assertTrue(label.length <= BackgroundTree.LINE_CAP)
            assertEquals(expected, BackgroundTree.inputLabel(raw, null, null, false, null))
            val text = BackgroundTree.render("b1", "Example", true, false,
                listOf(Element(1, "按钮", label, Region.MIDDLE)), background = true, poorTree = true,
                overflow = 0, treeComplete = true)
            assertEquals(text, utf8RoundTrip(text))
        }
    }
}
