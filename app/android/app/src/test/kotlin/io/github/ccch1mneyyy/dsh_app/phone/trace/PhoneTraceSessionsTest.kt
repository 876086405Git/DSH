package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.*
import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test

class PhoneTraceSessionsTest {
    @Test fun actualRegistryAttributesAQueuedSuccessSeparatelyFromTheDeniedCall() {
        val time = AtomicLong(100)
        val ids = AtomicLong()
        val saved = mutableListOf<Map<String, Any?>>()
        val trace = PhoneTrace(time::get, saved::add)
        val worker = SerialWorker("trace-session-test", time::get) { false }
        val pool = Executors.newFixedThreadPool(2)
        val shown = CountDownLatch(1)
        val answer = CountDownLatch(1)
        val gate = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision {
                shown.countDown()
                check(answer.await(2, TimeUnit.SECONDS))
                return Decision.DENY
            }
            override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
            override fun status(text: String?) {}
        }
        val driver = object : PhoneDriver {
            override val screen = PhoneScreen.MAIN
            override fun availability() = Availability(true)
            override fun foregroundPackage() = "example.app"
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                time.addAndGet(5)
                return ScreenSnapshot("s1", "fixture", "Example", "example.app")
            }
            override fun target(screenId: String, elementId: Int) =
                TargetInfo(screenId, elementId, "按钮", "Next", "example.app", "Example", false, false, false) // l10n:keep fixture role
            override fun perform(action: PhoneAction): ActionResult = error("denied action must not execute")
            override fun open(target: PhoneAppIdentity): ActionResult = error("unused")
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult = error("unused")
        }
        fun core(task: PhoneTasks): PhoneCore {
            task.addListener { trace.state(task, it) }
            val wrapped = PhoneTraceGate(trace, task, gate)
            val env = object : PhoneEnv {
                override fun enabled() = true
                override fun isLocked() = false
                override fun policies() = PhonePolicies()
                override fun gate(): UserGate = wrapped
                override fun driver(screen: PhoneScreen): PhoneDriver = driver
                override fun a11yState() = A11yState.CONNECTED
                override fun backgroundUnavailable() = "unused"
                override fun zone(): ZoneId = ZoneId.of("UTC")
                override fun notifyFix(kind: String) {}
                override fun system(): SystemApi = error("unused")
            }
            return PhoneCore(env, task, ActionLog(), worker)
        }
        val legacy = PhoneTasks(time::get, idSource = ids::incrementAndGet)
        val sessions = PhoneTaskSessions(time::get, ids::incrementAndGet,
            { task, _ -> core(task) }, legacy, core(legacy), trace = trace)
        val caller = PhoneCaller("session", "run", "denied", 1)
        try {
            val a = sessions.admit(caller)
            val first = pool.submit<ToolOutput> { sessions.run(a, "tap", mapOf("screen" to "s1", "id" to 1L)) }
            assertTrue(shown.await(2, TimeUnit.SECONDS))
            time.set(150)
            val b = sessions.admit(caller.copy(callId = "success"))
            val second = pool.submit<ToolOutput> { sessions.run(b, "screen", emptyMap()) }
            time.set(200)
            answer.countDown()
            assertTrue(first.get(2, TimeUnit.SECONDS).isError)
            assertFalse(second.get(2, TimeUnit.SECONDS).isError)
            sessions.admitEnd("session", "run")?.let(sessions::settleEnd)
            @Suppress("UNCHECKED_CAST") val calls = saved.single()["calls"] as List<Map<String, Any?>>
            assertEquals(2, calls.size)
            assertEquals("denied", calls.single { it["call_id"] == "denied" }["outcome"])
            assertEquals("success", calls.single { it["call_id"] == "success" }["outcome"])
            assertEquals(150L, calls.single { it["call_id"] == "success" }["start_ms"])
            assertEquals(100L, saved.single()["user_wait_ms"])
        } finally {
            answer.countDown()
            pool.shutdownNow()
            worker.shutdown()
        }
    }
}
