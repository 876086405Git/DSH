package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillPreparedRunTest {
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val done = PlanCondition.Exists(PlanSelector.Literal(text = "Done", role = "text"))
    private val app = "com.example.shop"
    private val privateValue = "private-query-417"
    private val selectorEchoes = listOf(privateValue to "Results for $privateValue", "  $privateValue  " to privateValue,
        "ＰＲＩＶＡＴＥ４１７" to "PRIVATE417", "私有 查询" to "Results:%e7%a7%81%e6%9c%89%20%e6%9f%a5%e8%af%a2")

    private fun trace(size: Int = 1) = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1),
        List(size) { PhoneTaskTrace.Step(PhoneTaskTrace.Action.TAP, PhoneScreen.MAIN, PhoneTaskTrace.Role.BUTTON,
            null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true) },
        ended = true, eligible = true, gap = null)

    private fun prepare(action: PlanAction, resolved: PlanSelector.Literal? = null,
        observed: PlanCondition? = done, parameter: String? = null, requested: PlanCondition? = observed,
        packageAfter: String? = app, inputLabel: String? = null): PhoneSkillScriptCompiler.PreparedRun {
        val plan = PhonePlan(listOf(PlanStep(action, requested)))
        return PhoneSkillScriptCompiler.prepareRun(plan, PhonePlanResult(PlanOutcome.DONE,
            steps = listOf(PlanStepResult(1, action.name, resolved, parameter,
                packageAfter = packageAfter, satisfiedExpect = observed, inputLabel = inputLabel))))
    }

    private fun typed(value: String = privateValue, target: PlanSelector.Literal = input, parameter: String? = "text_1",
        observed: PlanCondition = done) = prepare(PlanAction.Type(value, target), target, observed, parameter)

    private fun prepareParsed(steps: List<Map<String, Any?>>, packageAfter: String = app): PhoneSkillScriptCompiler.PreparedRun {
        val plan = PhonePlanParser.parse(mapOf("steps" to steps))
        val receipts = plan.steps.mapIndexed { index, step ->
            val on = when (val action = step.action) {
                is PlanAction.Type -> action.on
                is PlanAction.Tap -> action.on
                else -> null
            }
            PlanStepResult(index + 1, step.action.name, on as? PlanSelector.Literal,
                if (step.action is PlanAction.Type) "text_${index + 1}" else null,
                packageAfter = packageAfter, satisfiedExpect = step.expect)
        }
        return PhoneSkillScriptCompiler.prepareRun(plan, PhonePlanResult(PlanOutcome.DONE, steps = receipts))
    }

    private fun append(vararg values: PhoneSkillScriptCompiler.PreparedRun): List<PhoneSkillScriptCompiler.PreparedRun> =
        values.fold(emptyList()) { records, value -> PhoneSkillScriptCompiler.appendPrepared(records, value) }

    private fun ready(records: List<PhoneSkillScriptCompiler.PreparedRun>): PhoneSkillScript {
        val result = PhoneSkillScriptCompiler.compilePrepared(trace(records.sumOf { it.record.result.steps.size }), records.map { it.record })
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    private fun retained(records: List<PhoneSkillScriptCompiler.PreparedRun>): String = Json.write(records.map {
        mapOf("result" to it.record.result.toJson(), "script" to it.record.script?.toMap(), "reason" to it.record.rejection?.name)
    })

    private fun rejected(records: List<PhoneSkillScriptCompiler.PreparedRun>, reason: PhoneSkillScriptCompiler.Reason) {
        assertTrue(records.isNotEmpty())
        assertTrue(records.all { it.record.rejection == reason && it.record.script == null && it.inputs.isEmpty() })
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(reason),
            PhoneSkillScriptCompiler.compilePrepared(trace(), records.map { it.record }))
    }

    @Test fun taskWideInputProjectionCanUseAnAlreadyVerifiedChangedFallbackInEitherCallOrder() {
        val echo = PlanCondition.Exists(PlanSelector.Literal(text = "Results for $privateValue", role = "text"))
        val required = PlanCondition.App(app)
        fun search(fallback: Boolean, explicit: PlanCondition = required): PhoneSkillScriptCompiler.PreparedRun {
            val target = PlanSelector.Literal(viewId = "example:id/search", role = "button")
            val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(target), explicit)))
            val actual = PlanStepResult(1, "tap", target, packageAfter = app, satisfiedExpect = explicit,
                observedPostconditions = listOf(echo) + if (fallback) listOf(PlanCondition.Changed) else emptyList())
            return PhoneSkillScriptCompiler.prepareRun(plan, PhonePlanResult(PlanOutcome.DONE, steps = listOf(actual)))
        }
        for (inputFirst in listOf(true, false)) {
            val values = if (inputFirst) arrayOf(typed(), search(true)) else arrayOf(search(true), typed())
            val records = append(*values)
            val script = ready(records)
            val expected = script.bind(mapOf(script.parameters.single().name to "replacement"))
                .steps[if (inputFirst) 1 else 0].expect
            assertEquals(PlanCondition.AllOf(listOf(required, PlanCondition.Changed)), expected)
            assertFalse(retained(records).contains(privateValue))
            assertFalse(retained(records).contains("Results for"))
            assertTrue(records.all { value -> value.record.result.steps.all { it.observedPostconditions.isEmpty() } })

            val unsafe = if (inputFirst) arrayOf(typed(), search(false)) else arrayOf(search(false), typed())
            rejected(append(*unsafe), PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL)
            val explicitPrivate = if (inputFirst) arrayOf(typed(), search(true, echo)) else arrayOf(search(true, echo), typed())
            rejected(append(*explicitPrivate), PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL)
        }
    }

    @Test fun changedFallbacksKeepRequiredParameterIdentityAndDoNotDisplacePrimaryRetention() {
        val echo = PlanCondition.Exists(PlanSelector.Literal(text = "Results for $privateValue", role = "text"))
        val explicit = PlanCondition.TextEquals(input, "first-input")
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Type("first-input", input), explicit)))
        val before = PhoneSkillScriptCompiler.prepareRun(plan, PhonePlanResult(PlanOutcome.DONE, steps = listOf(
            PlanStepResult(1, "type", input, "first", packageAfter = app, satisfiedExpect = explicit,
                observedPostconditions = listOf(echo, PlanCondition.Changed)))))
        val records = append(before, typed())
        val script = ready(records)
        val bound = script.bind(script.parameters.associate { it.name to "new-${it.name}" })
        val first = bound.steps.first()
        assertEquals(PlanCondition.AllOf(listOf(PlanCondition.TextEquals(input,
            (first.action as PlanAction.Type).text), PlanCondition.Changed)), first.expect)
        assertFalse(retained(records).contains(privateValue))

        val large = PlanCondition.AllOf(List(10) { PlanCondition.Exists(PlanSelector.Literal(text = "$it-" + "public".repeat(46))) })
        val many = PhonePlan(List(6) { PlanStep(PlanAction.Read, large) })
        val learned = PhoneSkillScriptCompiler.prepareRun(many, PhonePlanResult(PlanOutcome.DONE,
            steps = many.steps.mapIndexed { index, _ -> PlanStepResult(index + 1, "read", packageAfter = app,
                satisfiedExpect = large, observedPostconditions = listOf(done, PlanCondition.Changed)) }))
        assertNull(learned.record.rejection)
        assertEquals(many.steps.size, learned.record.script!!.steps.size)
        assertTrue(learned.record.result.steps.all { it.observedPostconditions.isEmpty() })
    }

    @Test fun aChangedFallbackDoesNotScanTheSameLongRequiredPredicateTwice() {
        val value = "x".repeat(1000)
        val expected = PlanCondition.TextEquals(PlanSelector.Literal(viewId = "example:id/result"), "y".repeat(2000))
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Type(value, input), expected)))
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, PhonePlanResult(PlanOutcome.DONE,
            steps = listOf(PlanStepResult(1, "type", input, packageAfter = app, satisfiedExpect = expected,
                observedPostconditions = listOf(done, PlanCondition.Changed)))))
        assertNull(prepared.record.rejection)
        val script = ready(append(prepared))
        assertEquals(PlanCondition.AllOf(listOf(expected, done)),
            script.bind(mapOf(script.parameters.single().name to "replacement")).steps.single().expect)
    }

    @Test fun transientInputAndPageBodiesNeverEnterTheDrainRecord() {
        val target = input.copy(text = privateValue, desc = privateValue,
            within = PlanSelector.Literal(text = privateValue, role = "list"))
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Type(privateValue, target), PlanCondition.TextEquals(target, privateValue))))
        val actual = PlanStepResult(1, "type", target, "Label $privateValue", 3, 4, 5,
            output = privateValue, waitEventCount = 6, treeNodeVisits = 7,
            packageAfter = app, satisfiedExpect = PlanCondition.TextEquals(target, privateValue))
        val result = PhonePlanResult(PlanOutcome.DONE, candidates = listOf(PlanCandidate(1, privateValue, "input")),
            screen = privateValue, steps = listOf(actual), message = privateValue)
        val records = append(PhoneSkillScriptCompiler.prepareRun(plan, result))
        val safe = records.single().record.result
        assertNull(safe.screen); assertNull(safe.message); assertTrue(safe.candidates.isEmpty())
        val step = safe.steps.single()
        assertNull(step.output); assertNull(step.resolved); assertNull(step.satisfiedExpect)
        assertEquals(3L, step.resolveMs); assertEquals(4L, step.actMs); assertEquals(5L, step.waitMs)
        assertEquals(6L, step.waitEventCount); assertEquals(7L, step.treeNodeVisits)
        assertEquals(app, step.packageAfter)
        assertFalse(retained(records).contains(privateValue))
        val script = ready(records)
        val bound = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals("replacement", (bound.steps.single().expect as PlanCondition.TextEquals).text)
        assertEquals("replacement", ((bound.steps.single().action as PlanAction.Type).on as PlanSelector.Literal).text)
        assertEquals(privateValue, (plan.steps.single().action as PlanAction.Type).text)
        assertEquals(privateValue, result.screen)
    }

    @Test fun preparationCannotInventFinalTaskEligibilityOrSkipAdmission() {
        val prepared = typed()
        val unended = trace().copy(ended = false)
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.INELIGIBLE_TRACE),
            PhoneSkillScriptCompiler.compilePrepared(unended, listOf(prepared.record)))
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.INVALID_INPUT),
            PhoneSkillScriptCompiler.compilePrepared(trace(), listOf(prepared.record)))
        val records = append(prepared)
        ready(records)
        for (source in listOf(trace().copy(userIntervened = true), trace().copy(confirmationUnresolved = true),
            trace().copy(gap = PhoneTaskTrace.Gap.UNCERTAIN_RESULT))) {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.INELIGIBLE_TRACE),
                PhoneSkillScriptCompiler.compilePrepared(source, records.map { it.record }))
        }
    }

    @Test fun anActualInputNameBecomesASafeParameterLabelWithoutRemainingInTheReceipt() {
        val prepared = prepare(PlanAction.Type(privateValue, input), input, parameter = "text_1", inputLabel = "Search products")
        assertNull(prepared.record.result.steps.single().inputLabel)
        assertEquals("Search products", prepared.record.script!!.parameters.single().label)
        val records = append(prepared)
        val script = ready(records)
        assertEquals("run_1_input_1", script.parameters.single().name)
        assertEquals("Search products", script.parameters.single().label)
        assertNull(records.single().record.result.steps.single().inputLabel)
        assertFalse(retained(records).contains(privateValue))
    }

    @Test fun anUnknownInputNameDoesNotUseTheResolvedValueAsItsLabel() {
        val target = input.copy(text = "An unrelated visible value")
        val records = append(prepare(PlanAction.Type(privateValue, target), target, parameter = "text_1"))
        val parameter = ready(records).parameters.single()
        assertEquals("", parameter.label)
    }

    @Test fun anObservedSlotNameKeepsItsSourceAcrossNamespaceRenamingAndPrivacyChecks() {
        for ((value, expected) in listOf(privateValue to "input_1", "input_1" to "")) {
            val prepared = prepare(PlanAction.Type(value, input), input, parameter = "text_1", inputLabel = "input_1")
            assertEquals(expected, prepared.record.script!!.parameters.single().label)
            val script = ready(append(prepared))
            assertEquals("run_1_input_1", script.parameters.single().name)
            assertEquals(expected, script.parameters.single().label)
            assertEquals("replacement", (script.bind(mapOf("run_1_input_1" to "replacement"))
                .steps.single().action as PlanAction.Type).text)
        }
    }

    @Test fun inputNamesContainingRawNormalizedOrEncodedInputUseOnlyTheParameterSlot() {
        for ((value, label) in listOf(
            privateValue to "Search $privateValue",
            "  secret name  " to "Search SECRET NAME",
            "ＡＢＣ" to "Search ABC",
            "secret/name" to "Search secret%2Fname",
        )) {
            val records = append(prepare(PlanAction.Type(value, input), input, parameter = "text_1", inputLabel = label))
            val parameter = ready(records).parameters.single()
            assertEquals("", parameter.label)
            assertNull(records.single().record.result.steps.single().inputLabel)
            assertFalse(retained(records).contains(label))
        }
    }

    @Test fun aLaterInputRemovesAnEarlierParameterLabelBeforeDraining() {
        val first = prepare(PlanAction.Type("first private value", input), input, parameter = "text_1", inputLabel = "Delivery city")
        assertEquals("Delivery city", first.record.script!!.parameters.single().label)
        val second = prepare(PlanAction.Type("Delivery city", input), input, parameter = "text_1", inputLabel = "Search products")
        val records = append(first, second)
        val parameters = ready(records).parameters
        assertEquals("", parameters[0].label)
        assertEquals("Search products", parameters[1].label)
        assertFalse(retained(records).contains("Delivery city"))
        assertTrue(records.all { it.record.result.steps.single().inputLabel == null })
    }

    @Test fun invalidOrConflictingObservedNamesDoNotInventAFieldLabel() {
        for (label in listOf("", " ", "field\nname", "x".repeat(301))) {
            val records = append(prepare(PlanAction.Type(privateValue, input), input, parameter = "text_1", inputLabel = label))
            val parameter = ready(records).parameters.single()
            assertEquals("", parameter.label)
        }
        val plan = PhonePlan(List(2) { PlanStep(PlanAction.Type(privateValue, input), done) })
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf("Search", "Address").mapIndexed { index, label ->
            PlanStepResult(index + 1, "type", input, "same_input", packageAfter = app, satisfiedExpect = done, inputLabel = label)
        })
        val parameter = ready(append(PhoneSkillScriptCompiler.prepareRun(plan, result))).parameters.single()
        assertEquals("", parameter.label)
    }

    @Test fun theDirectCompilerAlsoUsesTheObservedInputNameAndKeepsItsPrivacyFilter() {
        for ((label, expected) in listOf("Search products" to "Search products", "Search $privateValue" to "")) {
            val action = PlanAction.Type(privateValue, input)
            val plan = PhonePlan(listOf(PlanStep(action, done)))
            val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, "type", input)))
            val observed = PhoneSkillScriptCompiler.Observation(app, done, inputLabel = label)
            val compiled = PhoneSkillScriptCompiler.compile(trace(), listOf(PhoneSkillScriptCompiler.Run(plan, result, mapOf(1 to observed))))
            assertTrue(compiled.toString(), compiled is PhoneSkillScriptCompiler.Result.Ready)
            assertEquals(expected, (compiled as PhoneSkillScriptCompiler.Result.Ready).script.parameters.single().label)
        }
    }

    @Test fun eachCallHasItsOwnInputSlotEvenWhenCoreNamesRepeat() {
        val records = append(typed("first-private-value"), typed("second-private-value"))
        val script = ready(records)
        assertEquals(listOf("run_1_input_1", "run_2_input_1"), script.parameters.map { it.name })
        assertEquals(script.parameters.map { it.name }, records.map { it.record.result.steps.single().textParameter })
        val bound = script.bind(mapOf("run_1_input_1" to "first", "run_2_input_1" to "second"))
        assertEquals(listOf("first", "second"), bound.steps.map { (it.action as PlanAction.Type).text })
        assertFalse(retained(records).contains("first-private-value"))
        assertFalse(retained(records).contains("second-private-value"))
    }

    @Test fun aLaterLocatorAndSatisfiedConditionReuseAnEarlierInputWithoutRetainingIt() {
        val echo = PlanSelector.Literal(text = privateValue, desc = privateValue, viewId = privateValue,
            role = "button", within = PlanSelector.Literal(text = privateValue, role = "list"))
        val second = prepare(PlanAction.Tap(echo), echo, PlanCondition.AllOf(listOf(
            PlanCondition.Exists(echo), PlanCondition.AnyOf(listOf(PlanCondition.Gone(echo), PlanCondition.TextEquals(input, privateValue))))))
        val records = append(typed(), second)
        assertFalse(retained(records).contains(privateValue))
        val script = ready(records)
        assertEquals(1, script.parameters.size)
        val bound = script.bind(mapOf("run_1_input_1" to "new value"))
        val target = (bound.steps.last().action as PlanAction.Tap).on as PlanSelector.Literal
        assertEquals("new value", target.text); assertEquals("new value", target.desc); assertEquals("new value", target.viewId)
        assertEquals("new value", (target.within as PlanSelector.Literal).text)
        assertTrue(bound.steps.last().expect is PlanCondition.AllOf)
    }

    @Test fun aLaterInputAlsoRewritesEarlierRetainedLiterals() {
        val target = PlanSelector.Literal(text = privateValue, role = "button")
        val first = append(prepare(PlanAction.Tap(target), target, PlanCondition.Gone(target)))
        assertTrue(retained(first).contains(privateValue))
        val records = PhoneSkillScriptCompiler.appendPrepared(first, typed())
        assertFalse(retained(records).contains(privateValue))
        val script = ready(records)
        assertEquals(listOf("run_2_input_1"), script.parameters.map { it.name })
        val bound = script.bind(mapOf("run_2_input_1" to "replacement"))
        assertEquals("replacement", ((bound.steps.first().action as PlanAction.Tap).on as PlanSelector.Literal).text)
    }

    @Test fun partialNormalizedTrimmedAndEncodedActionAttributesAreRemovedInEitherOrder() {
        for ((value, echo) in selectorEchoes) {
            val target = PlanSelector.Literal(text = echo, viewId = "example:id/result", role = "button")
            val tap = prepare(PlanAction.Tap(target), target, PlanCondition.App(app))
            for (records in listOf(append(typed(value), tap), append(tap, typed(value)))) {
                val plan = ready(records).let { it.bind(mapOf(it.parameters.single().name to "replacement")) }
                val step = plan.steps.single { it.action is PlanAction.Tap }
                val cleaned = target.copy(text = null)
                assertEquals(cleaned, (step.action as PlanAction.Tap).on)
                assertEquals(PlanCondition.App(app), step.expect)
                assertFalse(retained(records).contains(value)); assertFalse(retained(records).contains(echo))
            }
        }
    }

    @Test fun partialNormalizedTrimmedAndEncodedConditionsAreRejectedInEitherOrder() {
        for ((value, echo) in selectorEchoes) {
            val target = PlanSelector.Literal(text = echo, viewId = "example:id/result", role = "button")
            val observed = prepare(PlanAction.Read, observed = PlanCondition.Exists(target))
            for (records in listOf(append(typed(value), observed), append(observed, typed(value)))) {
                rejected(records, PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL)
                assertFalse(retained(records).contains(value)); assertFalse(retained(records).contains(echo))
            }
        }
    }

    @Test fun equalValuesAcrossCallsDoNotGuessWhichParameterAnUnrelatedStepUses() {
        val two = append(typed(), typed())
        assertEquals(2, ready(two).parameters.size)
        val target = PlanSelector.Literal(text = privateValue, role = "button")
        val records = PhoneSkillScriptCompiler.appendPrepared(two, prepare(PlanAction.Tap(target), target))
        rejected(records, PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER)
        assertFalse(retained(records).contains(privateValue))
    }

    @Test fun caseVariantActionAttributesAreRemovedAcrossCallsInEitherOrder() {
        val value = "alice@example.test"
        val echo = "Account ALICE@EXAMPLE.TEST"
        val target = PlanSelector.Literal(text = echo, viewId = "example:id/result", role = "button")
        val tap = prepare(PlanAction.Tap(target), target, PlanCondition.App(app))
        for (records in listOf(append(typed(value), tap), append(tap, typed(value)))) {
            val script = ready(records)
            val plan = script.bind(mapOf(script.parameters.single().name to "replacement"))
            val step = plan.steps.single { it.action is PlanAction.Tap }
            val cleaned = target.copy(text = null)
            assertEquals(cleaned, (step.action as PlanAction.Tap).on)
            assertEquals(PlanCondition.App(app), step.expect)
            assertFalse(retained(records).contains(value)); assertFalse(retained(records).contains(echo))
        }
    }

    @Test fun caseVariantConditionsAreRejectedAcrossCallsInEitherOrder() {
        val value = "alice@example.test"
        val echo = "Account ALICE@EXAMPLE.TEST"
        val target = PlanSelector.Literal(text = echo, viewId = "example:id/result", role = "button")
        val observed = prepare(PlanAction.Read, observed = PlanCondition.Exists(target))
        for (records in listOf(append(typed(value), observed), append(observed, typed(value)))) {
            rejected(records, PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL)
            assertFalse(retained(records).contains(value)); assertFalse(retained(records).contains(echo))
        }
        rejected(append(typed(value, observed = PlanCondition.TextEquals(input, "ALICE@EXAMPLE.TEST"))),
            PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL)
    }

    @Test fun equalInputsDoNotUseTheCurrentCallToBindItsObservedCondition() {
        val secondInput = input.copy(viewId = "example:id/second")
        val first = typed()
        val second = typed(target = secondInput, observed = PlanCondition.TextEquals(input, privateValue))
        rejected(append(first, second), PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER)
    }

    @Test fun equalInputsDoNotUseTheCurrentCallToBindItsLiteralOrContainer() {
        for (target in listOf(input.copy(text = privateValue),
            input.copy(within = PlanSelector.Literal(text = privateValue, role = "list")))) {
            rejected(append(typed(), typed(target = target)), PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER)
        }
    }

    @Test fun equalDistinctSlotsInOneCallDoNotBindAnObservedLiteralByStepPosition() {
        val secondInput = input.copy(viewId = "example:id/second")
        fun run(observed: PlanCondition): PhoneSkillScriptCompiler.PreparedRun {
            val first = PlanAction.Type(privateValue, input)
            val second = PlanAction.Type(privateValue, secondInput)
            return PhoneSkillScriptCompiler.prepareRun(PhonePlan(listOf(PlanStep(first, done), PlanStep(second, observed))),
                PhonePlanResult(PlanOutcome.DONE, steps = listOf(
                    PlanStepResult(1, "type", input, "First", packageAfter = app, satisfiedExpect = done),
                    PlanStepResult(2, "type", secondInput, "Second", packageAfter = app, satisfiedExpect = observed))))
        }
        rejected(append(run(PlanCondition.TextEquals(input, privateValue))),
            PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER)
        val script = ready(append(run(done)))
        val plan = script.bind(mapOf("run_1_input_1" to "first", "run_1_input_2" to "second"))
        assertEquals(listOf("first", "second"), plan.steps.map { (it.action as PlanAction.Type).text })
        assertEquals(listOf(input, secondInput), plan.steps.map { (it.action as PlanAction.Type).on })
    }

    @Test fun aLaterDuplicateInputRechecksReferencesThatWereAlreadyParameterized() {
        val target = PlanSelector.Literal(text = privateValue, role = "button")
        val previous = append(typed(), prepare(PlanAction.Tap(target), target))
        assertEquals(1, ready(previous).parameters.size)
        val records = PhoneSkillScriptCompiler.appendPrepared(previous, typed())
        rejected(records, PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER)
        assertFalse(retained(records).contains(privateValue))
    }

    @Test fun explicitSameCallSlotReuseStillRequiresTheSameValue() {
        fun run(second: String): PhoneSkillScriptCompiler.PreparedRun {
            val actions = listOf(PlanAction.Type(privateValue, input), PlanAction.Type(second, input))
            return PhoneSkillScriptCompiler.prepareRun(PhonePlan(actions.map { PlanStep(it, PlanCondition.TextEquals(input, it.text)) }), PhonePlanResult(PlanOutcome.DONE,
                steps = actions.mapIndexed { index, action -> PlanStepResult(index + 1, action.name, input, "Shared",
                    packageAfter = app, satisfiedExpect = PlanCondition.TextEquals(input, (action as PlanAction.Type).text)) }))
        }
        assertEquals(1, ready(append(run(privateValue))).parameters.size)
        rejected(append(run("different-private-value")), PhoneSkillScriptCompiler.Reason.INVALID_INPUT)
    }

    @Test fun onlyActualPostFactsCanSupplyTheCompiledExpectation() {
        val requested = PlanCondition.Exists(PlanSelector.Literal(text = "Requested result"))
        rejected(append(prepare(PlanAction.Read, observed = null, requested = requested, packageAfter = null)),
            PhoneSkillScriptCompiler.Reason.MISSING_OBSERVATION)
        rejected(append(prepare(PlanAction.Read, observed = null, requested = requested)),
            PhoneSkillScriptCompiler.Reason.MISSING_OBSERVATION)
        val script = ready(append(prepare(PlanAction.Read, observed = null)))
        assertEquals(mapOf("app" to app), script.steps.single()["expect"])
        assertFalse(Json.write(script.toMap()).contains("Requested result"))
        val observed = PlanCondition.AnyOf(listOf(done, PlanCondition.Gone(input)))
        val actual = ready(append(prepare(PlanAction.Read, observed = observed)))
        assertEquals(observed, actual.bind(emptyMap()).steps.single().expect)
    }

    @Test fun collectionStopTextSurvivesPreparationAndSerialization() {
        val target = PlanSelector.Literal(viewId = "example:id/results", role = "list")
        for (until in listOf(null, "", "  ", "End of results", " End of results ")) {
            val action = PlanAction.Collect(target, 3, until)
            val script = ready(append(prepare(action, target)))
            assertEquals(until != null, script.steps.single().containsKey("until"))
            assertEquals(until, script.steps.single()["until"])
            assertTrue(script.parameters.isEmpty())
            val restored = PhoneSkillScript.parse(
                Json.parseStrict(Json.write(script.toMap()), PhoneSkillScript.MAX_DEPTH) as Map<*, *>)
            val step = restored.bind(emptyMap()).steps.single()
            assertEquals(action, step.action)
            assertEquals(done, step.expect)
        }
    }

    @Test fun collectionStopTextUsesExactInputsWithinAndAcrossCalls() {
        val target = PlanSelector.Literal(viewId = "example:id/results", role = "list")
        val collect = PlanAction.Collect(target, 3, privateValue)
        val plan = PhonePlan(listOf(
            PlanStep(PlanAction.Type(privateValue, input), done), PlanStep(collect, done)))
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(
            PlanStepResult(1, "type", input, "text_1", packageAfter = app, satisfiedExpect = done),
            PlanStepResult(2, "collect", target, packageAfter = app, satisfiedExpect = done)))
        for (records in listOf(
            append(PhoneSkillScriptCompiler.prepareRun(plan, result)),
            append(typed(), prepare(collect, target)),
            append(prepare(collect, target), typed()))) {
            val script = ready(records)
            assertFalse(retained(records).contains(privateValue))
            val bound = script.bind(mapOf(script.parameters.single().name to "replacement"))
            assertEquals("replacement", (bound.steps.single { it.action is PlanAction.Type }.action as PlanAction.Type).text)
            assertEquals(collect.copy(until = "replacement"),
                bound.steps.single { it.action is PlanAction.Collect }.action)
            assertEquals(done, bound.steps.single { it.action is PlanAction.Collect }.expect)
        }
        assertEquals(privateValue, (plan.steps.last().action as PlanAction.Collect).until)
    }

    @Test fun partialCollectionStopTextIsRejectedInEitherCallOrder() {
        val target = PlanSelector.Literal(viewId = "example:id/results", role = "list")
        val echoes = selectorEchoes + ("alice@example.test" to "End: ALICE@EXAMPLE.TEST")
        for ((value, echo) in echoes) {
            val collect = prepare(PlanAction.Collect(target, 3, echo), target)
            for (records in listOf(append(typed(value), collect), append(collect, typed(value)))) {
                rejected(records, PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL)
                assertFalse(retained(records).contains(value))
                assertFalse(retained(records).contains(echo))
            }
        }
    }

    @Test fun collectionStopTextDoesNotChooseBetweenEqualInputs() {
        val target = PlanSelector.Literal(viewId = "example:id/results", role = "list")
        val collect = prepare(PlanAction.Collect(target, 3, privateValue), target)
        val records = append(typed(), typed(), collect)
        rejected(records, PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER)
        assertFalse(retained(records).contains(privateValue))
        val first = append(typed(), collect)
        val script = ready(first)
        assertEquals(mapOf("parameter" to script.parameters.single().name), script.steps.last()["until"])
        val rechecked = PhoneSkillScriptCompiler.appendPrepared(first, typed())
        rejected(rechecked, PhoneSkillScriptCompiler.Reason.AMBIGUOUS_PARAMETER)
        assertFalse(retained(rechecked).contains(privateValue))
    }

    @Test fun aSuccessfulLiteralWaitUsesItsUntilWithoutClaimingItAsAnExplicitExpect() {
        val until = PlanCondition.Exists(PlanSelector.Literal(text = "Ready"))
        val records = append(prepare(PlanAction.Wait(until), observed = null))
        val plan = ready(records).bind(emptyMap())
        assertEquals(until, (plan.steps.single().action as PlanAction.Wait).until)
        assertEquals(PlanCondition.App(app), plan.steps.single().expect)
        assertNull(records.single().record.result.steps.single().satisfiedExpect)
        rejected(append(prepare(PlanAction.Wait(PlanCondition.Exists(PlanSelector.Id("s7", 4))), observed = null)),
            PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION)
    }

    @Test fun aNumberedWaitUsesItsVerifiedBoundUntilAndClearsTheReceipt() {
        val requested = PlanCondition.Exists(PlanSelector.Id("s7", 4))
        val target = PlanSelector.Literal(
            text = "Ready", viewId = "example:id/ready", role = "text")
        val verified = PlanCondition.Exists(target)
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Wait(requested))))
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(
            PlanStepResult(1, "wait", waitedFor = WaitedFor.EXPECT,
                packageAfter = app, satisfiedUntil = verified)))

        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result)
        assertNull(prepared.record.rejection)
        assertNull(prepared.record.result.steps.single().satisfiedUntil)

        val records = append(prepared)
        assertNull(records.single().record.result.steps.single().satisfiedUntil)
        val script = ready(records)
        assertEquals(mapOf("exists" to target.toJson()), script.steps.single()["until"])
        val bound = script.bind(emptyMap())
        assertEquals(verified, (bound.steps.single().action as PlanAction.Wait).until)
        assertEquals(PlanCondition.App(app), bound.steps.single().expect)
        assertFalse(Json.write(script.toMap()).contains("s7"))

        assertSame(verified, result.steps.single().satisfiedUntil)
        assertEquals(requested, (plan.steps.single().action as PlanAction.Wait).until)
    }

    @Test fun aBoundWaitTextEqualityUsesTheSameRunInputWithoutRetainingIt() {
        val id = PlanSelector.Id("s7", 4)
        val requested = PlanCondition.TextEquals(id, privateValue)
        val verified = PlanCondition.TextEquals(input, privateValue)
        val plan = PhonePlan(listOf(
            PlanStep(PlanAction.Type(privateValue, id)),
            PlanStep(PlanAction.Wait(requested))))
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(
            PlanStepResult(1, "type", input, "text_1", packageAfter = app),
            PlanStepResult(2, "wait", waitedFor = WaitedFor.EXPECT,
                packageAfter = app, satisfiedUntil = verified)))

        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result)
        assertNull(prepared.record.rejection)
        assertTrue(prepared.record.result.steps.all { it.satisfiedUntil == null })

        val records = append(prepared)
        assertTrue(records.flatMap { it.record.result.steps }
            .all { it.satisfiedUntil == null })
        val script = ready(records)
        assertFalse(Json.write(script.toMap()).contains(privateValue))
        val bound = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals("replacement", (bound.steps[0].action as PlanAction.Type).text)
        assertEquals(PlanCondition.TextEquals(input, "replacement"),
            (bound.steps[1].action as PlanAction.Wait).until)
        assertSame(verified, result.steps[1].satisfiedUntil)

        // The new receipt must still pass the existing strict condition sanitizer.
        val partial = "Value: $privateValue"
        val strictPlan = plan.copy(steps = listOf(plan.steps[0],
            PlanStep(PlanAction.Wait(requested.copy(text = partial)))))
        val strictResult = result.copy(steps = listOf(result.steps[0],
            result.steps[1].copy(satisfiedUntil = verified.copy(text = partial))))
        val strict = PhoneSkillScriptCompiler.prepareRun(strictPlan, strictResult)
        assertEquals(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL,
            strict.record.rejection)
        assertTrue(strict.record.result.steps.all { it.satisfiedUntil == null })
    }

    @Test fun aFailedRunClearsEarlierWaitFactsBeforeAppendAndLimits() {
        val verified = PlanCondition.Exists(PlanSelector.Literal(text = privateValue))
        val plan = PhonePlan(listOf(
            PlanStep(PlanAction.Wait(
                PlanCondition.Exists(PlanSelector.Id("s7", 4)))),
            PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "Missing target")))))
        val result = PhonePlanResult(PlanOutcome.NOT_FOUND, stoppedAt = 2,
            steps = listOf(
                PlanStepResult(1, "wait", waitedFor = WaitedFor.EXPECT,
                    packageAfter = app, satisfiedUntil = verified),
                PlanStepResult(2, "tap")))

        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result)
        assertEquals(PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN,
            prepared.record.rejection)
        assertEquals(2, prepared.record.result.steps.size)
        assertTrue(prepared.record.result.steps.all { it.satisfiedUntil == null })

        var records = append(prepared)
        rejected(records, PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN)
        assertTrue(records.flatMap { it.record.result.steps }
            .all { it.satisfiedUntil == null })

        repeat(PhoneTaskTrace.MAX_STEPS) {
            records = PhoneSkillScriptCompiler.appendPrepared(records, prepared)
        }
        rejected(records, PhoneSkillScriptCompiler.Reason.LIMIT)
        assertTrue(records.any { it.record.result.steps.isNotEmpty() })
        assertTrue(records.flatMap { it.record.result.steps }
            .all { it.satisfiedUntil == null })
        assertSame(verified, result.steps.first().satisfiedUntil)
    }

    @Test fun theDirectCompilerUsesBoundWaitFactsWithItsExistingObservation() {
        val requested = PlanCondition.Exists(PlanSelector.Id("s7", 4))
        val verified = PlanCondition.Exists(
            PlanSelector.Literal(text = "Ready", role = "text"))
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Wait(requested))))
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(
            PlanStepResult(1, "wait", waitedFor = WaitedFor.EXPECT,
                packageAfter = app, satisfiedUntil = verified)))
        val run = PhoneSkillScriptCompiler.Run(plan, result,
            mapOf(1 to PhoneSkillScriptCompiler.Observation(foregroundPackage = app)))

        val compiled = PhoneSkillScriptCompiler.compile(trace(), listOf(run))
        assertTrue(compiled.toString(), compiled is PhoneSkillScriptCompiler.Result.Ready)
        val script = (compiled as PhoneSkillScriptCompiler.Result.Ready).script
        val bound = script.bind(emptyMap())
        assertEquals(verified, (bound.steps.single().action as PlanAction.Wait).until)
        assertEquals(PlanCondition.App(app), bound.steps.single().expect)
        assertFalse(Json.write(script.toMap()).contains("s7"))
        assertSame(verified, result.steps.single().satisfiedUntil)

        val withoutReceipt = result.copy(
            steps = result.steps.map { it.copy(satisfiedUntil = null) })
        assertEquals(
            PhoneSkillScriptCompiler.Result.Rejected(
                PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION),
            PhoneSkillScriptCompiler.compile(trace(),
                listOf(run.copy(result = withoutReceipt))))

        val literal = run.copy(
            plan = PhonePlan(listOf(PlanStep(PlanAction.Wait(verified)))),
            result = withoutReceipt)
        val compatible = PhoneSkillScriptCompiler.compile(trace(), listOf(literal))
        assertTrue(compatible.toString(),
            compatible is PhoneSkillScriptCompiler.Result.Ready)
        assertEquals(verified,
            ((compatible as PhoneSkillScriptCompiler.Result.Ready).script
                .bind(emptyMap()).steps.single().action as PlanAction.Wait).until)
    }

    @Test fun originalNumericSelectorsAreReplacedOnlyByTheObservedLiteralResolution() {
        val original = PlanSelector.Id("s7", 3)
        val target = PlanSelector.Literal(viewId = "example:id/next", role = "button")
        val script = ready(append(prepare(PlanAction.Tap(original), target)))
        assertEquals(target, (script.bind(emptyMap()).steps.single().action as PlanAction.Tap).on)
        assertFalse(Json.write(script.toMap()).contains("s7"))
        rejected(append(prepare(PlanAction.Tap(original))), PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION)
    }

    @Test fun urlsAreParametersAndTheirLaterEchoesAreAlsoRemoved() {
        val url = "https://example.test/search?q=private-query-417"
        val target = PlanSelector.Literal(desc = url, role = "link")
        val records = append(prepare(PlanAction.Open(OpenTarget.Url(url))), prepare(PlanAction.Tap(target), target))
        assertFalse(retained(records).contains(url))
        val script = ready(records)
        val replacement = "https://example.test/another"
        val bound = script.bind(mapOf(script.parameters.single().name to replacement))
        assertEquals(OpenTarget.Url(replacement), (bound.steps.first().action as PlanAction.Open).target)
        assertEquals(replacement, ((bound.steps.last().action as PlanAction.Tap).on as PlanSelector.Literal).desc)
    }

    @Test fun operationAndKnownRoleNamesAreStructuralEvenWhenTheyEqualInput() {
        for (value in listOf("input", "type", "tap", "a")) {
            val target = PlanSelector.Literal(role = "input")
            val records = append(typed(value, target, observed = PlanCondition.App(app)))
            val step = ready(records).steps.single()
            assertEquals("type", step["do"])
            assertEquals(mapOf("role" to "input"), step["on"])
            assertEquals(mapOf("app" to app), step["expect"])
        }
    }

    @Test fun anAppDisplayNameEqualToInputRemainsStructuralThroughBinding() {
        val display = "微信"
        val pkg = "com.tencent.mm"
        val expected = mapOf("app" to pkg)
        val records = append(prepareParsed(listOf(
            mapOf("do" to "open", "app" to display, "expect" to expected),
            mapOf("do" to "type", "text" to display, "on" to mapOf("role" to "input"), "expect" to expected),
        ), pkg))
        val script = ready(records)
        assertEquals(display, script.steps.first()["app"])
        val bound = script.bind(mapOf(script.parameters.single().name to "replacement-content"))
        assertEquals(OpenTarget.App(display), (bound.steps.first().action as PlanAction.Open).target)
        assertEquals("replacement-content", (bound.steps.last().action as PlanAction.Type).text)
        assertTrue(bound.steps.all { it.expect == PlanCondition.App(pkg) })
    }

    @Test fun taskRescanningKeepsAppDisplayNamesInEitherInputOrder() {
        val display = "微信"
        val pkg = "com.tencent.mm"
        val expected = mapOf("app" to pkg)
        for (openFirst in listOf(true, false)) {
            val open = prepareParsed(listOf(mapOf("do" to "open", "app" to display, "expect" to expected)), pkg)
            val type = prepareParsed(listOf(mapOf("do" to "type", "text" to display,
                "on" to mapOf("role" to "input"), "expect" to expected)), pkg)
            val records = if (openFirst) append(open, type) else append(type, open)
            val script = ready(records)
            val bound = script.bind(mapOf(script.parameters.single().name to "replacement-content"))
            assertEquals(OpenTarget.App(display), bound.steps.map { it.action }.filterIsInstance<PlanAction.Open>().single().target)
            assertEquals("replacement-content", bound.steps.map { it.action }.filterIsInstance<PlanAction.Type>().single().text)
        }
    }

    @Test fun failedOrUnfinishedRunsKeepReceiptsButNoReusablePrivateFields() {
        val action = PlanAction.Type(privateValue, input)
        for ((outcome, completed, skipped, reason) in listOf(
            listOf(PlanOutcome.DENIED, true, false, PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN),
            listOf(PlanOutcome.DONE, false, false, PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN),
            listOf(PlanOutcome.DONE, true, true, PhoneSkillScriptCompiler.Reason.SKIPPED_STEP))) {
            val step = PlanStepResult(1, "type", input.copy(text = privateValue), privateValue,
                actMs = null, waitMs = null, skipped = skipped as Boolean, output = privateValue,
                completed = completed as Boolean, satisfiedExpect = PlanCondition.TextEquals(input, privateValue))
            val result = PhonePlanResult(outcome as PlanOutcome, 1, screen = privateValue, steps = listOf(step), message = privateValue)
            val records = append(PhoneSkillScriptCompiler.prepareRun(PhonePlan(listOf(PlanStep(action))), result))
            rejected(records, reason as PhoneSkillScriptCompiler.Reason)
            assertFalse(retained(records).contains(privateValue))
            assertEquals(completed, records.single().record.result.steps.single().completed)
            assertNull(records.single().record.result.steps.single().actMs)
        }
    }

    @Test fun anyRejectedCallClearsEarlierTemplatesAndPreventsLaterRevival() {
        val successful = append(typed())
        val missing = prepare(PlanAction.Read, observed = null, packageAfter = null)
        val failed = PhoneSkillScriptCompiler.appendPrepared(successful, missing)
        val echo = PlanSelector.Literal(text = privateValue, role = "button")
        val records = PhoneSkillScriptCompiler.appendPrepared(failed, prepare(PlanAction.Tap(echo), echo))
        rejected(records, PhoneSkillScriptCompiler.Reason.MISSING_OBSERVATION)
        assertFalse(retained(records).contains(privateValue))
    }

    @Test fun taskMemoryIsBoundedAndAnOverflowNeverLeavesACompilablePrefix() {
        var records = emptyList<PhoneSkillScriptCompiler.PreparedRun>()
        repeat(PhoneTaskTrace.MAX_STEPS + 1) {
            records = PhoneSkillScriptCompiler.appendPrepared(records, prepare(PlanAction.Read))
        }
        assertTrue(records.size <= PhoneTaskTrace.MAX_STEPS)
        rejected(records, PhoneSkillScriptCompiler.Reason.LIMIT)
    }

    @Test fun failedReceiptPrefixesAlsoRespectTheTotalStepAndByteLimits() {
        val plan = PhonePlan(List(30) { PlanStep(PlanAction.Read) })
        val packageName = "com." + "p".repeat(250)
        val result = PhonePlanResult(PlanOutcome.STOPPED, 30, steps = List(30) {
            PlanStepResult(it + 1, "read", packageAfter = packageName)
        })
        val failed = PhoneSkillScriptCompiler.prepareRun(plan, result)
        var records = emptyList<PhoneSkillScriptCompiler.PreparedRun>()
        repeat(10) { records = PhoneSkillScriptCompiler.appendPrepared(records, failed) }
        assertTrue(records.sumOf { it.record.result.steps.size } <= PhoneTaskTrace.MAX_STEPS)
        assertTrue(retained(records).toByteArray(Charsets.UTF_8).size <= PhoneTaskTrace.MAX_BYTES)
        val withNativePackages = Json.write(records.map { it.record.result.toJson() +
            ("packages" to it.record.result.steps.map { step -> step.packageAfter }) })
        assertTrue(withNativePackages.toByteArray(Charsets.UTF_8).size <= PhoneTaskTrace.MAX_BYTES)
        rejected(records, PhoneSkillScriptCompiler.Reason.LIMIT)
    }

    @Test fun parserAcceptedRolesRemainStructuralWhenTheyEqualInput() {
        // This tests the Parser contract, not whether a device exposes a particular custom role.
        val role = "custom-widget"
        val selector = mapOf("role" to role, "in" to mapOf("role" to role))
        val records = append(prepareParsed(listOf(mapOf("do" to "type", "text" to role,
            "on" to selector, "expect" to mapOf("exists" to selector)))))
        val script = ready(records)
        assertEquals(selector, script.steps.single()["on"])
        val bound = script.bind(mapOf(script.parameters.single().name to "replacement-content"))
        val action = bound.steps.single().action as PlanAction.Type
        assertEquals("replacement-content", action.text)
        val target = action.on as PlanSelector.Literal
        assertEquals(role, target.role)
        assertEquals(role, (target.within as PlanSelector.Literal).role)
        assertEquals(target, (bound.steps.single().expect as PlanCondition.Exists).selector)
    }

    @Test fun anExplicitSelectionUsesASlotWithoutKeepingItsValueOrLabel() {
        val target = PlanSelector.Literal(text = privateValue, role = "button")
        val prepared = PhoneSkillScriptCompiler.prepareRun(PhonePlan(listOf(PlanStep(PlanAction.Tap(target)))),
            PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, "tap", target))),
            mapOf(1 to PhoneSkillScriptCompiler.Observation(app, done,
                PhoneSkillScriptCompiler.Selection(PhoneSkillScriptCompiler.Selection.Field.TEXT, "Choice $privateValue"))))
        val records = append(prepared)
        assertFalse(retained(records).contains(privateValue))
        val script = ready(records)
        assertEquals(1, script.parameters.size)
        val bound = script.bind(mapOf("run_1_input_1" to "another choice"))
        assertEquals("another choice", ((bound.steps.single().action as PlanAction.Tap).on as PlanSelector.Literal).text)
    }

    @Test fun combiningCallsCannotExceedTheActualPlanStepLimit() {
        fun block(): PhoneSkillScriptCompiler.PreparedRun {
            val plan = PhonePlan(List(16) { PlanStep(PlanAction.Read) })
            val result = PhonePlanResult(PlanOutcome.DONE, steps = List(16) {
                PlanStepResult(it + 1, "read", packageAfter = app)
            })
            return PhoneSkillScriptCompiler.prepareRun(plan, result)
        }
        val records = append(block(), block())
        assertTrue(records.all { it.record.rejection == null })
        assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.LIMIT),
            PhoneSkillScriptCompiler.compilePrepared(trace(32), records.map { it.record }))
    }

    @Test fun drainRecordsContainNoFingerprintFieldsAndTemplatesAreImmutable() {
        val records = append(typed())
        val record = records.single().record
        assertFalse(record.javaClass.declaredFields.any { "fingerprint" in it.name.lowercase() || "inputs" == it.name })
        assertThrows(UnsupportedOperationException::class.java) {
            @Suppress("UNCHECKED_CAST")
            (record.script!!.toMap() as MutableMap<String, Any?>)["new"] = privateValue
        }
        assertThrows(UnsupportedOperationException::class.java) {
            (record.result.steps as MutableList<PlanStepResult>).clear()
        }
        assertThrows(UnsupportedOperationException::class.java) {
            (records as MutableList<PhoneSkillScriptCompiler.PreparedRun>).clear()
        }
        assertThrows(UnsupportedOperationException::class.java) {
            (records.single().inputs.single().privateValues as MutableList<PhoneSkillScriptCompiler.ValueFingerprint>).clear()
        }
        assertThrows(UnsupportedOperationException::class.java) {
            (records.single().inputs.single().steps as MutableSet<Int>).clear()
        }
    }
}
