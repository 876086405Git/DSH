package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.*
import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test

class PhoneTraceDrainTest {
    /** Real worker, registry and core; only device reads, time and persistence are substituted. */
    private class Fixture : AutoCloseable {
        val time = AtomicLong(100)
        val reads = AtomicInteger()
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val exited = CountDownLatch(1)
        val drained = CountDownLatch(1)
        val completed = CountDownLatch(1)
        val drainAt = AtomicLong(-1)
        private val ids = AtomicLong()
        @Volatile private var encoded: String? = null
        val store = PhoneTraceStore({ encoded }, { encoded = it; true })
        val trace = PhoneTrace(time::get, { store.append(it); completed.countDown() },
            "00000000-0000-0000-0000-000000000001")
        // Keep real cancellation/abandonment, without waiting the host's one-second grace.
        val worker = SerialWorker("trace-drain-device", time::get) { it.count == 0L }
        private val callers = Executors.newSingleThreadExecutor { r ->
            Thread(r, "trace-drain-caller").apply { isDaemon = true }
        }
        private var reply: Future<ToolOutput>? = null
        private val driver = object : PhoneDriver {
            override val screen = PhoneScreen.MAIN
            override fun availability() = Availability(true)
            override fun foregroundPackage() = "fixture.app"
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                reads.incrementAndGet()
                entered.countDown()
                while (release.count != 0L) {
                    try { release.await() } catch (_: InterruptedException) { /* blocked platform call */ }
                }
                exited.countDown()
                return ScreenSnapshot("s1", "synthetic screen", "Fixture", "fixture.app")
            }
            override fun target(screenId: String, elementId: Int): TargetInfo? = error("unused")
            override fun perform(action: PhoneAction): ActionResult = error("unused")
            override fun open(target: PhoneAppIdentity): ActionResult = error("unused")
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult = error("unused")
        }
        private val gate = object : UserGate {
            override fun confirm(request: ConfirmRequest) = Decision.DENY
            override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
            override fun status(text: String?) {}
        }
        private fun core(tasks: PhoneTasks): PhoneCore {
            tasks.addListener { trace.state(tasks, it) }
            val env = object : PhoneEnv {
                override fun enabled() = true
                override fun isLocked() = false
                override fun policies() = PhonePolicies()
                override fun gate(): UserGate = gate
                override fun driver(screen: PhoneScreen): PhoneDriver = driver
                override fun a11yState() = A11yState.CONNECTED
                override fun backgroundUnavailable() = "unused"
                override fun zone(): ZoneId = ZoneId.of("UTC")
                override fun notifyFix(kind: String) {}
                override fun system(): SystemApi = error("unused")
            }
            return PhoneCore(env, tasks, ActionLog(), worker)
        }
        private val legacy = PhoneTasks(time::get, idSource = ids::incrementAndGet)
        val sessions = PhoneTaskSessions(time::get, ids::incrementAndGet, { tasks, _ -> core(tasks) },
            legacy, core(legacy), trace = trace)
        val caller = PhoneCaller("session", "run", "call", 1)

        fun start(admission: PhoneTaskSessions.Admission) {
            reply = callers.submit<ToolOutput> { sessions.run(admission, "screen", emptyMap()) }
        }
        // Real-time bounds only guard deadlocks; all measured endpoints use the fake clock.
        fun awaitReply(): ToolOutput = checkNotNull(reply).get(3, TimeUnit.SECONDS)
        fun await(latch: CountDownLatch) = assertTrue("fixture callback did not arrive", latch.await(3, TimeUnit.SECONDS))
        fun watchBody(task: PhoneTaskSessions.Task) {
            worker.afterDrained(task.tasks) { drainAt.set(time.get()); drained.countDown() }
        }
        fun record(): Map<String, Any?> { await(completed); return store.all().single() }
        @Suppress("UNCHECKED_CAST")
        fun call(record: Map<String, Any?>) = (record["calls"] as List<Map<String, Any?>>).single()
        override fun close() {
            release.countDown()
            callers.shutdownNow()
            worker.shutdown()
        }
    }

    @Test fun cancelledBodyFinishesTraceOnlyAfterItDrains() = Fixture().use { f ->
        val admission = f.sessions.admit(f.caller)
        val task = checkNotNull(admission.task)
        f.start(admission)
        f.await(f.entered)
        f.watchBody(task)
        f.time.set(120)
        assertTrue(f.sessions.stop(task, "fixture stop"))
        val returnedAt = 100 + PhoneCore.MAX_TOTAL_MS + 1
        f.time.set(returnedAt)
        assertTrue(f.awaitReply().isError)
        assertEquals(1L, f.exited.count)
        assertTrue(f.sessions.isBusy(task))
        val beforeDrain = f.store.all()
        val returnedSnapshot = f.trace.current().single()
        val frozenSnapshot = Json.write(returnedSnapshot)
        f.time.set(returnedAt + 50)
        f.release.countDown()
        f.await(f.drained)
        val record = f.record() // onSettled can precede the trace ticket's final callback.
        assertTrue("completed trace persisted while the device body was active", beforeDrain.isEmpty())
        assertEquals("a previously returned snapshot changed after body drain", frozenSnapshot, Json.write(returnedSnapshot))
        assertEquals(returnedAt, f.call(returnedSnapshot)["end_ms"])
        assertEquals(0L, f.call(returnedSnapshot)["user_wait_ms"])
        assertNull(returnedSnapshot["end_ms"])
        assertEquals(false, returnedSnapshot["completed"])
        assertEquals(0L, returnedSnapshot["user_wait_ms"])
        assertEquals(returnedAt + 50, f.drainAt.get())
        assertEquals(f.drainAt.get(), f.call(record)["end_ms"])
        assertEquals(f.drainAt.get(), record["end_ms"])
        assertEquals("stopped", f.call(record)["outcome"])
    }

    @Test fun normalCallEndRemainsSeparateFromLaterTurnEnd() = Fixture().use { f ->
        val admission = f.sessions.admit(f.caller)
        val task = checkNotNull(admission.task)
        f.start(admission)
        f.await(f.entered)
        f.watchBody(task)
        f.time.set(120)
        f.release.countDown()
        assertFalse(f.awaitReply().isError)
        f.await(f.drained)
        assertTrue(f.store.all().isEmpty())
        f.time.set(150)
        f.sessions.settleEnd(checkNotNull(f.sessions.admitEnd("session", "run")))
        val record = f.record()
        assertEquals(120L, f.call(record)["end_ms"])
        assertEquals(150L, record["end_ms"])
        assertEquals("success", f.call(record)["outcome"])
    }

    @Test fun admissionStoppedBeforeWorkerDoesNotWaitForABody() = Fixture().use { f ->
        val admission = f.sessions.admit(f.caller)
        f.time.set(120)
        assertTrue(f.sessions.stop(checkNotNull(admission.task), "fixture stop before dispatch"))
        assertTrue(f.sessions.run(admission, "screen", emptyMap()).isError)
        val record = f.record()
        assertEquals(0, f.reads.get())
        assertEquals(120L, f.call(record)["end_ms"])
        assertEquals(120L, record["end_ms"])
        assertEquals("stopped", f.call(record)["outcome"])
    }

    @Test fun unknownToolWithoutWorkerCompletesImmediately() = Fixture().use { f ->
        assertTrue(f.sessions.run(f.sessions.admit(f.caller), "not-a-tool", emptyMap()).isError)
        val record = f.record()
        assertEquals(0, f.reads.get())
        assertEquals(100L, f.call(record)["end_ms"])
        assertEquals(100L, record["end_ms"])
        assertEquals("error", f.call(record)["outcome"])
    }
}
