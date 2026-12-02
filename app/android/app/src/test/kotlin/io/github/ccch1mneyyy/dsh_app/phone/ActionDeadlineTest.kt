package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class ActionDeadlineTest {
    @Test fun anAbsentDeadlineDoesNotSampleAnotherClock() {
        val gate = ActionDeadline(null) { error("no absolute deadline was supplied") }
        assertTrue(gate.permits())
        gate.check()
        gate.beforeAction()
        assertFalse(gate.blocked)
    }

    @Test fun theExactBoundaryRefusesBeforeAnyPhysicalAttempt() {
        val gate = ActionDeadline(100L) { 100L }
        val failure = assertThrows(ActionDeadline.Reached::class.java) { gate.beforeAction() }
        assertFalse(failure.actionAttempted)
        assertTrue(gate.blocked)
    }

    @Test fun timeSpentResolvingATargetDoesNotExtendTheOriginalDeadline() {
        var now = 90L
        val gate = ActionDeadline(100L) { now }
        assertTrue(gate.permits())
        now = 104L // A fresh tree or focus lookup consumed the parent's remaining time.
        val failure = assertThrows(ActionDeadline.Reached::class.java) { gate.beforeAction() }
        assertEquals(100L, gate.deadlineElapsedMs)
        assertFalse(failure.actionAttempted)
    }

    @Test fun aPriorFocusAttemptIsRetainedWhenWritingWouldStartTooLate() {
        var now = 98L
        val gate = ActionDeadline(100L) { now }
        val calls = mutableListOf<String>()
        gate.beforeAction()
        calls += "focus"
        now = 102L
        val failure = assertThrows(ActionDeadline.Reached::class.java) {
            gate.beforeAction()
            calls += "setText"
        }
        assertEquals(listOf("focus"), calls)
        assertTrue(failure.actionAttempted)
    }

    @Test fun anAcceptedWriteDoesNotAuthorizeALaterSubmitAfterTheDeadline() {
        var now = 98L
        val gate = ActionDeadline(100L) { now }
        val calls = mutableListOf<String>()
        gate.beforeAction()
        calls += "setText"
        now = 102L // Readback finishes later; it is not a new allowance for Enter.
        val failure = assertThrows(ActionDeadline.Reached::class.java) {
            gate.beforeAction()
            calls += "enter"
        }
        assertEquals(listOf("setText"), calls)
        assertTrue(failure.actionAttempted)
    }

    @Test fun aCompletedActionIsNotReclassifiedByALaterClockValue() {
        var now = 99L
        val gate = ActionDeadline(100L) { now }
        gate.beforeAction()
        now = 101L // Receiving its ACK does not call the next-action gate.
        assertFalse(gate.blocked)
        assertEquals(101L, now)
    }

    @Test fun aBlockedCallCannotBeRevivedByAChangedClockSample() {
        var now = 100L
        val gate = ActionDeadline(100L) { now }
        assertFalse(gate.permits())
        now = 99L
        assertFalse(gate.permits())
        assertTrue(gate.blocked)
    }

    @Test fun aResourceCheckDoesNotClaimThatAnAppActionWasAttempted() {
        var now = 99L
        val gate = ActionDeadline(100L) { now }
        gate.check()
        now = 100L
        val failure = assertThrows(ActionDeadline.Reached::class.java) { gate.check() }
        assertFalse(failure.actionAttempted)
    }
}
