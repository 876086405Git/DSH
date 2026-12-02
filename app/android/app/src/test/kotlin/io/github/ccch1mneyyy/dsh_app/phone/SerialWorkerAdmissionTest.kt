package io.github.ccch1mneyyy.dsh_app.phone

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Test

/** Exercise the real Callable boundary with a controllable clock, not a copied state machine. */
class SerialWorkerAdmissionTest {
    @Test fun aQueuedCallerStopObservedAfterTheBudgetKeepsStopped() =
        queuedCallerInterruption(deadlineAtInterrupt = false)

    @Test fun aQueuedAdmissionDeadlineKeepsItsUnexecutedTimeout() =
        queuedCallerInterruption(deadlineAtInterrupt = true)

    private fun queuedCallerInterruption(deadlineAtInterrupt: Boolean) {
        val time = AtomicLong(1_000)
        val atWorkerClock = CountDownLatch(1)
        val workerClockReply = CountDownLatch(1)
        val atCallerPoll = CountDownLatch(1)
        val callerPollGate = Any()
        val callerClocks = AtomicInteger()
        val workerClocks = AtomicInteger()
        val bodyCalls = AtomicInteger()
        val done = CountDownLatch(1)
        val result = AtomicReference<SerialWorker.Outcome<Int>>()
        val escaped = AtomicReference<Throwable>()
        val callerInterrupted = AtomicBoolean()
        val callerThread = AtomicReference<Thread>()
        val worker = SerialWorker("queued-cause", {
            if (Thread.currentThread().name.startsWith("queued-cause-") && workerClocks.getAndIncrement() == 0) {
                atWorkerClock.countDown()
                check(workerClockReply.await(5, TimeUnit.SECONDS))
            }
            if (Thread.currentThread() === callerThread.get() && callerClocks.getAndIncrement() == 1) {
                atCallerPoll.countDown()
                // Monitor acquisition preserves an interrupt received after timed get threw.
                synchronized(callerPollGate) { }
            }
            time.get()
        }) { false }
        val caller = Thread {
            try {
                result.set(worker.run(10_000, 100, Any(),
                    callerDeadlineReached = { deadlineAtInterrupt }) { bodyCalls.incrementAndGet() })
                callerInterrupted.set(Thread.currentThread().isInterrupted)
            } catch (error: Throwable) { escaped.set(error) }
            finally { done.countDown() }
        }
        callerThread.set(caller)
        try {
            synchronized(callerPollGate) {
                caller.start()
                assertTrue(atWorkerClock.await(5, TimeUnit.SECONDS))
                assertTrue(atCallerPoll.await(5, TimeUnit.SECONDS))
                assertEquals("the timeout poll is held before budget expiry", 1_000L, time.get())
                if (deadlineAtInterrupt) time.set(1_100)
                caller.interrupt()
                time.set(2_000)
            }
            assertTrue(done.await(5, TimeUnit.SECONDS))
            assertNull("caller interruption must be returned, not thrown", escaped.get())
            if (deadlineAtInterrupt) {
                val timeout = result.get()
                assertTrue(timeout is SerialWorker.Outcome.TimedOut && timeout.queued)
            } else assertSame(SerialWorker.Outcome.Interrupted, result.get())
            assertTrue("observing the caller interrupt must keep its flag", callerInterrupted.get())
            assertEquals(0, bodyCalls.get())
            workerClockReply.countDown()
            val next = worker.run(10_000, 10_000) { 23 }
            assertTrue(next is SerialWorker.Outcome.Done && next.value == 23)
            assertEquals("the cancelled pre-claim body must never run later", 0, bodyCalls.get())
        } finally {
            workerClockReply.countDown()
            caller.interrupt()
            worker.shutdown()
            caller.join(5_000)
            assertFalse(caller.isAlive)
        }
    }

    @Test fun queuedDeadlineWinningBeforeBodyClaimPreventsLateExecution() {
        val time = AtomicLong(1_000)
        val atClock = CountDownLatch(1)
        val clockReply = CountDownLatch(1)
        val clockCalls = AtomicInteger()
        val bodyCalls = AtomicInteger()
        val worker = SerialWorker("admission-clock", {
            if (Thread.currentThread().name.startsWith("admission-clock-") && clockCalls.getAndIncrement() == 0) {
                atClock.countDown()
                check(clockReply.await(5, TimeUnit.SECONDS))
            }
            time.get()
        }) { false }
        val caller = Executors.newSingleThreadExecutor()
        try {
            val result = caller.submit<SerialWorker.Outcome<Int>> { worker.run(10_000, 100, Any()) { bodyCalls.incrementAndGet() } }
            assertTrue(atClock.await(5, TimeUnit.SECONDS))
            time.addAndGet(1_000)
            val timeout = result.get(5, TimeUnit.SECONDS)
            assertTrue(timeout is SerialWorker.Outcome.TimedOut && timeout.queued)
            assertEquals(0, bodyCalls.get())
            clockReply.countDown()
            // This real next call must pass the old Callable in the same executor queue.
            val next = worker.run(10_000, 10_000) { 23 }
            assertTrue(next is SerialWorker.Outcome.Done && next.value == 23)
            assertEquals("the cancelled pre-claim body must never run later", 0, bodyCalls.get())
        } finally { clockReply.countDown(); caller.shutdownNow(); worker.shutdown() }
    }

    @Test fun claimedBodyAtZeroClockIsNeverReportedAsQueuedAndRetainsPhysicalDrain() {
        val time = AtomicLong(0) // Zero is a valid starting timestamp, not a QUEUED sentinel.
        val entered = CountDownLatch(1)
        val bodyReply = CountDownLatch(1)
        val drained = CountDownLatch(1)
        val owner = Any()
        val worker = SerialWorker("admission-running", time::get) { false }
        val caller = Executors.newSingleThreadExecutor()
        try {
            val result = caller.submit<SerialWorker.Outcome<Int>> {
                worker.run(10_000, 100, owner) {
                    entered.countDown()
                    // Simulates a platform body which still owns physical work after cancellation.
                    while (true) {
                        try { if (bodyReply.await(5, TimeUnit.SECONDS)) break else error("test reply missing") }
                        catch (_: InterruptedException) { }
                    }
                    42
                }
            }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            time.addAndGet(1_000)
            val timeout = result.get(5, TimeUnit.SECONDS)
            assertTrue(timeout is SerialWorker.Outcome.TimedOut && !timeout.queued)
            worker.afterDrained(owner) { drained.countDown() }
            assertEquals(1L, drained.count)
            bodyReply.countDown()
            assertTrue(drained.await(5, TimeUnit.SECONDS))
        } finally { bodyReply.countDown(); caller.shutdownNow(); worker.shutdown() }
    }

    @Test fun retiredBodyCannotDeliverSuccessAfterConsumingItsInterrupt() {
        val worker = SerialWorker("retire-delivery")
        val caller = Executors.newSingleThreadExecutor()
        val entered = CountDownLatch(1); val interrupted = CountDownLatch(1)
        val release = CountDownLatch(1); val drained = CountDownLatch(1)
        val owner = Any()
        try {
            val result = caller.submit<SerialWorker.Outcome<Int>> {
                worker.run(10_000, 10_000, owner) {
                    entered.countDown()
                    awaitIgnoringInterrupt(release, interrupted)
                    assertFalse(Thread.currentThread().isInterrupted)
                    42
                }
            }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            worker.retire()
            assertTrue(interrupted.await(5, TimeUnit.SECONDS))
            worker.afterDrained(owner) { drained.countDown() }
            assertEquals("retirement is not physical completion", 1L, drained.count)
            assertFalse(result.isDone)
            release.countDown()
            assertSame("old-epoch value must not leave the worker", SerialWorker.Outcome.Interrupted,
                result.get(5, TimeUnit.SECONDS))
            assertTrue(drained.await(5, TimeUnit.SECONDS))
            val next = worker.run(10_000, 10_000) { 23 }
            assertTrue(next is SerialWorker.Outcome.Done && next.value == 23)
        } finally { release.countDown(); caller.shutdownNow(); worker.shutdown() }
    }

    @Test fun retirementAfterBodyReturnStillRejectsTheNotYetDeliveredValue() {
        val worker = SerialWorker("retire-after-return")
        val caller = Executors.newSingleThreadExecutor()
        val entered = CountDownLatch(1); val finishBody = CountDownLatch(1)
        val atObserver = CountDownLatch(1); val finishObserver = CountDownLatch(1)
        val observerFailure = AtomicReference<Throwable?>()
        val owner = Any()
        try {
            val result = caller.submit<SerialWorker.Outcome<Int>> {
                worker.run(10_000, 10_000, owner) {
                    entered.countDown()
                    check(finishBody.await(5, TimeUnit.SECONDS))
                    42
                }
            }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            // Existing production drain callback: job() has returned, current is cleared,
            // but Callable/Future delivery still waits for this observer. No new worker hook.
            worker.afterDrained(owner) {
                atObserver.countDown()
                try { check(finishObserver.await(5, TimeUnit.SECONDS)) }
                catch (error: Throwable) { observerFailure.set(error) }
            }
            finishBody.countDown()
            assertTrue(atObserver.await(5, TimeUnit.SECONDS))
            worker.retire() // No running thread remains in current to carry an interrupt.
            finishObserver.countDown()
            assertSame(SerialWorker.Outcome.Interrupted, result.get(5, TimeUnit.SECONDS))
            assertNull("drain observer must complete without a hidden failure", observerFailure.get())
            val next = worker.run(10_000, 10_000) { 23 }
            assertTrue(next is SerialWorker.Outcome.Done && next.value == 23)
        } finally {
            finishBody.countDown(); finishObserver.countDown()
            caller.shutdownNow(); worker.shutdown()
        }
    }

    @Test fun workerInterruptionDoesNotBorrowTheCallersDeadline() {
        val worker = SerialWorker("worker-stop")
        val deadlineReads = AtomicInteger()
        try {
            val result = worker.run(10_000, 10_000, callerDeadlineReached = {
                deadlineReads.incrementAndGet()
                true
            }) { throw InterruptedException() }
            assertSame(SerialWorker.Outcome.Interrupted, result)
            assertEquals("a worker stop has its own cause", 0, deadlineReads.get())
        } finally { worker.shutdown() }
    }

    private fun awaitIgnoringInterrupt(release: CountDownLatch, interrupted: CountDownLatch) {
        while (true) try { check(release.await(5, TimeUnit.SECONDS)); return }
        catch (_: InterruptedException) { interrupted.countDown() }
    }

}
