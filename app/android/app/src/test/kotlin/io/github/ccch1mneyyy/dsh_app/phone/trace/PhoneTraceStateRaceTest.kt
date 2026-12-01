package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.*
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import org.junit.Assert.*
import org.junit.Test

class PhoneTraceStateRaceTest {
    private fun await(latch: CountDownLatch) = check(latch.await(5, TimeUnit.SECONDS)) { "barrier timeout" }
    private fun join(worker: Thread) { worker.join(5_000); check(!worker.isAlive) { "thread timeout" } }

    private fun blockedOnTrace(worker: Thread) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
        while (true) {
            if (worker.state == Thread.State.BLOCKED && worker.stackTrace.any {
                it.className == PhoneTrace::class.java.name && it.methodName == "state"
            }) return
            check(System.nanoTime() < deadline) { "listener did not reach the trace monitor" }
            Thread.sleep(1)
        }
    }

    private fun reload(row: Map<String, Any?>): Map<String, Any?> {
        var disk: String? = null
        assertTrue(PhoneTraceStore({ disk }, { disk = it; true }).append(row))
        return PhoneTraceStore({ disk }, { true }).all().single()
    }

    @Test fun aDelayedStopObservationCannotMoveTheTaskEndBeforeARecordedCall() {
        val time = AtomicLong(100)
        val aRead = CountDownLatch(1)
        val aResume = CountDownLatch(1)
        val armA = AtomicBoolean(false)
        val stopEntered = CountDownLatch(1)
        val failure = AtomicReference<Throwable?>()
        val rows = mutableListOf<Map<String, Any?>>()
        val trace = PhoneTrace({
            val sample = time.get()
            if (Thread.currentThread().name == "finish-a" && armA.compareAndSet(true, false)) {
                aRead.countDown(); await(aResume)
            }
            sample
        }, rows::add)
        val tasks = PhoneTasks(time::get).also { t -> t.addListener { state ->
            if (Thread.currentThread().name == "stop-listener") stopEntered.countDown()
            trace.state(t, state)
        } }
        val a = thread(name = "finish-a", isDaemon = true) {
            try {
                trace.call(tasks, PhoneCaller("s", "r", "a", 1), "screen", 100) {
                    trace.bind((tasks.begin() as PhoneTasks.Begin.Go).owner)
                    time.set(101); armA.set(true)
                    ToolOutput("first")
                }
            } catch (error: Throwable) { failure.compareAndSet(null, error) }
        }
        var stopper: Thread? = null
        try {
            await(aRead)
            // This injected predicate holds the trace monitor as a deterministic scheduling seam.
            trace.wait(tasks, "confirm", denied = { _: Unit ->
                trace.call(tasks, PhoneCaller("s", "r", "b", 1), "screen", 101) {
                    trace.bind((tasks.begin() as PhoneTasks.Begin.Go).owner)
                    time.set(102)
                    stopper = thread(name = "stop-listener", isDaemon = true) {
                        try { tasks.stop("fixture stop") }
                        catch (error: Throwable) { failure.compareAndSet(null, error) }
                    }
                    await(stopEntered)
                    blockedOnTrace(checkNotNull(stopper))
                    time.set(103)
                    ToolOutput("second") // The finalizer reenters the held trace monitor first.
                }
                false
            }) { Unit }
            join(checkNotNull(stopper))
        } finally {
            aResume.countDown()
            join(a)
            stopper?.let(::join)
        }
        failure.get()?.let { throw it }
        val row = rows.single()
        val callEnds = (row["calls"] as List<*>).map { (it as Map<*, *>)["end_ms"] as Long }
        assertEquals(listOf(101L, 103L), callEnds)
        assertEquals(103L, row["end_ms"])
        assertEquals(103L, reload(row)["end_ms"])
    }

    @Test fun anOlderUnpausedObservationCannotCloseANewerPauseAtAnEarlierTime() {
        val time = AtomicLong(100)
        val rows = mutableListOf<Map<String, Any?>>()
        val trace = PhoneTrace(time::get, rows::add)
        val listenerEntered = CountDownLatch(1)
        val failure = AtomicReference<Throwable?>()
        val tasks = PhoneTasks(time::get).also { t -> t.addListener { state ->
            if (Thread.currentThread().name == "old-unpaused") listenerEntered.countDown()
            trace.state(t, state)
        } }
        trace.call(tasks, null, "screen", 100) {
            trace.bind((tasks.begin() as PhoneTasks.Begin.Go).owner)
            ToolOutput("first")
        }
        var old: Thread? = null
        time.set(115)
        try {
            trace.wait(tasks, "confirm", denied = { _: Unit ->
                time.set(120)
                old = thread(name = "old-unpaused", isDaemon = true) {
                    try { tasks.waive() } catch (error: Throwable) { failure.set(error) }
                }
                await(listenerEntered)
                blockedOnTrace(checkNotNull(old))
                time.set(130)
                tasks.setPaused(true)
                false
            }) { Unit }
        } finally { old?.let(::join) }
        failure.get()?.let { throw it }
        time.set(140)
        tasks.endTask()
        val row = rows.single()
        val waits = (row["user_waits"] as List<*>).map { it as Map<*, *> }
        assertTrue(waits.all { (it["end_ms"] as Long) >= (it["start_ms"] as Long) })
        assertEquals(true, row["waits_truncated"])
        assertNull(row["user_wait_ms"])
        assertEquals(true, reload(row)["waits_truncated"])
    }
}
