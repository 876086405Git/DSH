package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Test

class SafShareStateTest {
    private class Store(workspace: Boolean = false, root: Boolean = false) {
        val state = SafShareState(workspace, root)
        val writes = mutableListOf<Pair<String, Boolean>>()
        val revoked = mutableListOf<String>()
        val changed = mutableListOf<String>()
        var saves = true
        var prepareCalls = 0

        fun workspace(enabled: Boolean) = state.setWorkspace(enabled,
            persist = { writes += "workspace" to it; saves },
            prepare = { prepareCalls++ },
            revoke = { revoked += "workspace" },
            changed = { changed += "workspace" },
        )

        fun root(enabled: Boolean, checkStopped: () -> Unit = {}) {
            state.beginRootChange()
            try {
                state.setRootMaintenance(enabled, checkStopped,
                    persist = { writes += "rootfs" to it; saves },
                    revoke = { revoked += "rootfs" },
                    changed = { changed += "rootfs" },
                )
            } finally { state.endRootChange() }
        }
    }

    @Test fun bothScopesStartClosedAndRuntimeRemainsAvailable() {
        val state = SafShareState()
        assertFalse(state.workspaceEnabled)
        assertFalse(state.rootMaintenanceEnabled)
        state.requireRuntimeAvailable()
        for (scope in listOf("workspace", "rootfs")) {
            assertThrows(SecurityException::class.java) { state.withAccess(scope, { true }) {} }
        }
    }

    @Test fun workspaceSharingCanRunBesideTheEngine() {
        val store = Store()
        store.workspace(true)
        assertEquals(1, store.prepareCalls)
        assertEquals("result", store.state.withAccess("workspace", { false }) { "result" })
        store.state.requireRuntimeAvailable()
        assertFalse(store.state.rootMaintenanceEnabled)
    }

    @Test fun persistedMaintenanceMustBeReverifiedAfterProcessRestart() {
        val state = SafShareState(rootMaintenance = true)
        assertTrue(state.rootMaintenanceEnabled)
        assertFalse(state.rootMaintenanceReady)
        assertThrows(RootMaintenanceActiveException::class.java) { state.requireRuntimeAvailable() }
        assertThrows(SecurityException::class.java) { state.withAccess("rootfs", { true }) {} }
        state.confirmRootStopped()
        assertEquals(17, state.withAccess("rootfs", { true }) { 17 })
    }

    @Test fun runtimeSafetyIsRecheckedForEveryRootOperation() {
        val store = Store()
        store.root(true)
        var safe = true
        assertEquals(1, store.state.withAccess("rootfs", { safe }) { 1 })
        safe = false
        assertThrows(SecurityException::class.java) { store.state.withAccess("rootfs", { safe }) {} }
        safe = true
        assertEquals(2, store.state.withAccess("rootfs", { safe }) { 2 })
    }

    @Test fun strictStopFailureCannotPersistOrExposeMaintenance() {
        val store = Store()
        val failure = IOException("process observation unavailable")
        assertSame(failure, assertThrows(IOException::class.java) { store.root(true) { throw failure } })
        assertTrue(store.writes.isEmpty())
        assertFalse(store.state.rootMaintenanceEnabled)
        assertFalse(store.state.runtimeBlocked)
        store.state.requireRuntimeAvailable()
    }

    @Test fun admissionBarrierRejectsStartsDuringTheStopCheckAndAlwaysReleases() {
        val store = Store()
        store.root(true) {
            assertTrue(store.state.runtimeBlocked)
            assertThrows(RootMaintenanceActiveException::class.java) { store.state.requireRuntimeAvailable() }
        }
        assertTrue(store.state.runtimeBlocked)
        assertTrue(store.state.rootMaintenanceReady)
        store.root(false) { fail("disabling does not need a stop check") }
        assertFalse(store.state.runtimeBlocked)
        assertEquals(listOf("rootfs"), store.revoked)
        assertFalse(store.state.rootMaintenanceReady)
        store.state.requireRuntimeAvailable()
    }

    @Test fun failedEnableCommitClosesAndRollsBackThePreferenceCache() {
        val store = Store()
        store.saves = false
        assertThrows(SafShareSaveException::class.java) { store.root(true) }
        assertEquals(listOf("rootfs" to true, "rootfs" to false), store.writes)
        assertEquals(listOf("rootfs"), store.revoked)
        assertEquals(listOf("rootfs"), store.changed)
        assertFalse(store.state.rootMaintenanceEnabled)
        assertFalse(store.state.runtimeBlocked)
        store.saves = true
        store.root(true)
        assertTrue(store.state.rootMaintenanceReady)
    }

    @Test fun failedDisableAlsoRetiresTheLiveGenerationAndCanBeRetried() {
        val store = Store(workspace = true)
        val old = store.state.generation("workspace")
        store.saves = false
        assertThrows(SafShareSaveException::class.java) { store.workspace(false) }
        assertFalse(store.state.workspaceEnabled)
        assertTrue(store.state.generation("workspace") > old)
        assertEquals(listOf("workspace"), store.revoked)
        store.saves = true
        store.workspace(false)
        store.workspace(true)
        assertThrows(SecurityException::class.java) {
            store.state.withAccess("workspace", { true }, old) {}
        }
    }

    @Test fun closeAndReopenNeverResurrectAnOldDescriptor() {
        val store = Store()
        for (scope in listOf("workspace", "rootfs")) {
            if (scope == "workspace") store.workspace(true) else store.root(true)
            val epoch = store.state.withAccess(scope, { true }) { store.state.generation(scope) }
            if (scope == "workspace") store.workspace(false) else store.root(false)
            if (scope == "workspace") store.workspace(true) else store.root(true)
            assertThrows(SecurityException::class.java) { store.state.withAccess(scope, { true }, epoch) {} }
            assertEquals(3, store.state.withAccess(scope, { true }, store.state.generation(scope)) { 3 })
        }
    }

    @Test fun closingOneScopeDoesNotRetireTheOtherScopesDescriptor() {
        val store = Store(workspace = true)
        store.root(true)
        val workspace = store.state.generation("workspace")
        store.root(false)
        assertEquals(7, store.state.withAccess("workspace", { false }, workspace) { 7 })
        store.root(true)
        val root = store.state.generation("rootfs")
        store.workspace(false)
        assertEquals(8, store.state.withAccess("rootfs", { true }, root) { 8 })
    }

    @Test fun repeatingAnEnableKeepsCurrentDescriptorsValid() {
        val store = Store(workspace = true)
        val epoch = store.state.generation("workspace")
        store.workspace(true)
        assertEquals(4, store.state.withAccess("workspace", { false }, epoch) { 4 })
    }

    @Test fun unknownScopeCannotFallThroughToRootAccess() {
        val state = SafShareState(workspace = true, rootMaintenance = true)
        state.confirmRootStopped()
        for (scope in listOf("", "root", "rootfs:/", "workspace:/", "WORKSPACE")) {
            assertThrows(IllegalArgumentException::class.java) { state.generation(scope) }
            assertThrows(IllegalArgumentException::class.java) { state.withAccess(scope, { true }) {} }
        }
    }

    @Test fun prepareFailureDoesNotPublishAPreferenceOrGrant() {
        val store = Store()
        assertThrows(IOException::class.java) {
            store.state.setWorkspace(true, { fail("must not persist"); true },
                prepare = { throw IOException("workspace parent is unavailable") },
                revoke = { fail("no grant was created") },
                changed = { fail("no state changed") },
            )
        }
        assertFalse(store.state.workspaceEnabled)
    }

    @Test fun persistenceExceptionStillClosesTheScope() {
        val state = SafShareState(workspace = true)
        val failure = IOException("disk full")
        var revokes = 0
        var changes = 0
        val error = assertThrows(SafShareSaveException::class.java) {
            state.setWorkspace(false, { throw failure }, {}, { revokes++ }, { changes++ })
        }
        assertSame(failure, error.cause)
        assertFalse(state.workspaceEnabled)
        assertEquals(1, revokes)
        assertEquals(1, changes)
    }

    @Test fun revocationFailureDoesNotReopenTheServerGate() {
        val state = SafShareState(workspace = true)
        var notifications = 0
        assertThrows(SecurityException::class.java) {
            state.setWorkspace(false, { true }, {}, { throw SecurityException("grant failure") }, { notifications++ })
        }
        assertFalse(state.workspaceEnabled)
        assertEquals(1, notifications)
        assertThrows(SecurityException::class.java) { state.withAccess("workspace", { true }) {} }
    }

    @Test fun anInFlightWriteFinishesBeforeCloseAndNoOldWriteCanFollow() {
        val state = SafShareState(workspace = true)
        val epoch = state.generation("workspace")
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val closing = CountDownLatch(1)
        val writes = AtomicInteger()
        val pool = Executors.newFixedThreadPool(2)
        try {
            val first = pool.submit {
                state.withAccess("workspace", { true }, epoch) {
                    entered.countDown()
                    check(release.await(5, TimeUnit.SECONDS))
                    writes.incrementAndGet()
                }
            }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            val close = pool.submit {
                closing.countDown()
                state.setWorkspace(false, { true }, {}, {}, {})
            }
            assertTrue(closing.await(5, TimeUnit.SECONDS))
            assertFalse(close.isDone)
            release.countDown()
            first.get(5, TimeUnit.SECONDS)
            close.get(5, TimeUnit.SECONDS)
            assertEquals(1, writes.get())
            assertThrows(SecurityException::class.java) {
                state.withAccess("workspace", { true }, epoch) { writes.incrementAndGet() }
            }
            assertEquals(1, writes.get())
        } finally {
            release.countDown()
            pool.shutdownNow()
        }
    }
}
