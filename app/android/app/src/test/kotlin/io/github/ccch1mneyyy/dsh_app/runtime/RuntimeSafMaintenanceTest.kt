package io.github.ccch1mneyyy.dsh_app.runtime

import io.github.ccch1mneyyy.dsh_app.files.saf.RootMaintenanceActiveException
import io.github.ccch1mneyyy.dsh_app.files.saf.SafShareSaveException
import io.github.ccch1mneyyy.dsh_app.files.saf.SafShareState
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class RuntimeSafMaintenanceTest {
    private fun change(
        share: SafShareState,
        enabled: Boolean,
        phase: RuntimeController.Phase = RuntimeController.Phase.INSTALLED,
        process: Boolean = false,
        safe: Boolean = false,
        resetting: Boolean = false,
        cleanup: () -> Boolean = { true },
        persist: (Boolean) -> Boolean = { true },
        revoke: () -> Unit = {},
        onEnabled: () -> Unit = {},
    ) {
        share.beginRootChange()
        try {
            share.setRootMaintenance(enabled,
                checkStopped = {
                    RuntimeRecoveryGate.check(RuntimeRecoveryGate.State(phase, process, safe, resetting),
                        mainProfileOnly = false, cleanup)
                },
                persist, revoke, changed = {}, onEnabled = onEnabled,
            )
        } finally { share.endRootChange() }
    }

    @Test fun everyBusyPhaseRefusesMaintenanceBeforePersistenceOrCleanup() {
        for (phase in listOf(RuntimeController.Phase.STARTING, RuntimeController.Phase.RUNNING,
            RuntimeController.Phase.STOPPING, RuntimeController.Phase.INSTALLING)) {
            val share = SafShareState()
            assertThrows(RuntimeNotStoppedException::class.java) {
                change(share, true, phase,
                    cleanup = { fail("busy phase must not sweep"); true },
                    persist = { fail("busy phase must not persist"); true })
            }
            assertFalse(share.rootMaintenanceEnabled)
            assertFalse(share.runtimeBlocked)
        }
    }

    @Test fun resetAndStaleOwnerRemainBusyEvenInAnIdleOrErrorPhase() {
        for (phase in listOf(RuntimeController.Phase.INSTALLED, RuntimeController.Phase.ERROR)) {
            for ((process, resetting) in listOf(true to false, false to true)) {
                val share = SafShareState()
                assertThrows(RuntimeNotStoppedException::class.java) {
                    change(share, true, phase, process = process, resetting = resetting)
                }
                assertFalse(share.rootMaintenanceEnabled)
            }
        }
    }

    @Test fun safeRunningExceptionDoesNotPermitWholeRootMaintenance() {
        val share = SafShareState()
        assertThrows(RuntimeNotStoppedException::class.java) {
            change(share, true, RuntimeController.Phase.RUNNING, process = true, safe = true)
        }
        assertFalse(share.rootMaintenanceEnabled)
    }

    @Test fun anUnreapedSubprocessKeepsTheRootClosedAndAllowsRetry() {
        val share = SafShareState()
        var sweeps = 0
        assertThrows(RuntimeNotStoppedException::class.java) {
            change(share, true, cleanup = { sweeps++; false })
        }
        assertEquals(1, sweeps)
        assertFalse(share.rootMaintenanceEnabled)
        change(share, true, cleanup = { sweeps++; true })
        assertEquals(2, sweeps)
        assertTrue(share.rootMaintenanceReady)
        assertThrows(RootMaintenanceActiveException::class.java) { share.requireRuntimeAvailable() }
    }

    @Test fun disablingIsARecoveryExitEvenIfTheRuntimeObservationIsUnavailable() {
        val share = SafShareState(rootMaintenance = true)
        var revoked = 0
        change(share, false, RuntimeController.Phase.ERROR,
            cleanup = { throw AssertionError("disable must not require process cleanup") },
            revoke = { revoked++ },
            onEnabled = { fail("disable must not clear pending starts") },
        )
        assertEquals(1, revoked)
        assertFalse(share.rootMaintenanceEnabled)
        assertFalse(share.runtimeBlocked)
        share.requireRuntimeAvailable()
    }

    @Test fun maintenanceDiscardsAnAcceptedButNotYetConsumedServiceStart() {
        val recovery = RuntimeServiceRecovery(null) { true }
        recovery.request(RuntimeServiceRecovery.Snapshot(true, false), false)
        assertNotNull(recovery.optionsForStart(recreated = false))
        val share = SafShareState()
        change(share, true, onEnabled = { recovery.clear() })
        assertNull(recovery.optionsForStart(recreated = false))
        assertFalse(recovery.canRecreate)
        change(share, false)
        assertNull(recovery.optionsForStart(recreated = true))
        share.requireRuntimeAvailable()
    }

    @Test fun failedMaintenanceCommitPreservesTheAcceptedStartAndRecoveryHint() {
        val options = RuntimeServiceRecovery.Snapshot(true, false)
        val published = mutableListOf<RuntimeServiceRecovery.Snapshot?>()
        val recovery = RuntimeServiceRecovery(null) { published += it; true }
        recovery.request(options, false)
        val share = SafShareState()
        assertThrows(SafShareSaveException::class.java) {
            change(share, true, persist = { false }, onEnabled = { recovery.clear() })
        }
        assertEquals(options, recovery.optionsForStart(recreated = false))
        assertEquals(options, recovery.optionsForStart(recreated = true))
        assertEquals(listOf(options), published)
        assertFalse(share.rootMaintenanceEnabled)
        share.requireRuntimeAvailable()
    }

    @Test fun successfulCommitClearsRecoveryOutsideDocumentAccessBeforeReleasingAdmission() {
        val recovery = RuntimeServiceRecovery(null) { true }
        recovery.request(RuntimeServiceRecovery.Snapshot(false, true), false)
        val share = SafShareState(workspace = true)
        var committed = false
        val pool = Executors.newSingleThreadExecutor()
        try {
            change(share, true, persist = { committed = it; true }, onEnabled = {
                assertTrue(committed)
                assertTrue(share.rootMaintenanceEnabled)
                assertTrue(share.runtimeBlocked)
                assertFalse(share.rootMaintenanceReady)
                // A separate document caller can take access; this callback may take the runtime monitor.
                val workspace = pool.submit<Int> { share.withAccess("workspace", { false }) { 9 } }
                assertEquals(9, workspace.get(5, TimeUnit.SECONDS))
                recovery.clear()
            })
            assertTrue(share.rootMaintenanceReady)
            assertNull(recovery.optionsForStart(recreated = false))
            assertFalse(recovery.canRecreate)
        } finally { pool.shutdownNow() }
    }

    @Test fun theStopSweepRefusesConcurrentStartWithoutHoldingDocumentAccess() {
        val share = SafShareState(workspace = true)
        val sweeping = CountDownLatch(1)
        val release = CountDownLatch(1)
        val pool = Executors.newSingleThreadExecutor()
        try {
            val enabled = pool.submit {
                change(share, true, cleanup = {
                    sweeping.countDown()
                    check(release.await(5, TimeUnit.SECONDS))
                    true
                })
            }
            assertTrue(sweeping.await(5, TimeUnit.SECONDS))
            assertThrows(RootMaintenanceActiveException::class.java) { share.requireRuntimeAvailable() }
            // The stop check can wait on /proc; live workspace callbacks still have their gate.
            assertEquals(5, share.withAccess("workspace", { false }) { 5 })
            release.countDown()
            enabled.get(5, TimeUnit.SECONDS)
            assertTrue(share.rootMaintenanceReady)
        } finally {
            release.countDown()
            pool.shutdownNow()
        }
    }
}
