package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillObservedConditionTest {
    private val pkg = "example.observed"
    private val input = PlanSelector.Literal(viewId = "$pkg:id/query", role = "input")
    private val page = PlanCondition.Exists(PlanSelector.Literal(text = "Result page"))
    private val apps = listOf(PhoneSkillScript.App(pkg))

    private fun compile(step: Map<String, Any?>, candidates: List<PlanCondition>, required: PlanCondition? = null,
                        resolved: PlanSelector.Literal? = null): List<PhoneSkillScriptCompiler.Result> {
        val plan = PhonePlanParser.parse(mapOf("steps" to listOf(step)))
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1,
            plan.steps.single().action.name, resolved, packageAfter = pkg, satisfiedExpect = required,
            observedPostconditions = candidates)))
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), listOf(
            PhoneTaskTrace.Step(PhoneTaskTrace.Action.TAP, PhoneScreen.MAIN, PhoneTaskTrace.Role.BUTTON,
                null, PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = true)),
            ended = true, eligible = true, gap = null)
        val direct = PhoneSkillScriptCompiler.compile(trace, listOf(PhoneSkillScriptCompiler.Run(plan, result)), apps)
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result).record
        val preparedResult = prepared.rejection?.let { PhoneSkillScriptCompiler.Result.Rejected(it) }
            ?: PhoneSkillScriptCompiler.Result.Ready(checkNotNull(prepared.script))
        return listOf(direct, preparedResult)
    }

    private fun ready(result: PhoneSkillScriptCompiler.Result): PhoneSkillScript {
        assertTrue(result.toString(), result is PhoneSkillScriptCompiler.Result.Ready)
        return (result as PhoneSkillScriptCompiler.Result.Ready).script
    }

    @Test fun requiredExpectationsAndObservedAlternativesAreConjoinedWithoutDuplication() {
        val original = PlanCondition.App(pkg)
        for (result in compile(mapOf("do" to "read", "expect" to mapOf("app" to pkg)), listOf(page), original)) {
            assertEquals(PlanCondition.AllOf(listOf(original, page)), ready(result).bind(emptyMap()).steps.single().expect)
        }
        for (result in compile(mapOf("do" to "read", "expect" to mapOf("exists" to page.selector.toJson())), listOf(page), page)) {
            assertEquals(page, ready(result).bind(emptyMap()).steps.single().expect)
        }
        for (result in compile(mapOf("do" to "read"), listOf(page))) {
            assertEquals(page, ready(result).bind(emptyMap()).steps.single().expect)
        }
    }

    @Test fun exactObservedInputEqualityBecomesAParameterReference() {
        val value = "private-query-417"
        for (result in compile(mapOf("do" to "type", "text" to value),
            listOf(PlanCondition.TextEquals(input, value), PlanCondition.Changed), resolved = input)) {
            val script = ready(result)
            val name = script.parameters.single().name
            assertFalse(Json.write(script.toMap()).contains(value))
            assertEquals(PlanCondition.TextEquals(input, "replacement"),
                script.bind(mapOf(name to "replacement")).steps.single().expect)
        }
    }

    @Test fun anAlreadyRequiredConjunctIsRetainedWithoutGrowingReplayConditions() {
        val app = PlanCondition.App(pkg)
        for (nested in listOf(false, true)) {
            val leaf = mapOf("exists" to page.selector.toJson())
            val original = PlanCondition.AllOf(listOf(app,
                if (nested) PlanCondition.AllOf(listOf(page)) else page))
            val encoded = mapOf("all" to listOf(mapOf("app" to pkg),
                if (nested) mapOf("all" to listOf(leaf)) else leaf))
            for (result in compile(mapOf("do" to "read", "expect" to encoded), listOf(page), original))
                assertEquals(original, ready(result).bind(emptyMap()).steps.single().expect)
        }
        val any = PlanCondition.AnyOf(listOf(app, page))
        val encoded = mapOf("any" to listOf(mapOf("app" to pkg), mapOf("exists" to page.selector.toJson())))
        for (result in compile(mapOf("do" to "read", "expect" to encoded), listOf(page), any))
            assertEquals(PlanCondition.AllOf(listOf(any, page)), ready(result).bind(emptyMap()).steps.single().expect)
    }

    @Test fun anUnsafeDerivedLabelCanUseAnotherActuallyObservedCandidate() {
        val value = "private-query-417"
        val privatePage = PlanCondition.Exists(PlanSelector.Literal(text = "Results for $value", role = "text"))
        for (alternative in listOf(page, PlanCondition.Changed)) {
            for (result in compile(mapOf("do" to "type", "text" to value),
                listOf(privatePage, alternative), resolved = input)) {
                val script = ready(result)
                assertFalse(Json.write(script.toMap()).contains(value))
                assertEquals(alternative, script.bind(mapOf(script.parameters.single().name to "replacement"))
                    .steps.single().expect)
            }
        }
    }

    @Test fun unsafeRequiredConditionsAndAllUnsafeCandidatesNeverFallBackToApp() {
        val value = "private-query-417"
        val privatePage = PlanCondition.Exists(PlanSelector.Literal(text = "Results for $value", role = "text"))
        val inputs = listOf(
            compile(mapOf("do" to "type", "text" to value, "expect" to mapOf("exists" to privatePage.selector.toJson())),
                listOf(page, PlanCondition.Changed), privatePage, input),
            compile(mapOf("do" to "type", "text" to value), listOf(privatePage), resolved = input),
        ).flatten()
        inputs.forEach { assertEquals(PhoneSkillScriptCompiler.Result.Rejected(
            PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL), it) }
    }

    @Test fun aRequestedConditionWithoutItsSuccessfulObservationCannotUseNewFactsAsAReplacement() {
        compile(mapOf("do" to "read", "expect" to mapOf("exists" to page.selector.toJson())), listOf(PlanCondition.Changed)).forEach {
            assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.MISSING_OBSERVATION), it)
        }
    }

    @Test fun aRequiredStableResultLocatorDoesNotAcquireTheTrainingCountLabel() {
        val locator = PlanSelector.Literal(viewId = "$pkg:id/count", role = "text")
        val required = PlanCondition.Exists(locator)
        val candidate = PlanCondition.Exists(locator.copy(text = "12 results"))
        val bounds = Box(0, 0, 500, 2000)
        val windows = listOf(UiWindow(1, WindowKind.APP, pkg, null, bounds,
            UiNode(bounds = bounds, children = listOf(UiNode(text = "3 results", viewId = locator.viewId,
                bounds = Box(20, 40, 400, 100))))))
        val formatted = ScreenFormat.format(ScreenInput("s2", "Observed", pkg, 500, 2000, false, windows))
        val replay = RuntimeFrame(ScreenSnapshot("s2", formatted.text, "Observed", pkg), formatted,
            ScreenFormat.observationKeys(windows), true)
        for (result in compile(mapOf("do" to "type", "text" to "training term", "submit" to true,
            "expect" to mapOf("exists" to locator.toJson())), listOf(candidate, PlanCondition.Changed), required, input)) {
            val script = ready(result)
            val expected = script.bind(mapOf(script.parameters.single().name to "another term")).steps.single().expect!!
            assertEquals(required, expected)
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(expected, replay, null))
            assertFalse(Json.write(script.toMap()).contains("12 results"))
        }
        // A repeated resource id or a different enclosing scope does not prove the same target.
        for (other in listOf(locator.copy(index = 0),
            locator.copy(within = PlanSelector.Literal(text = "Other panel")))) {
            val explicit = PlanCondition.Exists(other)
            for (result in compile(mapOf("do" to "read", "expect" to mapOf("exists" to other.toJson())),
                listOf(candidate), explicit))
                assertEquals(PlanCondition.AllOf(listOf(explicit, candidate)), ready(result).bind(emptyMap()).steps.single().expect)
        }
    }

    @Test fun derivedConditionsDoNotPushAnAdmittedRequestedPredicatePastScriptDepth() {
        val selector = PlanSelector.Literal(text = "Leaf", within = PlanSelector.Literal(text = "Row",
            within = PlanSelector.Literal(text = "Panel")))
        for (kind in listOf("all", "any")) {
            var encoded: Map<String, Any?> = mapOf("exists" to selector.toJson())
            repeat(4) { encoded = mapOf(kind to listOf(encoded)) }
            val step = mapOf("do" to "read", "expect" to encoded)
            val required = PhonePlanParser.parse(mapOf("steps" to listOf(step))).steps.single().expect!!
            for (result in compile(step, listOf(page), required)) {
                val expected = ready(result).bind(emptyMap()).steps.single().expect
                assertEquals(if (required is PlanCondition.AllOf)
                    required.copy(conditions = required.conditions + page) else required, expected)
            }
        }
    }
}
