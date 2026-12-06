package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanStepResult
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillServiceTest {
    @get:Rule val folder = TemporaryFolder()
    private val trace = PhoneTaskTrace()
    private val runs = PhoneSkillRuns(trace)
    private val key = PhoneSkillRuns.Key("chat", "turn")
    private val owner = PhoneTasks.Owner(7, 1, true)
    private val traceApp = "example.notes"
    private val document = PhoneSkillDocument("phone-notes", "Notes", "Read notes", "When checking notes",
        listOf(traceApp), PhoneSkillDocument.englishHeadings.mapValues { "Check the app." }, true)
    private var learn = true
    private val events = mutableListOf<Map<String, Any?>>()
    private val service = PhoneSkillService(runs, { learn }, { learn = it }, { true }, { "Draft a procedure" }, events::add)
    private fun store(): PhoneSkillStore {
        val root = File(folder.root, "rootfs")
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, File(folder.root, "native"), PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
    }

    private fun action(app: String) {
        val ticket = trace.beginAction(owner, PhoneAction.Tap("s1", 1), null, app)
        trace.finish(ticket, true, false, true)
    }

    private fun start() = runs.start(owner, key.session, key.run)!!
    private fun finish(epoch: Long, completion: String = "completed"): PhoneSkillRuns.Drained {
        assertTrue(runs.complete(owner, epoch, completion))
        return runs.awaitFinish(key, epoch)!!
    }
    private fun install(store: PhoneSkillStore): PhoneSkillSaved =
        store.accept(store.putDraft(document, PhoneSkillOrigin(key.session, owner.taskId)).id)
    private fun follow(s: PhoneSkillStore, vararg skills: PhoneSkillSaved) =
        service.engine(mapOf("op" to "read", "runLifecycle" to 1L, "sessionId" to key.session, "runId" to key.run,
            "reads" to skills.map { mapOf("name" to it.document.name, "fingerprint" to it.readFingerprint) }), s, runs.epoch(), null)

    private fun assertSkipped(reason: String, reply: Map<String, Any?>) =
        assertEquals(mapOf("draftSkipped" to reason), reply)

    @Test fun earlierReadThenMatchingActionPromotesExactlyOnceEvenWithLearningOff() {
        val s = store()
        val skill = install(s)
        service.ui("skills.setLearn", mapOf("on" to false), s)
        follow(s, skill)
        val epoch = start()
        action(traceApp)
        val drained = finish(epoch)
        assertSkipped("followed", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained))
        val active = s.get(document.name)
        assertEquals("active", active.status.state)
        assertNotEquals(skill.fingerprint, active.fingerprint)
        assertEquals(skill.readFingerprint, active.readFingerprint)
        assertEquals("promoted", events.single()["change"])
        assertEquals(PhoneSkillOrigin(key.session, owner.taskId).toMap(), events.single()["from"])
        assertNull(runs.awaitFinish(key, epoch))
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun suspensionAfterTheCatalogKeepsAnUnrelatedUseInTheSameReadBatch() {
        val s = store()
        val notes = install(s)
        val browser = s.accept(s.putDraft(document.copy(name = "phone-browser", apps = listOf("example.browser")),
            PhoneSkillOrigin(key.session, owner.taskId)).id)
        service.ui("skills.setEnabled", mapOf("name" to browser.document.name, "on" to false), s)
        repeat(2) { follow(s, browser, notes) }
        val epoch = start()
        repeat(3) { action(traceApp) }
        assertSkipped("followed", service.engine(mapOf("op" to "finish", "draft" to true,
            "observationComplete" to true), s, epoch, finish(epoch)))
        assertEquals(1L, s.get(notes.document.name).status.uses)
        assertEquals("promoted", events.single()["change"])
        assertEquals(0L, s.get(browser.document.name).status.uses)
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun aSuspendedReadCannotExplainSharedActionsOrStartANewDraft() {
        val s = store()
        val notes = install(s)
        val other = s.accept(s.putDraft(document.copy(name = "phone-other"), PhoneSkillOrigin(key.session, owner.taskId)).id)
        for (app in listOf(traceApp, "example.unrelated")) {
            s.setEnabled(other.document.name, false)
            follow(s, notes, other)
            // Enabling it again cannot retroactively approve the earlier read.
            s.setEnabled(other.document.name, true)
            val epoch = start()
            repeat(3) { action(app) }
            assertSkipped("observationIncomplete", service.engine(mapOf("op" to "finish", "draft" to true,
                "observationComplete" to true), s, epoch, finish(epoch)))
        }
        assertEquals(0L, s.get(notes.document.name).status.uses)
        assertEquals(0L, s.get(other.document.name).status.uses)
        assertTrue(events.isEmpty())
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun aLaterSuspensionDoesNotEraseAnUnrelatedReceiptFromAnEarlierStep() {
        val s = store()
        val notes = install(s)
        val other = s.accept(s.putDraft(document.copy(name = "phone-other", apps = listOf("example.other")),
            PhoneSkillOrigin(key.session, owner.taskId)).id)
        follow(s, notes)
        val epoch = start()
        action(traceApp)
        s.setEnabled(other.document.name, false)
        // The host already reported notes. Only the newly observed body is sent on this step.
        follow(s, other)
        action(traceApp)
        assertSkipped("followed", service.engine(mapOf("op" to "finish", "draft" to true,
            "observationComplete" to true), s, epoch, finish(epoch)))
        assertEquals(1L, s.get(notes.document.name).status.uses)
        assertEquals(0L, s.get(other.document.name).status.uses)
        assertEquals("promoted", events.single()["change"])
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun anEntirelySuspendedReadCannotEarnCreditOrProposeADraft() {
        val s = store()
        val notes = install(s)
        s.setEnabled(notes.document.name, false)
        for (app in listOf(traceApp, "example.unrelated")) {
            follow(s, notes)
            val epoch = start()
            repeat(3) { action(app) }
            assertSkipped("observationIncomplete", service.engine(mapOf("op" to "finish", "draft" to true,
                "observationComplete" to true), s, epoch, finish(epoch)))
        }
        assertEquals(0L, s.get(notes.document.name).status.uses)
        assertTrue(events.isEmpty())
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun revalidatedReadsUseOnlyTheActionsInTheirEnabledInterval() {
        val s = store()
        val notes = install(s)
        fun exercise(before: String, after: String, expected: Long) {
            s.setEnabled(notes.document.name, false)
            assertEquals(mapOf("suspended" to listOf(notes.document.name)), follow(s, notes))
            val epoch = start()
            action(before)
            s.setEnabled(notes.document.name, true)
            assertTrue(follow(s, notes).isEmpty())
            action(after)
            val uses = s.get(notes.document.name).status.uses
            val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true),
                s, epoch, finish(epoch))
            assertSkipped(if (expected == 0L) "observationIncomplete" else "followed", reply)
            assertEquals(uses + expected, s.get(notes.document.name).status.uses)
            assertTrue(s.list().drafts.isEmpty())
        }
        exercise("example.other", traceApp, 1)
        exercise(traceApp, "example.other", 0)
        exercise(traceApp, traceApp, 1)
    }

    @Test fun anEditedOrDeletedBodyStillRefusesTheWholeBatch() {
        val s = store()
        val notes = install(s)
        s.setEnabled(notes.document.name, false)
        val active = s.accept(s.putDraft(document.copy(name = "phone-active"), PhoneSkillOrigin(key.session, owner.taskId)).id)
        s.save(notes.document.name, display = "Edited")
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) { follow(s, active, notes) }.code)
        s.delete(notes.document.name)
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) { follow(s, active, notes) }.code)
        val epoch = start()
        action(traceApp)
        assertNull(finish(epoch).followed)
    }

    @Test fun incompleteReadObservationNeitherScoresNorDrafts() {
        val s = store()
        val skill = install(s)
        follow(s, skill)
        val epoch = start()
        repeat(3) { action(traceApp) }
        val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to false),
            s, epoch, finish(epoch))
        assertSkipped("observationIncomplete", reply)
        assertEquals(0L, s.get(document.name).status.uses)
        assertTrue(s.list().drafts.isEmpty())
        assertTrue(events.isEmpty())
    }

    @Test fun aCompleteObservationWithoutANativeRunReportsNoRun() {
        val s = store()
        assertSkipped("noRun", service.engine(mapOf("op" to "finish", "draft" to true,
            "observationComplete" to true), s, runs.epoch(), null))
        assertTrue(s.list().drafts.isEmpty())
        assertTrue(events.isEmpty())
    }

    @Test fun traceGapsKeepTheirSpecificFinishReasonBeforeTheVoidOutcome() {
        val s = store()
        fun check(reason: String, causeGap: () -> Unit) {
            val epoch = start()
            repeat(3) { action(traceApp) }
            causeGap()
            val drained = finish(epoch)
            assertEquals("void", drained.outcome)
            assertEquals(reason, drained.trace.gap?.name)
            assertSkipped("gap:$reason", service.engine(mapOf("op" to "finish", "draft" to true,
                "observationComplete" to true), s, epoch, drained))
            assertTrue(s.list().drafts.isEmpty())
            assertTrue(events.isEmpty())
        }
        check("UNSUPPORTED_EFFECT") { trace.markIncomplete(owner) }
        check("SECRET_TARGET") {
            val field = TargetInfo("s1", 1, "输入框", "", traceApp, null,
                isPassword = true, isSecretField = false, isEditable = true)
            trace.beginAction(owner, PhoneAction.Tap("s1", 1), field)
        }
        check("LIMIT") {
            val oversized = TargetInfo("s1", 1, "按钮", "x".repeat(257), traceApp, null, false, false, false)
            trace.beginAction(owner, PhoneAction.Tap("s1", 1), oversized)
        }
        check("UNCERTAIN_RESULT") { trace.fail(trace.beginAction(owner, PhoneAction.Tap("s1", 1), null)) }
    }

    @Test fun userInterventionWithoutAmbiguousReadsOrTraceGapReportsOutcome() {
        val s = store()
        val epoch = start()
        repeat(3) { action(traceApp) }
        trace.userIntervened(owner)
        val drained = finish(epoch)
        assertEquals("void", drained.outcome)
        assertFalse(drained.replayOnly)
        assertNull(drained.followed)
        assertNull(drained.repair)
        assertFalse(drained.ambiguous)
        assertNull(drained.trace.gap)
        assertTrue(drained.trace.userIntervened)
        assertEquals(3, drained.trace.steps.count { it.receipt == PhoneTaskTrace.Receipt.RETURNED_OK })
        assertFalse(drained.trace.canLearn)
        assertSkipped("outcome", service.engine(mapOf("op" to "finish", "draft" to true,
            "observationComplete" to true), s, epoch, drained))
        assertTrue(s.list().drafts.isEmpty())
        assertTrue(s.list().skills.isEmpty())
        assertTrue(events.isEmpty())
    }

    @Test fun draftFlagLearningPreferenceAndLackOfInteractionHaveDifferentReasons() {
        val s = store()
        fun check(reason: String, draft: Boolean = true, learning: Boolean = true, interact: Boolean = true) {
            learn = learning
            val epoch = start()
            trace.finish(trace.beginOpen(owner, PhoneScreen.MAIN, traceApp), true, false, true)
            if (interact) action(traceApp)
            val drained = finish(epoch)
            assertSkipped(reason, service.engine(mapOf("op" to "finish", "draft" to draft,
                "observationComplete" to true), s, epoch, drained))
            assertTrue(s.list().drafts.isEmpty())
            assertTrue(events.isEmpty())
        }
        check("draftFlag", draft = false)
        check("learnOff", learning = false)
        check("noAction", interact = false)
    }

    @Test fun staleOrFailedLastActionsCanTeachFromEarlierProgressWithoutAReplay() {
        val s = store()
        for (stale in listOf(true, false)) {
            val epoch = start()
            repeat(3) { action(traceApp) }
            val last = trace.beginAction(owner, PhoneAction.Tap("s1", 1), null, traceApp)
            trace.finish(last, false, stale, true)
            val drained = finish(epoch)
            assertEquals("void", drained.outcome)
            val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained)
            assertTrue((reply["prompt"] as String).contains(if (stale) "\"result\":\"stale_not_dispatched\"" else "\"result\":\"error\""))
            assertNull(runs.take(reply["ticket"] as String, epoch)!!.script)
        }
    }

    @Test fun aLongRunOffersOnlyTheBoundedTextSummaryUnlessSkillUseIsUnclear() {
        val s = store()
        for (readSkill in listOf(false, true)) {
            val epoch = start()
            repeat(PhoneTaskTrace.MAX_STEPS) { action(traceApp) }
            if (readSkill) follow(s, install(s))
            action(traceApp)
            val drained = finish(epoch)
            assertEquals(PhoneTaskTrace.MAX_STEPS, drained.trace.steps.size)
            assertEquals("void", drained.outcome)
            val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained)
            if (readSkill) assertSkipped("ambiguous", reply) else {
                assertTrue((reply["prompt"] as String).contains("ACTION_LIMIT"))
                assertNull(runs.take(reply["ticket"] as String, epoch)!!.script)
            }
        }
    }

    @Test fun aRefusedConfirmationDoesNotDiscardEarlierProgressOrAuthorizeReplay() {
        val s = store()
        for (explicitDenial in listOf(false, true)) {
            val epoch = start()
            repeat(3) { action(traceApp) }
            trace.confirmationUnresolved(owner)
            if (explicitDenial) trace.userIntervened(owner)
            val drained = finish(epoch)
            assertEquals("void", drained.outcome)
            assertFalse(drained.trace.canLearn)
            val reply = service.engine(mapOf("op" to "finish", "draft" to true,
                "observationComplete" to true), s, epoch, drained)
            assertTrue((reply["prompt"] as String).contains("\"confirmation_not_granted\":true"))
            assertNull(runs.take(reply["ticket"] as String, epoch)!!.script)
        }
    }

    @Test fun openingAKnownAppThenHandingItOffCanProduceAReviewableDraft() {
        val s = store()
        val epoch = start()
        trace.finish(trace.beginOpen(owner, PhoneScreen.MAIN, traceApp), true, false, true)
        trace.handoffRequested(owner)
        trace.userIntervened(owner)
        trace.handoffContinued(owner)
        val drained = finish(epoch)
        assertEquals("void", drained.outcome)
        assertFalse(drained.trace.canDraft)
        assertFalse(drained.trace.canLearn)
        val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained)
        val prompt = reply["prompt"] as String
        assertTrue(prompt.contains("\"handoff_continued\":true"))
        assertTrue(prompt.contains("\"handoff_after_observed_actions\":1"))
        val response = document.render("trial", "learned", null).replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
        service.engine(mapOf("op" to "offer", "ticket" to reply["ticket"], "response" to response), s, epoch, null)
        assertNull(s.list().drafts.single().script)
        assertTrue(s.list().skills.isEmpty())
        assertEquals("skillDraft", events.single()["type"])
    }

    @Test fun anUnansweredHandoffCanTeachOnlyFromEarlierProgress() {
        val s = store()
        val epoch = start()
        action(traceApp)
        trace.handoffRequested(owner)
        val drained = finish(epoch)
        assertEquals("void", drained.outcome)
        val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained)
        val prompt = reply["prompt"] as String
        assertTrue(prompt.contains("\"handoff_continued\":false"))
        assertTrue(prompt.contains("\"handoff_after_observed_actions\":1"))
        assertNull(runs.take(reply["ticket"] as String, epoch)!!.script)
    }

    @Test fun explicitStopAndAbortedRunsDoNotDraftEvenAfterAnEarlierHandoff() {
        val s = store()
        for (completion in listOf("user-stop", "failed")) {
            val epoch = start()
            action(traceApp)
            trace.handoffRequested(owner)
            trace.handoffContinued(owner)
            assertSkipped("outcome", service.engine(mapOf("op" to "finish", "draft" to true,
                "observationComplete" to true), s, epoch, finish(epoch, completion)))
        }
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun aRetiredEpochStillThrowsChangedInsteadOfReturningASkip() {
        val s = store()
        val epoch = start()
        repeat(3) { action(traceApp) }
        val drained = finish(epoch)
        runs.retire()
        val error = assertThrows(PhoneSkillProblem::class.java) {
            service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained)
        }
        assertEquals("changed", error.code)
        assertTrue(s.list().drafts.isEmpty())
        assertTrue(events.isEmpty())
    }

    @Test fun aSkippedOrReleasedOfferConsumesTheTicketWithoutCreatingACard() {
        val s = store()
        for ((reason, response) in listOf("modelSkip" to "SKIP", "released" to null, "learnOff" to "SKIP")) {
            learn = true
            val epoch = start()
            repeat(3) { action(traceApp) }
            val finished = service.engine(mapOf("op" to "finish", "draft" to true,
                "observationComplete" to true), s, epoch, finish(epoch))
            val ticket = finished["ticket"] as String
            learn = reason != "learnOff"
            val args = mapOf("op" to "offer", "ticket" to ticket, "response" to response)
            assertSkipped(reason, service.engine(args, s, epoch, null))
            assertTrue(s.list().drafts.isEmpty())
            assertTrue(s.list().skills.isEmpty())
            assertTrue(events.isEmpty())
            val reused = assertThrows(PhoneSkillProblem::class.java) { service.engine(args, s, epoch, null) }
            assertEquals("changed", reused.code)
        }
    }

    @Test fun readingAfterAnActionAndOnlyOpeningTheAppDoesNotAttributeItsResult() {
        val s = store()
        val epoch = start()
        action(traceApp)
        follow(s, install(s))
        val open = trace.beginOpen(owner, PhoneScreen.MAIN, traceApp)
        trace.finish(open, true, false, true)
        action("example.other")
        assertNull(finish(epoch).followed)
    }

    @Test fun ambiguousReadsAndUserInterventionHaveSeparateEffects() {
        val epoch = start()
        val s = store()
        val other = s.accept(s.putDraft(document.copy(name = "phone-other"), PhoneSkillOrigin(key.session, owner.taskId)).id)
        follow(s, install(s), other)
        action(traceApp)
        trace.userIntervened(owner)
        val drained = finish(epoch)
        assertTrue(drained.ambiguous)
        assertNull(drained.followed)
        assertEquals("void", drained.outcome)
        assertFalse(drained.trace.canLearn)
        assertSkipped("ambiguous", service.engine(mapOf("op" to "finish", "draft" to true,
            "observationComplete" to true), store(), epoch, drained))
    }

    @Test fun finishWaitsForDrainAndRetirementReleasesOrphanedWaiters() {
        val epoch = start()
        val started = CountDownLatch(1)
        val future = CompletableFuture.supplyAsync { started.countDown(); runs.awaitFinish(key, epoch) }
        assertTrue(started.await(2, TimeUnit.SECONDS))
        assertFalse(future.isDone)
        action(traceApp)
        trace.markIncomplete(owner, PhoneTaskTrace.Gap.UNCERTAIN_RESULT)
        runs.complete(owner, epoch, "completed")
        assertEquals("void", future.get(2, TimeUnit.SECONDS)!!.outcome)

        start()
        val entries = PhoneSkillRuns::class.java.getDeclaredField("runs").apply { isAccessible = true }
            .get(runs) as Map<*, *>
        val run = checkNotNull(entries[key])
        val entered = CountDownLatch(1)
        val drained = object : CompletableFuture<PhoneSkillRuns.Drained?>() {
            override fun get(): PhoneSkillRuns.Drained? {
                // awaitFinish has claimed this Run before selecting its waiting object.
                entered.countDown()
                return super.get()
            }
        }
        run.javaClass.getDeclaredField("drained").apply { isAccessible = true }.set(run, drained)
        val retired = CompletableFuture.supplyAsync { runs.awaitFinish(key, epoch) }
        try {
            assertTrue(entered.await(2, TimeUnit.SECONDS))
            assertTrue(run.javaClass.getDeclaredField("claimed").apply { isAccessible = true }.getBoolean(run))
            assertFalse(drained.isDone)
            assertFalse(retired.isDone)
            runs.retire()
            assertNull(retired.get(2, TimeUnit.SECONDS))
            val stale = assertThrows(PhoneSkillProblem::class.java) { runs.awaitFinish(key, epoch) }
            assertEquals("changed", stale.code)
        } finally {
            drained.complete(null)
            retired.get(2, TimeUnit.SECONDS)
        }
    }

    @Test fun threeActionsProduceOneSingleUseDraftTicketAndAnEditableCard() {
        val s = store()
        val epoch = start()
        repeat(3) { action(traceApp) }
        val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, finish(epoch))
        val ticket = reply["ticket"] as String
        assertFalse(reply.containsKey("draftSkipped"))
        assertTrue((reply["prompt"] as String).contains(traceApp))
        val response = document.render("trial", "learned", null).replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
        service.engine(mapOf("op" to "offer", "ticket" to ticket, "response" to response), s, epoch, null)
        val draft = s.list().drafts.single()
        assertEquals("skillDraft", events.single()["type"])
        assertTrue(s.list().skills.isEmpty())
        assertEquals(document.name, service.ui("skills.accept", mapOf("draftId" to draft.id), s)["name"])
        try {
            service.engine(mapOf("op" to "offer", "ticket" to ticket, "response" to response), s, epoch, null)
            fail("Ticket used twice")
        } catch (e: PhoneSkillProblem) { assertEquals("changed", e.code) }
    }

    @Test fun updateReferencesKeepPendingDraftsFirstThenEnabledSavedSkills() {
        val s = store()
        val from = PhoneSkillOrigin(key.session, owner.taskId)
        val notes = install(s)
        val calendar = s.accept(s.putDraft(document.copy(name = "phone-calendar"), from).id)
        val paused = s.accept(s.putDraft(document.copy(name = "phone-paused"), from).id)
        s.setEnabled(paused.document.name, false)
        val fresh = s.putDraft(document.copy(name = "phone-memo"), from)
        val update = s.putDraft(document.copy(display = "Updated notes"), from, notes.targetSnapshot())

        val epoch = start()
        repeat(3) { action(traceApp) }
        val result = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true),
            s, epoch, finish(epoch))
        val request = runs.take(result["ticket"] as String, epoch)!!.request
        fun target(ref: String): PhoneSkillBase? {
            val response = document.copy(name = "phone-update").render("trial", "learned", null)
                .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "updates: $ref\n")
            return request.parse(response)!!.target
        }
        assertEquals(update.targetSnapshot(), target("S1"))
        assertEquals(fresh.targetSnapshot(), target("S2"))
        assertEquals(calendar.targetSnapshot(), target("S3"))
        assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) { target("S4") }.code)
    }

    private fun installScript(s: PhoneSkillStore, revision: Int = 1, target: PhoneSkillBase? = null): PhoneSkillSaved {
        val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to revision,
            "parameters" to emptyList<Any>(), "apps" to listOf(mapOf("package" to traceApp)),
            "steps" to listOf(mapOf("do" to "tap", "on" to mapOf("text" to "Read"),
                "expect" to mapOf("app" to traceApp)))))
        return s.accept(s.putDraft(document, PhoneSkillOrigin(key.session, owner.taskId), target,
            script = script.toMap()).id)
    }

    private fun scriptedAction(s: PhoneSkillStore, saved: PhoneSkillSaved): PhoneSkillScriptReplay.Reply.Finished {
        val ready = PhoneSkillScriptReplay(s).prepare(saved.document.name, emptyMap<String, String>()) as
            PhoneSkillScriptReplay.Preparation.Ready
        val use = runs.beginScript(owner, ready.readStamp)
        action(traceApp)
        runs.finishScript(use)
        runs.finishScript(use)
        return ready.settle(PhonePlanResult(PlanOutcome.DONE))
    }

    @Test fun anExactReadCoveredByScriptIsScoredOnceAndDoesNotCreateAnotherDraft() {
        val s = store()
        val saved = installScript(s)
        follow(s, saved)
        val epoch = start()
        scriptedAction(s, saved)
        val drained = finish(epoch)
        assertEquals(saved.document, drained.followed)
        assertEquals(saved.readFingerprint, drained.followedFingerprint)
        assertTrue(drained.replayOnly)
        assertSkipped("replayOnly", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained))
        assertEquals(1L, s.get(saved.document.name).status.uses)
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun naturalActionsOutsideTheScriptIntervalStillReceiveTheirOwnOutcome() {
        for (before in listOf(true, false)) {
            val s = store()
            val existing = s.list().skills.firstOrNull()
            val saved = existing ?: installScript(s)
            val uses = saved.status.uses
            follow(s, saved)
            val epoch = start()
            if (before) action(traceApp)
            scriptedAction(s, saved)
            if (!before) action(traceApp)
            val drained = finish(epoch)
            assertFalse(drained.replayOnly)
            assertEquals(saved.readFingerprint, drained.followedFingerprint)
            assertSkipped("followed", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained))
            assertEquals(uses + 2, s.get(saved.document.name).status.uses)
            assertTrue(s.list().drafts.isEmpty())
        }
    }

    @Test fun anUnrelatedActionAfterAScriptDoesNotCountItsReadSkillAgain() {
        val s = store()
        val saved = installScript(s)
        follow(s, saved)
        val epoch = start()
        scriptedAction(s, saved)
        assertEquals(1L, s.get(document.name).status.uses)
        assertEquals(listOf("ok"), s.get(document.name).status.recent)
        action("example.other")
        val drained = finish(epoch)
        assertFalse(drained.replayOnly)
        assertEquals(saved.document, drained.followed)
        assertEquals(saved.readFingerprint, drained.followedFingerprint)
        assertSkipped("followed", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true),
            s, epoch, drained))
        assertEquals(1L, s.get(document.name).status.uses)
        assertEquals(listOf("ok"), s.get(document.name).status.recent)
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun threeMixedActionsKeepTheScriptIdentityWithoutScoringOrDraftingAgain() {
        val s = store()
        val saved = installScript(s)
        follow(s, saved)
        val epoch = start()
        scriptedAction(s, saved)
        assertEquals(1L, s.get(document.name).status.uses)
        repeat(2) { action("example.other") }
        val drained = finish(epoch)
        assertTrue(drained.trace.canLearn)
        assertFalse(drained.replayOnly)
        assertEquals(saved.document, drained.followed)
        assertEquals(saved.readFingerprint, drained.followedFingerprint)
        assertSkipped("followed", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true),
            s, epoch, drained))
        assertEquals(1L, s.get(document.name).status.uses)
        assertEquals(listOf("ok"), s.get(document.name).status.recent)
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun aLaterIndependentNaturalUseStillReceivesItsOwnOutcome() {
        val s = store()
        val saved = installScript(s)
        follow(s, saved)
        val epoch = start()
        scriptedAction(s, saved)
        service.engine(mapOf("op" to "finish", "observationComplete" to true), s, epoch, finish(epoch))
        assertEquals(1L, s.get(document.name).status.uses)

        val nextKey = PhoneSkillRuns.Key(key.session, "next-turn")
        val nextOwner = PhoneTasks.Owner(8, 1, true)
        service.engine(mapOf("op" to "read", "runLifecycle" to 1L, "sessionId" to nextKey.session,
            "runId" to nextKey.run, "reads" to listOf(mapOf("name" to saved.document.name,
                "fingerprint" to saved.readFingerprint))), s, runs.epoch(), null)
        val nextEpoch = runs.start(nextOwner, nextKey.session, nextKey.run)!!
        trace.finish(trace.beginAction(nextOwner, PhoneAction.Tap("s1", 1), null, traceApp), true, false, true)
        assertTrue(runs.complete(nextOwner, nextEpoch, "completed"))
        val drained = runs.awaitFinish(nextKey, nextEpoch)!!
        assertFalse(drained.replayOnly)
        assertEquals(saved.document, drained.followed)
        assertSkipped("followed", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true),
            s, nextEpoch, drained))
        assertEquals(2L, s.get(document.name).status.uses)
        assertEquals(listOf("ok", "ok"), s.get(document.name).status.recent)
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun aSameNamedReplacementScriptDoesNotBorrowTheEarlierBodyRead() {
        val s = store()
        val old = installScript(s)
        follow(s, old)
        val epoch = start()
        val replacement = installScript(s, revision = 2, target = old.targetSnapshot())
        assertNotEquals(old.readFingerprint, replacement.readFingerprint)
        scriptedAction(s, replacement)
        val drained = finish(epoch)
        assertNull(drained.followed)
        assertTrue(drained.replayOnly)
        assertSkipped("replayOnly", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained))
        assertEquals(1L, s.get(old.document.name).status.uses)
    }

    @Test fun anUncertainAccountingWriteCannotFallBackToServiceAccounting() {
        val s = store()
        val saved = installScript(s)
        follow(s, saved)
        val epoch = start()
        val ready = PhoneSkillScriptReplay(s).prepare(saved.document.name, emptyMap<String, String>()) as
            PhoneSkillScriptReplay.Preparation.Ready
        val use = runs.beginScript(owner, ready.readStamp)
        action(traceApp)
        runs.finishScript(use)
        val mirror = File(folder.root, "rootfs/root/.dsh/skills/${saved.document.name}/.state.json")
        assertTrue(mirror.delete())
        assertTrue(mirror.mkdir())
        val obstruction = File(mirror, "obstacle").apply { writeText("hold the mirror") }
        assertTrue(ready.settle(PhonePlanResult(PlanOutcome.DONE)).accountingUncertain)
        val drained = finish(epoch)
        assertTrue(drained.replayOnly)
        // The pending mirror still cannot be published; finish must not attempt another store read.
        assertSkipped("replayOnly", service.engine(mapOf("op" to "finish", "observationComplete" to true), s, epoch, drained))
        assertTrue(obstruction.delete())
        assertTrue(mirror.delete())
        assertEquals(1L, s.get(saved.document.name).status.uses)
    }

    private fun openOnlyReplay(readBody: Boolean) {
        val s = store()
        val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1,
            "parameters" to emptyList<Any>(), "apps" to listOf(mapOf("package" to traceApp)),
            "steps" to List(3) { mapOf("do" to "open", "app" to traceApp) }))
        val saved = s.accept(s.putDraft(document, PhoneSkillOrigin(key.session, owner.taskId), script = script.toMap()).id)
        if (readBody) follow(s, saved)
        val epoch = start()
        val ready = PhoneSkillScriptReplay(s).prepare(document.name, emptyMap<String, String>()) as
            PhoneSkillScriptReplay.Preparation.Ready
        val use = runs.beginScript(owner, ready.readStamp)
        repeat(3) { trace.finish(trace.beginOpen(owner, PhoneScreen.MAIN, traceApp), true, false, true) }
        runs.finishScript(use)
        ready.settle(PhonePlanResult(PlanOutcome.DONE, steps = List(3) { PlanStepResult(it + 1, "open", packageAfter = traceApp) }))
        val drained = finish(epoch)
        assertTrue(drained.trace.canLearn)
        assertTrue(drained.replayOnly)
        assertSkipped("replayOnly", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained))
        assertEquals(1L, s.get(document.name).status.uses)
        assertTrue(s.list().drafts.isEmpty())
    }

    @Test fun anOpenOnlyScriptReadFromItsBodyDoesNotCreateAnotherDraft() = openOnlyReplay(true)

    @Test fun anOpenOnlyScriptWithoutABodyReadDoesNotCreateAnotherDraft() = openOnlyReplay(false)

    @Test fun ordinaryOpensWithoutAScriptKeepTheExistingLearningPath() {
        val s = store()
        val epoch = start()
        repeat(3) { trace.finish(trace.beginOpen(owner, PhoneScreen.MAIN, traceApp), true, false, true) }
        val drained = finish(epoch)
        assertFalse(drained.replayOnly)
        val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained)
        assertTrue(reply["ticket"] is String)
    }

    @Test fun threeUncoveredOpensAfterAScriptDoNotScoreOrDraftAgain() {
        val s = store()
        val saved = installScript(s)
        follow(s, saved)
        val epoch = start()
        scriptedAction(s, saved)
        val replayed = s.get(document.name)
        assertEquals(saved.status.uses + 1, replayed.status.uses)
        assertEquals(listOf("ok"), replayed.status.recent)
        repeat(3) { trace.finish(trace.beginOpen(owner, PhoneScreen.MAIN, traceApp), true, false, true) }
        val drained = finish(epoch)
        assertEquals(4, drained.trace.steps.size)
        assertTrue(drained.trace.canLearn)
        assertEquals("ok", drained.outcome)
        assertTrue(drained.replayOnly)
        assertFalse(drained.hasNaturalUse)
        assertEquals(saved.document, drained.followed)
        assertEquals(saved.readFingerprint, drained.followedFingerprint)
        val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true),
            s, epoch, drained)
        assertSkipped("replayOnly", reply)
        val reopened = store()
        val finished = reopened.get(document.name)
        assertEquals(replayed.status, finished.status)
        assertEquals(replayed.readFingerprint, finished.readFingerprint)
        assertEquals(replayed.script, finished.script)
        assertTrue(reopened.list().drafts.isEmpty())
    }

    @Test fun anOutsideOpenBeforeOrAfterAScriptDoesNotCountTheScriptAgain() {
        val s = store()
        installScript(s)
        for (before in listOf(true, false)) {
            val saved = s.get(document.name)
            follow(s, saved)
            val epoch = start()
            fun open() = trace.finish(trace.beginOpen(owner, PhoneScreen.MAIN, traceApp), true, false, true)
            if (before) open()
            scriptedAction(s, saved)
            if (!before) open()
            val drained = finish(epoch)
            assertTrue(drained.replayOnly)
            assertEquals(saved.document, drained.followed)
            assertSkipped("replayOnly", service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true), s, epoch, drained))
            assertEquals(saved.status.uses + 1, s.get(document.name).status.uses)
            assertTrue(s.list().drafts.isEmpty())
        }
    }
}
