package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.OpenTarget
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanParser
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCondition
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanStepResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.WaitedFor
import io.github.ccch1mneyyy.dsh_app.phone.runtime.name
import io.github.ccch1mneyyy.dsh_app.phone.runtime.toJson
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillScriptCompilerTest {
    private val apps = listOf(PhoneSkillScript.App("com.example.shop", 1L, "installed-signature"))
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val done = PlanCondition.Exists(PlanSelector.Literal(text = "Done"))
    private fun trace(size: Int = 3, screen: PhoneScreen = PhoneScreen.MAIN) =
        PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1),
            List(size) { PhoneTaskTrace.Step(PhoneTaskTrace.Action.TAP, screen, PhoneTaskTrace.Role.BUTTON,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true) },
            ended = true, eligible = true, gap = null)
    private fun compile(run: PhoneSkillScriptCompiler.Run, source: PhoneTaskTrace.Snapshot = trace(run.plan.steps.size, run.plan.screen)) =
        PhoneSkillScriptCompiler.compile(source, listOf(run), apps)
    private fun ready(run: PhoneSkillScriptCompiler.Run): PhoneSkillScript {
        val result = compile(run)
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }
    private fun one(step: Map<String, Any?>, resolved: PlanSelector.Literal? = null, observed: PlanCondition? = null,
        parameter: String? = null, selection: PhoneSkillScriptCompiler.Selection? = null, localPopup: Boolean = false,
        foregroundPackage: String? = null, screen: PhoneScreen = PhoneScreen.MAIN): PhoneSkillScriptCompiler.Run {
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(step), "screen" to screen.name.lowercase()))
        return PhoneSkillScriptCompiler.Run(plan,
            PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, plan.steps.single().action.name,
                resolved, textParameter = parameter))),
            mapOf(1 to PhoneSkillScriptCompiler.Observation(foregroundPackage, observed, selection, localPopup)))
    }
    private fun together(vararg runs: PhoneSkillScriptCompiler.Run): PhoneSkillScriptCompiler.Run {
        require(runs.map { it.plan.screen }.distinct().size == 1)
        var offset = 0
        val steps = mutableListOf<PlanStepResult>()
        val observations = mutableMapOf<Int, PhoneSkillScriptCompiler.Observation>()
        for (run in runs) {
            steps += run.result.steps.map { it.copy(step = it.step + offset) }
            observations += run.observations.mapKeys { it.key + offset }
            offset += run.plan.steps.size
        }
        return PhoneSkillScriptCompiler.Run(PhonePlan(runs.flatMap { it.plan.steps }, runs.first().plan.screen),
            PhonePlanResult(PlanOutcome.DONE, steps = steps), observations)
    }

    /** Resources are fixtures for typed native inputs, not a proposed core wire protocol. */
    private fun fixture(name: String): PhoneSkillScriptCompiler.Run {
        val raw = javaClass.getResourceAsStream("/phone/skills/$name.json")!!.bufferedReader().use {
            Json.parseStrict(it.readText(), 16) as Map<*, *>
        }
        val plan = PhonePlanParser.parse(raw["plan"])
        fun condition(raw: Any?): PlanCondition? = if (raw == null) null else PhonePlanParser.parse(mapOf(
            "screen" to plan.screen.name.lowercase(), "steps" to listOf(mapOf("do" to "read", "expect" to raw)))).steps.single().expect
        fun resolved(raw: Any?): PlanSelector.Literal? = if (raw == null) null else
            (PhonePlanParser.parse(mapOf("screen" to plan.screen.name.lowercase(),
                "steps" to listOf(mapOf("do" to "tap", "on" to raw)))).steps.single().action as PlanAction.Tap).on as PlanSelector.Literal
        val result = raw["result"] as Map<*, *>
        val steps = (result["steps"] as List<*>).map { item ->
            val row = item as Map<*, *>
            PlanStepResult((row["step"] as Number).toInt(), row["do"] as String, resolved(row["resolved"]),
                textParameter = row["text_parameter"] as? String, skipped = row["skipped"] == true)
        }
        val observations = (raw["observations"] as List<*>).associate { item ->
            val row = item as Map<*, *>
            val selection = (row["selection"] as? Map<*, *>)?.let {
                PhoneSkillScriptCompiler.Selection(PhoneSkillScriptCompiler.Selection.Field.valueOf((it["field"] as String).uppercase()),
                    it["label"] as String)
            }
            (row["step"] as Number).toInt() to PhoneSkillScriptCompiler.Observation(row["foregroundPackage"] as? String,
                condition(row["observedExpect"]), selection, row["localPopup"] == true)
        }
        return PhoneSkillScriptCompiler.Run(plan, PhonePlanResult(PlanOutcome.entries.single { it.wire == result["outcome"] },
            stoppedAt = (result["stopped_at"] as? Number)?.toInt(), steps = steps), observations)
    }

    @Test fun threeStepSearchCompilesOneParameterAndUsesObservedPostconditions() {
        val run = fixture("search-run")
        val before = run.toString()
        val script = ready(run)
        assertEquals(3, script.steps.size)
        assertEquals(listOf(PhoneSkillScript.Parameter("搜索", "搜索")), script.parameters)
        assertEquals(mapOf("parameter" to "搜索"), script.steps.last()["text"])
        assertEquals(mapOf("exists" to mapOf("text" to "综合", "role" to "tab")), script.steps.last()["expect"])
        val target = script.steps[1]["on"] as Map<*, *>
        assertEquals("com.example.shop:id/search", target["view_id"])
        assertFalse(target.containsKey("screen"))
        assertFalse(target.containsKey("id"))
        assertFalse(Json.write(script.toMap()).contains("private-query-417"))
        assertEquals(before, run.toString())
        assertEquals(3, script.bind(mapOf("搜索" to "another query")).steps.size)
    }

    @Test fun collectionStopTextSurvivesDirectCompilationAndSerialization() {
        val target = PlanSelector.Literal(viewId = "example:id/results", role = "list")
        for (until in listOf(null, "", "  ", "End of results", " End of results ")) {
            val requested = buildMap<String, Any?> {
                put("do", "collect"); put("on", mapOf("screen" to "s1", "id" to 1)); put("max_pages", 3)
                until?.let { put("until", it) }
            }
            val run = one(requested, target, done)
            val before = run.toString()
            val script = ready(run)
            assertEquals(until != null, script.steps.single().containsKey("until"))
            assertEquals(until, script.steps.single()["until"])
            assertTrue(script.parameters.isEmpty())
            val restored = PhoneSkillScript.parse(
                Json.parseStrict(Json.write(script.toMap()), PhoneSkillScript.MAX_DEPTH) as Map<*, *>)
            val step = restored.bind(emptyMap()).steps.single()
            assertEquals(PlanAction.Collect(target, 3, until), step.action)
            assertEquals(done, step.expect)
            assertEquals(before, run.toString())
        }
    }

    @Test fun directCollectionStopTextUsesTheExactInputParameter() {
        val value = "private-stop-417"
        val target = PlanSelector.Literal(viewId = "example:id/results", role = "list")
        val typed = one(mapOf("do" to "type", "on" to input.toJson(), "text" to value),
            input, done, parameter = "text_1")
        val collect = one(mapOf("do" to "collect", "on" to target.toJson(), "max_pages" to 3, "until" to value),
            target, done)
        val run = together(typed, collect)
        val script = ready(run)
        assertFalse(Json.write(script.toMap()).contains(value))
        val bound = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals("replacement", (bound.steps.first().action as PlanAction.Type).text)
        assertEquals(PlanAction.Collect(target, 3, "replacement"), bound.steps.last().action)
        assertEquals(done, bound.steps.last().expect)
        assertEquals(value, (run.plan.steps.last().action as PlanAction.Collect).until)
    }

    @Test fun directCollectionStopTextRejectsPrivateFragmentsAndAmbiguousInputs() {
        val target = PlanSelector.Literal(viewId = "example:id/results", role = "list")
        val echoes = listOf(
            "private-stop-417" to "End: private-stop-417",
            "  private-stop-417  " to "private-stop-417",
            "ＰＲＩＶＡＴＥ４１７" to "PRIVATE417",
            "私有 查询" to "End:%e7%a7%81%e6%9c%89%20%e6%9f%a5%e8%af%a2",
            "alice@example.test" to "End: ALICE@EXAMPLE.TEST")
        for ((value, echo) in echoes) {
            val typed = one(mapOf("do" to "type", "on" to input.toJson(), "text" to value),
                input, done, parameter = "text_1")
            val collect = one(mapOf("do" to "collect", "on" to target.toJson(), "until" to echo), target, done)
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                compile(together(typed, collect)))
        }
        val value = "same-stop-417"
        val first = one(mapOf("do" to "type", "on" to input.toJson(), "text" to value), input, done, parameter = "first")
        val second = one(mapOf("do" to "type", "on" to input.toJson(), "text" to value), input, done, parameter = "second")
        val collect = one(mapOf("do" to "collect", "on" to target.toJson(), "until" to value), target, done)
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER),
            compile(together(first, second, collect)))
    }

    @Test fun onlyAnExplicitlyHandledPopupBecomesOptional() {
        val script = ready(fixture("popup-run"))
        assertEquals(true, script.steps[1]["optional"])
        assertEquals(1, script.parameters.size)
        val target = PlanSelector.Literal(text = "以后再说")
        val requestedOptional = one(mapOf("do" to "tap", "on" to mapOf("screen" to "s1", "id" to 1), "optional" to true),
            target, PlanCondition.Gone(target))
        assertFalse(ready(requestedOptional).steps.single().containsKey("optional"))
    }

    @Test fun uncertainRunsCoordinatesAndUserInterventionNeverCompile() {
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN),
            compile(fixture("unknown-run")))
        for (source in listOf(trace().copy(userIntervened = true), trace().copy(confirmationUnresolved = true),
            trace().copy(steps = listOf(trace().steps.first().copy(action = PhoneTaskTrace.Action.TAP_XY))),
            trace().copy(gap = PhoneTaskTrace.Gap.UNCERTAIN_RESULT))) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.INELIGIBLE_TRACE),
                compile(fixture("search-run"), source))
        }
    }

    @Test fun requestedExpectationAndSuccessfulReceiptsDoNotInventAnObservation() {
        val run = one(mapOf("do" to "tap", "on" to mapOf("screen" to "s1", "id" to 1),
            "expect" to mapOf("exists" to mapOf("text" to "Requested result"))), PlanSelector.Literal(text = "Search"))
        val stable = run.copy(result = run.result.copy(steps = run.result.steps.map { it.copy(waitedFor = WaitedFor.STABLE) }))
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.MISSING_OBSERVATION), compile(stable))
    }

    @Test fun observedExpectThenNextResolvedThenActualPackageSupplyEvidence() {
        val target = PlanSelector.Literal(text = "Search", role = "button")
        val open = one(mapOf("do" to "open", "app" to "Requested app"), foregroundPackage = "actual.foreground")
        val tap = one(mapOf("do" to "tap", "on" to mapOf("screen" to "s1", "id" to 2)), target, done)
        val nextResolved = ready(together(open, tap))
        assertEquals(mapOf("exists" to mapOf("text" to "Search", "role" to "button")), nextResolved.steps.first()["expect"])
        assertEquals(mapOf("app" to "actual.foreground"), ready(open).steps.single()["expect"])
        val observed = open.copy(observations = mapOf(1 to PhoneSkillScriptCompiler.Observation("actual.foreground", done)))
        assertEquals(mapOf("exists" to mapOf("text" to "Done")), ready(together(observed, tap)).steps.first()["expect"])
    }

    @Test fun typedTextEchoAndContaminatedParameterNamesAreNotPersisted() {
        val value = "private-query-417"
        val script = ready(one(mapOf("do" to "type", "text" to value), input,
            PlanCondition.TextEquals(input, value), "Query: $value"))
        assertFalse(Json.write(script.toMap()).contains(value))
        assertEquals(1, script.parameters.size)
        val plan = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals("replacement", (plan.steps.single().expect as PlanCondition.TextEquals).text)
    }

    @Test fun removingPrivateAttributesCannotLeaveAnAllRoleActionTarget() {
        val value = "private-query-417"
        val target = PlanSelector.Literal(text = "Results for $value", desc = "Description $value",
            viewId = "example:id/$value", role = "input",
            within = PlanSelector.Literal(text = "Container $value", viewId = "example:id/container_$value", role = "list"))
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR),
            compile(one(mapOf("do" to "type", "text" to value), target, PlanCondition.Exists(target), "Query")))
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
            compile(one(mapOf("do" to "type", "text" to value), input, PlanCondition.Exists(target), "Query")))
        val stable = target.copy(viewId = "example:id/stable")
        val script = ready(one(mapOf("do" to "type", "text" to value), stable, done, "Query"))
        assertEquals(mapOf("view_id" to "example:id/stable", "role" to "input", "in" to mapOf("role" to "list")),
            script.steps.single()["on"])
        assertEquals(mapOf("exists" to mapOf("text" to "Done")), script.steps.single()["expect"])
        assertFalse(Json.write(script.toMap()).contains(value))
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
            compile(one(mapOf("do" to "type", "text" to value), stable, PlanCondition.Exists(target), "Query")))
    }

    @Test fun exactViewIdAndTextBecomeParameterReferencesUnderTheLiteralRule() {
        val value = "private-query-417"
        val target = PlanSelector.Literal(text = value, desc = value, viewId = value, role = "input")
        val script = ready(one(mapOf("do" to "type", "text" to value), target, done, "Query"))
        val on = script.steps.single()["on"] as Map<*, *>
        for (field in listOf("text", "desc", "view_id")) assertEquals(mapOf("parameter" to "Query"), on[field])
        val bound = (script.bind(mapOf("Query" to "next-value")).steps.single().action as PlanAction.Type).on as PlanSelector.Literal
        assertEquals(PlanSelector.Literal("next-value", "next-value", "next-value", "input"), bound)
        assertFalse(Json.write(script.toMap()).contains(value))
    }

    @Test fun aSelectorEmptiedByInputRemovalRejectsTheTaskWithAReason() {
        val value = "私有查询"
        for (target in listOf(
            PlanSelector.Literal(viewId = "example:id/$value"),
            PlanSelector.Literal(desc = "https://example.test/?q=%e7%a7%81%e6%9c%89%e6%9f%a5%e8%af%a2"),
            PlanSelector.Literal(role = "input", within = PlanSelector.Literal(text = "Container $value")),
        )) {
            val result = compile(one(mapOf("do" to "type", "text" to value), target, done, "Query"))
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR), result)
            assertTrue((result as PhoneSkillScriptCompiler.Result.Rejected).message.contains("选择器"))
        }
    }

    @Test fun selectedOptionsRequireAnExplicitSource() {
        val value = "价格最低"
        val step = mapOf("do" to "tap", "on" to mapOf("screen" to "s2", "id" to 4))
        val target = PlanSelector.Literal(text = value, role = "button")
        val selection = PhoneSkillScriptCompiler.Selection(PhoneSkillScriptCompiler.Selection.Field.TEXT, "排序")
        val script = ready(one(step, target, done, selection = selection))
        assertEquals(listOf(PhoneSkillScript.Parameter("排序", "排序")), script.parameters)
        assertFalse(Json.write(script.toMap()).contains(value))
        assertEquals(mapOf("parameter" to "排序"), (script.steps.single()["on"] as Map<*, *>)["text"])
        assertTrue(ready(one(step, target, done)).parameters.isEmpty())
    }

    @Test fun explicitCoreParameterNamesCanBeSharedWithinOneRun() {
        val value = "private-query-417"
        val first = one(mapOf("do" to "type", "text" to value), input, PlanCondition.TextEquals(input, value), "Query")
        val script = ready(together(first, first))
        assertEquals(listOf(PhoneSkillScript.Parameter("Query", "Query")), script.parameters)
        val plan = script.bind(mapOf("Query" to "replacement"))
        assertEquals(listOf("replacement", "replacement"), plan.steps.map { (it.action as PlanAction.Type).text })
        assertEquals(listOf("replacement", "replacement"), plan.steps.map { (it.expect as PlanCondition.TextEquals).text })
    }

    @Test fun distinctParametersWithEqualValuesDoNotUseTheCurrentStepToBindObservedText() {
        val value = "shared-private-value-962"
        val secondInput = input.copy(viewId = "example:id/second")
        val first = one(mapOf("do" to "type", "text" to value,
            "on" to mapOf("view_id" to input.viewId, "role" to "input")), input, done, "Query")
        for (separateRuns in listOf(true, false)) {
            val second = one(mapOf("do" to "type", "text" to value,
                "on" to mapOf("view_id" to secondInput.viewId, "role" to "input"),
                "expect" to mapOf("text_equals" to mapOf(
                    "on" to mapOf("view_id" to input.viewId, "role" to "input"), "text" to value))),
                secondInput, PlanCondition.TextEquals(input, value), if (separateRuns) "Query" else "SecondQuery")
            val runs = if (separateRuns) listOf(first, second) else listOf(together(first, second))
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER),
                PhoneSkillScriptCompiler.compile(trace(2), runs, apps))
        }
    }

    @Test fun equalValuesDoNotChooseTheCurrentParameterForLiteralSelectorsOrContainers() {
        val value = "shared-private-value-962"
        val first = one(mapOf("do" to "type", "text" to value), input, done, "Query")
        for (target in listOf(input.copy(text = value),
            input.copy(within = PlanSelector.Literal(text = value, role = "list")))) {
            val second = one(mapOf("do" to "type", "text" to value), target, done, "Query")
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER),
                PhoneSkillScriptCompiler.compile(trace(2), listOf(first, second), apps))
        }
    }

    @Test fun equalValuesStillBindDistinctExplicitInputSlots() {
        val value = "shared-private-value-962"
        val secondInput = input.copy(viewId = "example:id/second")
        val first = one(mapOf("do" to "type", "text" to value,
            "on" to mapOf("view_id" to input.viewId, "role" to "input")), input, done, "Query")
        for (separateRuns in listOf(true, false)) {
            val secondName = if (separateRuns) "Query_2" else "SecondQuery"
            val second = one(mapOf("do" to "type", "text" to value,
                "on" to mapOf("view_id" to secondInput.viewId, "role" to "input")),
                secondInput, done, if (separateRuns) "Query" else secondName)
            val runs = if (separateRuns) listOf(first, second) else listOf(together(first, second))
            val result = PhoneSkillScriptCompiler.compile(trace(2), runs, apps)
            assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
            val script = (result as PhoneSkillScriptCompiler.Result.Ready).script
            assertEquals(listOf("Query", secondName), script.parameters.map { it.name })
            val plan = script.bind(mapOf("Query" to "new-first", secondName to "new-second"))
            assertEquals(listOf("new-first", "new-second"), plan.steps.map { (it.action as PlanAction.Type).text })
            assertEquals(listOf(input, secondInput), plan.steps.map { (it.action as PlanAction.Type).on })
            assertEquals(listOf(done, done), plan.steps.map { it.expect })
            assertFalse(Json.write(script.toMap()).contains(value))
        }
    }

    @Test fun equalUrlsStillBindTheirExplicitActionSlots() {
        val url = "https://example.test/search?q=shared-private-value-962"
        val run = one(mapOf("do" to "open", "url" to url), observed = done)
        val script = ready(together(run, run))
        assertEquals(listOf("url", "url_2"), script.parameters.map { it.name })
        val first = "https://example.test/search?q=first"
        val second = "https://example.test/search?q=second"
        val plan = script.bind(mapOf("url" to first, "url_2" to second))
        assertEquals(listOf(OpenTarget.Url(first), OpenTarget.Url(second)),
            plan.steps.map { (it.action as PlanAction.Open).target })
        assertFalse(Json.write(script.toMap()).contains(url))
    }

    @Test fun inputMatchingStructureDoesNotRewriteOperationRoleOrApp() {
        for (value in listOf("type", "tap", "input", "a")) {
            val target = input.copy(viewId = "com.example.shop:id/query")
            if (value == "a") {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR),
                    compile(one(mapOf("do" to "type", "text" to value), target, PlanCondition.App("com.example.shop"), "Query")))
                continue
            }
            val script = ready(one(mapOf("do" to "type", "text" to value), target, PlanCondition.App("com.example.shop"), "Query"))
            val step = script.steps.single()
            assertEquals("type", step["do"])
            val on = step["on"] as Map<*, *>
            assertEquals("input", on["role"])
            assertEquals(mapOf("app" to "com.example.shop"), step["expect"])
            assertEquals("com.example.shop:id/query", on["view_id"])
        }
        val target = input.copy(viewId = "com.shop:id/query")
        val step = ready(one(mapOf("do" to "type", "text" to "a"), target,
            PlanCondition.App("com.example.shop"), "Query")).steps.single()
        assertEquals("type", step["do"])
        assertEquals(mapOf("view_id" to "com.shop:id/query", "role" to "input"), step["on"])
        assertEquals(mapOf("app" to "com.example.shop"), step["expect"])
    }

    @Test fun normalizedEchoCannotBePersistedOrPretendToEqualTheOriginalInput() {
        for ((typed, echoed) in listOf("  private-query-417  " to "private-query-417", "ＰＲＩＶＡＴＥ４１７" to "PRIVATE417")) {
            val run = one(mapOf("do" to "type", "text" to typed), input, PlanCondition.TextEquals(input, echoed), "Query")
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL), compile(run))
            val labelOnly = ready(one(mapOf("do" to "type", "text" to typed), input, done, "Query $echoed"))
            assertFalse(Json.write(labelOnly.toMap()).contains(echoed))
        }
    }

    @Test fun equalStaticTextFollowsTheExplicitParameterizationRuling() {
        val first = one(mapOf("do" to "type", "text" to "Search"), input, PlanCondition.TextEquals(input, "Search"), "Query")
        val second = one(mapOf("do" to "tap", "on" to mapOf("screen" to "s2", "id" to 2)),
            PlanSelector.Literal(text = "Search", role = "button"), done)
        val script = ready(together(first, second))
        // This follows the literal retention policy, not a claim that equality proves semantic origin.
        val tap = script.bind(mapOf("Query" to "Replacement")).steps[1].action as PlanAction.Tap
        assertEquals("Replacement", (tap.on as PlanSelector.Literal).text)
        assertEquals("button", tap.on.role)
    }

    @Test fun aUrlIsAnInvocationParameterEvenWithoutATypedValue() {
        val url = "https://example.test/search?q=private-query-417"
        val script = ready(one(mapOf("do" to "open", "url" to url), foregroundPackage = "com.example.shop"))
        assertEquals(listOf(PhoneSkillScript.Parameter("url", "url")), script.parameters)
        assertFalse(Json.write(script.toMap()).contains("private-query-417"))
        val replacement = "https://example.test/search?q=another"
        val bound = script.bind(mapOf("url" to replacement)).steps.single().action as PlanAction.Open
        assertEquals(OpenTarget.Url(replacement), bound.target)
    }

    @Test fun actualStepNumbersAssociateResultsAndIncompleteResultsAreRejected() {
        val run = fixture("search-run")
        assertEquals(ready(run).toMap(), ready(run.copy(result = run.result.copy(steps = run.result.steps.reversed()))).toMap())
        for (steps in listOf(run.result.steps.dropLast(1), run.result.steps.map { it.copy(step = 1) },
            run.result.steps.map { if (it.step == 1) it.copy(action = "read") else it })) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.UNKNOWN_STEP),
                compile(run.copy(result = run.result.copy(steps = steps))))
        }
    }

    @Test fun skippedOptionalActionsDoNotBecomeLearnedActions() {
        val run = one(mapOf("do" to "read", "optional" to true), observed = done)
        val skipped = run.copy(result = run.result.copy(steps = run.result.steps.map { it.copy(skipped = true) }))
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.SKIPPED_STEP), compile(skipped))
    }

    @Test fun backgroundIsPreservedAndMixedOrContradictoryScreensCannotBecomeMain() {
        val run = one(mapOf("do" to "type", "text" to "private-query-417"), input, done, "Query", screen = PhoneScreen.BACKGROUND)
        val script = ready(run)
        assertEquals("background", script.toMap()["screen"])
        assertEquals(PhoneScreen.BACKGROUND, script.bind(mapOf("Query" to "replacement")).screen)
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.INCOMPATIBLE_SCREEN), compile(run, trace(1)))
        val mixed = trace(2).copy(steps = listOf(trace(1).steps.single(), trace(1, PhoneScreen.BACKGROUND).steps.single()))
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.INCOMPATIBLE_SCREEN), compile(run, mixed))
        val main = one(mapOf("do" to "read"), observed = done)
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.INCOMPATIBLE_SCREEN),
            PhoneSkillScriptCompiler.compile(trace(2), listOf(main, run), apps))
    }
}
