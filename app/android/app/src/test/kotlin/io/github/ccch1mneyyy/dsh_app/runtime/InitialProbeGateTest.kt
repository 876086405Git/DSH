package io.github.ccch1mneyyy.dsh_app.runtime

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Test

class InitialProbeGateTest {
    @Test fun awaitBlocksUntilInitialProbeCompletes() {
        val gate = InitialProbeGate()
        assertFalse(gate.isReady)

        val observed = AtomicReference<RuntimeController.Phase>()
        var phase = RuntimeController.Phase.NOT_INSTALLED
        val readerStarted = CountDownLatch(1)
        val readerFinished = CountDownLatch(1)

        val reader = Thread {
            readerStarted.countDown()
            gate.await()
            observed.set(phase)
            readerFinished.countDown()
        }
        reader.start()

        assertTrue(readerStarted.await(2, TimeUnit.SECONDS))
        assertFalse(readerFinished.await(30, TimeUnit.MILLISECONDS))

        // Worker publishes real installed phase before completing the gate.
        phase = RuntimeController.Phase.INSTALLED
        gate.complete()

        assertTrue(readerFinished.await(2, TimeUnit.SECONDS))
        assertTrue(gate.isReady)
        assertEquals(RuntimeController.Phase.INSTALLED, observed.get())
    }

    @Test fun whenReadyRunsQueuedCallbacksOnceAndImmediateAfterCompletion() {
        val gate = InitialProbeGate()
        val calls = AtomicInteger(0)

        gate.whenReady { calls.incrementAndGet() }
        gate.whenReady { calls.incrementAndGet() }
        assertEquals(0, calls.get())

        gate.complete()
        assertEquals(2, calls.get())

        // Idempotent second complete() must not re-fire waiters.
        gate.complete()
        assertEquals(2, calls.get())

        // Post-completion registration runs immediately.
        gate.whenReady { calls.incrementAndGet() }
        assertEquals(3, calls.get())
    }

    @Test fun monitorHeldSnapshotDoesNotDeadlockWithWorkerProbingSameMonitor() {
        val gate = InitialProbeGate()
        val monitor = Any()
        val statusPublishLock = Any()
        val phase = AtomicReference(RuntimeController.Phase.NOT_INSTALLED)
        val mainEnteredMonitor = CountDownLatch(1)
        val workerDone = CountDownLatch(1)
        val callerDone = CountDownLatch(1)
        val readerDone = CountDownLatch(1)
        val readerObserved = AtomicReference<RuntimeController.Phase>()

        val worker = Thread {
            try {
                assertTrue(mainEnteredMonitor.await(2, TimeUnit.SECONDS))
                synchronized(monitor) {
                    if (!gate.isReady && phase.get() == RuntimeController.Phase.NOT_INSTALLED) {
                        phase.set(RuntimeController.Phase.INSTALLED)
                    }
                }
            } finally {
                gate.complete()
                workerDone.countDown()
            }
        }
        val caller = Thread {
            synchronized(monitor) {
                mainEnteredMonitor.countDown()
                // Simulate a synchronized state transition emitting a non-blocking statusSnapshot().
                phase.set(RuntimeController.Phase.INSTALLING)
                synchronized(statusPublishLock) {
                    assertEquals(RuntimeController.Phase.INSTALLING, phase.get())
                }
            }
            callerDone.countDown()
        }
        val reader = Thread {
            gate.await()
            readerObserved.set(phase.get())
            readerDone.countDown()
        }

        worker.start()
        reader.start()
        caller.start()

        assertTrue(callerDone.await(2, TimeUnit.SECONDS))
        assertTrue(workerDone.await(2, TimeUnit.SECONDS))
        assertTrue(readerDone.await(2, TimeUnit.SECONDS))
        assertTrue(gate.isReady)
        assertEquals(RuntimeController.Phase.INSTALLING, phase.get())
        assertEquals(RuntimeController.Phase.INSTALLING, readerObserved.get())
    }

    @Test fun awaitBeforeMonitorCompletesWithoutDeadlockForInstallPath() {
        val gate = InitialProbeGate()
        val monitor = Any()
        val phase = AtomicReference(RuntimeController.Phase.NOT_INSTALLED)
        val workerStarted = CountDownLatch(1)
        val installDone = CountDownLatch(1)
        val installObserved = AtomicReference<RuntimeController.Phase>()

        val worker = Thread {
            workerStarted.countDown()
            try {
                Thread.sleep(25)
                synchronized(monitor) {
                    if (!gate.isReady && phase.get() == RuntimeController.Phase.NOT_INSTALLED) {
                        phase.set(RuntimeController.Phase.INSTALLED)
                    }
                }
            } finally {
                gate.complete()
            }
        }
        val installCaller = Thread {
            assertTrue(workerStarted.await(2, TimeUnit.SECONDS))
            gate.await()
            synchronized(monitor) {
                installObserved.set(phase.get())
            }
            installDone.countDown()
        }

        worker.start()
        installCaller.start()

        assertTrue(installDone.await(2, TimeUnit.SECONDS))
        assertEquals(RuntimeController.Phase.INSTALLED, installObserved.get())
    }
}
