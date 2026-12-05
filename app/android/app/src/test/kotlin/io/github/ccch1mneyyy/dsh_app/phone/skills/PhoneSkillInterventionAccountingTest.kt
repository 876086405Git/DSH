package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.*
import java.io.File
import java.time.ZoneId
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Real admission, action receipts, end/drain and persisted skill accounting. Device IO and
 * PhonePrompts' selected response plus its original-owner callback are the simulated boundaries. */
class PhoneSkillInterventionAccountingTest {
    @get:Rule val tmp = TemporaryFolder()
    private val root get() = File(tmp.root, "rootfs")
    private val privateDir get() = File(tmp.root, "native")
    private val document = PhoneSkillDocument("phone-review-items", "Review items", "Open the item list",
        "When reviewing items", listOf(DeviceFrame.PACKAGE), linkedMapOf(
            "entry" to "Open the app.", "steps" to "1. Tap Search, then inspect the item list.",
            "pitfalls" to "Check the current page.", "success" to "The item list is visible.",
            "handoff" to "Ask if the requested item is unclear."), true)

    private fun store(): PhoneSkillStore {
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, privateDir, PhoneSkillValidation::clean,
            PhoneSkillValidation::redactLegacy) { 1_000L }
    }

    private fun service(runs: PhoneSkillRuns, event: (Map<String, Any?>) -> Unit = {}) =
        PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure from the completed task." }, event)

    private fun install(service: PhoneSkillService): PhoneSkillSaved {
        val pending = store().putDraft(document, PhoneSkillOrigin("training-chat", 99))
        val accepted = service.ui("skills.accept", mapOf("draftId" to pending.id), store())
        assertEquals("trial", accepted["state"])
        assertTrue(store().list().drafts.isEmpty())
        return store().get(document.name)
    }

    @Test fun userStopAfterAnAttributedActionPersistsVoid() = FollowFixture().use { f ->
        val owner = f.readAndTap()
        assertTrue(f.sessions.stop(f.task(), owner, "Fixture user stop"))
        val result = f.finish("other")
        assertEquals("user-stop", f.completions.single().completion)
        assertFalse(result.completed.trace.userIntervened)
        assertNotNull(result.completed.trace.textDraftSkip)
        assertVoid(result, f.events)
    }

    @Test fun rejectingTheNextConfirmationPersistsVoidForTheOriginalSkill() = FollowFixture().use { f ->
        val owner = f.readAndTap()
        f.rejectNext = true
        f.step(ModelStep(PhoneToolCatalog.TAP, label = "Open", expectError = true))
        assertEquals(listOf(PhoneTaskTrace.key(owner)), f.intervenedOwners)
        assertEquals(2, f.confirmOwners.size)
        val result = f.finish("completed")
        assertEquals("completed", f.completions.single().completion)
        assertTrue(result.completed.trace.userIntervened)
        assertTrue(result.completed.trace.confirmationUnresolved)
        assertNull(result.completed.trace.textDraftSkip)
        assertVoid(result, f.events)
    }

    @Test fun continuingAfterHandoffPersistsVoidEvenWhenTheHostCompletes() = FollowFixture().use { f ->
        val owner = f.readAndTap()
        f.step(ModelStep(PhoneToolCatalog.HANDOFF, args = mapOf("reason" to "Review the visible item.")))
        assertEquals(listOf(PhoneTaskTrace.key(owner)), f.intervenedOwners)
        val result = f.finish("completed")
        assertEquals("completed", f.completions.single().completion)
        assertTrue(result.completed.trace.userIntervened)
        assertEquals(PhoneTaskTrace.Handoff(1, continued = true), result.completed.trace.handoff)
        assertNull(result.completed.trace.textDraftSkip)
        assertVoid(result, f.events)
    }

    @Test fun successfulNaturalUseStillPromotesOnceWithItsOriginalOwner() = FollowFixture().use { f ->
        val owner = f.readAndTap()
        val result = f.finish("completed")
        assertEquals("completed", f.completions.single().completion)
        assertFalse(result.completed.trace.userIntervened)
        assertEquals("ok", result.completed.outcome)
        assertEquals("active", result.saved.status.state)
        assertEquals(listOf("ok"), result.saved.status.recent)
        assertEquals(listOf("ok"), result.saved.status.scored)
        assertEquals(listOf(mapOf("type" to "skillOutcome", "name" to document.name,
            "display" to document.display, "state" to "active", "change" to "promoted",
            "from" to PhoneSkillOrigin(SESSION, owner.taskId).toMap())), f.events)
    }

    private fun assertVoid(result: Finished, events: List<Map<String, Any?>>) {
        // All real ownership, finish and reopen assertions have run before this new-policy oracle.
        assertEquals(listOf("void"), result.saved.status.recent)
        assertTrue(result.saved.status.scored.isEmpty())
        assertEquals("trial", result.saved.status.state)
        assertEquals("void", result.completed.outcome)
        assertTrue(events.isEmpty())
    }

    @Test fun thirdMissInFiveScoredUsesSuspendsAndVoidDoesNotAdvanceTheWindow() {
        install(service(PhoneSkillRuns(PhoneTaskTrace())))
        val outcomes = listOf("miss", "void", "ok", "miss", "void", "ok", "miss")
        val results = outcomes.map(::recordAndReopen)
        println("SKILL_WINDOW outcomes=$outcomes states=${results.map { it.skill.status.state }} " +
            "scored=${results.map { it.skill.status.scored }} uses=${results.map { it.skill.status.uses }}")
        assertEquals(listOf("miss"), results[0].skill.status.scored)
        assertEquals(results[0].skill.status.scored, results[1].skill.status.scored)
        assertEquals(2L, results[1].skill.status.uses)
        assertEquals("promoted", results[2].change)
        assertEquals("active", results[3].skill.status.state)
        assertNull(results[3].change)
        assertEquals(results[3].skill.status.scored, results[4].skill.status.scored)
        assertEquals(5L, results[4].skill.status.uses)
        val last = results.last()
        assertEquals("suspended", last.change)
        assertEquals(listOf("miss", "ok", "miss", "ok", "miss"), last.skill.status.scored)
        assertEquals(listOf("ok", "miss", "void", "ok", "miss"), last.skill.status.recent)
        assertEquals(7L, last.skill.status.uses)
        assertEquals("misses", last.skill.status.suspensionReason)
        assertEquals(last.skill.status, recordAndReopen("ok").skill.status)
        val enabled = store().setEnabled(document.name, true)
        assertEquals("active", enabled.status.state)
        assertTrue(enabled.status.scored.isEmpty())
        assertEquals(last.skill.status.recent, enabled.status.recent)
        assertEquals(enabled.status, store().get(document.name).status)
    }

    @Test fun missesOlderThanFiveScoredUsesDoNotSuspendTheReopenedSkill() {
        install(service(PhoneSkillRuns(PhoneTaskTrace())))
        val outcomes = listOf("miss", "ok", "ok", "ok", "ok", "ok", "miss", "ok", "miss")
        val results = outcomes.map(::recordAndReopen)
        println("SKILL_WINDOW_EVICTION outcomes=$outcomes states=${results.map { it.skill.status.state }} " +
            "scored=${results.map { it.skill.status.scored }}")
        assertEquals(List(5) { "ok" }, results[5].skill.status.scored)
        val last = results.last()
        assertEquals("active", last.skill.status.state)
        assertEquals(listOf("ok", "ok", "miss", "ok", "miss"), last.skill.status.scored)
        assertEquals(9L, last.skill.status.uses)
        assertFalse(results.any { it.change == "suspended" })
    }

    private fun recordAndReopen(outcome: String): PhoneSkillResult {
        val result = store().record(document.name, outcome)
        val reopened = store().get(document.name)
        assertEquals(result.skill.status, reopened.status)
        assertEquals(result.skill.body, reopened.body)
        return result
    }

    private data class Completion(val owner: PhoneTaskTrace.OwnerKey, val completion: String, val accepted: Boolean)
    private data class Finished(val completed: PhoneSkillRuns.Drained, val saved: PhoneSkillSaved)

    private inner class FollowFixture : AutoCloseable {
        private val clock = BenchmarkClock()
        private val ids = AtomicLong()
        private val calls = AtomicLong()
        private val trace = PhoneTaskTrace()
        private val runs = PhoneSkillRuns(trace)
        private val epoch = runs.epoch()
        private val worker = SerialWorker("intervention-device", { clock.now }, { it.await(); true })
        private val io = Executors.newSingleThreadExecutor()
        val events = mutableListOf<Map<String, Any?>>()
        val completions = mutableListOf<Completion>()
        val confirmOwners = mutableListOf<PhoneTaskTrace.OwnerKey>()
        val intervenedOwners = mutableListOf<PhoneTaskTrace.OwnerKey>()
        private val service = service(runs) { events += it }
        private val installed = install(service)
        private val model = ScriptedPhoneModel()
        private val device = ScriptedPhoneDriver(clock, frame(false), listOf(
            DeviceTransition(PhoneToolCatalog.TAP, SEARCH_ID, frame(true))), BenchmarkWaitPolicy.RUNTIME)
        var rejectNext = false
        private val userGate = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision {
                val owner = checkNotNull(request.owner)
                confirmOwners += PhoneTaskTrace.key(owner)
                if (!rejectNext) return Decision.ALLOW_ONCE
                rejectNext = false
                // PhonePrompts calls this same original-owner callback before returning DENY.
                intervenedOwners += PhoneTaskTrace.key(owner)
                trace.userIntervened(owner)
                return Decision.DENY
            }
            override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("Owner required")
            override fun handoff(reason: String, timeoutMs: Long, cause: HandoffCause?,
                                 owner: PhoneTasks.Owner): HandoffResult {
                // Only the selected response is simulated; Core still performs its handoff.
                intervenedOwners += PhoneTaskTrace.key(owner)
                trace.userIntervened(owner)
                return HandoffResult.CONTINUE
            }
            override fun status(text: String?) {}
        }
        private val app = AppEntry(DeviceFrame.LABEL, PhoneAppIdentity(DeviceFrame.PACKAGE, 10001))
        private val env = object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = PhonePolicies(autoDismissEnabled = false,
                confirmEveryWritePackages = listOf(DeviceFrame.PACKAGE))
            override fun isLocked() = false
            override fun nowMs() = clock.now
            override fun sleep(ms: Long) = clock.waitFor(ms)
            override fun gate() = userGate
            override fun driver(screen: PhoneScreen) = device.takeIf { screen == PhoneScreen.MAIN }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "Main-screen fixture"
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) = error("Unexpected unavailable device")
            override fun onTaskStarted(owner: PhoneTasks.Owner) {} // Managed scope starts in Sessions.
            override fun system() = object : SystemApi {
                override fun apps() = listOf(app)
                override fun isInstalled(pkg: String) = pkg == DeviceFrame.PACKAGE
                override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = error("No app open")
                override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult = error("No app open")
                override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("No URL")
                override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("No intent")
                override fun notify(title: String, text: String): SysResult = error("No notification")
                override fun clipboardSet(text: String): SysResult = error("No clipboard write")
                override fun clipboardGet(): SysResult = error("No clipboard read")
            }
        }
        private val legacy = PhoneTasks(clock = { clock.now }, idSource = ids::incrementAndGet)
        private fun core(tasks: PhoneTasks): PhoneCore {
            val observations = PhoneTaskObservations(tasks)
            val scoped = object : PhoneEnv by env {
                override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner): PhoneDriver? =
                    env.driver(screen)?.let { observations.bind(it, owner) }
            }
            return PhoneCore(scoped, tasks, ActionLog(clock = { clock.now }), worker, skillTrace = trace)
        }
        private var journal: String? = null
        val sessions = PhoneTaskSessions({ clock.now }, ids::incrementAndGet, { tasks, _ -> core(tasks) },
            legacy, core(legacy), startSkillScope = runs::start,
            completeSkillScope = { owner, epoch, completion ->
                val accepted = runs.complete(owner, epoch, completion)
                completions += Completion(PhoneTaskTrace.key(owner), completion, accepted)
                accepted
            }, journal = PhoneTaskJournal({ journal }, { journal = it; true }), recoveryReady = { true })
        private val server = McpServer(PhoneToolCatalog.listJson(), { _, _, _ -> error("Unexpected direct handler") })

        fun task() = sessions.all().single { it.sessionId == SESSION && it.runId == RUN }

        fun step(step: ModelStep) {
            val number = calls.incrementAndGet()
            val context = mapOf("v" to 1, "sessionId" to SESSION, "runId" to RUN,
                "callId" to "call-$number", "runLifecycle" to 1)
            val dispatch = server.dispatch(Json.write(mapOf("jsonrpc" to "2.0", "id" to number, "method" to "tools/call",
                "params" to mapOf("name" to step.tool, "arguments" to model.request(step),
                    "_meta" to mapOf(PhoneCaller.META_KEY to context))))) as McpServer.Dispatch.Call
            var output: ToolOutput? = null
            dispatch.run { tool, arguments, caller ->
                sessions.run(sessions.admit(caller), tool, arguments).also { output = it }
            }
            model.receive(checkNotNull(output), step)
        }

        fun readAndTap(): PhoneTasks.Owner {
            step(ModelStep(PhoneToolCatalog.SCREEN, expect = "Search"))
            val owner = checkNotNull(task().tasks.activeOwner())
            assertTrue(checkNotNull(trace.snapshot(owner)).steps.isEmpty())
            service.engine(mapOf("op" to "read", "runLifecycle" to 1L, "sessionId" to SESSION,
                "runId" to RUN, "reads" to listOf(mapOf("name" to installed.document.name,
                    "fingerprint" to installed.readFingerprint))), store(), epoch, null)
            step(ModelStep(PhoneToolCatalog.TAP, label = "Search", expect = "Open"))
            val action = checkNotNull(trace.snapshot(owner)).steps.single()
            assertEquals(PhoneTaskTrace.Action.TAP, action.action)
            assertEquals(PhoneTaskTrace.Receipt.RETURNED_OK, action.receipt)
            assertEquals(DeviceFrame.PACKAGE, action.packageName)
            assertEquals(listOf(PhoneTaskTrace.key(owner)), confirmOwners)
            return owner
        }

        fun finish(completion: String): Finished {
            val task = task()
            val owner = checkNotNull(task.skillScope).owner
            val args = mapOf("op" to "finish", "runLifecycle" to 1L, "sessionId" to SESSION,
                "runId" to RUN, "completion" to completion, "observationComplete" to true, "draft" to true)
            val key = service.runKey(args)
            val ending = checkNotNull(sessions.admitSkillEnd(SESSION, RUN, completion) { runs.epoch() == epoch })
            sessions.settleEnd(ending)
            val completed = checkNotNull(io.submit<PhoneSkillRuns.Drained?> { runs.awaitFinish(key, epoch) }
                .get(5, TimeUnit.SECONDS))
            val reply = io.submit<Map<String, Any?>> { service.engine(args, store(), epoch, completed) }
                .get(5, TimeUnit.SECONDS)
            val reopened = store().get(document.name)
            println("SKILL_INTERVENTION completion=${completions.single().completion} " +
                "intervened=${completed.trace.userIntervened} natural=${completed.hasNaturalUse} " +
                "outcome=${completed.outcome} state=${reopened.status.state} uses=${reopened.status.uses} " +
                "recent=${reopened.status.recent} scored=${reopened.status.scored}")
            device.assertFinished()
            assertEquals(1, device.actions)
            assertFalse(task.tasks.isActive)
            assertEquals(PhoneTaskTrace.key(owner), completed.trace.owner)
            assertTrue(completed.trace.ended)
            assertEquals(listOf(PhoneTaskTrace.Action.TAP), completed.trace.steps.map { it.action })
            assertEquals(installed.document, completed.followed)
            assertEquals(installed.readFingerprint, completed.followedFingerprint)
            assertTrue(completed.hasNaturalUse)
            assertFalse(completed.ambiguous)
            assertFalse(completed.replayOnly)
            assertEquals(PhoneSkillOrigin(SESSION, owner.taskId), completed.from)
            assertEquals(1, completions.size)
            assertEquals(PhoneTaskTrace.key(owner), completions.single().owner)
            assertTrue(completions.single().accepted)
            assertNull(runs.awaitFinish(key, epoch))
            assertEquals(1L, reopened.status.uses)
            assertFalse(reply.containsKey("ticket"))
            assertTrue(store().list().drafts.isEmpty())
            return Finished(completed, reopened)
        }

        override fun close() {
            sessions.retire()
            worker.shutdown()
            io.shutdownNow()
        }
    }

    private companion object {
        const val SESSION = "intervention-chat"
        const val RUN = "intervention-run"
        const val SEARCH_ID = "${DeviceFrame.PACKAGE}:id/search"
        fun frame(afterTap: Boolean): DeviceFrame {
            val button = UiNode(ref = 1, className = "android.widget.Button",
                text = if (afterTap) "Open" else "Search",
                viewId = if (afterTap) "${DeviceFrame.PACKAGE}:id/open" else SEARCH_ID,
                bounds = Box(0, 40, 350, 100), clickable = true)
            val labels = listOf("Files", "Recent", "Storage", "Help").mapIndexed { index, label ->
                UiNode(ref = index + 10, className = "android.widget.TextView", text = label,
                    bounds = Box(0, 200 + index * 70, 350, 250 + index * 70))
            }
            return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
                DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = listOf(button) + labels))))
        }
    }
}
