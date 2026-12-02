package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillRuns
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneTaskTrace
import java.time.ZoneId
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test

/** Actual registry/Core/worker/trace/run lifecycle; only device calls and cleanup are fake. */
class PhoneSkillSessionsTest {
    private data class Started(val owner: PhoneTasks.Owner, val key: PhoneSkillRuns.Key, val epoch: Long)
    private data class Completion(val owner: PhoneTasks.Owner, val epoch: Long, val classification: String, val accepted: Boolean)

    private class Fixture(withJournal: Boolean = false) : AutoCloseable {
        val time = AtomicLong(1_000)
        val ids = AtomicLong()
        val trace = PhoneTaskTrace()
        val runs = PhoneSkillRuns(trace)
        val worker = SerialWorker("skill-sessions", time::get) { false }
        val pool = Executors.newCachedThreadPool()
        val starts = AtomicInteger()
        val scopes = Collections.synchronizedList(mutableListOf<Started>())
        val completions = Collections.synchronizedList(mutableListOf<Completion>())
        val completed = CountDownLatch(1)
        @Volatile var launch: () -> Unit = {}
        @Volatile var cleanup: (Long) -> Unit = {}
        val env = object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = PhonePolicies(confirmMode = ConfirmMode.ASK)
            override fun isLocked() = false
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest) = Decision.ALLOW_ONCE
                override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.CONTINUE
                override fun status(text: String?) {}
            }
            override fun driver(screen: PhoneScreen) = object : PhoneDriver {
                override val screen = screen
                override fun availability() = Availability(true)
                override fun foregroundPackage() = "example.app"
                override fun observe(detail: Boolean, image: Boolean) = ScreenSnapshot("${screen.prefix}1", "private", "Example", "example.app")
                override fun target(screenId: String, elementId: Int) = TargetInfo(screenId, elementId, "按钮", "搜索", "example.app", "Example", false, false, false)
                override fun perform(action: PhoneAction) = ActionResult(true, "done")
                override fun open(target: PhoneAppIdentity) = ActionResult(true, "opened")
                override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unexpected collect")
            }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "unavailable"
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
            override fun system() = object : SystemApi {
                override fun apps() = listOf(AppEntry("Example", PhoneAppIdentity("example.app", 10123)))
                override fun isInstalled(pkg: String) = true
                override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = Either.Right(TestSystemLaunch(SystemTarget.Known(app)))
                override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult {
                    check(dispatch.commitStart()); this@Fixture.launch(); return SysResult(true, "opened", plan.target)
                }
                override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("unexpected url")
                override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("unexpected intent")
                override fun notify(title: String, text: String) = error("unexpected notify")
                override fun clipboardSet(text: String) = error("unexpected clipboard")
                override fun clipboardGet() = error("unexpected clipboard")
            }
        }
        var journalBytes: String? = null
        val journal = if (withJournal) PhoneTaskJournal({ journalBytes }, { journalBytes = it; true }) else null
        val legacy = PhoneTasks(clock = time::get, idSource = ids::incrementAndGet)
        val legacyCore = PhoneCore(env, legacy, ActionLog(), worker, skillTrace = trace)
        val sessions = PhoneTaskSessions(time::get, ids::incrementAndGet,
            { tasks, _ -> PhoneCore(env, tasks, ActionLog(), worker, skillTrace = trace) }, legacy, legacyCore,
            journal = journal, settleResources = { cleanup(it) }, startSkillScope = { owner, session, run ->
                starts.incrementAndGet()
                runs.start(owner, session, run).also { epoch ->
                    if (epoch != null) scopes += Started(owner, PhoneSkillRuns.Key(checkNotNull(session), checkNotNull(run)), epoch)
                }
            },
            completeSkillScope = { owner, epoch, completion ->
                runs.complete(owner, epoch, completion).also { accepted ->
                    completions += Completion(owner, epoch, completion, accepted)
                    completed.countDown()
                }
            })
        fun call(session: String?, tool: String = PhoneToolCatalog.APPS, run: String = "1"): ToolOutput =
            sessions.run(sessions.admit(session?.let { PhoneCaller(it, run, "call", runLifecycle = 1) }), tool,
                if (tool == PhoneToolCatalog.OPEN) mapOf("app" to "example.app") else emptyMap())
        fun task(session: String?) = sessions.all().single { it.sessionId == session }
        fun owner(session: String?) = checkNotNull(task(session).skillScope).owner
        fun nativeOwner(session: String?) = checkNotNull(task(session).tasks.activeOwner())
        fun started(owner: PhoneTasks.Owner) = scopes.single { it.owner === owner }
        fun drain(owner: PhoneTasks.Owner): PhoneSkillRuns.Drained? {
            val scope = started(owner)
            // Consume the real entry outside registry callbacks, with the test's existing timeout.
            return pool.submit<PhoneSkillRuns.Drained?> { runs.awaitFinish(scope.key, scope.epoch) }.get(5, TimeUnit.SECONDS)
        }
        fun end(session: String, completion: String = "completed") { sessions.admitEnd(session, "1", completion)?.let(sessions::settleEnd) }
        override fun close() { pool.shutdownNow(); worker.shutdown() }
    }

    @Test fun legacyJournalRolloverKeepsTheNewNativeOwnerWithoutStartingSkillRuns() {
        Fixture(withJournal = true).use { f ->
            assertFalse(f.call(null, PhoneToolCatalog.SCREEN).isError); val previous = f.nativeOwner(null)
            f.time.addAndGet(f.legacy.idleMs + 1)
            assertFalse(f.call(null, PhoneToolCatalog.SCREEN).isError); val next = f.nativeOwner(null)
            assertNotEquals(previous.taskId, next.taskId)
            assertNull(f.trace.snapshot(previous)); assertNull(f.trace.snapshot(next))
            assertEquals(2, f.starts.get()); assertTrue(f.scopes.isEmpty()); assertTrue(f.completions.isEmpty())
            assertEquals(1, ((Json.parse(f.journalBytes!!) as Map<*, *>)["records"] as List<*>).size)
        }
    }

    @Test fun independentManagedScopesUseSharedTraceAndOriginalOwnerForTheDrainedResult() {
        Fixture().use { f ->
            assertFalse(f.call("A").isError); val a = f.owner("A")
            assertFalse(f.call("B").isError); val b = f.owner("B")
            assertFalse(f.trace.snapshot(a)!!.ended); assertFalse(f.trace.snapshot(b)!!.ended)
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError)
            assertEquals(2, f.starts.get())
            f.end("A")
            val first = checkNotNull(f.drain(a))
            assertEquals(PhoneTaskTrace.key(a), first.trace.owner)
            assertEquals("A", first.from.sessionId); assertEquals(a.taskId, first.from.taskId)
            assertTrue(first.trace.ended); assertTrue(first.trace.eligible); assertTrue(first.trace.canDraft)
            assertFalse(first.trace.canLearn); assertEquals("ok", first.outcome)
            assertSame(a, f.completions.single().owner)
            assertEquals(f.started(a).epoch, f.completions.single().epoch)
            assertTrue(f.completions.single().accepted)
            assertNull(f.drain(a)); assertNull(f.trace.snapshot(a))
            assertNotEquals(a.lifecycle, f.task("A").finished!!.lifecycle)
            assertFalse(f.trace.snapshot(b)!!.ended)
            assertFalse(f.call("B", PhoneToolCatalog.OPEN).isError); f.end("B")
            val second = checkNotNull(f.drain(b))
            assertEquals("B", second.from.sessionId); assertEquals(b.taskId, second.from.taskId)
            assertTrue(second.trace.ended); assertTrue(second.trace.eligible); assertTrue(second.trace.canDraft)
            assertEquals(setOf(PhoneTaskTrace.key(a), PhoneTaskTrace.key(b)), setOf(first.trace.owner, second.trace.owner))
            assertEquals(2, f.completions.size); assertTrue(f.completions.all { it.accepted })
            assertNull(f.trace.snapshot(b)); assertNull(f.drain(b))
        }
    }

    @Test fun pureReadStopsCompleteWithoutScreenLeasesAndDoNotExhaustEightTraceSlots() {
        Fixture().use { f ->
            repeat(10) { n ->
                val session = "read-$n"; assertFalse(f.call(session).isError)
                val owner = f.owner(session); f.sessions.stop(f.task(session), "stop")
                val drained = checkNotNull(f.drain(owner))
                assertEquals(PhoneTaskTrace.key(owner), drained.trace.owner)
                assertTrue(drained.trace.ended); assertFalse(drained.trace.eligible); assertTrue(drained.trace.steps.isEmpty())
                assertNull(f.trace.snapshot(owner)); assertNull(f.drain(owner))
            }
            assertEquals(10, f.starts.get()); assertEquals(10, f.completions.size)
            assertEquals(10, f.scopes.size); assertTrue(f.completions.all { it.accepted })
            assertEquals(0, f.trace.reservedBytes())
        }
    }

    @Test fun firstEndClassificationIsImmutableAndLegacyNeverProducesSkillResults() {
        for (classification in listOf("completed", "other", "unknown", "")) Fixture().use { f ->
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError); val a = f.owner("A")
            f.end("A", classification); f.end("A", "completed")
            val drained = checkNotNull(f.drain(a))
            assertEquals(PhoneTaskTrace.key(a), drained.trace.owner); assertTrue(drained.trace.ended)
            assertEquals(classification == "completed", drained.trace.eligible)
            assertEquals(classification == "completed", drained.trace.canDraft)
            assertEquals(if (classification == "completed") "ok" else "void", drained.outcome)
            assertEquals(classification, f.task("A").completion)
            val completion = f.completions.single()
            assertSame(a, completion.owner); assertEquals(classification, completion.classification); assertTrue(completion.accepted)
            assertNull(f.trace.snapshot(a)); assertNull(f.drain(a))
        }
        Fixture().use { f ->
            repeat(10) {
                assertFalse(f.call(null).isError); val owner = f.nativeOwner(null)
                assertNotNull(f.sessions.finish(f.task(null)))
                assertNull(f.trace.snapshot(owner))
            }
            assertEquals(10, f.starts.get()); assertTrue(f.scopes.isEmpty()); assertTrue(f.completions.isEmpty())
        }
        for (stop in listOf(false, true)) Fixture().use { f ->
            assertFalse(f.call(null, PhoneToolCatalog.OPEN).isError); val owner = f.nativeOwner(null)
            if (stop) assertTrue(f.sessions.stop(f.task(null), "stop"))
            else assertNotNull(f.sessions.finish(f.task(null)))
            assertNull(f.trace.snapshot(owner)); assertEquals(1, f.starts.get())
            assertTrue(f.scopes.isEmpty()); assertTrue(f.completions.isEmpty())
        }
    }

    @Test fun failedPhysicalCleanupRetainsTheOriginalScopeUntilOneSuccessfulRetry() {
        Fixture().use { f ->
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError); val a = f.owner("A")
            val cleaned = mutableListOf<Long>()
            f.cleanup = { cleaned += it; error("release not confirmed") }; f.end("A")
            assertTrue(f.task("A").cleanupFailed); assertFalse(f.trace.snapshot(a)!!.ended)
            assertTrue(f.completions.isEmpty()); assertEquals(listOf(a.taskId), cleaned)
            f.cleanup = { cleaned += it }; assertTrue(f.sessions.retryCleanup(a.taskId))
            val drained = checkNotNull(f.drain(a))
            assertEquals(PhoneTaskTrace.key(a), drained.trace.owner); assertTrue(drained.trace.canDraft)
            assertEquals(listOf(a.taskId, a.taskId), cleaned); assertNull(f.trace.snapshot(a))
            assertFalse(f.sessions.retryCleanup(a.taskId)); f.sessions.settleInactive(f.task("A"))
            assertEquals(1, f.completions.size); assertTrue(f.completions.single().accepted); assertNull(f.drain(a))
        }
    }

    @Test fun cancelledRpcDoesNotCompleteTraceBeforeTheActualBodyAndCleanup() {
        Fixture().use { f ->
            val entered = CountDownLatch(1); val reply = CountDownLatch(1)
            f.launch = {
                entered.countDown()
                while (true) try { check(reply.await(5, TimeUnit.SECONDS)); break } catch (_: InterruptedException) { }
            }
            val call = f.pool.submit<ToolOutput> { f.call("A", PhoneToolCatalog.OPEN) }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS)); val owner = f.owner("A")
                f.time.addAndGet(1_000_000)
                assertTrue(call.get(5, TimeUnit.SECONDS).isError)
                f.end("A")
                assertFalse(f.trace.snapshot(owner)!!.ended); assertTrue(f.completions.isEmpty())
                reply.countDown(); assertTrue(f.completed.await(5, TimeUnit.SECONDS))
                val drained = checkNotNull(f.drain(owner))
                assertEquals(PhoneTaskTrace.key(owner), drained.trace.owner)
                assertTrue(drained.trace.ended); assertFalse(drained.trace.canDraft)
                assertEquals(1, f.completions.size); assertTrue(f.completions.single().accepted)
                assertNull(f.trace.snapshot(owner)); assertNull(f.drain(owner))
            } finally { reply.countDown() }
        }
    }

    @Test fun stoppedRunWithoutClaimDoesNotAcquireAnotherSkillScopeOnResume() {
        Fixture().use { f ->
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError); val old = f.owner("A")
            val task = f.task("A"); f.sessions.stop(task, "stop")
            val oldStopped = task.tasks.snapshot()
            assertNull(f.trace.snapshot(old)); assertEquals(1, f.completions.size)
            // Preserve the original order: the stopped run has not been claimed before resume.
            assertTrue(f.sessions.resume(task))
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError); val fresh = f.nativeOwner("A")
            assertNotEquals(PhoneTaskTrace.key(old), PhoneTaskTrace.key(fresh))
            assertFalse(f.sessions.stop(task, old, "late old button"))
            assertFalse(f.sessions.onInactive(task, oldStopped))
            assertNull(f.trace.snapshot(fresh)); assertEquals(2, f.starts.get()); assertEquals(1, f.scopes.size)
            f.end("A")
            val drained = checkNotNull(f.drain(old))
            assertEquals(PhoneTaskTrace.key(old), drained.trace.owner)
            assertTrue(drained.trace.ended); assertFalse(drained.trace.eligible); assertFalse(drained.trace.canDraft)
            assertEquals("miss", drained.outcome); assertEquals(1, f.completions.size); assertNull(f.drain(old))
        }
    }

    @Test fun claimedStoppedRunAllowsResumeToStartANewSkillScope() {
        Fixture().use { f ->
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError); val old = f.owner("A")
            val task = f.task("A"); f.sessions.stop(task, "stop")
            val oldStopped = task.tasks.snapshot()
            val stopped = checkNotNull(f.drain(old))
            assertEquals(PhoneTaskTrace.key(old), stopped.trace.owner)
            assertTrue(stopped.trace.ended); assertFalse(stopped.trace.eligible)
            assertNull(f.drain(old)) // Check once-only consumption before this Key is reused.
            assertTrue(f.sessions.resume(task))
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError); val fresh = f.owner("A")
            assertNotEquals(PhoneTaskTrace.key(old), PhoneTaskTrace.key(fresh))
            assertFalse(f.sessions.stop(task, old, "late old button"))
            assertFalse(f.sessions.onInactive(task, oldStopped))
            assertFalse(checkNotNull(task.skillScope).cancelled)
            assertFalse(f.trace.snapshot(fresh)!!.ended); assertEquals(2, f.scopes.size)
            f.end("A")
            val drained = checkNotNull(f.drain(fresh))
            assertEquals(PhoneTaskTrace.key(fresh), drained.trace.owner); assertTrue(drained.trace.canDraft)
            assertEquals("ok", drained.outcome); assertEquals(2, f.completions.size)
            assertTrue(f.completions.all { it.accepted }); assertNull(f.trace.snapshot(fresh)); assertNull(f.drain(fresh))
        }
    }

    @Test fun legacyIdleRolloverCleansTheOldNativeOwnerWithoutCreatingSkillScopes() {
        Fixture().use { f ->
            assertFalse(f.call(null, PhoneToolCatalog.OPEN).isError); val old = f.nativeOwner(null)
            f.time.addAndGet(1_000_000); assertTrue(f.legacy.expireIdle())
            val cleaned = mutableListOf<Long>(); f.cleanup = { cleaned += it }
            assertFalse(f.call(null, PhoneToolCatalog.OPEN).isError); val fresh = f.nativeOwner(null)
            assertNotEquals(old.taskId, fresh.taskId)
            assertEquals(listOf(old.taskId), cleaned)
            assertNull(f.trace.snapshot(old)); assertNull(f.trace.snapshot(fresh))
            assertEquals(2, f.starts.get()); assertTrue(f.scopes.isEmpty()); assertTrue(f.completions.isEmpty())
        }
    }

    @Test fun discardedTraceIsNotRecreatedByAnotherCallInTheSameScope() {
        Fixture().use { f ->
            assertFalse(f.call("A").isError); val owner = f.owner("A")
            f.trace.discard(PhoneTaskTrace.key(owner))
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError)
            assertNull(f.trace.snapshot(owner)); assertEquals(1, f.starts.get())
            f.end("A")
            assertEquals(1, f.completions.size); assertTrue(f.completions.single().accepted)
            assertNull(f.drain(owner)); assertNull(f.drain(owner))
        }
    }

    @Test fun stopWinningDuringCleanupMakesTheDrainedResultIneligible() {
        Fixture().use { f ->
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError); val owner = f.owner("A")
            f.cleanup = { f.sessions.stop(f.task("A"), "stop while cleaning") }
            f.end("A")
            val drained = checkNotNull(f.drain(owner))
            assertEquals(PhoneTaskTrace.key(owner), drained.trace.owner)
            assertTrue(drained.trace.ended); assertFalse(drained.trace.eligible); assertEquals("miss", drained.outcome)
            assertEquals(1, f.completions.size); assertEquals("user-stop", f.completions.single().classification)
            assertTrue(f.completions.single().accepted); assertNull(f.trace.snapshot(owner)); assertNull(f.drain(owner))
        }
    }

    @Test fun retirementRejectsLateStartAndLateCleanupFromThePreviousEpoch() {
        Fixture().use { f ->
            assertFalse(f.call("A", PhoneToolCatalog.OPEN).isError); val old = f.owner("A")
            val oldEpoch = f.started(old).epoch
            f.cleanup = { f.runs.retire(); f.sessions.retire() }
            f.end("A")
            assertNull(f.trace.snapshot(old)); assertEquals(0, f.trace.reservedBytes())
            val lateCompletion = f.completions.single()
            assertSame(old, lateCompletion.owner); assertEquals(oldEpoch, lateCompletion.epoch); assertFalse(lateCompletion.accepted)
            f.cleanup = {}; assertFalse(f.call("B", PhoneToolCatalog.OPEN).isError)
            val fresh = f.owner("B"); assertNotEquals(oldEpoch, f.started(fresh).epoch)
            f.end("B")
            val drained = checkNotNull(f.drain(fresh))
            assertEquals(PhoneTaskTrace.key(fresh), drained.trace.owner); assertTrue(drained.trace.canDraft)
            assertTrue(f.completions.last().accepted); assertNull(f.drain(fresh))
            // Reserve a real admission only after A and B settled, so it cannot hold their cleanup.
            val late = f.sessions.admit(PhoneCaller("late", "1", "late-call", runLifecycle = 1))
            assertNotNull(late.task); assertNull(late.refusal)
            val starts = f.starts.get(); val scopes = f.scopes.size; val completions = f.completions.size
            f.runs.retire(); f.sessions.retire()
            assertTrue(f.sessions.run(late, PhoneToolCatalog.APPS, emptyMap()).isError)
            assertEquals(starts, f.starts.get()); assertEquals(scopes, f.scopes.size); assertEquals(completions, f.completions.size)
            assertNull(f.trace.snapshot(fresh)); assertEquals(0, f.trace.reservedBytes())
        }
    }
}
