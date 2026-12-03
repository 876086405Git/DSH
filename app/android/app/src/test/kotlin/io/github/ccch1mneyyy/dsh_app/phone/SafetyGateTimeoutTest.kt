package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class SafetyGateTimeoutTest {
    private var now = 1_000L
    private val tasks = PhoneTasks(clock = { now })
    private val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
    private val scope = SerialWorker.Scope { now }
    private val requests = mutableListOf<ConfirmRequest>()
    private var answer: (ConfirmRequest) -> Decision = { request -> now += request.timeoutMs; Decision.TIMEOUT }
    private val ui = object : UserGate {
        override fun confirm(request: ConfirmRequest): Decision {
            requests += request
            return answer(request)
        }
        override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("unexpected handoff")
        override fun status(text: String?) = Unit
    }
    private val safety = SafetyGate({ PhonePolicies() }, tasks, { ui })

    @Test fun unansweredConfirmationDoesNotGrantOrRevokeTaskAuthority() {
        tasks.approve("previous.app")
        val verdict = safety.confirmation("step", "example.app", "Example", "ordinary")
        val result = safety.resolve(verdict, scope, owner) as SafetyGate.Result.No
        assertEquals("denied", result.decision)
        assertTrue(result.message.contains("用户尚未回应"))
        assertFalse(result.message.contains("用户拒绝"))
        assertEquals(1, requests.size)
        assertEquals(120_000L, scope.waited.get())
        assertEquals(0L, scope.charged(1_000, now))
        assertTrue(tasks.isCurrent(owner))
        assertTrue(tasks.isApproved("previous.app"))
        assertFalse(tasks.isApproved("example.app"))
        assertFalse(tasks.hasGrant("example.app", "ordinary"))
        assertFalse(tasks.isWaived)
        assertFalse(tasks.isStopped())
    }

    @Test fun onceOnlyTimeoutReportsNoResponseInsteadOfAnInvalidGrant() {
        val verdict = safety.confirmationOnce("step", "example.app", "Example", "once")
        val result = safety.resolve(verdict, scope, owner) as SafetyGate.Result.No
        assertEquals("denied", result.decision)
        assertTrue(result.message.contains("用户尚未回应"))
        assertFalse(requests.single().allowRound)
        assertFalse(tasks.isApproved("example.app"))
        assertTrue(tasks.isCurrent(owner))
    }

    @Test fun anExplicitDeclineStillReportsCancellation() {
        answer = { Decision.DENY }
        val result = safety.resolve(safety.confirmation("step", "example.app", "Example", "ordinary"),
            scope, owner) as SafetyGate.Result.No
        assertEquals("denied", result.decision)
        assertEquals(PhoneTasks.CANCELLED_MESSAGE + "。", result.message)
        assertEquals(0L, scope.waited.get())
        assertTrue(tasks.isCurrent(owner))
    }

    @Test fun aStoppedTaskCannotBeReportedAsMerelyUnanswered() {
        answer = { tasks.stop("stopped during confirmation"); Decision.TIMEOUT }
        val result = safety.resolve(safety.confirmation("step", "example.app", "Example", "ordinary"),
            scope, owner) as SafetyGate.Result.No
        assertEquals("stopped", result.decision)
        assertFalse(tasks.isCurrent(owner))
        assertFalse(tasks.isApproved("example.app"))
    }
}
