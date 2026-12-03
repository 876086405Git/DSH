package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.background.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

/** Pure formatter/observed-fact/compiler boundary; no Core, driver, approval or Store execution. */
class PhoneSkillPostconditionInputEchoTest {
    private val pkg = "example.observed"
    private val value = "x".repeat(400)
    private val expected = PlanCondition.App(pkg)
    private val bounds = Box(0, 0, 500, 2000)

    private fun frame(id: String, saved: Boolean): RuntimeFrame {
        val nodes = mutableListOf(
            UiNode(className = "android.widget.EditText", text = value, hint = "Query", editable = true,
                viewId = "$pkg:id/query", bounds = Box(20, 40, 400, 100)),
            UiNode(className = "android.widget.Button", text = "Search", clickable = true,
                bounds = Box(20, 140, 400, 200)),
        )
        for (index in 0..3) nodes += UiNode(text = "Detail $index", bounds = Box(20, 240 + index * 100, 400, 300 + index * 100))
        if (saved) nodes += UiNode(text = "Saved: $value", bounds = Box(20, 740, 400, 800))
        return fromNodes(id, nodes)
    }

    private fun fromNodes(id: String, nodes: List<UiNode>): RuntimeFrame {
        val windows = listOf(UiWindow(1, WindowKind.APP, pkg, null, bounds,
            UiNode(bounds = bounds, children = nodes)))
        val formatted = ScreenFormat.format(ScreenInput(id, "Observed", pkg, 500, 2000, false, windows))
        return RuntimeFrame(ScreenSnapshot(id, formatted.text, "Observed", pkg), formatted,
            ScreenFormat.observationKeys(windows), complete = true)
    }

    @Test fun inputNameSourcesRequireTheSameActualLabelWithoutHashingOtherFields() {
        fun captured(name: String): RuntimeFrame {
            val field = UiNode(className = "android.widget.EditText", desc = name, editable = true,
                viewId = "$pkg:id/query", bounds = Box(20, 40, 400, 100))
            return fromNodes("s1", listOf(UiNode(className = "android.widget.ScrollView",
                desc = "Public ".repeat(6000), viewId = "$pkg:id/group", scroll = Scroll.DOWN,
                bounds = bounds, children = listOf(field))))
        }
        val name = "Query: $value"
        val fresh = captured(name)
        val target = fresh.formatted.elements.single { it.viewId == "$pkg:id/query" }
        // MAIN reserves inputs independently of their surrounding list in the formatted screen.
        val selector = PlanSelector.Literal(viewId = target.viewId)
        assertTrue(PhoneSelector.resolve(selector, fresh.formatted) is SelectorResolution.Found)
        val fact = PhoneSkillClippedSources.observeInputLabel(selector, target, fresh, target.label).single()
        assertFalse(fact.limited) // A full description or the unrelated long scope would add work.
        println("inputNameOnly work=${fact.work} retained=${fact.retainedBytes}")
        val different = captured(name + " another result")
        assertEquals(target.label, different.formatted.elements.single { it.viewId == target.viewId }.label)
        for (frame in listOf(null, fresh.copy(complete = false), fresh.copy(hasSecretFields = true),
            fresh.copy(snapshot = fresh.snapshot.copy(secure = true)),
            fresh.copy(snapshot = fresh.snapshot.copy(hidden = true)), different)) {
            assertTrue(PhoneSkillClippedSources.observeInputLabel(selector, target, frame, target.label).isEmpty())
        }
        assertTrue(PhoneSkillClippedSources.observeInputLabel(selector, target, fresh, null).isEmpty())
        assertTrue(PhoneSkillClippedSources.observeInputLabel(selector, target, fresh, "Another name").isEmpty())
        val unknown = captured(target.label)
        val withoutSource = unknown.formatted.elements.single { it.viewId == target.viewId }
        assertTrue(PhoneSkillClippedSources.observeInputLabel(selector, withoutSource, unknown, target.label).isEmpty())
    }

    private data class Scenario(val plan: PhonePlan, val result: PhonePlanResult, val display: String)

    private fun materialize(sources: List<PhoneSkillClippedSources.Source>): List<PhoneSkillClippedSources.Fact> {
        val budget = PhoneSkillClippedSources.Budget()
        return sources.mapNotNull { it.capture(budget) }
    }

    private fun scenario(): Scenario {
        val before = frame("s1", saved = false)
        val after = frame("s2", saved = true)
        val search = before.formatted.elements.single { it.label == "Search" }
        val target = checkNotNull(PhoneSelector.bind(PlanSelector.Id(before.snapshot.id, search.id),
            before.snapshot.id, before.formatted))
        assertFalse(PhoneSkillSelectorProjection.mayBeClipped(target))
        assertNull(search.unclippedLabel)
        val dispatchFacts = PhoneSkillClippedSources.observe(target, search, before)
        assertTrue(dispatchFacts.isEmpty())

        val saved = after.formatted.elements.single { it.label.startsWith("Saved: ") }
        val display = "Saved: " + "x".repeat(52) + "…"
        assertEquals(ScreenFormat.LABEL_CAP, saved.label.length)
        assertEquals(display, saved.label)
        assertEquals(ScreenFormat.FULL_CAP, saved.fullText.length)
        assertNull(saved.viewId)
        val found = checkNotNull(PhoneSelector.bind(PlanSelector.Id(after.snapshot.id, saved.id),
            after.snapshot.id, after.formatted))
        assertEquals(display, found.text)
        val concrete = PlanCondition.Exists(found)
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Gone(found), before, null,
            listOf(before, after)))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(concrete, after, before))
        assertEquals(before.observationMetadataKeys, after.observationMetadataKeys)
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Changed, after, before))
        val action = PlanAction.Tap(target)
        val candidates = PhoneSkillPostconditions.observe(action, target, null, before, after)
        assertEquals(listOf(concrete, PlanCondition.Changed), candidates)
        val afterSources = PhoneSkillClippedSources.observePostconditions(candidates, after)
        assertTrue(afterSources.isNotEmpty())
        assertFalse(materialize(afterSources).any { it.limited })

        val field = PlanSelector.Literal(viewId = "$pkg:id/query", role = "input")
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(
            mapOf("do" to "type", "text" to value, "on" to field.toJson(), "expect" to mapOf("app" to pkg)),
            mapOf("do" to "tap", "on" to target.toJson(), "expect" to mapOf("app" to pkg)),
        )))
        // Typed native receipts are the same compiler boundary used by existing Unicode fixtures.
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(
            PlanStepResult(1, "type", field, textParameter = "text_1", packageAfter = pkg,
                satisfiedExpect = expected, inputLabel = "Query"),
            PlanStepResult(2, "tap", target, packageAfter = pkg, satisfiedExpect = expected,
                observedPostconditions = candidates, clippedSources = dispatchFacts,
                postconditionClippedSources = afterSources),
        ))
        assertTrue(result.steps.all { it.clippedSources.isEmpty() })
        return Scenario(plan, result, display)
    }

    private fun trace(scenario: Scenario) = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1),
        scenario.plan.steps.map { step ->
            val (action, role) = when (step.action) {
                is PlanAction.Open -> PhoneTaskTrace.Action.OPEN_APP to PhoneTaskTrace.Role.UNKNOWN
                is PlanAction.Type -> PhoneTaskTrace.Action.TYPE to PhoneTaskTrace.Role.INPUT
                is PlanAction.Tap -> PhoneTaskTrace.Action.TAP to PhoneTaskTrace.Role.BUTTON
                else -> error("Unexpected fixture action")
            }
            PhoneTaskTrace.Step(action, scenario.plan.screen, role,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true, packageName = pkg)
        }, ended = true, eligible = true, gap = null)

    private fun learnableScenario(): Scenario {
        val observed = scenario()
        val open = PhonePlanParser.parse(mapOf("steps" to listOf(
            mapOf("do" to "open", "app" to pkg, "expect" to mapOf("app" to pkg)),
        )))
        return observed.copy(plan = observed.plan.copy(steps = open.steps + observed.plan.steps),
            result = observed.result.copy(steps = listOf(PlanStepResult(1, "open",
                packageAfter = pkg, satisfiedExpect = expected)) + observed.result.steps.map { it.copy(step = it.step + 1) }))
    }

    private fun assertSafeObservedCondition(script: PhoneSkillScript, display: String) {
        assertEquals(1, script.parameters.size)
        val rebound = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals("replacement", rebound.steps.map { it.action }.filterIsInstance<PlanAction.Type>().single().text)
        val requiredAndChanged = PlanCondition.AllOf(listOf(expected, PlanCondition.Changed))
        assertEquals(Json.write(script.toMap()), requiredAndChanged, rebound.steps.last().expect)
        assertFalse(Json.write(script.toMap()).contains(display))
    }

    @Test fun theFormatterAndActualPoststateSupplyTheClippedCandidateAndChanged() {
        val observed = scenario()
        println("POSTCONDITION_ECHO input_chars=${value.length} label_chars=${observed.display.length} " +
            "dispatch_facts=${observed.result.steps.last().clippedSources.size} " +
            "candidates=${observed.result.steps.last().observedPostconditions}")
    }

    @Test fun preparedCompilationKeepsSafeAppAndChangedWithoutThePoststateInputEcho() {
        val observed = scenario()
        val prepared = PhoneSkillScriptCompiler.prepareRun(observed.plan, observed.result)
        assertNull(prepared.record.rejection)
        val admitted = PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepared)
        val result = PhoneSkillScriptCompiler.compilePrepared(trace(observed), admitted.map { it.record })
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        assertSafeObservedCondition((result as PhoneSkillScriptCompiler.Result.Ready).script, observed.display)
    }

    @Test fun directCompilationKeepsSafeAppAndChangedWithoutThePoststateInputEcho() {
        val observed = scenario()
        val result = PhoneSkillScriptCompiler.compile(trace(observed),
            listOf(PhoneSkillScriptCompiler.Run(observed.plan, observed.result)))
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        assertSafeObservedCondition((result as PhoneSkillScriptCompiler.Result.Ready).script, observed.display)
    }

    @Test fun preparedCompilationOfALearnableOpenTypeTapKeepsTheSafePostcondition() {
        val observed = learnableScenario()
        val evidence = trace(observed)
        assertTrue(evidence.toString(), evidence.canLearn)
        val prepared = PhoneSkillScriptCompiler.prepareRun(observed.plan, observed.result)
        assertNull(prepared.record.rejection)
        val admitted = PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepared)
        val result = PhoneSkillScriptCompiler.compilePrepared(evidence, admitted.map { it.record })
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        assertSafeObservedCondition((result as PhoneSkillScriptCompiler.Result.Ready).script, observed.display)
    }

    @Test fun directCompilationOfALearnableOpenTypeTapKeepsTheSafePostcondition() {
        val observed = learnableScenario()
        val evidence = trace(observed)
        assertTrue(evidence.toString(), evidence.canLearn)
        val result = PhoneSkillScriptCompiler.compile(evidence,
            listOf(PhoneSkillScriptCompiler.Run(observed.plan, observed.result)))
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        assertSafeObservedCondition((result as PhoneSkillScriptCompiler.Result.Ready).script, observed.display)
    }

    @Test fun anExplicitRequestedEchoCannotBeReplacedByChanged() {
        val observed = learnableScenario()
        val requested = observed.result.steps.last().observedPostconditions.first()
        val strict = observed.copy(
            plan = observed.plan.copy(steps = observed.plan.steps.dropLast(1) + observed.plan.steps.last().copy(expect = requested)),
            result = observed.result.copy(steps = observed.result.steps.dropLast(1) + observed.result.steps.last().copy(satisfiedExpect = requested)),
        )
        assertEquals(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL,
            PhoneSkillScriptCompiler.prepareRun(strict.plan, strict.result).record.rejection)
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
            PhoneSkillScriptCompiler.compile(trace(strict), listOf(PhoneSkillScriptCompiler.Run(strict.plan, strict.result))))
    }

    @Test fun aReceiptWithoutAfterSourcesKeepsTheExistingUnknownBehavior() {
        val observed = learnableScenario()
        val unknown = observed.copy(result = observed.result.copy(steps = observed.result.steps.map {
            it.copy(postconditionClippedSources = emptyList())
        }))
        val expectedWithUnknown = PlanCondition.AllOf(listOf(expected, unknown.result.steps.last().observedPostconditions.first()))
        val prepared = PhoneSkillScriptCompiler.prepareRun(unknown.plan, unknown.result)
        assertNull(prepared.record.rejection)
        val preparedScript = checkNotNull(prepared.record.script)
        assertEquals(expectedWithUnknown, preparedScript.bind(
            preparedScript.parameters.associate { it.name to "replacement" }).steps.last().expect)
        val direct = PhoneSkillScriptCompiler.compile(trace(unknown), listOf(PhoneSkillScriptCompiler.Run(unknown.plan, unknown.result)))
        assertTrue(direct.toString(), direct is PhoneSkillScriptCompiler.Result.Ready)
        val script = (direct as PhoneSkillScriptCompiler.Result.Ready).script
        assertEquals(expectedWithUnknown, script.bind(script.parameters.associate { it.name to "replacement" }).steps.last().expect)
    }

    @Test fun afterSourceDigestsStayOutOfReceiptsAndPublicJson() {
        val observed = learnableScenario()
        val prepared = PhoneSkillScriptCompiler.prepareRun(observed.plan, observed.result)
        assertNull(prepared.record.rejection)
        assertTrue(prepared.clippedSources.isNotEmpty())
        assertTrue(prepared.record.result.steps.all { it.observedPostconditions.isEmpty() && it.postconditionClippedSources.isEmpty() })
        val json = Json.write(observed.result.toJson())
        assertFalse(json.contains("postconditionClippedSources"))
        for (fact in prepared.clippedSources) for (display in fact.displays) assertFalse(json.contains(display.digest))
        assertSafeObservedCondition(checkNotNull(prepared.record.script), observed.display)
    }

    @Test fun incompleteOrBackgroundAttachmentsCannotSupplyAnAfterSource() {
        val after = frame("s2", true)
        val saved = after.formatted.elements.single { it.label.startsWith("Saved: ") }
        val selected = checkNotNull(PhoneSelector.bind(PlanSelector.Id("s2", saved.id), "s2", after.formatted))
        val candidates = listOf(PlanCondition.Exists(selected))
        val facts = materialize(PhoneSkillClippedSources.observePostconditions(candidates, after))
        assertTrue(facts.isNotEmpty())
        for (unknown in listOf(after.copy(complete = false), after.copy(snapshot = after.snapshot.copy(secure = true)),
            after.copy(snapshot = after.snapshot.copy(hidden = true)),
            after.copy(hasSecretFields = true))) {
            assertTrue(PhoneSkillClippedSources.observePostconditions(candidates, unknown).isEmpty())
        }
        val background = BackgroundRuntime.frame(ScreenSnapshot("b1", "", null, pkg), listOf(
            BackgroundRuntime.Fact(Element(1, "文本", saved.label, Region.MIDDLE, packageName = pkg),
                false, false, false, clippedSources = facts),
        ), true, 0, true, false)
        val bgTarget = checkNotNull(PhoneSelector.bind(PlanSelector.Id("b1", 1), "b1", background.formatted))
        val bgCandidates = PhoneSkillPostconditions.observe(PlanAction.Read, null, bgTarget, null, background)
        assertEquals(listOf(PlanCondition.Exists(bgTarget.publicLiteral())), bgCandidates)
        assertTrue(background.formatted.elements.single().clippedSources.isNotEmpty())
        assertTrue(PhoneSkillClippedSources.observePostconditions(bgCandidates, background).isEmpty())
    }

    @Test fun aSharedClippedAncestorIsChargedOnlyOnceForActualCandidates() {
        fun group(label: String, top: Int) = UiNode(className = "android.widget.ListView", desc = label,
            scrollable = true, bounds = Box(0, top, 500, top + 400), children = listOf(
                UiNode(text = "One", bounds = Box(20, top + 40, 400, top + 80)),
                UiNode(text = "Two", bounds = Box(20, top + 100, 400, top + 140)),
            ))
        val before = fromNodes("s1", listOf(group("Other", 800)))
        val after = fromNodes("s2", listOf(group("Saved: $value", 0), group("Other", 800)))
        val candidates = PhoneSkillPostconditions.observe(PlanAction.Read, null, null, before, after)
        val parent = candidates.filterIsInstance<PlanCondition.Exists>().single {
            (it.selector as PlanSelector.Literal).role == "list"
        }
        assertEquals(2, candidates.filterIsInstance<PlanCondition.Exists>().count {
            (it.selector as PlanSelector.Literal).within != null
        })
        val one = materialize(PhoneSkillClippedSources.observePostconditions(listOf(parent), after)).single()
        val shared = materialize(PhoneSkillClippedSources.observePostconditions(candidates, after)).single()
        assertEquals(one.work, shared.work)
        assertEquals(one.retainedBytes, shared.retainedBytes)
        assertArrayEquals(one.packed(), shared.packed())
    }

    @Test fun afterProjectionHonorsTheExistingWorkAndRetainedByteLimits() {
        val before = frame("s1", false)
        for (labels in listOf(listOf("Saved: " + "x".repeat(40_000)), List(16) { "Saved $it: " + "z".repeat(400) })) {
            val after = fromNodes("s2", labels.mapIndexed { index, label ->
                UiNode(text = label, bounds = Box(20, 20 + index * 70, 400, 60 + index * 70))
            })
            val candidates = PhoneSkillPostconditions.observe(PlanAction.Read, null, null, before, after)
            assertEquals(labels.size, candidates.filterIsInstance<PlanCondition.Exists>().size)
            val sources = PhoneSkillClippedSources.observePostconditions(candidates, after)
            assertEquals(labels.size, sources.size)
            val required = PlanCondition.AllOf(candidates.filterIsInstance<PlanCondition.Exists>())
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(required, after, before))
            val observed = scenario()
            // All these fields are required, so neither a later alternative nor App may bypass their budgets.
            val limited = observed.copy(plan = observed.plan.copy(steps = observed.plan.steps.dropLast(1) +
                observed.plan.steps.last().copy(expect = required)), result = observed.result.copy(steps = observed.result.steps.dropLast(1) +
                observed.result.steps.last().copy(satisfiedExpect = required, observedPostconditions = candidates,
                    postconditionClippedSources = sources)))
            assertEquals(PhoneSkillScriptCompiler.Reason.LIMIT,
                PhoneSkillScriptCompiler.prepareRun(limited.plan, limited.result).record.rejection)
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT),
                PhoneSkillScriptCompiler.compile(trace(limited), listOf(PhoneSkillScriptCompiler.Run(limited.plan, limited.result))))
        }
    }

    @Test fun differentActualCandidatesCanUseBothFieldsOfTheSameAfterElement() {
        val source = "Saved: $value"
        fun inputFrame(id: String, entered: Boolean) = fromNodes(id, listOf(
            UiNode(className = "android.widget.EditText", text = if (entered) value else "", desc = source,
                editable = true, viewId = "$pkg:id/${if (entered) "new" else "old"}", bounds = Box(20, 40, 400, 100)),
        ))
        val before = inputFrame("s1", false)
        val after = inputFrame("s2", true)
        val target = PlanSelector.Literal(desc = ScreenFormat.clip(source, ScreenFormat.FULL_CAP), role = "input")
        val candidates = PhoneSkillPostconditions.observe(PlanAction.Type(value, target), target, target, before, after)
        assertTrue(candidates[0] is PlanCondition.TextEquals)
        assertTrue(candidates[1] is PlanCondition.Exists)
        assertNull(((candidates[0] as PlanCondition.TextEquals).selector as PlanSelector.Literal).text)
        assertNull(((candidates[1] as PlanCondition.Exists).selector as PlanSelector.Literal).desc)
        val individual = materialize(candidates.take(2).flatMap { PhoneSkillClippedSources.observePostconditions(listOf(it), after) })
        assertEquals(2, individual.size)
        for (order in listOf(candidates, candidates.reversed())) {
            val shared = materialize(PhoneSkillClippedSources.observePostconditions(order, after))
            assertEquals(2, shared.size)
            assertEquals(individual.sumOf { it.work }, shared.sumOf { it.work })
            assertEquals(individual.sumOf { it.retainedBytes }, shared.sumOf { it.retainedBytes })
        }
    }

    @Test fun anUnusedLongDescriptionCannotExhaustTheAfterCandidateBudget() {
        val before = frame("s1", false)
        val observed = learnableScenario()
        for (description in listOf(null, "z".repeat(40_000))) {
            val after = fromNodes("s2", listOf(UiNode(text = "Saved: $value", desc = description,
                bounds = Box(20, 740, 400, 800))))
            val candidates = PhoneSkillPostconditions.observe(PlanAction.Read, null, null, before, after)
            val selector = (candidates.filterIsInstance<PlanCondition.Exists>().single().selector as PlanSelector.Literal)
            assertEquals(observed.display, selector.text)
            assertNull(selector.desc)
            assertEquals("Saved: $value", after.formatted.elements.single().unclippedLabel)
            assertEquals(description, after.formatted.elements.single().unclippedDescription)
            val facts = PhoneSkillClippedSources.observePostconditions(candidates, after)
            val actual = observed.copy(result = observed.result.copy(steps = observed.result.steps.dropLast(1) +
                observed.result.steps.last().copy(observedPostconditions = candidates, postconditionClippedSources = facts)))
            val prepared = PhoneSkillScriptCompiler.prepareRun(actual.plan, actual.result)
            assertNull("unused_desc_chars=${description?.length ?: 0}",
                prepared.record.rejection)
            assertSafeObservedCondition(checkNotNull(prepared.record.script), observed.display)
        }
    }

    private fun prepareObservedRequirement(observed: Scenario, explicit: Map<String, Any?>): PhoneSkillScriptCompiler.PreparedRun {
        val target = (observed.plan.steps.last().action as PlanAction.Tap).on
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(mapOf(
            "do" to "tap", "on" to target.toJson(), "expect" to explicit))))
        val required = plan.steps.single().expect!!
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(required, frame("required", saved = true), null))
        return PhoneSkillScriptCompiler.prepareRun(plan, PhonePlanResult(PlanOutcome.DONE,
            steps = listOf(observed.result.steps.last().copy(step = 1, satisfiedExpect = required))))
    }

    private fun laterInputMustStillRejectTheRestoredEcho(observed: Scenario,
        retained: List<PhoneSkillScriptCompiler.PreparedRun>) {
        assertTrue(retained.all { it.record.rejection == null })
        val input = PhoneSkillScriptCompiler.prepareRun(PhonePlan(listOf(observed.plan.steps.first())),
            PhonePlanResult(PlanOutcome.DONE, steps = listOf(observed.result.steps.first())))
        val rejected = PhoneSkillScriptCompiler.appendPrepared(retained, input)
        assertTrue(rejected.all { it.record.rejection == PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL })
        assertTrue(rejected.all { it.record.script == null && it.inputs.isEmpty() &&
            it.baseExpectations.isEmpty() && it.changeFallbacks.isEmpty() && it.clippedSources.isEmpty() })
    }

    @Test fun aConditionBudgetRollbackKeepsAfterSourcesForALaterInput() {
        val observed = scenario()
        val concrete = observed.result.steps.last().observedPostconditions.first() as PlanCondition.Exists
        val app = mapOf("app" to pkg)
        // Any(E) has 254 nodes; conjoining the actual F adds an all root and F, reaching 256.
        val explicit = mapOf("any" to listOf(mapOf("exists" to concrete.selector.toJson())) +
            List(8) { mapOf("all" to List(30) { app }) } + List(4) { app })
        val first = PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepareObservedRequirement(observed, explicit))
        assertTrue(first.single().baseExpectations.containsKey(1))
        val required = PhonePlanParser.parse(mapOf("steps" to listOf(mapOf("do" to "read", "expect" to explicit))))
            .steps.single().expect
        val next = PhonePlan(listOf(PlanStep(PlanAction.Read, expected)))
        val retained = PhoneSkillScriptCompiler.appendPrepared(first, PhoneSkillScriptCompiler.prepareRun(next,
            PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, "read", packageAfter = pkg,
                satisfiedExpect = expected)))))
        assertEquals(required, retained.first().record.script!!.bind(emptyMap()).steps.single().expect)
        assertTrue(retained.first().baseExpectations.isEmpty())
        assertTrue(retained.first().clippedSources.isNotEmpty())
        laterInputMustStillRejectTheRestoredEcho(observed, retained)
    }

    @Test fun aRetainedByteRollbackKeepsAfterSourcesForALaterInput() {
        val observed = scenario()
        val concrete = observed.result.steps.last().observedPostconditions.first() as PlanCondition.Exists
        val locator = mapOf("view_id" to "$pkg:id/" + "a".repeat(190), "role" to "text")
        val large = mapOf("all" to List(4) { mapOf("all" to List(25) { mapOf("exists" to locator) }) })
        // The actual clipped Exists makes the required disjunction true on the captured after frame.
        val explicit = mapOf("any" to listOf(large, mapOf("exists" to concrete.selector.toJson())))
        val prepared = prepareObservedRequirement(observed, explicit)
        assertNull(prepared.record.rejection)
        val script = prepared.record.script!!
        assertTrue(Json.write(script.toMap()).toByteArray(Charsets.UTF_8).size > 24_000)
        assertEquals(explicit, script.steps.single()["expect"])
        assertTrue(prepared.baseExpectations.isEmpty())
        assertTrue(prepared.clippedSources.isNotEmpty())
        laterInputMustStillRejectTheRestoredEcho(observed, PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepared))
    }

    @Test fun anEmbeddedNormalizedDisplayStillActivatesSourcesForAnExplicitCondition() {
        val observed = scenario()
        val embedded = "Note: " + java.text.Normalizer.normalize(observed.display, java.text.Normalizer.Form.NFKC)
            .lowercase() + " complete"
        assertFalse(embedded.contains(observed.display))
        val after = fromNodes("s2", listOf(
            UiNode(text = "Saved: $value", bounds = Box(20, 740, 400, 800)),
            UiNode(desc = embedded, viewId = "$pkg:id/embedded", bounds = Box(20, 840, 400, 900)),
        ))
        val required = PlanCondition.Exists(PlanSelector.Literal(desc = embedded, viewId = "$pkg:id/embedded"))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(required, after, null))
        val sources = PhoneSkillClippedSources.observePostconditions(observed.result.steps.last().observedPostconditions, after)
        val actual = observed.copy(plan = observed.plan.copy(steps = observed.plan.steps.dropLast(1) +
            observed.plan.steps.last().copy(expect = required)), result = observed.result.copy(steps = observed.result.steps.dropLast(1) +
            observed.result.steps.last().copy(satisfiedExpect = required, postconditionClippedSources = sources)))
        assertEquals(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL,
            PhoneSkillScriptCompiler.prepareRun(actual.plan, actual.result).record.rejection)
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL),
            PhoneSkillScriptCompiler.compile(trace(actual), listOf(PhoneSkillScriptCompiler.Run(actual.plan, actual.result))))
    }

    @Test fun identicalDisplaysStillCheckEveryDistinctActualSource() {
        val observed = learnableScenario()
        val entered = "x".repeat(52) + "y".repeat(348)
        val before = frame("s1", false)
        val after = fromNodes("s2", listOf(
            UiNode(text = "Saved: $value", viewId = "$pkg:id/public", bounds = Box(20, 740, 400, 800)),
            UiNode(text = "Saved: $entered", viewId = "$pkg:id/private", bounds = Box(20, 840, 400, 900)),
        ))
        assertEquals(1, after.formatted.elements.map { it.label }.distinct().size)
        val action = observed.plan.steps.last().action as PlanAction.Tap
        val candidates = PhoneSkillPostconditions.observe(action, action.on as PlanSelector.Literal, null, before, after)
        assertEquals(2, candidates.filterIsInstance<PlanCondition.Exists>().size)
        assertTrue(PlanCondition.Changed in candidates)
        val sources = PhoneSkillClippedSources.observePostconditions(candidates, after)
        assertEquals(2, sources.size)
        val actual = observed.copy(plan = observed.plan.copy(steps = observed.plan.steps.map { step ->
            val input = step.action as? PlanAction.Type
            if (input == null) step else step.copy(action = input.copy(text = entered))
        }), result = observed.result.copy(steps = observed.result.steps.dropLast(1) +
            observed.result.steps.last().copy(observedPostconditions = candidates, postconditionClippedSources = sources)))
        val prepared = PhoneSkillScriptCompiler.prepareRun(actual.plan, actual.result)
        assertNull(prepared.record.rejection)
        assertEquals(2, prepared.clippedSources.size)
        val records = PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepared)
        val compiled = PhoneSkillScriptCompiler.compilePrepared(trace(actual), records.map { it.record })
        assertTrue(compiled.toString(), compiled is PhoneSkillScriptCompiler.Result.Ready)
        assertSafeObservedCondition((compiled as PhoneSkillScriptCompiler.Result.Ready).script, observed.display)
        val direct = PhoneSkillScriptCompiler.compile(trace(actual), listOf(PhoneSkillScriptCompiler.Run(actual.plan, actual.result)))
        assertTrue(direct.toString(), direct is PhoneSkillScriptCompiler.Result.Ready)
        assertSafeObservedCondition((direct as PhoneSkillScriptCompiler.Result.Ready).script, observed.display)
    }

    private fun safeFirstCandidateBeforeALongUnusedCandidate(): Scenario {
        val stable = listOf(
            UiNode(className = "android.widget.EditText", text = value, hint = "Query", editable = true,
                viewId = "$pkg:id/query", bounds = Box(20, 40, 400, 100)),
            UiNode(className = "android.widget.Button", text = "Search", clickable = true,
                bounds = Box(20, 140, 400, 200)),
        ) + (0..3).map { index ->
            UiNode(text = "Detail $index", bounds = Box(20, 240 + index * 100, 400, 300 + index * 100))
        }
        val source = "z".repeat(40_000)
        val before = fromNodes("s1", stable)
        val after = fromNodes("s2", stable + listOf(
            UiNode(text = "Completed", bounds = Box(20, 740, 400, 800)),
            UiNode(text = source, bounds = Box(20, 840, 400, 900)),
        ))
        assertTrue(before.complete && after.complete)
        assertFalse(after.formatted.poorTree)
        assertEquals(0, after.formatted.hidden)
        assertTrue(after.formatted.elements.none { it.secret || it.password })
        val longElement = after.formatted.elements.single { it.unclippedLabel == source }
        val displayed = "z".repeat(59) + "…"
        assertEquals(displayed, longElement.label)
        assertEquals(ScreenFormat.LABEL_CAP, longElement.label.length)
        assertNull(longElement.description)
        val search = before.formatted.elements.single { it.label == "Search" }
        val target = checkNotNull(PhoneSelector.bind(PlanSelector.Id("s1", search.id), "s1", before.formatted))
        assertFalse(PhoneSkillSelectorProjection.mayBeClipped(target))
        assertTrue(PhoneSkillClippedSources.observe(target, search, before).isEmpty())
        val safe = PlanCondition.Exists(PlanSelector.Literal(text = "Completed", role = "text"))
        val long = PlanCondition.Exists(PlanSelector.Literal(text = displayed, role = "text"))
        val candidates = PhoneSkillPostconditions.observe(PlanAction.Tap(target), target, null, before, after)
        assertEquals(listOf(safe, long, PlanCondition.Changed), candidates)
        assertTrue(candidates.filterIsInstance<PlanCondition.Exists>().all { (it.selector as PlanSelector.Literal).desc == null })
        val facts = PhoneSkillClippedSources.observePostconditions(candidates, after)
        val field = PlanSelector.Literal(viewId = "$pkg:id/query", role = "input")
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(
            mapOf("do" to "open", "app" to pkg, "expect" to mapOf("app" to pkg)),
            mapOf("do" to "type", "text" to value, "on" to field.toJson(), "expect" to mapOf("app" to pkg)),
            mapOf("do" to "tap", "on" to target.toJson(), "expect" to mapOf("app" to pkg)),
        )))
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(
            PlanStepResult(1, "open", packageAfter = pkg, satisfiedExpect = expected),
            PlanStepResult(2, "type", field, textParameter = "text_2", packageAfter = pkg,
                satisfiedExpect = expected, inputLabel = "Query"),
            PlanStepResult(3, "tap", target, packageAfter = pkg, satisfiedExpect = expected,
                observedPostconditions = candidates, postconditionClippedSources = facts),
        ))
        return Scenario(plan, result, displayed)
    }

    @Test fun aLaterUnselectedCandidateCannotExhaustPreparedCompilation() {
        val observed = safeFirstCandidateBeforeALongUnusedCandidate()
        val expectedWithSafe = PlanCondition.AllOf(listOf(expected, observed.result.steps.last().observedPostconditions.first()))
        assertTrue(trace(observed).canLearn)
        for (includeAfterSources in listOf(false, true)) {
            val result = if (includeAfterSources) observed.result else observed.result.copy(steps = observed.result.steps.map {
                it.copy(postconditionClippedSources = emptyList())
            })
            val prepared = PhoneSkillScriptCompiler.prepareRun(observed.plan, result)
            assertNull("after_sources=$includeAfterSources", prepared.record.rejection)
            assertTrue(prepared.clippedSources.isEmpty())
            val admitted = PhoneSkillScriptCompiler.appendPrepared(emptyList(), prepared)
            val compiled = PhoneSkillScriptCompiler.compilePrepared(trace(observed), admitted.map { it.record })
            assertTrue(compiled.toString(), compiled is PhoneSkillScriptCompiler.Result.Ready)
            val script = (compiled as PhoneSkillScriptCompiler.Result.Ready).script
            assertEquals(expectedWithSafe, script.bind(script.parameters.associate { it.name to "replacement" }).steps.last().expect)
            println("OPTIONAL_CANDIDATE route=prepared after_sources=$includeAfterSources result=Ready safe_first=true")
        }
    }

    @Test fun aLaterUnselectedCandidateCannotExhaustDirectCompilation() {
        val observed = safeFirstCandidateBeforeALongUnusedCandidate()
        val expectedWithSafe = PlanCondition.AllOf(listOf(expected, observed.result.steps.last().observedPostconditions.first()))
        assertTrue(trace(observed).canLearn)
        for (includeAfterSources in listOf(false, true)) {
            val result = if (includeAfterSources) observed.result else observed.result.copy(steps = observed.result.steps.map {
                it.copy(postconditionClippedSources = emptyList())
            })
            val compiled = PhoneSkillScriptCompiler.compile(trace(observed), listOf(PhoneSkillScriptCompiler.Run(observed.plan, result)))
            assertTrue("after_sources=$includeAfterSources; result=$compiled", compiled is PhoneSkillScriptCompiler.Result.Ready)
            val script = (compiled as PhoneSkillScriptCompiler.Result.Ready).script
            assertEquals(expectedWithSafe, script.bind(script.parameters.associate { it.name to "replacement" }).steps.last().expect)
            println("OPTIONAL_CANDIDATE route=direct after_sources=$includeAfterSources result=Ready safe_first=true")
        }
    }
}
