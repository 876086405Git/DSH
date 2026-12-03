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
            if (value is String) PhonePlanParser.parse(value) else PhonePlanParser.parse(value)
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

    @Test fun unknownFieldsAreIgnoredAtEveryObjectBoundaryWithoutChangingInput() {
        val raw = plan(
            read() + mapOf("text" to "ignored-payload", "until" to "ignored-payload"),
            tap(mapOf("screen" to "s1", "id" to 1, "extra" to "ignored-payload")),
            tap(literal() + mapOf("contains" to "ignored-payload", "in" to mapOf("role" to "list", "extra" to true))),
            mapOf("do" to "wait", "until" to mapOf("changed" to true, "extra" to 1)),
            read() + ("expect" to mapOf("all" to listOf(
                mapOf("exists" to (literal() + ("extra" to true)), "extra" to true),
                mapOf("any" to listOf(mapOf("app" to "sample.app", "extra" to true)), "extra" to true),
                mapOf("text_equals" to mapOf("on" to (literal() + ("extra" to true)), "text" to "a", "extra" to 1)),
            ), "extra" to true)),
            mapOf("do" to "open", "app" to "sample.app", "background" to true),
        ) + ("extra" to "ignored-payload")
        val before = Json.write(raw)
        val clean = plan(read(), tap(mapOf("screen" to "s1", "id" to 1)),
            tap(literal() + ("in" to mapOf("role" to "list"))),
            mapOf("do" to "wait", "until" to mapOf("changed" to true)),
            read() + ("expect" to mapOf("all" to listOf(mapOf("exists" to literal()),
                mapOf("any" to listOf(mapOf("app" to "sample.app"))),
                mapOf("text_equals" to mapOf("on" to literal(), "text" to "a"))))),
            mapOf("do" to "open", "app" to "sample.app"))
        val expected = PhonePlanParser.parse(clean)
        for (parsed in listOf(PhonePlanParser.parse(raw), PhonePlanParser.parse(before))) {
            assertEquals(expected.steps, parsed.steps)
            assertEquals(expected.screen, parsed.screen)
        }
        assertEquals(before, Json.write(raw))
    }

    @Test fun warningsGroupByPathWithBoundedNamesAndNoValues() {
        val arbitraryName = "unknown-name\n" + "x".repeat(5_000)
        val raw = plan(*Array(14) { read() + mapOf(arbitraryName to "ignored-value", "extra" to "input-body",
            "timeout_ms" to 0) })
        val parsed = PhonePlanParser.parse(raw)
        assertTrue(parsed.steps.all { it.timeoutMs == 1L })
        assertEquals(13, parsed.warnings.size)
        val shownName = "unknown-name\n" + "x".repeat(50) + "…"
        assertEquals("plan.steps[0]：已忽略 2 个未知字段（${Json.write(listOf(shownName, "extra"))}）；timeout_ms 从 0 调整为 1（范围 1..60000）", parsed.warnings.first())
        assertEquals("另有 2 处路径的 6 项调整，详情已省略。", parsed.warnings.last())
        val text = Json.write(parsed.warnings)
        assertTrue(text.length < 3_000)
        assertTrue(text.contains("unknown-name"))
        for (privateText in listOf("x".repeat(51), "ignored-value", "input-body")) assertFalse(text.contains(privateText))
        assertTrue(parsed.warnings.none { '\n' in it })
        assertEquals(parsed, PhonePlanParser.parse(Json.write(raw)))
        assertTrue(PhonePlanParser.parse(plan(read())).warnings.isEmpty())
        assertTrue(PhonePlanParser.parse(plan(read() + ("timeout_ms" to 60_000))).warnings.isEmpty())
    }

    @Test fun unknownNamesAreJsonEscapedAndBoundedByUnicodeCodePoints() {
        val exact = "🐈".repeat(64)
        val longer = "🐈".repeat(65)
        val raw = read() + linkedMapOf(
            "quote\"\\\n\t" to "private-value", exact to null, longer to null,
            "four" to null, "five" to null, "six" to null, "hidden-seven" to null,
        )
        val parsed = PhonePlanParser.parse(plan(raw))
        val names = listOf("quote\"\\\n\t", exact, "🐈".repeat(63) + "…", "four", "five", "six")
        assertEquals(listOf("plan.steps[0]：已忽略 7 个未知字段（${Json.write(names)}，另有 1 个）"), parsed.warnings)
        assertEquals(listOf(PlanStep(PlanAction.Read)), parsed.steps)
        assertFalse(parsed.warnings.single().contains("private-value"))
        assertFalse(parsed.warnings.single().contains("hidden-seven"))
        assertFalse(parsed.warnings.single().contains('\n'))
        assertEquals(parsed, PhonePlanParser.parse(Json.write(plan(raw))))
    }

    @Test fun exactCallersRetainUnknownFieldAndIntegerBoundaryRefusals() {
        val clean = plan(read() + ("timeout_ms" to 60_000))
        assertEquals(PhonePlanParser.parse(clean), PhonePlanParser.parseExact(clean))
        assertTrue(PhonePlanParser.parseExact(clean).warnings.isEmpty())
        for (raw in listOf(plan(read() + ("extra" to true)), plan(read() + ("timeout_ms" to 60_001)),
            plan(read() + ("expect" to mapOf("changed" to true, "extra" to true))))) {
            assertFalse(PhonePlanParser.parse(raw).warnings.isEmpty())
            assertThrows(PlanParseException::class.java) { PhonePlanParser.parseExact(raw) }
        }
        for (raw in listOf(plan(tap(literal() + ("index" to -1))), plan(tap(mapOf("screen" to "s1", "id" to 0))))) {
            rejected(raw)
            assertThrows(PlanParseException::class.java) { PhonePlanParser.parseExact(raw) }
        }
    }

    @Test fun knownUnionConflictsAndUnknownActionsStillRejectTheWholePlan() {
        rejected(plan(tap(mapOf("screen" to "s1", "id" to 1, "text" to "搜索"))), "plan.steps[0].on")
        rejected(plan(tap(mapOf("screen" to "s1", "id" to 1, "index" to 0))), "plan.steps[0].on")
        rejected(plan(mapOf("do" to "wait", "until" to mapOf("unknown" to true))), "plan.steps[0].until")
        rejected(plan(read(), mapOf("do" to "repeat")), "plan.steps[1].do")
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
        rejected(plan(read(), mapOf("do" to "type")), "plan.steps[1].text")
        assertEquals(60_000L, PhonePlanParser.parse(plan(read() + ("timeout_ms" to 60_000))).steps.single().timeoutMs)
        for (bad in listOf("s0", "x1", "s-1", "s01", "s", "s1 ")) rejected(plan(tap(mapOf("screen" to bad, "id" to 1))))
    }

    @Test fun onlyTimeoutAndPageCountsClampBeforeNarrowingAtBothEntryPoints() {
        for (value in listOf(Long.MIN_VALUE, -1L, 0L, 1L, 30L, 31L, 60_000L, 60_001L,
            Int.MAX_VALUE.toLong(), Int.MAX_VALUE.toLong() + 1, Long.MAX_VALUE)) {
            val raw = plan(read() + ("timeout_ms" to value),
                mapOf("do" to "collect", "on" to literal(), "max_pages" to value))
            for (parsed in listOf(PhonePlanParser.parse(raw), PhonePlanParser.parse(Json.write(raw)))) {
                assertEquals(value.coerceIn(1, 60_000), parsed.steps[0].timeoutMs)
                assertEquals(value.coerceIn(1, 30).toInt(), (parsed.steps[1].action as PlanAction.Collect).maxPages)
            }
        }
    }

    @Test fun targetIntegersKeepExactBoundsAndRejectOverflowInEverySelectorContext() {
        for ((field, min) in listOf("id" to 1L, "index" to 0L)) {
            fun selector(value: Long) = if (field == "id") mapOf("screen" to "s1", field to value)
                else literal() + (field to value)
            for (value in listOf(min, Int.MAX_VALUE.toLong())) {
                val raw = plan(tap(selector(value)))
                for (parsed in listOf(PhonePlanParser.parse(raw), PhonePlanParser.parse(Json.write(raw)))) {
                    val selected = (parsed.steps.single().action as PlanAction.Tap).on
                    assertEquals(value.toInt(), if (selected is PlanSelector.Id) selected.id else (selected as PlanSelector.Literal).index)
                    assertTrue(parsed.warnings.isEmpty())
                }
            }
            for (value in listOf(Long.MIN_VALUE, min - 1, Int.MAX_VALUE.toLong() + 1, Long.MAX_VALUE)) {
                val on = selector(value)
                val cases = listOf(
                    tap(on) to "on",
                    mapOf("do" to "collect", "on" to on) to "on",
                    tap(mapOf("text" to "child", "in" to on)) to "on.in",
                    mapOf("do" to "wait", "until" to mapOf("exists" to on)) to "until.exists",
                    (read() + ("expect" to mapOf("all" to listOf(mapOf("gone" to on))))) to "expect.all[0].gone",
                    (read() + ("expect" to mapOf("text_equals" to mapOf("on" to on, "text" to "")))) to "expect.text_equals.on",
                )
                for ((step, path) in cases) {
                    val raw = plan(step)
                    rejected(raw, "plan.steps[0].$path.$field")
                    rejected(Json.write(raw), "plan.steps[0].$path.$field")
                }
            }
        }
    }

    @Test fun numberedScreensKeepTheirFormatAndRouteBoundsWithoutNormalization() {
        for (screen in PhoneScreen.entries) {
            val prefix = screen.prefix
            val valid = "$prefix" + "9".repeat(63)
            val parsed = PhonePlanParser.parse(plan(tap(mapOf("screen" to valid, "id" to 1)), screen = screen.name.lowercase()))
            assertEquals(PlanSelector.Id(valid, 1), (parsed.steps.single().action as PlanAction.Tap).on)
            for (invalid in listOf("${prefix}0", "${prefix}-1", "${prefix}01", "$prefix" + "9".repeat(64),
                if (screen == PhoneScreen.MAIN) "b1" else "s1")) {
                val raw = plan(tap(mapOf("screen" to invalid, "id" to 1)), screen = screen.name.lowercase())
                rejected(raw, "plan.steps[0].on.screen")
                rejected(Json.write(raw), "plan.steps[0].on.screen")
            }
        }
    }

    @Test fun clampingDoesNotCoerceTypesOrChangeStructuralLimits() {
        for (value in listOf(null, "1", true, 1.0, listOf(1), mapOf("value" to 1))) {
            rejected(plan(read() + ("timeout_ms" to value)), "plan.steps[0].timeout_ms")
            rejected(plan(mapOf("do" to "collect", "on" to literal(), "max_pages" to value)), "plan.steps[0].max_pages")
            rejected(plan(tap(mapOf("screen" to "s1", "id" to value))), "plan.steps[0].on.id")
            rejected(plan(tap(literal() + ("index" to value))), "plan.steps[0].on.index")
        }
        for (number in listOf("1.0", "1e0", "9223372036854775808")) {
            try { PhonePlanParser.parse("""{"steps":[{"do":"read","timeout_ms":$number}]}"""); fail("accepted non-Long integer") }
            catch (error: PlanParseException) { assertEquals("plan.steps[0].timeout_ms", error.path) }
        }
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
