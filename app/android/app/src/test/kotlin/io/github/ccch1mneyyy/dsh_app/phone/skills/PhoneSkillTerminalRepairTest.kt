package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

/** Typed receipt fixtures for the compiler/retention boundary; Core execution is in PhoneSkillCoreTest. */
class PhoneSkillTerminalRepairTest {
    private val pkg = "example.app"
    private val region = PlanSelector.Literal(viewId = "example:id/actions", role = "list")
    private val target = PlanSelector.Literal(text = "Continue", viewId = "example:id/next", role = "button", within = region)
    private fun step(on: PlanSelector.Literal = target) = mapOf("do" to "tap", "on" to on.toJson(),
        "expect" to mapOf("app" to pkg))
    private fun script(steps: List<Map<String, Any?>> = listOf(step()), revision: Int = 1) = PhoneSkillScript.parse(mapOf(
        "version" to 1, "revision" to revision, "parameters" to emptyList<Any>(), "apps" to emptyList<Any>(), "steps" to steps))

    @Test fun aPrefixRequiresActualPostconditionsEquivalentToTheStoredPlan() {
        val original = script(listOf(step(), step()))
        val plan = original.bind(emptyMap())
        val miss = PhonePlanResult(PlanOutcome.NOT_FOUND, 2, steps = listOf(
            PlanStepResult(1, "tap", target, packageAfter = pkg, satisfiedExpect = PlanCondition.App(pkg)),
            PlanStepResult(2, "tap")))
        val prefix = checkNotNull(PhoneSkillScriptCompiler.prepareRepairPrefix(original, plan, miss))
        assertEquals(plan.steps.take(1), prefix.single().record.script!!.bind(emptyMap()).steps)
        assertEquals(PlanOutcome.NOT_FOUND, miss.outcome)
        assertEquals(2, miss.steps.size)
        assertNull(PhoneSkillScriptCompiler.prepareRepairPrefix(original, plan,
            miss.copy(steps = listOf(miss.steps.first().copy(satisfiedExpect = null), miss.steps.last()))))
        val noPostcondition = script(listOf(step() - "expect", step()))
        assertNull(PhoneSkillScriptCompiler.prepareRepairPrefix(noPostcondition, noPostcondition.bind(emptyMap()), miss))
        val overflow = script(revision = Int.MAX_VALUE)
        assertNull(PhoneSkillScriptCompiler.prepareRepairPrefix(overflow, overflow.bind(emptyMap()),
            PhonePlanResult(PlanOutcome.NOT_FOUND, 1, steps = listOf(PlanStepResult(1, "tap")))))
    }

    @Test fun recoveryRejectsNewInputsAnotherScreenAnotherAppAndAnUnsuccessfulRun() {
        for (boundary in listOf("ordinary", "input", "screen", "app", "failed")) {
            val scope = Scope()
            val actions = List(3) { index -> if (boundary == "input" && index == 0)
                PlanAction.Type("private task input", target) else PlanAction.Tap(target) }
            scope.recovery(actions, screen = if (boundary == "screen") PhoneScreen.BACKGROUND else PhoneScreen.MAIN,
                app = if (boundary == "app") "another.app" else pkg,
                outcome = if (boundary == "failed") PlanOutcome.EXPECT_FAILED else PlanOutcome.DONE)
            val drained = scope.drain()
            assertTrue(drained.trace.canLearn)
            assertTrue(drained.planCoverageComplete)
            if (boundary == "ordinary") {
                val repair = checkNotNull(drained.repair)
                assertEquals(2, checkNotNull(PhoneSkillScriptCompiler.compileRepair(
                    drained.trace, repair.original, repair.plans, emptyList())).revision)
            } else assertNull(boundary, drained.repair)
        }
    }

    @Test fun originalAndRecoveryReceiptsCannotEachSpendTheWholeStepAllowance() {
        for (count in listOf(29, 30)) {
            val scope = Scope()
            scope.recovery(List(count) { PlanAction.Tap(target) })
            val drained = scope.drain()
            assertTrue(drained.trace.canLearn)
            assertTrue(drained.planCoverageComplete)
            // Original template (1), ordinary receipts (1 + count), repair receipts (count).
            if (count == 29) assertNotNull(drained.repair) else assertNull(drained.repair)
        }
    }

    @Test fun accountingConfirmationIsReadAfterDrainAndRetirementNeverConfirmsIt() {
        val scope = Scope(confirm = false)
        scope.recovery(List(3) { PlanAction.Tap(target) })
        val repair = checkNotNull(scope.drain().repair)
        assertFalse(repair.use.accountingConfirmed)
        scope.runs.confirmScriptAccounting(scope.use, true)
        assertTrue(repair.use.accountingConfirmed)
        val retired = Scope(confirm = false)
        retired.recovery(List(3) { PlanAction.Tap(target) })
        val old = checkNotNull(retired.drain().repair)
        retired.runs.retire()
        retired.runs.confirmScriptAccounting(retired.use, true)
        assertFalse(old.use.accountingConfirmed)
    }

    @Test fun aReplacementRequiresAnUnambiguousOriginalTargetAndRegion() {
        val missingEvidence = mapOf(
            "label" to target.copy(text = null),
            "role" to target.copy(role = null),
            "region" to target.copy(within = null),
            "target-index" to target.copy(index = 1),
            "region-index" to target.copy(within = region.copy(index = 1)),
            "region-anchor" to target.copy(within = PlanSelector.Literal(role = "list")),
            "outer-region-anchor" to target.copy(within = region.copy(within = PlanSelector.Literal(role = "group"))))
        for ((boundary, on) in missingEvidence) {
            val scope = Scope(originalTarget = on)
            scope.recovery(List(3) { PlanAction.Tap(on) })
            val drained = scope.drain()
            assertTrue(boundary, drained.trace.canLearn)
            assertTrue(boundary, drained.planCoverageComplete)
            assertNull(boundary, drained.repair)
        }
        val described = target.copy(text = null, desc = "Continue")
        val scope = Scope(originalTarget = described)
        scope.recovery(List(3) { PlanAction.Tap(described) })
        val drained = scope.drain()
        val repair = checkNotNull(drained.repair)
        assertEquals(2, checkNotNull(PhoneSkillScriptCompiler.compileRepair(
            drained.trace, repair.original, repair.plans, emptyList())).revision)
    }

    @Test fun aReplacementKeepsEveryDeclaredLocatorAndObservedPostcondition() {
        val declared = target.copy(desc = "Advance")
        for (boundary in listOf("text", "desc", "view-id", "role", "region", "target-index", "region-index",
                               "added-outer-index", "added-outer-anchor", "expect", "apps")) {
            val actual = when (boundary) {
                "text" -> declared.copy(text = "Help")
                "desc" -> declared.copy(desc = "Other action")
                "view-id" -> declared.copy(viewId = "example:id/other")
                "role" -> declared.copy(role = "link")
                "region" -> declared.copy(within = region.copy(viewId = "example:id/secondary"))
                "target-index" -> declared.copy(index = 1)
                "region-index" -> declared.copy(within = region.copy(index = 1))
                "added-outer-index" -> declared.copy(within = region.copy(within =
                    PlanSelector.Literal(text = "Group", viewId = "example:id/group", role = "item", index = 1)))
                "added-outer-anchor" -> declared.copy(within = region.copy(within = PlanSelector.Literal(role = "item")))
                else -> declared
            }
            val scope = Scope(originalTarget = declared, apps = if (boundary == "apps") listOf(pkg, "another.app") else listOf(pkg))
            scope.recovery(List(3) { PlanAction.Tap(actual) }, expect = if (boundary == "expect")
                PlanCondition.Exists(PlanSelector.Literal(text = "Done")) else PlanCondition.App(pkg))
            val drained = scope.drain()
            assertTrue(boundary, drained.trace.canLearn)
            assertTrue(boundary, drained.planCoverageComplete)
            assertNull(boundary, drained.repair)
        }
    }

    @Test fun aSuccessfulRecoveryWithoutDispatchRegionEvidenceDoesNotRepair() {
        val scope = Scope()
        scope.recovery(List(3) { PlanAction.Tap(target) }, regionEvidence = false)
        val drained = scope.drain()
        assertTrue(drained.trace.canLearn)
        assertTrue(drained.planCoverageComplete)
        assertNull(drained.repair)
    }

    private inner class Scope(confirm: Boolean = true, private val originalTarget: PlanSelector.Literal = target,
                              apps: List<String> = listOf(pkg)) {
        private val trace = PhoneTaskTrace()
        val runs = PhoneSkillRuns(trace)
        private val owner = PhoneTasks.Owner(7, 1, true)
        private val key = PhoneSkillRuns.Key("chat", "repair")
        private val epoch = runs.start(owner, key.session, key.run)!!
        private val original = script(listOf(step(originalTarget)))
        val use = runs.beginScript(owner, PhoneSkillReadStamp("phone-navigation", "approved"))!!
        init {
            val plan = original.bind(emptyMap())
            val miss = PhonePlanResult(PlanOutcome.NOT_FOUND, 1, steps = listOf(PlanStepResult(1, "tap")))
            runs.finishScript(use)
            runs.prepareRepair(use, original, apps, plan, miss)
            runs.recordPlan(owner, plan, miss, 0, 0)
            runs.confirmScriptAccounting(use, confirm)
        }
        fun recovery(actions: List<PlanAction>, screen: PhoneScreen = PhoneScreen.MAIN, app: String = pkg,
                     outcome: PlanOutcome = PlanOutcome.DONE, expect: PlanCondition = PlanCondition.App(app),
                     regionEvidence: Boolean = true) {
            val start = trace.snapshot(owner)!!.steps.size
            val plan = PhonePlan(actions.map { PlanStep(it, expect) }, screen)
            val results = actions.mapIndexed { index, action ->
                val id = if (screen == PhoneScreen.MAIN) "s1" else "b1"
                val dispatch = when (action) {
                    is PlanAction.Type -> PhoneAction.Type(id, 1, action.text, action.submit)
                    is PlanAction.Tap -> PhoneAction.Tap(id, 1, action.long)
                    else -> error("Unsupported fixture action")
                }
                trace.finish(trace.beginAction(owner, dispatch, null, app), true, false, true)
                val resolved = when (action) {
                    is PlanAction.Type -> action.on
                    is PlanAction.Tap -> action.on
                    else -> error("Unsupported fixture action")
                } as PlanSelector.Literal
                PlanStepResult(index + 1, action.name, resolved, packageAfter = app, satisfiedExpect = expect,
                    repairRegionAtDispatch = (originalTarget.within as? PlanSelector.Literal).takeIf {
                        regionEvidence && action is PlanAction.Tap })
            }
            runs.recordPlan(owner, plan, PhonePlanResult(outcome,
                if (outcome == PlanOutcome.DONE) null else actions.size, steps = results), start, start + actions.size)
        }
        fun drain(): PhoneSkillRuns.Drained {
            check(runs.complete(owner, epoch, "completed"))
            return checkNotNull(runs.awaitFinish(key, epoch))
        }
    }
}
