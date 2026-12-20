package io.github.ccch1mneyyy.dsh_app.phone.background

import org.junit.Assert.*
import org.junit.Test

class BackgroundDisplayReleaseTest {
    @Test fun taskIdsForDisplaySelectsLeafBeforeRootAndNeverTouchesDefaultOrOtherDisplays() {
        val rows = listOf(
            BackgroundDisplayRelease.RootTask(displayId = 0, taskId = 1, childTaskIds = intArrayOf(10)),
            BackgroundDisplayRelease.RootTask(displayId = 3, taskId = 2, childTaskIds = intArrayOf(20)),
            BackgroundDisplayRelease.RootTask(displayId = 2, taskId = 30, childTaskIds = intArrayOf(31, 32, -1)),
            BackgroundDisplayRelease.RootTask(displayId = 2, taskId = 31, childTaskIds = intArrayOf()),
            BackgroundDisplayRelease.RootTask(displayId = 2, taskId = -1, childTaskIds = intArrayOf(33)),
        )
        assertEquals(listOf(31, 32, 30, 33), BackgroundDisplayRelease.taskIdsForDisplay(2, rows))
        assertTrue(BackgroundDisplayRelease.taskIdsForDisplay(0, rows).isEmpty())
        assertTrue(BackgroundDisplayRelease.taskIdsForDisplay(-1, rows).isEmpty())
    }

    @Test fun drainDisplayTasksRemovesAppTasksAndWaitsUntilEmpty() {
        var now = 1_000L
        var reads = 0
        val removed = mutableListOf<Int>()
        val sleeps = mutableListOf<Long>()
        val empty = BackgroundDisplayRelease.drainDisplayTasks(
            displayId = 2,
            readTasks = {
                reads++
                if (reads <= 2) listOf(
                    BackgroundDisplayRelease.RootTask(displayId = 0, taskId = 999, childTaskIds = intArrayOf(999)),
                    BackgroundDisplayRelease.RootTask(displayId = 2, taskId = 42, childTaskIds = intArrayOf(42)),
                ) else emptyList()
            },
            removeTask = { id -> removed += id; true },
            nowMs = { now },
            sleepMs = { ms -> sleeps += ms; now += ms },
        )
        assertTrue(empty)
        assertEquals(listOf(42), removed)
        assertEquals(listOf(50L, 50L), sleeps)
    }

    @Test fun drainDisplayTasksDoesNotBlockForeverOnUnremovableStubOrUnreadableQuery() {
        var now = 5_000L
        val stubAttempts = mutableListOf<Int>()
        val stubSleeps = mutableListOf<Long>()
        val stubResult = BackgroundDisplayRelease.drainDisplayTasks(
            displayId = 2,
            readTasks = { listOf(BackgroundDisplayRelease.RootTask(2, 77, intArrayOf(77))) },
            removeTask = { id -> stubAttempts += id; false },
            nowMs = { now },
            sleepMs = { ms -> stubSleeps += ms; now += ms },
        )
        assertFalse(stubResult)
        assertEquals(listOf(77), stubAttempts)
        assertTrue(stubSleeps.isEmpty())

        var mixedReads = 0
        val mixedAttempts = mutableListOf<Int>()
        val mixedSleeps = mutableListOf<Long>()
        val mixedResult = BackgroundDisplayRelease.drainDisplayTasks(
            displayId = 2,
            readTasks = {
                mixedReads++
                if (mixedReads == 1) listOf(
                    BackgroundDisplayRelease.RootTask(2, 42, intArrayOf(42)),
                    BackgroundDisplayRelease.RootTask(2, 77, intArrayOf(77)),
                ) else listOf(BackgroundDisplayRelease.RootTask(2, 77, intArrayOf(77)))
            },
            removeTask = { id -> mixedAttempts += id; id == 42 },
            nowMs = { now },
            sleepMs = { ms -> mixedSleeps += ms; now += ms },
        )
        assertFalse(mixedResult)
        assertEquals(listOf(42, 77), mixedAttempts)
        assertEquals(listOf(50L), mixedSleeps)

        assertFalse(BackgroundDisplayRelease.drainDisplayTasks(
            displayId = 2,
            readTasks = { throw IllegalStateException("unreadable ATMS") },
            removeTask = { error("must not remove when query failed") },
            nowMs = { now },
            sleepMs = { error("must not sleep when query failed") },
        ))

        var timeoutNow = 0L
        val timeoutResult = BackgroundDisplayRelease.drainDisplayTasks(
            displayId = 2,
            readTasks = { listOf(BackgroundDisplayRelease.RootTask(2, 88, intArrayOf(88))) },
            removeTask = { true },
            nowMs = { timeoutNow },
            sleepMs = { ms -> timeoutNow += ms },
            timeoutMs = 120L,
        )
        assertFalse(timeoutResult)
        assertEquals(120L, timeoutNow)
    }
}
