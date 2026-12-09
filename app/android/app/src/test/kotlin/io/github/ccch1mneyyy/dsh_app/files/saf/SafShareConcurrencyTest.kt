package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Test

class SafShareConcurrencyTest {
    private fun ready() = SafShareState(workspace = true, rootMaintenance = true).also { it.confirmRootStopped() }
    private fun await(latch: CountDownLatch) = assertTrue(latch.await(5, TimeUnit.SECONDS))
    private fun access(state: SafShareState, scope: String, epoch: Long = state.generation(scope)) =
        state.withAccess(scope, { true }, epoch) { 17 }

    private fun set(state: SafShareState, scope: String, enabled: Boolean, persist: (Boolean) -> Boolean = { true }) {
        if (scope == "workspace") state.setWorkspace(enabled, persist, {}, {}, {})
        else state.setRootMaintenance(enabled, {}, persist, {}, {})
    }

    @Test fun closeRequestsAreScopedCountedAndIdempotentlyReleased() {
        val state = ready()
        val epoch = state.generation("workspace")
        val first = state.requestClose("workspace")
        val second = state.requestClose("workspace")
        try {
            assertThrows(SecurityException::class.java) { access(state, "workspace") }
            assertEquals(17, access(state, "rootfs"))
            // An overlapping enable cannot erase a previously published close request.
            set(state, "workspace", true)
            first.close()
            first.close()
            assertThrows(SecurityException::class.java) { access(state, "workspace") }
        } finally {
            first.close()
            second.close()
        }
        assertEquals(17, access(state, "workspace", epoch))
        state.requestClose("rootfs").use {
            assertEquals(17, access(state, "workspace"))
            assertThrows(SecurityException::class.java) { access(state, "rootfs") }
        }
        assertEquals(17, access(state, "rootfs"))
        assertThrows(IllegalArgumentException::class.java) { state.requestClose("unknown") }
    }

    @Test fun aQueuedCloseStopsTheNextReentrantStepAndLetsCleanupFinish() {
        for (scope in listOf("workspace", "rootfs")) {
            val state = ready()
            val epoch = state.generation(scope)
            val entered = CountDownLatch(1)
            val checkpoint = CountDownLatch(1)
            val writes = AtomicInteger()
            val cleanup = AtomicInteger()
            val pool = Executors.newFixedThreadPool(2)
            try {
                val operation = pool.submit {
                    state.withAccess(scope, { true }, epoch) {
                        writes.incrementAndGet()
                        entered.countDown()
                        await(checkpoint)
                        try {
                            assertThrows(SecurityException::class.java) {
                                state.withAccess(scope, { true }, epoch) { writes.incrementAndGet() }
                            }
                        } finally { cleanup.incrementAndGet() }
                    }
                }
                await(entered)
                state.requestClose(scope).use {
                    val close = pool.submit { set(state, scope, false) }
                    assertFalse(close.isDone)
                    assertThrows(SecurityException::class.java) { access(state, scope, epoch) }
                    checkpoint.countDown()
                    operation.get(5, TimeUnit.SECONDS)
                    close.get(5, TimeUnit.SECONDS)
                }
                assertEquals(1, writes.get())
                assertEquals(1, cleanup.get())
                set(state, scope, true)
                assertThrows(SecurityException::class.java) { access(state, scope, epoch) }
                assertEquals(17, access(state, scope))
            } finally {
                checkpoint.countDown()
                pool.shutdownNow()
            }
        }
    }

    @Test fun failedCloseDoesNotLeaveAPendingRequestAfterReenable() {
        for (scope in listOf("workspace", "rootfs")) {
            val state = ready()
            val epoch = state.generation(scope)
            assertThrows(SafShareSaveException::class.java) { set(state, scope, false) { false } }
            set(state, scope, true)
            assertEquals(17, access(state, scope))
            assertThrows(SecurityException::class.java) { access(state, scope, epoch) }
        }
    }

    @Test fun mutationRetiresBothEpochsBeforeActionWithoutPretendingMaintenanceIsEnabled() {
        val state = SafShareState(workspace = true)
        val before = listOf(state.generation("workspace"), state.generation("rootfs"))
        val events = mutableListOf<String>()
        val value = state.withRootMutation(
            revoke = {
                events += "revoke"
                assertTrue(state.generation("workspace") > before[0])
                assertTrue(state.generation("rootfs") > before[1])
            },
            changed = { events += "changed" },
        ) {
            events += "action"
            assertFalse(state.runtimeBlocked)
            state.requireRuntimeAvailable()
            assertThrows(SecurityException::class.java) { access(state, "workspace") }
            assertThrows(SecurityException::class.java) { state.withDocumentCall {} }
            29
        }
        assertEquals(29, value)
        assertEquals(listOf("changed", "revoke", "action", "changed"), events)
        assertTrue(state.workspaceEnabled)
        assertFalse(state.rootMaintenanceEnabled)
        assertEquals(17, access(state, "workspace"))
        assertThrows(SecurityException::class.java) { access(state, "workspace", before[0]) }
        set(state, "rootfs", true)
        assertThrows(SecurityException::class.java) { access(state, "rootfs", before[1]) }
    }

    @Test fun mutationRequestInterruptsReentrantStepsBeforeWaitingForTheWholeOperation() {
        val state = ready()
        val entered = CountDownLatch(1)
        val requested = CountDownLatch(1)
        val finish = CountDownLatch(1)
        val changed = AtomicInteger()
        val actions = AtomicInteger()
        val pool = Executors.newFixedThreadPool(2)
        try {
            val operation = pool.submit {
                state.withAccess("workspace", { true }) {
                    entered.countDown()
                    await(requested)
                    assertThrows(SecurityException::class.java) { access(state, "workspace") }
                    assertThrows(SecurityException::class.java) { access(state, "rootfs") }
                    await(finish)
                }
            }
            await(entered)
            val mutation = pool.submit {
                state.withRootMutation({}, {
                    if (changed.incrementAndGet() == 1) requested.countDown()
                }) { actions.incrementAndGet() }
            }
            await(requested)
            assertEquals(0, actions.get())
            assertThrows(SecurityException::class.java) { access(state, "workspace") }
            assertThrows(SecurityException::class.java) { state.withDocumentCall {} }
            finish.countDown()
            operation.get(5, TimeUnit.SECONDS)
            mutation.get(5, TimeUnit.SECONDS)
            assertEquals(1, actions.get())
            assertEquals(2, changed.get())
            assertEquals(17, access(state, "workspace"))
            assertEquals(17, access(state, "rootfs"))
        } finally {
            finish.countDown()
            requested.countDown()
            pool.shutdownNow()
        }
    }

    @Test fun overlappingMutationsDoNotClearAnotherRequestsBarrier() {
        val state = SafShareState(workspace = true)
        val firstEntered = CountDownLatch(1)
        val releaseFirst = CountDownLatch(1)
        val secondRequested = CountDownLatch(1)
        val secondEntered = CountDownLatch(1)
        val releaseSecond = CountDownLatch(1)
        val pool = Executors.newFixedThreadPool(2)
        try {
            val first = pool.submit {
                state.withRootMutation({}, {}) {
                    firstEntered.countDown()
                    await(releaseFirst)
                }
            }
            await(firstEntered)
            val second = pool.submit {
                state.withRootMutation({}, { secondRequested.countDown() }) {
                    secondEntered.countDown()
                    await(releaseSecond)
                }
            }
            await(secondRequested)
            releaseFirst.countDown()
            first.get(5, TimeUnit.SECONDS)
            await(secondEntered)
            assertThrows(SecurityException::class.java) { access(state, "workspace") }
            assertFalse(state.runtimeBlocked)
            releaseSecond.countDown()
            second.get(5, TimeUnit.SECONDS)
            assertEquals(2L, state.generation("workspace"))
            assertEquals(2L, state.generation("rootfs"))
            assertEquals(17, access(state, "workspace"))
        } finally {
            releaseFirst.countDown()
            releaseSecond.countDown()
            pool.shutdownNow()
        }
    }

    @Test fun mutationFailureReleasesItsRequestAndKeepsTheOriginalError() {
        for (stage in listOf("before", "revoke", "action", "after")) {
            val state = SafShareState(workspace = true)
            val original = IOException(stage)
            val secondary = IOException("after")
            var notices = 0
            var actions = 0
            val thrown = assertThrows(IOException::class.java) {
                state.withRootMutation(
                    revoke = { if (stage == "revoke") throw original },
                    changed = {
                        notices++
                        if (stage == "before" && notices == 1 || stage == "after" && notices == 2) throw original
                        if (stage == "action" && notices == 2) throw secondary
                    },
                ) {
                    actions++
                    if (stage == "action") throw original
                }
            }
            assertSame(original, thrown)
            assertEquals(2, notices)
            assertEquals(if (stage == "before" || stage == "revoke") 0 else 1, actions)
            assertEquals(if (stage == "before") 0L else 1L, state.generation("workspace"))
            assertEquals(17, access(state, "workspace"))
            if (stage == "action") assertEquals(listOf(secondary), thrown.suppressed.toList())
        }
    }

    @Test fun documentCallHoldsTheGateThroughFrameworkPostCallWork() {
        val state = SafShareState(workspace = true)
        val kernelReturned = CountDownLatch(1)
        val mutationRequested = CountDownLatch(1)
        val finishFramework = CountDownLatch(1)
        val events = java.util.concurrent.CopyOnWriteArrayList<String>()
        val pool = Executors.newFixedThreadPool(2)
        try {
            val document = pool.submit {
                state.withDocumentCall {
                    state.withAccess("workspace", { true }) { events += "kernel" }
                    kernelReturned.countDown()
                    await(finishFramework)
                    events += "grant-and-revoke"
                }
            }
            await(kernelReturned)
            val mutation = pool.submit {
                state.withRootMutation({}, { mutationRequested.countDown() }) { events += "replace-root" }
            }
            await(mutationRequested)
            assertEquals(listOf("kernel"), events.toList())
            finishFramework.countDown()
            document.get(5, TimeUnit.SECONDS)
            mutation.get(5, TimeUnit.SECONDS)
            assertEquals(listOf("kernel", "grant-and-revoke", "replace-root"), events.toList())
        } finally {
            finishFramework.countDown()
            pool.shutdownNow()
        }
    }

    @Test fun documentCallDoesNotSubstituteForTheScopesOwnAdmissionCheck() {
        val state = ready()
        state.requestClose("workspace").use {
            state.withDocumentCall {
                assertThrows(SecurityException::class.java) { access(state, "workspace") }
                assertEquals(17, access(state, "rootfs"))
            }
        }
    }

    @Test fun overlappingMaintenanceAdmissionChangesMustAllFinish() {
        val state = SafShareState()
        state.beginRootChange()
        state.beginRootChange()
        state.endRootChange()
        assertTrue(state.runtimeBlocked)
        state.endRootChange()
        assertFalse(state.runtimeBlocked)
    }
}
