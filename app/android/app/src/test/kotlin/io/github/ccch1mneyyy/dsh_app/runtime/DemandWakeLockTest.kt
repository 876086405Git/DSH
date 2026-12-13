package io.github.ccch1mneyyy.dsh_app.runtime

import org.junit.Assert.*
import org.junit.Test

class DemandWakeLockTest {
    private class FakeClockScheduler {
        var acquires = 0
        var releases = 0
        var acquireResult = true
        var pendingDelayMs: Long? = null
        var pendingTask: Runnable? = null
        var schedules = 0
        var cancels = 0

        fun gate(graceMs: Long = 8_000L) = DemandWakeLock(
            idleGraceMs = graceMs,
            acquire = {
                acquires++
                acquireResult
            },
            release = { releases++ },
            schedule = { delay, task ->
                schedules++
                pendingDelayMs = delay
                pendingTask = task
            },
            cancel = { task ->
                cancels++
                if (pendingTask === task) {
                    pendingTask = null
                    pendingDelayMs = null
                }
            },
        )

        fun firePending() {
            val task = pendingTask ?: return
            pendingTask = null
            pendingDelayMs = null
            task.run()
        }
    }

    @Test fun idleNeverAcquiresAndActiveAcquiresOnce() {
        val fake = FakeClockScheduler()
        val gate = fake.gate()

        gate.update(false)
        assertFalse(gate.isHeld)
        assertEquals(0, fake.acquires)

        gate.update(true)
        gate.update(true)
        assertTrue(gate.isHeld)
        assertFalse(gate.isGracePending)
        assertEquals(1, fake.acquires)
        assertEquals(0, fake.releases)
    }

    @Test fun idleGraceDelaysReleaseAndNewWorkCancelsGrace() {
        val fake = FakeClockScheduler()
        val gate = fake.gate(graceMs = 8_000L)

        gate.update(true)
        gate.update(false)
        assertTrue(gate.isHeld)
        assertTrue(gate.isGracePending)
        assertEquals(8_000L, fake.pendingDelayMs)
        assertEquals(1, fake.schedules)
        assertEquals(0, fake.releases)

        // Repeated idle notifications must not reset or stack grace timers.
        gate.update(false)
        assertEquals(1, fake.schedules)

        // New work during grace cancels pending release without redundant acquire.
        gate.update(true)
        assertTrue(gate.isHeld)
        assertFalse(gate.isGracePending)
        assertEquals(1, fake.acquires)
        assertEquals(1, fake.cancels)
        assertNull(fake.pendingTask)

        // Becoming idle again schedules a fresh grace and releases when it expires.
        gate.update(false)
        assertEquals(2, fake.schedules)
        fake.firePending()
        assertFalse(gate.isHeld)
        assertFalse(gate.isGracePending)
        assertEquals(1, fake.releases)
    }

    @Test fun releaseNowReleasesImmediatelyAndCancelsGrace() {
        val fake = FakeClockScheduler()
        val gate = fake.gate(graceMs = 8_000L)

        gate.update(true)
        gate.update(false)
        val staleTask = checkNotNull(fake.pendingTask)

        gate.releaseNow()
        assertFalse(gate.isHeld)
        assertFalse(gate.isGracePending)
        assertEquals(1, fake.releases)
        assertEquals(1, fake.cancels)

        // Even if a queued task still runs, it must not double-release.
        staleTask.run()
        assertEquals(1, fake.releases)
    }

    @Test fun failedAcquireLeavesGateUnheld() {
        val fake = FakeClockScheduler().apply { acquireResult = false }
        val gate = fake.gate()

        gate.update(true)
        assertFalse(gate.isHeld)
        assertEquals(1, fake.acquires)
        gate.releaseNow()
        assertEquals(0, fake.releases)
    }

    @Test fun dshServicePolicyHoldsOnlyForRealWork() {
        assertFalse(
            dshServiceNeedsWakeLock(
                installing = false,
                phase = RuntimeController.Phase.RUNNING,
                turnRunning = false,
                phoneTaskActive = false,
                voiceDownloadActive = false,
            ),
        )
        assertTrue(
            dshServiceNeedsWakeLock(
                installing = true,
                phase = RuntimeController.Phase.NOT_INSTALLED,
                turnRunning = false,
                phoneTaskActive = false,
                voiceDownloadActive = false,
            ),
        )
        assertTrue(
            dshServiceNeedsWakeLock(
                installing = false,
                phase = RuntimeController.Phase.INSTALLING,
                turnRunning = false,
                phoneTaskActive = false,
                voiceDownloadActive = false,
            ),
        )
        assertTrue(
            dshServiceNeedsWakeLock(
                installing = false,
                phase = RuntimeController.Phase.STARTING,
                turnRunning = false,
                phoneTaskActive = false,
                voiceDownloadActive = false,
            ),
        )
        assertTrue(
            dshServiceNeedsWakeLock(
                installing = false,
                phase = RuntimeController.Phase.RUNNING,
                turnRunning = true,
                phoneTaskActive = false,
                voiceDownloadActive = false,
            ),
        )
        assertTrue(
            dshServiceNeedsWakeLock(
                installing = false,
                phase = RuntimeController.Phase.RUNNING,
                turnRunning = false,
                phoneTaskActive = true,
                voiceDownloadActive = false,
            ),
        )
        assertTrue(
            dshServiceNeedsWakeLock(
                installing = false,
                phase = RuntimeController.Phase.RUNNING,
                turnRunning = false,
                phoneTaskActive = false,
                voiceDownloadActive = true,
            ),
        )
        assertTrue(
            dshServiceNeedsWakeLock(
                installing = false,
                phase = RuntimeController.Phase.RUNNING,
                turnRunning = false,
                phoneTaskActive = false,
                voiceDownloadActive = false,
                protectionEnabled = true,
            ),
        )
    }
}
