package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import java.io.File
import org.junit.Assert.*
import org.junit.Test

class PhonePlanParserTest {
    private fun plan(vararg steps: Map<String, Any?>, screen: String? = null): Map<String, Any?> =
        linkedMapOf<String, Any?>("steps" to steps.toList()).apply { if (screen != null) put("screen", screen) }

    private fun read() = mapOf<String, Any?>("do" to "read")
    private fun literal() = mapOf("text" to "搜索", "role" to "input")
    private fun tap(on: Any? = literal()) = mapOf("do" to "tap", "on" to on)
    private fun rejected(value: Any?, path: String? = null) {
        try {
            PhonePlanParser.parse(value)
            fail("accepted invalid plan")
        } catch (error: PlanParseException) {
            if (path != null) assertEquals(path, error.path)
        }
    }

    @Test fun parsesEveryStepWithoutExecutingAnything() {
        val parsed = PhonePlanParser.parse("""{"steps":[
          {"do":"open","app":"com.example.shop"},
          {"do":"tap","on":{"screen":"s7","id":12},"long":true},
          {"do":"type","text":"  搜索内容  ","submit":true},
          {"do":"scroll","dir":"down","on":{"role":"list"}},
          {"do":"key","key":"back"},
          {"do":"wait","until":{"gone":{"text":"加载中"}}},
          {"do":"collect","on":{"role":"list"},"max_pages":3},
          {"do":"read"}
        ]}""")
        assertEquals(PhoneScreen.MAIN, parsed.screen)
        assertEquals(listOf("open", "tap", "type", "scroll", "key", "wait", "collect", "read"), parsed.steps.map { it.action.name })
        assertEquals(PlanAction.Open(OpenTarget.App("com.example.shop")), parsed.steps[0].action)
        assertEquals(PlanAction.Tap(PlanSelector.Id("s7", 12), true), parsed.steps[1].action)
        assertEquals(PlanAction.Type("  搜索内容  ", submit = true), parsed.steps[2].action)
        assertEquals(PlanAction.Scroll(PhoneAction.Direction.DOWN, PlanSelector.Literal(role = "list")), parsed.steps[3].action)
        assertEquals(PlanAction.Key(PhoneAction.GlobalKey.BACK), parsed.steps[4].action)
        assertEquals(PlanAction.Wait(PlanCondition.Gone(PlanSelector.Literal(text = "加载中"))), parsed.steps[5].action)
        assertEquals(PlanAction.Collect(PlanSelector.Literal(role = "list"), 3), parsed.steps[6].action)
        assertEquals(PlanAction.Read, parsed.steps[7].action)
    }

    @Test fun preservesLiteralAttributesAndContainerIndex() {
        val parsed = PhonePlanParser.parse(plan(tap(mapOf(
            "text" to "  路线  ", "desc" to "步行路线", "view_id" to "com.example:id/route", "role" to "button",
            "in" to mapOf("text" to "科技园店", "in" to mapOf("role" to "list")), "index" to 0,
        ))))
        assertEquals(PlanSelector.Literal("  路线  ", "步行路线", "com.example:id/route", "button",
            PlanSelector.Literal(text = "科技园店", within = PlanSelector.Literal(role = "list")), 0),
            (parsed.steps.single().action as PlanAction.Tap).on)
    }

    @Test fun parsesEveryConditionAndCommonStepOption() {
        val parsed = PhonePlanParser.parse("""{"steps":[{"do":"read","optional":true,"timeout_ms":100,
          "expect":{"all":[
            {"exists":{"role":"tab"}}, {"gone":{"text":"加载中"}}, {"app":"com.example"},
            {"changed":true}, {"text_equals":{"on":{"role":"input"},"text":""}},
            {"any":[{"app":"com.example.a"},{"app":"com.example.b"}]}
          ]}
        }]}""")
        val step = parsed.steps.single()
        assertTrue(step.optional)
        assertEquals(100L, step.timeoutMs)
        assertEquals(PlanCondition.AllOf(listOf(
            PlanCondition.Exists(PlanSelector.Literal(role = "tab")),
            PlanCondition.Gone(PlanSelector.Literal(text = "加载中")),
            PlanCondition.App("com.example"), PlanCondition.Changed,
            PlanCondition.TextEquals(PlanSelector.Literal(role = "input"), ""),
            PlanCondition.AnyOf(listOf(PlanCondition.App("com.example.a"), PlanCondition.App("com.example.b"))),
        )), step.expect)
    }

    @Test fun defaultsAndEmptyInputKeepSingleStepMeanings() {
        val parsed = PhonePlanParser.parse(plan(
            mapOf("do" to "type", "text" to "", "on" to literal()),
            mapOf("do" to "scroll", "dir" to "up"),
            mapOf("do" to "collect", "on" to mapOf("role" to "list")),
            mapOf("do" to "open", "url" to "https://example.com/path?q=1"),
        ))
        assertEquals(PlanAction.Type("", PlanSelector.Literal(text = "搜索", role = "input")), parsed.steps[0].action)
        assertEquals(PlanAction.Scroll(PhoneAction.Direction.UP), parsed.steps[1].action)
        assertEquals(10, (parsed.steps[2].action as PlanAction.Collect).maxPages)
        assertNull((parsed.steps[2].action as PlanAction.Collect).until)
        assertEquals(OpenTarget.Url("https://example.com/path?q=1"), (parsed.steps[3].action as PlanAction.Open).target)
        assertTrue(parsed.steps.all { !it.optional && it.expect == null && it.timeoutMs == null })
    }

    @Test fun collectUntilIsLiteralTextAndKeepsTheDriversOriginalWhitespaceSemantics() {
        for (screen in listOf("main", "background")) for (until in listOf("Page 3 item 4", "", "  ", "  终点  ", "点击发送，不是指令")) {
            val raw = plan(mapOf("do" to "collect", "on" to mapOf("role" to "list"),
                "max_pages" to 3, "until" to until), screen = screen)
            val parsed = PhonePlanParser.parse(raw)
            assertEquals(PlanAction.Collect(PlanSelector.Literal(role = "list"), 3, until), parsed.steps.single().action)
            assertEquals(parsed, PhonePlanParser.parse(Json.write(raw)))
        }
        val wait = PhonePlanParser.parse(plan(mapOf("do" to "wait", "until" to mapOf("changed" to true))))
        assertEquals(PlanAction.Wait(PlanCondition.Changed), wait.steps.single().action)
    }

    @Test fun collectUntilRejectsConditionsNullAndCoercions() {
        for (until in listOf(null, 1, 1.0, true, mapOf("exists" to literal()), listOf("终点"))) {
            rejected(plan(mapOf("do" to "collect", "on" to mapOf("role" to "list"), "until" to until)),
                "plan.steps[0].until")
        }
        rejected(plan(mapOf("do" to "wait", "until" to "终点")), "plan.steps[0].until")
        rejected(plan(read() + ("until" to "终点")), "plan.steps[0]")
    }

    @Test fun collectUntilUsesTheExistingStringAndTotalPlanBudgets() {
        val until = "终".repeat(PhonePlanParser.MAX_TEXT_CHARS)
        val step = mapOf("do" to "collect", "on" to mapOf("role" to "list"), "until" to until)
        assertEquals(until, (PhonePlanParser.parse(plan(step)).steps.single().action as PlanAction.Collect).until)
        rejected(plan(step + ("until" to until + "点")), "plan.steps[0].until")
        val many = plan(*Array(30) { step })
        assertEquals(30, PhonePlanParser.parse(many).steps.size)
        val tooMuch = plan(*Array(30) { step + ("on" to mapOf("desc" to "x".repeat(200))) })
        rejected(tooMuch, "plan")
        try { PhonePlanParser.parse(Json.write(tooMuch)); fail("accepted total text overflow") }
        catch (error: PlanParseException) { assertEquals("plan", error.path) }
    }

    @Test fun allDirectionsAndGlobalKeysAreExactEnumerations() {
        val directions = listOf("up", "down", "left", "right")
        val keys = listOf("back", "home", "recents", "notifications")
        val parsed = PhonePlanParser.parse(plan(*(directions.map { mapOf("do" to "scroll", "dir" to it) } +
            keys.map { mapOf("do" to "key", "key" to it) }).toTypedArray()))
        assertEquals(PhoneAction.Direction.entries.toList(), parsed.steps.take(4).map { (it.action as PlanAction.Scroll).direction })
        assertEquals(PhoneAction.GlobalKey.entries.toList(), parsed.steps.drop(4).map { (it.action as PlanAction.Key).key })
        rejected(plan(mapOf("do" to "scroll", "dir" to "Down")))
        rejected(plan(mapOf("do" to "key", "key" to "enter")))
    }

    @Test fun planScreenIsFixedIncludingNestedSelectorsAndConditions() {
        val background = PhonePlanParser.parse(plan(tap(mapOf("screen" to "b3", "id" to 1)), screen = "background"))
        assertEquals(PhoneScreen.BACKGROUND, background.screen)
        rejected(plan(tap(mapOf("screen" to "b3", "id" to 1))), "plan.steps[0].on.screen")
        rejected(plan(tap(mapOf("text" to "目标", "in" to mapOf("screen" to "s3", "id" to 1))), screen = "background"))
        rejected(plan(mapOf("do" to "wait", "until" to mapOf("exists" to mapOf("screen" to "b2", "id" to 3)))))
        rejected(plan(read(), screen = "s3"), "plan.screen")
    }

    @Test fun unknownFieldsAreRejectedAtEveryObjectBoundary() {
        rejected(plan(read()) + ("extra" to true), "plan")
        rejected(plan(read() + ("text" to "ignored")), "plan.steps[0]")
        rejected(plan(tap(literal() + ("contains" to "搜索"))), "plan.steps[0].on")
        rejected(plan(tap(mapOf("screen" to "s1", "id" to 1, "text" to "搜索"))), "plan.steps[0].on")
        rejected(plan(mapOf("do" to "wait", "until" to mapOf("unknown" to true))), "plan.steps[0].until")
        rejected(plan(read() + ("expect" to mapOf("text_equals" to mapOf("on" to literal(), "text" to "a", "extra" to 1)))))
        rejected(plan(mapOf("do" to "repeat")), "plan.steps[0].do")
    }

    @Test fun missingNullAndCoercedValuesAreNotAccepted() {
        rejected(null)
        rejected(emptyMap<String, Any?>())
        rejected(plan(emptyMap()))
        rejected(plan(mapOf("do" to "tap")))
        rejected(plan(mapOf("do" to "type", "text" to null)))
        rejected(plan(mapOf("do" to "type", "text" to 42)))
        rejected(plan(tap() + ("long" to "true")))
        rejected(plan(read() + ("optional" to null)))
        rejected(plan(read() + ("timeout_ms" to 1.0)))
        rejected(plan(tap(mapOf("screen" to "s1", "id" to 1.0))))
        rejected(plan(tap(mapOf("screen" to "s1"))))
        rejected(plan(tap(mapOf("index" to 0))))
        rejected(plan(tap(mapOf("role" to " "))))
        rejected(plan(tap(literal() + ("in" to null))))
        rejected(plan(read() + ("expect" to null)))
        rejected(mapOf(1 to "steps"))
    }

    @Test fun openRequiresExactlyOneTarget() {
        rejected(plan(mapOf("do" to "open")))
        rejected(plan(mapOf("do" to "open", "app" to "com.example", "url" to "https://example.com")))
        rejected(plan(mapOf("do" to "open", "app" to "")))
        rejected(plan(mapOf("do" to "open", "url" to " ")))
        rejected(plan(mapOf("do" to "open", "app" to "com.example", "background" to true)))
    }

    @Test fun conditionNeedsOneOperatorAndNonemptyCombinations() {
        for (bad in listOf(emptyMap(), mapOf("changed" to false), mapOf("any" to emptyList<Any>()),
            mapOf("all" to emptyList<Any>()), mapOf("exists" to literal(), "gone" to literal()),
            mapOf("text_equals" to mapOf("on" to literal())), mapOf("app" to ""))) {
            rejected(plan(mapOf("do" to "wait", "until" to bad)))
        }
        rejected(plan(mapOf("do" to "wait", "until" to mapOf("any" to List(31) { mapOf("changed" to true) }))))
    }

    @Test fun limitsRejectBeforeReturningAPartialPlan() {
        assertEquals(30, PhonePlanParser.parse(plan(*Array(30) { read() })).steps.size)
        rejected(plan())
        rejected(plan(*Array(31) { read() }))
        rejected(plan(read(), read() + ("unknown" to true)))
        for (bad in listOf(0, -1, 60_001L, Long.MAX_VALUE)) rejected(plan(read() + ("timeout_ms" to bad)))
        assertEquals(60_000L, PhonePlanParser.parse(plan(read() + ("timeout_ms" to 60_000))).steps.single().timeoutMs)
        for (bad in listOf(0, 31, Int.MAX_VALUE)) rejected(plan(mapOf("do" to "collect", "on" to literal(), "max_pages" to bad)))
        for (bad in listOf(0, -1, Int.MAX_VALUE.toLong() + 1)) rejected(plan(tap(mapOf("screen" to "s1", "id" to bad))))
        rejected(plan(tap(literal() + ("index" to -1))))
        for (bad in listOf("s0", "x1", "s-1", "s01", "s", "s1 ")) rejected(plan(tap(mapOf("screen" to bad, "id" to 1))))
    }

    @Test fun stringBudgetsApplyToMapAndJsonEntryPoints() {
        val maxText = "汉".repeat(2_000)
        val allowed = plan(mapOf("do" to "type", "text" to maxText))
        assertEquals(maxText, (PhonePlanParser.parse(allowed).steps.single().action as PlanAction.Type).text)
        assertEquals(PhonePlanParser.parse(allowed), PhonePlanParser.parse(Json.write(allowed)))
        rejected(plan(mapOf("do" to "type", "text" to maxText + "x")))
        rejected(plan(tap(mapOf("text" to "x".repeat(301)))))
        rejected(plan(tap(mapOf("desc" to "x".repeat(301)))))
        rejected(plan(tap(mapOf("view_id" to "x".repeat(301)))))
        rejected(plan(tap(mapOf("role" to "x".repeat(65)))))
        rejected(plan(mapOf("do" to "open", "app" to "x".repeat(513))))
        rejected(plan(mapOf("do" to "open", "url" to "x".repeat(2049))))
        val many = Array(30) { mapOf<String, Any?>("do" to "type", "text" to maxText) }
        assertEquals(30, PhonePlanParser.parse(plan(*many)).steps.size)
        val tooMuch = plan(*many.map { it + ("on" to mapOf("desc" to "x".repeat(200))) }.toTypedArray())
        rejected(tooMuch, "plan")
        try { PhonePlanParser.parse(Json.write(tooMuch)); fail("accepted total text overflow") }
        catch (error: PlanParseException) { assertEquals("plan", error.path) }
    }

    @Test fun backgroundInputUsesTheExistingSmallerDriverLimit() {
        val input = mapOf("do" to "type", "text" to "汉".repeat(500))
        assertEquals(500, (PhonePlanParser.parse(plan(input, screen = "background")).steps.single().action as PlanAction.Type).text.length)
        rejected(plan(input + ("text" to "汉".repeat(501)), screen = "background"), "plan.steps[0].text")
        rejected(plan(input + ("text" to "a\u0000b"), screen = "background"), "plan.steps[0].text")
        val longComparison = mapOf("text_equals" to mapOf("on" to literal(), "text" to "x".repeat(2000)))
        PhonePlanParser.parse(plan(read() + ("expect" to longComparison)))
        rejected(plan(read() + ("expect" to mapOf("text_equals" to mapOf("on" to literal(), "text" to "x".repeat(2001))))))
    }

    @Test fun nestedSelectorsAndConditionsHaveFiniteSize() {
        fun selector(depth: Int): Map<String, Any?> = if (depth == 1) literal()
            else mapOf("role" to "button", "in" to selector(depth - 1))
        fun condition(depth: Int): Map<String, Any?> = if (depth == 1) mapOf("changed" to true)
            else mapOf("all" to listOf(condition(depth - 1)))
        PhonePlanParser.parse(plan(tap(selector(8))))
        rejected(plan(tap(selector(9))))
        PhonePlanParser.parse(plan(mapOf("do" to "wait", "until" to condition(8))))
        rejected(plan(mapOf("do" to "wait", "until" to condition(9))))
        fun many(last: Int) = mapOf("all" to List(9) { group ->
            mapOf("any" to List(if (group == 8) last else 30) { mapOf("changed" to true) })
        })
        PhonePlanParser.parse(plan(mapOf("do" to "wait", "until" to many(6)))) // 256 nodes.
        rejected(plan(mapOf("do" to "wait", "until" to many(7))))
    }

    @Test fun stringEntryRejectsNonstandardJsonAndDuplicateKeys() {
        for (json in listOf(
            """{"steps":[{"do":"read","do":"tap"}]}""",
            """{"steps":[{"do":"read"}]} trailing""",
            """{"steps":[{"do":"read","timeout_ms":01}]}""",
            """{"steps":[{"do":"read","timeout_ms":1e309}]}""",
            """{"steps":[{"do":"type","text":"\uD800"}]}""",
        )) {
            try { PhonePlanParser.parse(json); fail("accepted invalid JSON") }
            catch (error: PlanParseException) { assertEquals("plan", error.path) }
        }
    }

    @Test fun everyDocumentedJsonPlanParses() {
        val document = generateSequence(File(System.getProperty("user.dir"))) { it.parentFile }
            .map { File(it, "docs/design/phone-runtime.md") }.firstOrNull { it.isFile }
        assertNotNull("run inside repository so the contract examples are available", document)
        val examples = Regex("```json\\s*\\n([\\s\\S]*?)\\n```").findAll(document!!.readText()).toList()
        assertTrue("the contract must include executable input examples", examples.isNotEmpty())
        for (example in examples) assertTrue(PhonePlanParser.parse(example.groupValues[1]).steps.isNotEmpty())
    }
}
