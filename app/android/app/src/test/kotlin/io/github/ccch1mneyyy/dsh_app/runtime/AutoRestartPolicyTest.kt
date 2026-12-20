package io.github.ccch1mneyyy.dsh_app.runtime

import org.junit.Assert.*
import org.junit.Test

class AutoRestartPolicyTest {
    @Test fun usesThreeDelaysWithinTenMinutes() {
        val now = 1_000_000L
        assertEquals(5_000L, SafePolicy.autoRestartDelay(FailureKind.KILLED, 137, 60_001L, emptyList(), now))
        assertEquals(15_000L, SafePolicy.autoRestartDelay(FailureKind.KILLED, 137, 60_001L, listOf(now - 1), now))
        assertEquals(45_000L, SafePolicy.autoRestartDelay(FailureKind.KILLED, 137, 60_001L, listOf(now - 2, now - 1), now))
        assertNull(SafePolicy.autoRestartDelay(FailureKind.KILLED, 137, 60_001L, listOf(now - 3, now - 2, now - 1), now))
        assertEquals(5_000L, SafePolicy.autoRestartDelay(FailureKind.KILLED, 137, 60_001L, listOf(now - 600_000), now))
    }

    @Test fun restartsUnexpectedZeroExitWithBackoffAndNoSafeModeStrike() {
        val now = 1_000_000L
        val failure = CrashClassifier.classify(
            exitCode = 0,
            readyAt = now - 90_000L,
            now = now,
            wallClock = 2_000_000L,
            tail = emptyList(),
            safeMode = false,
        )
        assertEquals(FailureKind.KILLED, failure.kind)
        assertFalse(failure.kind.counts)
        val outcome = SafePolicy.onFailure(SafeState.OFF, 0, failure, autoSafe = true)
        assertEquals(SafeState.OFF, outcome.state)
        assertEquals(0, outcome.strikes)
        assertFalse(outcome.restartSafe)

        assertEquals(5_000L, SafePolicy.autoRestartDelay(failure.kind, 0, 90_000L, emptyList(), now, expected = false))
        assertEquals(15_000L, SafePolicy.autoRestartDelay(failure.kind, 0, 90_000L, listOf(now - 10_000L), now, expected = false))
        assertEquals(45_000L, SafePolicy.autoRestartDelay(failure.kind, 0, 90_000L, listOf(now - 20_000L, now - 10_000L), now, expected = false))
        assertNull(SafePolicy.autoRestartDelay(failure.kind, 0, 90_000L, listOf(now - 30_000L, now - 20_000L, now - 10_000L), now, expected = false))
        assertEquals(5_000L, SafePolicy.autoRestartDelay(failure.kind, 0, 90_000L, listOf(now - 600_000L), now, expected = false))
    }

    @Test fun intentionalStopNeverAutoRestarts() {
        val now = 1_000_000L
        for (code in listOf(0, 137, 143)) {
            assertNull(SafePolicy.autoRestartDelay(FailureKind.KILLED, code, 90_000L, emptyList(), now, expected = true))
        }
    }

    @Test fun rejectsEarlyAndFatalExitsAndPreservesSafeModeGate() {
        val now = 1_000_000L
        for (code in listOf(0, 137)) {
            for (up in listOf(null, 0L, 59_999L, 60_000L)) {
                assertNull(SafePolicy.autoRestartDelay(FailureKind.KILLED, code, up, emptyList(), now))
            }
        }
        for (kind in FailureKind.entries.filter { it != FailureKind.KILLED }) {
            assertNull(SafePolicy.autoRestartDelay(kind, 1, 90_000L, emptyList(), now))
            assertNull(SafePolicy.autoRestartDelay(kind, 0, 90_000L, emptyList(), now))
        }

        val fatal = CrashClassifier.classify(
            exitCode = 1,
            readyAt = null,
            now = now,
            wallClock = 2_000_000L,
            tail = listOf("dsh: startup failed: required row missing"),
            safeMode = false,
        )
        assertEquals(FailureKind.STARTUP_FAILED, fatal.kind)
        assertNull(SafePolicy.autoRestartDelay(fatal.kind, fatal.exitCode, null, emptyList(), now))
        val first = SafePolicy.onFailure(SafeState.OFF, 0, fatal, autoSafe = true)
        assertEquals(SafeState.OFF, first.state)
        assertEquals(1, first.strikes)
        assertFalse(first.restartSafe)
        val second = SafePolicy.onFailure(first.state, first.strikes, fatal, autoSafe = true)
        assertEquals(SafeState.ON, second.state)
        assertEquals(2, second.strikes)
        assertTrue(second.restartSafe)
        assertEquals(SafePolicy.REASON_AUTO, second.reason)

        val probation = SafePolicy.onFailure(SafeState.PROBATION, 0, fatal, autoSafe = true)
        assertEquals(SafeState.ON, probation.state)
        assertTrue(probation.restartSafe)
        assertEquals(SafePolicy.REASON_PROBATION, probation.reason)
    }
}
