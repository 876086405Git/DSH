package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillPlanDraftTest {
    @get:Rule val folder = TemporaryFolder()
    private val trace = PhoneTaskTrace()
    private val runs = PhoneSkillRuns(trace)
    private val key = PhoneSkillRuns.Key("chat", "turn")
    private val owner = PhoneTasks.Owner(7, 1, true)
    private val app = "example.notes"
    private val input = PlanSelector.Literal(viewId = "example:id/query", role = "input")
    private val next = PlanSelector.Literal(text = "Next", role = "button")
    private val document = PhoneSkillDocument("phone-notes", "Notes", "Read notes", "When checking notes",
        listOf(app), PhoneSkillDocument.englishHeadings.mapValues { "Check the app." }, true)
    private val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {})

    private fun store(): PhoneSkillStore {
        val root = File(folder.root, "rootfs")
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, File(folder.root, "native"), PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
    }
    private fun start() = runs.start(owner, key.session, key.run)!!
    private fun cursor() = trace.snapshot(owner)!!.steps.size
    private fun physical(action: PlanAction) {
        val call = when (action) {
            is PlanAction.Type -> PhoneAction.Type("s1", 1, action.text, action.submit)
            is PlanAction.Tap -> PhoneAction.Tap("s1", 1, action.long)
            PlanAction.Read -> return
            else -> error("Unsupported fixture action")
        }
        trace.finish(trace.beginAction(owner, call, null, app), true, false, true)
    }
    private fun execute(actions: List<PlanAction>, outcome: PlanOutcome = PlanOutcome.DONE,
                        record: Boolean = true, recordOwner: PhoneTasks.Owner = owner,
                        range: Pair<Int?, Int?>? = null): Pair<PhonePlan, PhonePlanResult> {
        val start = cursor()
        val plan = PhonePlan(actions.map { PlanStep(it, PlanCondition.App(app)) })
        val receipts = actions.mapIndexed { index, action ->
            physical(action)
            val resolved = when (action) {
                is PlanAction.Type -> action.on as? PlanSelector.Literal
                is PlanAction.Tap -> action.on as? PlanSelector.Literal
                else -> null
            }
            PlanStepResult(index + 1, action.name, resolved, if (action is PlanAction.Type) "text_1" else null,
                output = "private-page-output", packageAfter = app, satisfiedExpect = PlanCondition.App(app))
        }
        val result = PhonePlanResult(outcome, if (outcome == PlanOutcome.DONE) null else actions.size,
            candidates = listOf(PlanCandidate(1, "private-page-candidate", "text")), screen = "private-page-body",
            steps = receipts, message = "private-page-message")
        if (record) runs.recordPlan(recordOwner, plan, result, range?.first ?: start, range?.second ?: cursor())
        return plan to result
    }
    private fun drain(epoch: Long, completion: String = "completed"): PhoneSkillRuns.Drained {
        assertTrue(runs.complete(owner, epoch, completion))
        return runs.awaitFinish(key, epoch)!!
    }
    private fun draft(store: PhoneSkillStore, epoch: Long, drained: PhoneSkillRuns.Drained,
                      service: PhoneSkillService = this.service): PhoneSkillPending? {
        val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), store, epoch, drained)
        val ticket = reply["ticket"] ?: return null
        val response = document.render("trial", "learned", null)
            .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
        service.engine(mapOf("op" to "offer", "ticket" to ticket, "response" to response), store, epoch, null)
        return store.list().drafts.single()
    }
    private fun retained(drained: PhoneSkillRuns.Drained) = Json.write(drained.plans.map {
        mapOf("result" to it.result.toJson(), "script" to it.script?.toMap(), "reason" to it.rejection?.name)
    })

    @Test fun twoRealRunsReachTheExistingDraftStoreWithoutRetainingInputsOrPageBodies() {
        val store = store()
        val epoch = start()
        execute(listOf(PlanAction.Type("first-private-input", input), PlanAction.Tap(next)))
        execute(listOf(PlanAction.Type("second-private-input", input)))
        val drained = drain(epoch)
        assertTrue(drained.planCoverageComplete)
        assertTrue(drained.trace.canDraft)
        assertEquals(2, drained.plans.size)
        val retained = retained(drained)
        for (value in listOf("first-private-input", "second-private-input", "private-page-")) assertFalse(retained.contains(value))
        for (record in drained.plans) {
            assertNull(record.result.screen); assertNull(record.result.message); assertTrue(record.result.candidates.isEmpty())
            assertTrue(record.result.steps.all { it.output == null && it.resolved == null && it.satisfiedExpect == null })
        }
        val pending = draft(store, epoch, drained)!!
        val script = PhoneSkillScript.parse(pending.script!!)
        assertEquals(3, script.steps.size)
        assertEquals(listOf("run_1_input_1", "run_2_input_1"), script.parameters.map { it.name })
        val bound = script.bind(mapOf("run_1_input_1" to "first", "run_2_input_1" to "second"))
        assertEquals(listOf("first", "second"), bound.steps.mapNotNull { (it.action as? PlanAction.Type)?.text })
        assertNotNull(store.list().drafts.single().script)
    }

    @Test fun successfulRunDrainsWithoutPrivateLocalActionReceipts() {
        val epoch = start()
        val (plan, result) = execute(List(3) { PlanAction.Tap(next) }, record = false)
        val local = LocalActionResult("Close private_customer_4821", PlanOutcome.DONE, true,
            PlanSelector.Literal(viewId = "example:id/private_customer_4821", role = "button"), app, cursor())
        physical(PlanAction.Tap(local.resolved!!))
        val native = result.copy(steps = result.steps.dropLast(1) + result.steps.last().copy(localActions = listOf(local)))
        runs.recordPlan(owner, plan, native, 0, cursor())
        val drained = drain(epoch)
        assertTrue(drained.planCoverageComplete)
        assertEquals(4, drained.trace.steps.size)
        val record = drained.plans.single()
        assertNull(record.rejection)
        assertTrue(record.result.steps.all { it.localActions.isEmpty() })
        val bound = record.script!!.bind(emptyMap())
        assertEquals(3, bound.steps.size)
        assertTrue(bound.steps.all { !it.optional && it.expect == PlanCondition.App(app) })
        assertSame(local, native.steps.last().localActions.single())
        assertEquals("example:id/private_customer_4821", native.steps.last().localActions.single().resolved!!.viewId)
    }

    @Test fun stoppedRunDrainsWithoutPrivateLocalActionReceipts() {
        val epoch = start()
        val (plan, result) = execute(List(3) { PlanAction.Tap(next) }, outcome = PlanOutcome.STOPPED, record = false)
        val local = LocalActionResult("Close private_customer_4821", PlanOutcome.DONE, true,
            PlanSelector.Literal(viewId = "example:id/private_customer_4821", role = "button"), app, cursor())
        physical(PlanAction.Tap(local.resolved!!))
        val native = result.copy(steps = result.steps.dropLast(1) + result.steps.last().copy(localActions = listOf(local)))
        runs.recordPlan(owner, plan, native, 0, cursor())
        val drained = drain(epoch, "user-stop")
        assertTrue(drained.planCoverageComplete)
        assertEquals(4, drained.trace.steps.size)
        val record = drained.plans.single()
        assertEquals(PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN, record.rejection)
        assertNull(record.script)
        assertTrue(record.result.steps.all { it.localActions.isEmpty() })
        assertSame(local, native.steps.last().localActions.single())
        assertEquals(PlanOutcome.STOPPED, native.outcome)
        assertEquals("example:id/private_customer_4821", native.steps.last().localActions.single().resolved!!.viewId)
    }

    @Test fun theExistingDraftPathStoresFreshFactsOnlyForTheObservedApplications() {
        val store = store()
        val epoch = start()
        execute(listOf(PlanAction.Type("private-query", input), PlanAction.Tap(next), PlanAction.Tap(next)))
        val drained = drain(epoch)
        val queries = mutableListOf<Set<String>>()
        val actual = PhoneSkillScript.App(app, 4_294_967_297L, "ab".repeat(32))
        val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {}, {
            queries += it
            listOf(actual)
        })
        val script = PhoneSkillScript.parse(draft(store, epoch, drained, service)!!.script!!)
        assertEquals(listOf(setOf(app)), queries)
        assertEquals(listOf(actual), script.apps)
    }

    @Test fun missingAppVersionAndSignatureDoNotPreventTheExistingDraft() {
        val store = store()
        val epoch = start()
        execute(List(3) { PlanAction.Tap(next) })
        val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {}, {
            listOf(PhoneSkillScript.App(app))
        })
        val script = PhoneSkillScript.parse(draft(store, epoch, drain(epoch), service)!!.script!!)
        assertEquals(listOf(PhoneSkillScript.App(app)), script.apps)
        assertEquals(mapOf("package" to app), script.apps.single().toMap())
    }

    @Test fun ineligibleDraftsDoNotQueryCurrentApplications() {
        val store = store()
        val epoch = start()
        execute(listOf(PlanAction.Read))
        val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {}, {
            error("No learning-eligible task")
        })
        assertNull(draft(store, epoch, drain(epoch), service))
    }

    @Test fun anEarlierInputEchoIsParameterizedBeforeTheTaskDrains() {
        val store = store()
        val epoch = start()
        val value = "private-query-417"
        execute(listOf(PlanAction.Type(value, input)))
        execute(listOf(PlanAction.Tap(PlanSelector.Literal(text = value, role = "button")), PlanAction.Tap(next)))
        val drained = drain(epoch)
        assertFalse(retained(drained).contains(value))
        val script = PhoneSkillScript.parse(draft(store, epoch, drained)!!.script!!)
        val bound = script.bind(mapOf(script.parameters.single().name to "replacement"))
        assertEquals("replacement", ((bound.steps[1].action as PlanAction.Tap).on as PlanSelector.Literal).text)
    }

    @Test fun anUnrecordedSingleBeforeBetweenOrAfterRunsCannotBecomeAnExecutableWholeTask() {
        for (singleAt in 0..2) {
            val epoch = start()
            if (singleAt == 0) physical(PlanAction.Tap(next))
            execute(listOf(PlanAction.Tap(next)))
            if (singleAt == 1) physical(PlanAction.Tap(next))
            execute(listOf(PlanAction.Tap(next)))
            if (singleAt == 2) physical(PlanAction.Tap(next))
            val drained = drain(epoch)
            assertTrue(drained.trace.canDraft)
            assertFalse("single at $singleAt", drained.planCoverageComplete)
            val store = store()
            val pending = draft(store, epoch, drained)!!
            assertNull(pending.script)
            store.discard(pending.id)
        }
    }

    @Test fun aFailedRunCannotBeLearnedFromSuccessfulPhysicalReceiptsAlone() {
        val epoch = start()
        execute(listOf(PlanAction.Tap(next), PlanAction.Tap(next)))
        execute(listOf(PlanAction.Tap(next)), outcome = PlanOutcome.EXPECT_FAILED)
        val drained = drain(epoch)
        assertTrue(drained.trace.canDraft)
        assertTrue(drained.planCoverageComplete)
        assertTrue(drained.plans.all { it.script == null && it.rejection != null })
        assertNull(draft(store(), epoch, drained)!!.script)
    }

    @Test fun aContinuedHandoffMakesAnOtherwiseCoveredPlanTextOnly() {
        val epoch = start()
        execute(List(3) { PlanAction.Tap(next) })
        trace.handoffRequested(owner)
        trace.handoffContinued(owner)
        val drained = drain(epoch)
        assertTrue(drained.planCoverageComplete)
        assertFalse(drained.trace.canDraft)
        assertEquals("void", drained.outcome)
        assertNull(requireNotNull(draft(store(), epoch, drained)).script)
    }

    @Test fun shortPlansProduceOnlyReviewableTextEvenWhenTheScriptCompilerCouldHandleThem() {
        val textOnly = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {}, {
            error("Text-only drafts must not query app metadata for replay")
        })
        for (count in 1..2) {
            val epoch = start()
            execute(List(count) { PlanAction.Tap(next) })
            val drained = drain(epoch)
            assertTrue(drained.trace.canDraft)
            assertFalse(drained.trace.canLearn)
            assertTrue(drained.planCoverageComplete)
            assertTrue(PhoneSkillScriptCompiler.compilePrepared(drained.trace, drained.plans) is
                PhoneSkillScriptCompiler.Result.Ready)
            val store = store()
            val pending = requireNotNull(draft(store, epoch, drained, textOnly))
            assertNull(pending.script)
            assertTrue(store.list().skills.isEmpty())
            store.discard(pending.id)
        }
    }

    @Test fun foreignOwnerAndLifecycleResultsDoNotFillTheActualTasksCoverage() {
        for (other in listOf(PhoneTasks.Owner(8, owner.lifecycle, true), PhoneTasks.Owner(owner.taskId, 2, true))) {
            val epoch = start()
            execute(List(3) { PlanAction.Tap(next) }, recordOwner = other)
            val drained = drain(epoch)
            assertTrue(drained.plans.isEmpty())
            assertFalse(drained.planCoverageComplete)
        }
    }

    @Test fun aLateResultCannotMutateTheDrainedOrReplacementTask() {
        val epoch = start()
        val (plan, result) = execute(List(3) { PlanAction.Tap(next) })
        assertTrue(runs.complete(owner, epoch, "completed"))
        runs.recordPlan(owner, plan, result, 0, 3)
        val drained = runs.awaitFinish(key, epoch)!!
        assertEquals(1, drained.plans.size)
        val replacement = PhoneTasks.Owner(owner.taskId, 2, true)
        val nextEpoch = runs.start(replacement, key.session, key.run)!!
        runs.recordPlan(owner, plan, result, 0, 3)
        assertTrue(runs.complete(replacement, nextEpoch, "completed"))
        assertTrue(runs.awaitFinish(key, nextEpoch)!!.plans.isEmpty())
    }

    @Test fun retirementDropsOldResultsBeforeAReusedSessionKeyCanReceiveThem() {
        start()
        val (plan, result) = execute(List(3) { PlanAction.Tap(next) })
        runs.retire()
        val replacement = PhoneTasks.Owner(9, owner.lifecycle, true)
        val epoch = runs.start(replacement, key.session, key.run)!!
        runs.recordPlan(owner, plan, result, 0, 3)
        assertTrue(runs.complete(replacement, epoch, "completed"))
        val drained = runs.awaitFinish(key, epoch)!!
        assertTrue(drained.plans.isEmpty())
        assertFalse(drained.planCoverageComplete)
    }

    @Test fun drainCannotApproveAZeroWidthRunWhoseProjectionHasNotFinished() {
        val epoch = start()
        execute(List(3) { PlanAction.Tap(next) })
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val delayed = PhonePlan(object : AbstractList<PlanStep>() {
            override val size = 1
            override fun get(index: Int): PlanStep {
                entered.countDown()
                release.await()
                return PlanStep(PlanAction.Read, PlanCondition.App(app))
            }
        })
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, "read",
            packageAfter = app, satisfiedExpect = PlanCondition.App(app))))
        val future = CompletableFuture.runAsync { runs.recordPlan(owner, delayed, result, 3, 3) }
        val drained = try {
            assertTrue(entered.await(2, TimeUnit.SECONDS))
            val drained = drain(epoch)
            assertTrue(drained.trace.canDraft)
            assertEquals(1, drained.plans.size)
            assertFalse(drained.planCoverageComplete)
            drained
        } finally { release.countDown(); future.get(2, TimeUnit.SECONDS) }
        assertNull(draft(store(), epoch, drained)!!.script)
    }

    @Test fun aProjectionExceptionCannotLeaveTheEarlierSuccessfulPrefixExecutable() {
        val epoch = start()
        execute(List(3) { PlanAction.Tap(next) })
        val failed = PhonePlan(object : AbstractList<PlanStep>() {
            override val size = 1
            override fun get(index: Int): PlanStep = error("projection failed")
        })
        val result = PhonePlanResult(PlanOutcome.DONE, steps = listOf(PlanStepResult(1, "read")))
        try {
            runs.recordPlan(owner, failed, result, 3, 3)
            fail("Projection should fail")
        } catch (_: IllegalStateException) { }
        val drained = drain(epoch)
        assertTrue(drained.trace.canDraft)
        assertFalse(drained.planCoverageComplete)
        assertNull(draft(store(), epoch, drained)!!.script)
    }

    @Test fun overlappingAndMissingTraceCursorsNeverAuthorizeAnExecutableTemplate() {
        for (bad in listOf(0 to 2, 1 to 4, -1 to 3)) {
            val epoch = start()
            execute(listOf(PlanAction.Tap(next)))
            execute(listOf(PlanAction.Tap(next), PlanAction.Tap(next)), range = bad)
            assertFalse(drain(epoch).planCoverageComplete)
        }
        val epoch = start()
        val (plan, result) = execute(List(3) { PlanAction.Tap(next) }, record = false)
        runs.recordPlan(owner, plan, result, null, 3)
        assertFalse(drain(epoch).planCoverageComplete)
    }

    @Test fun readOnlyRunsHaveZeroWidthCoverageWithoutHidingPhysicalCalls() {
        val epoch = start()
        execute(listOf(PlanAction.Read))
        execute(List(3) { PlanAction.Tap(next) })
        execute(listOf(PlanAction.Read))
        val drained = drain(epoch)
        assertTrue(drained.planCoverageComplete)
        assertEquals(3, drained.plans.size)
        assertEquals(5, PhoneSkillScript.parse(draft(store(), epoch, drained)!!.script!!).steps.size)
    }
}
