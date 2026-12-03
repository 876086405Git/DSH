package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.background.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.net.URLEncoder
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillUnicodeInputEchoTest {
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val otherInput = PlanSelector.Literal(viewId = "example:id/other", role = "input")
    private val status = PlanSelector.Literal(viewId = "example:id/status", role = "button")
    private val done = mapOf("app" to "example.app")
    private val supplementary = listOf("𐐨-937" to "𐐀-937", "𐐀-937" to "𐐨-937")
    private val compatibility = listOf("ADA" to "ＡＤＡ", "ＡＤＡ" to "ADA")
    private val expanding = listOf("straße-937" to "STRASSE-937", "STRASSE-937" to "straße-937",
        "straße-937" to "STRAẞE-937", "STRAẞE-937" to "straße-937",
        "STRAẞE-937" to "STRASSE-937", "STRASSE-937" to "STRAẞE-937")
    private val cases = supplementary + compatibility + expanding

    private data class Call(val plan: PhonePlan, val result: PhonePlanResult)

    private fun call(action: Map<String, Any?>, target: PlanSelector.Literal,
        expect: Map<String, Any?> = done, label: String? = null): Call {
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(action + ("expect" to expect))))
        val step = plan.steps.single()
        return Call(plan, PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1,
            step.action.name, target, textParameter = if (step.action is PlanAction.Type) "text_1" else null,
            packageAfter = "example.app", satisfiedExpect = step.expect, inputLabel = label))))
    }

    private fun typed(value: String, target: PlanSelector.Literal = input, label: String? = null,
        expect: Map<String, Any?> = done) =
        call(mapOf("do" to "type", "text" to value, "on" to target.toJson()), target, expect, label)

    private fun tap(target: PlanSelector.Literal, expect: Map<String, Any?> = done) =
        call(mapOf("do" to "tap", "on" to target.toJson()), target, expect)

    private fun equals(target: PlanSelector.Literal, value: String): Map<String, Any?> =
        mapOf("text_equals" to mapOf("on" to target.toJson(), "text" to value))

    private fun trace(calls: List<Call>) = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), calls.map {
        val typing = it.plan.steps.single().action is PlanAction.Type
        PhoneTaskTrace.Step(if (typing) PhoneTaskTrace.Action.TYPE else PhoneTaskTrace.Action.TAP,
            it.plan.screen, if (typing) PhoneTaskTrace.Role.INPUT else PhoneTaskTrace.Role.BUTTON,
            null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true)
    }, ended = true, eligible = true, gap = null)

    private fun prepared(calls: List<Call>) = calls.fold(emptyList<PhoneSkillScriptCompiler.PreparedRun>()) { old, call ->
        PhoneSkillScriptCompiler.appendPrepared(old, PhoneSkillScriptCompiler.prepareRun(call.plan, call.result))
    }

    private fun compile(calls: List<Call>, legacy: Boolean = false): PhoneSkillScriptCompiler.Result = if (legacy) {
        PhoneSkillScriptCompiler.compile(trace(calls), calls.map { call ->
            PhoneSkillScriptCompiler.Run(call.plan, call.result, call.result.steps.associate {
                it.step to PhoneSkillScriptCompiler.Observation(it.packageAfter, it.satisfiedExpect, inputLabel = it.inputLabel)
            })
        })
    } else PhoneSkillScriptCompiler.compilePrepared(trace(calls), prepared(calls).map { it.record })

    private fun ready(calls: List<Call>, legacy: Boolean = false): PhoneSkillScript {
        val result = compile(calls, legacy)
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    private fun assertNotRetained(calls: List<Call>, value: String, echo: String) {
        val records = prepared(calls)
        val retained = Json.write(records.map {
            mapOf("result" to it.record.result.toJson(), "script" to it.record.script?.toMap())
        })
        assertFalse(retained, retained.contains(value))
        assertFalse(retained, retained.contains(echo))
        if (records.any { it.record.rejection != null }) {
            assertTrue(records.all { it.record.script == null && it.inputs.isEmpty() })
        }
    }

    private fun selectorEchoes(cases: List<Pair<String, String>>, legacy: Boolean = false) {
        for ((value, echo) in cases) {
            val target = PlanSelector.Literal(text = echo, desc = "Account $echo", viewId = "example:id/result",
                role = "button", index = 1, within = PlanSelector.Literal(desc = "Group $echo",
                    viewId = "example:id/group", role = "list", index = 1))
            val cleaned = PlanSelector.Literal(viewId = "example:id/result", role = "button",
                within = PlanSelector.Literal(viewId = "example:id/group", role = "list"))
            for (calls in listOf(listOf(typed(value), tap(target)), listOf(tap(target), typed(value)))) {
                val script = ready(calls, legacy)
                val plan = script.bind(script.parameters.associate { it.name to "replacement" })
                assertEquals(cleaned, (plan.steps.single { it.action is PlanAction.Tap }.action as PlanAction.Tap).on)
                assertEquals(PlanCondition.App("example.app"), plan.steps.single { it.action is PlanAction.Tap }.expect)
                assertFalse(Json.write(script.toMap()).contains(echo))
                if (!legacy) assertNotRetained(calls, value, echo)
            }
        }
    }

    @Test fun supplementaryCaseEchoesAreRemovedInBothTaskOrders() = selectorEchoes(supplementary)

    @Test fun compatibilityEchoesAreRemovedInBothTaskOrders() = selectorEchoes(compatibility)

    @Test fun expandingCaseEchoesAreRemovedInBothTaskOrders() = selectorEchoes(expanding)

    @Test fun transformedEchoesCannotLeaveRoleOnlyActionTargets() {
        for ((value, echo) in cases) {
            val target = PlanSelector.Literal(text = echo, desc = "Account $echo", viewId = "example:id/$echo",
                role = "button", index = 1, within = PlanSelector.Literal(desc = "Group $echo", role = "list", index = 1))
            for (calls in listOf(listOf(typed(value), tap(target)), listOf(tap(target), typed(value)))) {
                for (legacy in listOf(false, true)) {
                    assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.EMPTY_SELECTOR),
                        compile(calls, legacy))
                }
                assertNotRetained(calls, value, echo)
            }
        }
    }

    @Test fun actualInputLabelsAreCleanedBeforeAndAfterTheirSourceInput() {
        for ((value, echo) in cases) {
            val label = "Result $echo"
            val labeled = typed("secondary-730", otherInput, label)
            val sequences = listOf(listOf(typed(value, label = label)),
                listOf(typed(value), labeled), listOf(labeled, typed(value)))
            for (calls in sequences) {
                val script = ready(calls)
                assertTrue(script.parameters.all { it.label == it.name })
                assertNotRetained(calls, value, echo)
            }
        }
    }

    private fun inputNameFrame(node: UiNode): RuntimeFrame {
        val bounds = Box(0, 0, 400, 800)
        val windows = listOf(UiWindow(1, WindowKind.APP, "example.app", null, bounds,
            UiNode(bounds = bounds, children = listOf(node))))
        val formatted = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false, windows))
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Example", "example.app"), formatted,
            ScreenFormat.observationKeys(windows), complete = true)
    }

    // Formatter/compiler boundary only; real learning eligibility is exercised by PhoneSkillCoreTest.
    private fun typedWithInputName(value: String, name: String): Call {
        val frame = inputNameFrame(UiNode(className = "android.widget.EditText", desc = name, editable = true,
            viewId = otherInput.viewId, bounds = Box(0, 20, 300, 80)))
        val element = frame.formatted.elements.single()
        val facts = PhoneSkillClippedSources.observeInputLabel(otherInput, element, frame, element.label)
        return typed(value, otherInput, element.label).let { call -> call.copy(result = call.result.copy(
            steps = call.result.steps.map { it.copy(inputLabelSources = facts) })) }
    }

    @Test fun aLaterInputRechecksOnlyTheParameterNameSourceInBothCompilers() {
        val value = "x".repeat(400)
        val labeled = typedWithInputName("secondary-937", "Query: $value")
        val display = checkNotNull(labeled.result.steps.single().inputLabel)
        val target = status.copy(text = display)
        val first = prepared(listOf(labeled)).single()
        assertEquals(display, first.record.script!!.parameters.single().label)
        assertEquals(1, first.labelFacts.size)
        assertTrue(first.clippedSources.isEmpty())
        for (calls in listOf(listOf(labeled, tap(target, mapOf("exists" to target.toJson())), typed(value)),
            listOf(typed(value), labeled, tap(target, mapOf("exists" to target.toJson()))))) {
            val records = prepared(calls)
            assertTrue(records.all { it.record.rejection == null })
            assertEquals(1, records.sumOf { it.labelFacts.size })
            assertTrue(records.all { it.clippedSources.isEmpty() &&
                it.record.result.steps.all { step -> step.inputLabelSources.isEmpty() } })
            val serialized = Json.write(records.map { mapOf("result" to it.record.result.toJson(),
                "script" to it.record.script!!.toMap()) })
            assertFalse(serialized.contains(value))
            for (fact in records.flatMap { it.labelFacts }) for (source in fact.displays)
                assertFalse(serialized.contains(source.digest))
            for (legacy in listOf(false, true)) {
                val script = ready(calls, legacy)
                assertTrue(script.parameters.all { it.label == it.name })
                val plan = script.bind(script.parameters.associate { it.name to "replacement" })
                val action = plan.steps.single { it.action is PlanAction.Tap }
                assertEquals(target, (action.action as PlanAction.Tap).on)
                assertEquals(PlanCondition.Exists(target), action.expect)
            }
        }
    }

    @Test fun inputNameFactsShareTheExistingWorkAndRetentionLimits() {
        val named = typedWithInputName("primary-937", "Query: " + "z".repeat(18_000))
        val frame = inputNameFrame(UiNode(className = "android.widget.Button", text = "Public: " + "y".repeat(18_000),
            viewId = status.viewId, clickable = true, bounds = Box(0, 20, 300, 80)))
        val element = frame.formatted.elements.single()
        val target = checkNotNull(PhoneSelector.bind(PlanSelector.Id("s1", element.id), "s1", frame.formatted))
        val global = tap(target).let { call -> call.copy(result = call.result.copy(steps = call.result.steps.map {
            it.copy(clippedSources = PhoneSkillClippedSources.observe(target, element, frame))
        })) }
        val labelFact = named.result.steps.single().inputLabelSources.single()
        val globalFact = global.result.steps.single().clippedSources.single()
        assertFalse(labelFact.limited)
        assertFalse(globalFact.limited)
        assertTrue(labelFact.work + globalFact.work > PhoneSkillClippedSources.MAX_WORK)
        assertNull(PhoneSkillScriptCompiler.prepareRun(named.plan, named.result).record.rejection)
        assertNull(PhoneSkillScriptCompiler.prepareRun(global.plan, global.result).record.rejection)
        val expensive = typedWithInputName("primary-937", "Query: " + "z".repeat(40_000))
        assertTrue(expensive.result.steps.single().inputLabelSources.single().limited)
        val tooMany = List(16) { typedWithInputName("ordinary-$it", "Public input $it: " + "z".repeat(400)) }
        assertTrue(tooMany.sumOf { it.result.steps.single().inputLabelSources.single().retainedBytes } > PhoneTaskTrace.MAX_BYTES)
        for (calls in listOf(listOf(named, global), listOf(expensive), tooMany)) {
            val plan = PhonePlan(calls.flatMap { it.plan.steps })
            val result = PhonePlanResult(PlanOutcome.DONE, steps = calls.flatMap { it.result.steps }
                .mapIndexed { index, step -> step.copy(step = index + 1,
                    textParameter = step.textParameter?.let { "text_${index + 1}" }) })
            val rejected = PhoneSkillScriptCompiler.prepareRun(plan, result)
            assertEquals("steps=${calls.size}", PhoneSkillScriptCompiler.Reason.LIMIT, rejected.record.rejection)
            assertTrue(rejected.labelFacts.isEmpty() && rejected.clippedSources.isEmpty() && rejected.inputs.isEmpty())
            assertTrue(rejected.record.result.steps.all { it.inputLabelSources.isEmpty() && it.clippedSources.isEmpty() })
            val direct = PhoneSkillScriptCompiler.compile(trace(calls), listOf(PhoneSkillScriptCompiler.Run(plan, result,
                result.steps.associate { it.step to PhoneSkillScriptCompiler.Observation(it.packageAfter,
                    it.satisfiedExpect, inputLabel = it.inputLabel) })))
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT), direct)
        }
        val appended = prepared(tooMany)
        assertTrue(appended.all { it.record.rejection == PhoneSkillScriptCompiler.Reason.LIMIT &&
            it.labelFacts.isEmpty() && it.clippedSources.isEmpty() && it.inputs.isEmpty() })
        println("inputNameBudget labelWork=${labelFact.work} globalWork=${globalFact.work} " +
            "retained=${tooMany.sumOf { it.result.steps.single().inputLabelSources.single().retainedBytes }}")
    }

    @Test fun transformedTextEqualsValuesAreRejectedInsteadOfBecomingParameters() {
        for ((value, echo) in cases) {
            val expect = equals(input, echo)
            for (calls in listOf(listOf(typed(value, expect = expect)),
                listOf(typed(value), tap(status, expect)), listOf(tap(status, expect), typed(value)))) {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL), compile(calls))
                assertNotRetained(calls, value, echo)
            }
        }
    }

    @Test fun newlyRecognizedEchoesKeepTheExistingConditionProjectionRules() {
        for ((value, echo) in cases) {
            val target = PlanSelector.Literal(desc = "Account $echo", viewId = "example:id/result", role = "button", index = 1)
            val scoped = status.copy(within = PlanSelector.Literal(desc = "Group $echo", role = "list", index = 1))
            val reject = listOf(mapOf("gone" to target.toJson()), equals(target, "Done"), mapOf("exists" to scoped.toJson()))
            for (expect in reject) {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                    compile(listOf(typed(value), tap(status, expect))))
            }
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                compile(listOf(typed(value), tap(status, mapOf("exists" to target.toJson())))))
        }
    }

    @Test fun distinctOriginalStringsKeepIndependentExactParameterIdentities() {
        for ((first, second) in cases + listOf("elm  orbit" to "elm orbit", "elm\u200B orbit" to "elm orbit")) {
            val calls = listOf(typed(first, expect = equals(input, first)),
                typed(second, otherInput, expect = equals(otherInput, second)))
            for (legacy in listOf(false, true)) {
                val script = ready(calls, legacy)
                assertEquals(2, script.parameters.size)
                val names = script.steps.map { (it["text"] as Map<*, *>)["parameter"] as String }
                assertNotEquals(names[0], names[1])
                val plan = script.bind(mapOf(names[0] to "first-new", names[1] to "second-new"))
                assertEquals("first-new", (plan.steps[0].action as PlanAction.Type).text)
                assertEquals("second-new", (plan.steps[1].action as PlanAction.Type).text)
                assertEquals("first-new", (plan.steps[0].expect as PlanCondition.TextEquals).text)
                assertEquals("second-new", (plan.steps[1].expect as PlanCondition.TextEquals).text)
            }
        }
    }

    @Test fun legacyCompilerRemovesTheSameUnicodeSelectors() = selectorEchoes(cases, legacy = true)

    @Test fun legacyCompilerCleansLabelsAndRejectsTransformedTextEquals() {
        for ((value, echo) in cases) {
            val script = ready(listOf(typed(value, label = "Result $echo")), legacy = true)
            assertFalse(Json.write(script.toMap()).contains(echo))
            assertTrue(script.parameters.single().label.startsWith("input_"))
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                compile(listOf(typed(value, expect = equals(input, echo))), legacy = true))
        }
    }

    @Test fun unrelatedUnicodeLiteralsArePreservedWithoutNormalizationOrOrdinalChanges() {
        val target = PlanSelector.Literal(text = "ＢＯＢ", desc = "Account 𐐩-937", viewId = "example:id/result",
            role = "button", index = 2, within = PlanSelector.Literal(text = "ＰＵＢＬＩＣ", role = "list", index = 1))
        val calls = listOf(typed("ADA"), tap(target, mapOf("exists" to target.toJson())))
        for (legacy in listOf(false, true)) {
            val script = ready(calls, legacy)
            val plan = script.bind(script.parameters.associate { it.name to "replacement" })
            assertEquals(target, (plan.steps.last().action as PlanAction.Tap).on)
            assertEquals(PlanCondition.Exists(target), plan.steps.last().expect)
        }
    }

    private fun displayedEcho(value: String): Pair<PlanSelector.Literal, ScreenElement> {
        val bounds = Box(0, 0, 400, 800)
        val node = UiNode(ref = 1, className = "android.widget.Button", text = value, desc = value,
            viewId = "example:id/result", bounds = Box(0, 20, 300, 80), clickable = true)
        val formatted = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false,
            listOf(UiWindow(1, WindowKind.APP, "example.app", null, bounds,
                UiNode(bounds = bounds, children = listOf(node))))))
        val element = formatted.elements.single { it.viewId == "example:id/result" }
        val target = checkNotNull(PhoneSelector.bind(PlanSelector.Id("s1", element.id), "s1", formatted))
        return target to element
    }

    @Test fun clippedDisplayEchoesAreRemovedFromObservedTargetsInBothOrders() {
        for (value in listOf("hollowcypress ".repeat(26).trim(), "aspen  grove\u200B ".repeat(30).trim())) {
            val (bound, element) = displayedEcho(value)
            assertEquals(ScreenFormat.LABEL_CAP, element.label.length)
            assertEquals(ScreenFormat.FULL_CAP, checkNotNull(element.description).length)
            assertTrue(element.label.endsWith("…"))
            val target = bound.copy(desc = element.description)
            for (calls in listOf(listOf(typed(value), tap(target)), listOf(tap(target), typed(value)))) {
                for (legacy in listOf(false, true)) {
                    val script = ready(calls, legacy)
                    val plan = script.bind(script.parameters.associate { it.name to "replacement" })
                    val actual = (plan.steps.single { it.action is PlanAction.Tap }.action as PlanAction.Tap).on
                    assertEquals(PlanSelector.Literal(viewId = "example:id/result", role = "button"), actual)
                    assertFalse(Json.write(script.toMap()).contains(element.label))
                    assertFalse(Json.write(script.toMap()).contains(checkNotNull(element.description)))
                }
                assertNotRetained(calls, value, element.label)
                assertNotRetained(calls, value, checkNotNull(element.description))
            }
        }
    }

    private fun clippedSources(element: ScreenElement): List<PhoneSkillClippedSources.Fact> {
        val budget = PhoneSkillClippedSources.Budget()
        return listOfNotNull(element.unclippedLabel?.let {
            PhoneSkillClippedSources.capture(element.label, it, ScreenFormat.LABEL_CAP, budget)
        }, element.unclippedDescription?.let {
            PhoneSkillClippedSources.capture(checkNotNull(element.description), it, ScreenFormat.FULL_CAP, budget)
        })
    }

    private fun transformedBeforeDisplayClipping(value: String, displayed: String, witnesses: Boolean = false) {
        val (bound, element) = displayedEcho(displayed)
        assertEquals(ScreenFormat.LABEL_CAP, element.label.length)
        assertEquals(ScreenFormat.FULL_CAP, checkNotNull(element.description).length)
        val target = bound.copy(desc = element.description)
        val facts = if (witnesses) checkNotNull(PhoneSkillClippedSources.decode(
            PhoneSkillClippedSources.encode(clippedSources(element)))) else emptyList()
        fun observedTap(expect: Map<String, Any?> = done) = tap(target, expect).let { call ->
            call.copy(result = call.result.copy(steps = call.result.steps.map { it.copy(clippedSources = facts) }))
        }
        for (calls in listOf(listOf(typed(value), observedTap()), listOf(observedTap(), typed(value)))) {
            for (legacy in listOf(false, true)) {
                val script = ready(calls, legacy)
                val plan = script.bind(script.parameters.associate { it.name to "replacement" })
                assertEquals(PlanSelector.Literal(viewId = "example:id/result", role = "button"),
                    (plan.steps.single { it.action is PlanAction.Tap }.action as PlanAction.Tap).on)
                assertEquals("replacement", (plan.steps.single { it.action is PlanAction.Type }.action as PlanAction.Type).text)
                assertFalse(Json.write(script.toMap()).contains(element.label))
                assertFalse(Json.write(script.toMap()).contains(checkNotNull(element.description)))
            }
            assertNotRetained(calls, value, element.label)
            assertTrue(prepared(calls).all { run -> run.record.result.steps.all { it.clippedSources.isEmpty() } })
        }
        for (echo in listOf(element.label, checkNotNull(element.description))) {
            for (legacy in listOf(false, true)) {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                    compile(listOf(typed(value), observedTap(equals(otherInput, echo))), legacy))
            }
        }
    }

    @Test fun expandingCaseBeforeDisplayClippingRemainsPrivateInBothCompilers() {
        val value = "straße-" + "x".repeat(350)
        transformedBeforeDisplayClipping(value, value.uppercase(java.util.Locale.ROOT))
    }

    @Test fun percentEncodingBeforeDisplayClippingRemainsPrivateInBothCompilers() {
        for (value in listOf("夜".repeat(80), "orchard path ".repeat(30).trim())) {
            val encoded = URLEncoder.encode(value, "UTF-8")
            for (echo in listOf(encoded, encoded.replace("+", "%20")).distinct())
                transformedBeforeDisplayClipping(value, echo)
        }
    }

    @Test fun aPrefixBeforeDisplayClippingRemainsPrivateInBothCompilers() {
        val value = "account-" + "x".repeat(350)
        transformedBeforeDisplayClipping(value, "Saved $value", witnesses = true)
    }

    @Test fun backgroundPrefixedLabelsAndTheirActualListScopeUseTheOptionalSourcePacket() {
        val value = "account-" + "x".repeat(350)
        val sources = listOf("unrelated-" + "z".repeat(40_000), "Results $value", "Saved $value")
        val labels = sources.map { BackgroundTree.label(it, "", false, false, false) }
        val collected = BackgroundDispatchObservation.clippedSources(sources.mapIndexed { index, source ->
            BackgroundDispatchObservation.LabelSource(labels[index], source, if (index == 2) 1 else 0, index == 1)
        }, 3)
        assertEquals(2, collected.size)
        assertFalse(collected.any { it.limited })
        val packet = PhoneSkillClippedSources.encode(collected)
        val received = BackgroundDispatchObservation.clippedSources(packet)
        assertEquals(2, received.size)
        val frame = BackgroundRuntime.frame(ScreenSnapshot("b1", "", null, "example.app",
            readPackages = setOf("example.app")), labels.mapIndexed { index, label ->
            BackgroundRuntime.Fact(Element(index + 1, if (index == 1) "列表" else "按钮", label, Region.MIDDLE,
                indent = if (index == 2) 1 else 0, packageName = "example.app", isScrollable = index == 1,
                viewId = "example:id/row$index", bounds = ElementBounds(0, index * 100, 200, index * 100 + 80)),
                true, false, false, clippedSources = if (index == 2) received else emptyList())
        }, true, 0, true, false)
        val element = frame.formatted.elements.last()
        assertEquals(2, element.listId)
        val group = checkNotNull(PhoneSelector.bind(PlanSelector.Id("b1", 2), "b1", frame.formatted))
        val target = checkNotNull(PhoneSelector.bind(PlanSelector.Id("b1", 3), "b1", frame.formatted)).copy(within = group).publicLiteral()
        assertEquals(labels[1], (target.within as PlanSelector.Literal).text)
        val observed = PhoneSkillClippedSources.observe(target, element, frame)
        assertEquals(2, observed.size)
        fun background(call: Call) = call.copy(plan = call.plan.copy(screen = PhoneScreen.BACKGROUND))
        fun tapped(facts: List<PhoneSkillClippedSources.Fact>, expect: Map<String, Any?> = done) =
            background(tap(target, expect)).let { call -> call.copy(result = call.result.copy(
                steps = call.result.steps.map { it.copy(clippedSources = facts) })) }
        val typed = background(typed(value))
        val cleaned = target.copy(text = null, within = (target.within as PlanSelector.Literal).copy(text = null))
        for (calls in listOf(listOf(typed, tapped(observed)), listOf(tapped(observed), typed))) {
            for (legacy in listOf(false, true)) {
                val script = ready(calls, legacy)
                val plan = script.bind(script.parameters.associate { it.name to "replacement" })
                assertEquals(PhoneScreen.BACKGROUND, plan.screen)
                assertEquals(cleaned, (plan.steps.single { it.action is PlanAction.Tap }.action as PlanAction.Tap).on)
                assertFalse(Json.write(script.toMap()).contains(labels[1]))
                assertFalse(Json.write(script.toMap()).contains(labels[2]))
            }
            assertNotRetained(calls, value, labels[2])
        }
        for (legacy in listOf(false, true)) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                compile(listOf(typed, tapped(observed, equals(otherInput, labels[2]))), legacy))
            for (raw in listOf(null, byteArrayOf(1, 2, 3), packet.copyOf(packet.size - 1))) {
                val unknown = BackgroundDispatchObservation.clippedSources(raw)
                assertTrue(unknown.isEmpty())
                val script = ready(listOf(typed, tapped(unknown)), legacy)
                val plan = script.bind(script.parameters.associate { it.name to "replacement" })
                assertEquals(target, (plan.steps.last().action as PlanAction.Tap).on)
            }
        }
    }

    @Test fun backgroundUnicodeBoundaryEchoIsRemovedInBothTaskOrdersAndCompilers() {
        val value = "甲".repeat(58) + "😀乙"
        val label = BackgroundTree.label(value, "", false, false, false)
        val elements = (1..5).map { id ->
            Element(id, "按钮", if (id == 1) label else "Stable row $id", Region.MIDDLE,
                packageName = "example.app", viewId = if (id == 1) "example:id/result" else "example:id/stable$id",
                bounds = ElementBounds(0, id * 100, 200, id * 100 + 80))
        }
        val produced = BackgroundDispatchObservation.clippedSources(listOf(
            BackgroundDispatchObservation.LabelSource(label, value, 0, false)), 1)
        val received = BackgroundDispatchObservation.clippedSources(PhoneSkillClippedSources.encode(produced))
        val snapshot = ScreenSnapshot("b1", BackgroundTree.render("b1", "Example", true, false,
            elements, true, false, overflow = 0, treeComplete = true), null, "example.app",
            readPackages = setOf("example.app"))
        val frame = BackgroundRuntime.frame(snapshot, elements.map { element ->
            BackgroundRuntime.Fact(element, true, false, false,
                clippedSources = if (element.id == 1) received else emptyList())
        }, true, 0, true, false)
        val found = PhoneSelector.resolve(PlanSelector.Id("b1", 1), frame.formatted, "b1") as SelectorResolution.Found
        val target = found.resolved
        val observed = PhoneSkillClippedSources.observe(target, found.element, frame)
        fun background(call: Call) = call.copy(plan = call.plan.copy(screen = PhoneScreen.BACKGROUND))
        val typed = background(typed(value))
        val tapped = background(tap(target)).let { call -> call.copy(result = call.result.copy(
            steps = call.result.steps.map { it.copy(clippedSources = observed) })) }
        val orders = listOf(listOf(typed, tapped), listOf(tapped, typed))
        val outcomes = orders.flatMap { calls -> listOf(false, true).map { legacy ->
            runCatching {
                val script = ready(calls, legacy)
                script to script.bind(script.parameters.associate { it.name to "replacement" })
            }
        } }
        val retained = orders.map { calls -> Json.write(prepared(calls).map {
            mapOf("result" to it.record.result.toJson(), "script" to it.record.script?.toMap())
        }) }
        val diagnostic = Json.write(mapOf("display_length" to label.length,
            "source_facts" to received.size, "observed_facts" to observed.size,
            "results" to outcomes.mapIndexed { index, outcome ->
                val script = outcome.getOrNull()?.first
                val plan = outcome.getOrNull()?.second
                val tap = plan?.steps?.single { it.action is PlanAction.Tap }
                val serialized = script?.let { Json.write(it.toMap()) }.orEmpty()
                mapOf("order" to if (index < 2) "typed_then_tap" else "tap_then_typed",
                    "legacy" to (index % 2 == 1), "ready" to outcome.isSuccess,
                    "failure" to outcome.exceptionOrNull()?.toString(),
                    "tap" to (tap?.action as? PlanAction.Tap)?.on?.toJson(),
                    "retains_value" to serialized.contains(value), "retains_display" to serialized.contains(label))
            }, "prepared_retains_display" to retained.map { it.contains(label) }))
        assertTrue(diagnostic, outcomes.all { it.isSuccess })
        val learned = outcomes.map { it.getOrThrow() }
        assertEquals(List(4) { PhoneScreen.BACKGROUND }, learned.map { it.second.screen })
        assertEquals(List(4) { "replacement" }, learned.map {
            (it.second.steps.single { step -> step.action is PlanAction.Type }.action as PlanAction.Type).text
        })
        val taps = learned.map { it.second.steps.single { step -> step.action is PlanAction.Tap } }
        val cleaned = PlanSelector.Literal(viewId = "example:id/result", role = "button")
        assertEquals(diagnostic, List(4) { cleaned }, taps.map { (it.action as PlanAction.Tap).on })
        assertTrue(taps.all { ((it.action as PlanAction.Tap).on as PlanSelector.Literal).text == null })
        assertEquals(List(4) { PlanCondition.App("example.app") }, taps.map { it.expect })
        for ((script, _) in learned) {
            val serialized = Json.write(script.toMap())
            assertFalse(serialized, serialized.contains(value))
            assertFalse(serialized, serialized.contains(label))
        }
        for (calls in orders) {
            assertNotRetained(calls, value, label)
            assertTrue(prepared(calls).all { run -> run.record.result.steps.all { it.clippedSources.isEmpty() } })
        }
    }

    @Test fun aSharedVisibleCharacterDoesNotBecomeAnInputEchoWithoutACompleteSuffixMatch() {
        val value = "account-" + "x".repeat(350)
        val (bound, element) = displayedEcho("P".repeat(58) + "a completely unrelated account result ".repeat(20))
        val target = bound.copy(desc = element.description)
        val observed = tap(target).let { call -> call.copy(result = call.result.copy(steps = call.result.steps.map {
            it.copy(clippedSources = clippedSources(element))
        })) }
        for (legacy in listOf(false, true)) {
            val script = ready(listOf(typed(value), observed), legacy)
            val plan = script.bind(script.parameters.associate { it.name to "replacement" })
            assertEquals(target, (plan.steps.last().action as PlanAction.Tap).on)
        }
        transformedBeforeDisplayClipping(value, "P".repeat(58) + value, witnesses = true)
    }

    @Test fun missingOrMismatchedSourceWitnessesPreserveTheExistingUnknownLiteral() {
        val value = "account-" + "x".repeat(350)
        val (bound, element) = displayedEcho("Saved $value")
        val target = bound.copy(desc = element.description)
        assertNull(PhoneSkillClippedSources.capture(element.label, "different ".repeat(50),
            ScreenFormat.LABEL_CAP, PhoneSkillClippedSources.Budget()))
        assertNull(PhoneSkillClippedSources.decode(byteArrayOf(1, 2, 3)))
        for (legacy in listOf(false, true)) {
            val script = ready(listOf(typed(value), tap(target)), legacy)
            val plan = script.bind(script.parameters.associate { it.name to "replacement" })
            assertEquals(target, (plan.steps.last().action as PlanAction.Tap).on)
        }
    }

    @Test fun completeSourceWitnessesUseTheExistingWorkAndRetentionLimits() {
        fun observed(value: String): Call {
            val (bound, element) = displayedEcho(value)
            return tap(bound.copy(desc = element.description)).let { call ->
                call.copy(result = call.result.copy(steps = call.result.steps.map {
                    it.copy(clippedSources = clippedSources(element))
                }))
            }
        }
        val expensive = observed("z".repeat(40_000))
        assertTrue(expensive.result.steps.single().clippedSources.any { it.limited })
        val tooMany = (0..2).map { observed("Source-$it-" + "z".repeat(350)) }
        assertTrue(tooMany.flatMap { it.result.steps.single().clippedSources }.sumOf { it.retainedBytes } > PhoneTaskTrace.MAX_BYTES)
        for (legacy in listOf(false, true)) {
            for (calls in listOf(listOf(typed("ordinary"), expensive), listOf(typed("ordinary")) + tooMany)) {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT), compile(calls, legacy))
            }
            ready(listOf(typed("ordinary")) + tooMany.map { call -> call.copy(result = call.result.copy(
                steps = call.result.steps.map { it.copy(clippedSources = emptyList()) })) }, legacy)
        }
    }

    @Test fun clippedDisplayConditionsStillRequireExactInputIdentity() {
        val value = "hollowcypress ".repeat(26).trim()
        val (target, element) = displayedEcho(value)
        for (expect in listOf(equals(input, element.label), equals(input, checkNotNull(element.description)),
                             mapOf("exists" to target.toJson()))) {
            val calls = listOf(typed(value), tap(status, expect))
            for (legacy in listOf(false, true)) {
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                    compile(calls, legacy))
            }
            assertNotRetained(calls, value, element.label)
        }
    }

    @Test fun equalClippedDisplaysDoNotMergeDistinctInputsOrUnrelatedLabels() {
        val prefix = "hollowcypress ".repeat(8)
        val first = prefix + "first"
        val second = prefix + "second"
        assertEquals(displayedEcho(first).second.label, displayedEcho(second).second.label)
        val unrelated = status.copy(text = "Continue…")
        val calls = listOf(typed(first, expect = equals(input, first)),
            typed(second, otherInput, expect = equals(otherInput, second)), tap(unrelated))
        for (legacy in listOf(false, true)) {
            val script = ready(calls, legacy)
            assertEquals(2, script.parameters.size)
            val names = script.parameters.map { it.name }
            val plan = script.bind(mapOf(names[0] to "first-new", names[1] to "second-new"))
            assertEquals("first-new", (plan.steps[0].action as PlanAction.Type).text)
            assertEquals("second-new", (plan.steps[1].action as PlanAction.Type).text)
            assertEquals(unrelated, (plan.steps[2].action as PlanAction.Tap).on)
        }
    }

    @Test fun longUnrelatedConditionsRemainCompilableWithClippedInputs() {
        val value = "orchard path ".repeat(30).trim()
        val unrelated = "z".repeat(1500)
        val calls = listOf(typed(value), tap(status, equals(otherInput, unrelated)))
        for (legacy in listOf(false, true)) {
            val script = ready(calls, legacy)
            val plan = script.bind(script.parameters.associate { it.name to "replacement" })
            assertEquals(PlanCondition.TextEquals(otherInput, unrelated), plan.steps.last().expect)
        }
    }

    @Test fun clippedAndEncodedEchoesAreFoundInsideLargerLiterals() {
        val value = "orchard path ".repeat(30).trim()
        for (cap in listOf(ScreenFormat.LABEL_CAP, ScreenFormat.FULL_CAP)) {
            val clipped = ScreenFormat.clip(value, cap)
            val encoded = URLEncoder.encode(clipped, Charsets.UTF_8.name())
            for (echo in listOf(clipped, encoded, encoded.replace("+", "%20").lowercase())) {
                val label = "Saved $echo yesterday"
                for (legacy in listOf(false, true)) {
                    if (label.length <= 300) {
                        val script = ready(listOf(typed(value), tap(status.copy(text = label))), legacy)
                        val plan = script.bind(script.parameters.associate { it.name to "replacement" })
                        assertEquals(status, (plan.steps.last().action as PlanAction.Tap).on)
                        assertFalse(Json.write(script.toMap()).contains(echo))
                    }
                    assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
                        compile(listOf(typed(value), tap(status, equals(otherInput, label))), legacy))
                }
            }
        }
    }
}
