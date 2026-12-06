package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class PhoneTasksIdleTest {
    private class Fixture {
        var now = 1_000L
        val tasks = PhoneTasks(clock = { now })
        val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
        val visual = VisualScope.Main(Any(), Any(), 7, "example.app")

        init {
            assertTrue(tasks.confirmIfCurrent(owner, "example.app", waiveTask = true,
                grant = PhoneTasks.grantKey("example.app", "first-in-app")))
            assertTrue(tasks.syncVisualScope(owner, PhoneScreen.MAIN, visual))
            assertTrue(tasks.confirmVisualIfCurrent(owner, visual))
        }

        fun assertApproved() {
            assertTrue(tasks.isCurrent(owner))
            assertTrue(tasks.isApproved("example.app"))
            assertTrue(tasks.hasGrant("example.app", "first-in-app"))
            assertTrue(tasks.isWaived)
            assertTrue(tasks.hasVisualGrant(owner, visual))
        }

        fun assertRevoked() {
            assertFalse(tasks.isCurrent(owner))
            assertFalse(tasks.isApproved("example.app"))
            assertFalse(tasks.hasGrant("example.app", "first-in-app"))
            assertFalse(tasks.isWaived)
            assertFalse(tasks.hasVisualGrant(owner, visual))
        }
    }

    @Test fun approvalsSurviveAThreeMinuteBreakAndExpireAfterThirtyMinutes() {
        val f = Fixture()
        f.now += 3 * 60_000L + 1
        assertFalse(f.tasks.expireIdle())
        f.assertApproved()
        f.now = 1_000L + 30 * 60_000L
        assertFalse(f.tasks.expireIdle())
        f.assertApproved()
        f.now++
        assertTrue(f.tasks.expireIdle())
        f.assertRevoked()
    }

    @Test fun anotherCallKeepsTheSameTaskAndRestartsItsIdleClock() {
        val f = Fixture()
        f.now += 29 * 60_000L
        val next = f.tasks.begin() as PhoneTasks.Begin.Go
        assertFalse(next.newTask)
        assertEquals(f.owner.taskId, next.taskId)
        f.now += 29 * 60_000L
        assertFalse(f.tasks.expireIdle())
        f.assertApproved()
        f.now += 60_001L
        assertTrue(f.tasks.expireIdle())
        f.assertRevoked()
    }

    @Test fun aCallAfterThirtyIdleMinutesStartsWithoutTheOldApprovals() {
        val f = Fixture()
        f.now += 30 * 60_000L + 1
        val next = f.tasks.begin() as PhoneTasks.Begin.Go
        assertTrue(next.newTask)
        assertNotEquals(f.owner.taskId, next.taskId)
        f.assertRevoked()
    }

    @Test fun userStopImmediatelyRevokesApprovalsAndKeepsTheThirtySecondHold() {
        val f = Fixture()
        f.now += 4 * 60_000L
        f.tasks.stop("user stopped")
        f.assertRevoked()
        assertTrue(f.tasks.snapshot().stopped)
        f.now += 29_999L
        assertTrue(f.tasks.begin() is PhoneTasks.Begin.Refused)
        // A user retry extends the existing hold, as before.
        f.now += 30_000L
        assertTrue((f.tasks.begin() as PhoneTasks.Begin.Go).newTask)
    }

    @Test fun screenOffAndDisableImmediatelyRevokeApprovals() {
        for (source in listOf(PhoneTasks.StopSource.SCREEN_OFF, PhoneTasks.StopSource.ENVIRONMENT)) {
            val f = Fixture()
            f.now += 4 * 60_000L
            val change = f.tasks.stopActiveDeferred("screen off or control disabled", source)
            f.tasks.publish(change)
            f.assertRevoked()
            assertTrue(f.tasks.snapshot().stopped)
            f.now += 29_999L
            assertTrue(f.tasks.begin() is PhoneTasks.Begin.Refused)
            f.now++
            assertTrue((f.tasks.begin() as PhoneTasks.Begin.Go).newTask)
        }
    }

    @Test fun aShortBreakDoesNotAskForTheSameAppAgain() {
        var now = 1_000L
        var confirmations = 0
        val tasks = PhoneTasks(clock = { now })
        val ui = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision {
                confirmations++
                return Decision.ALLOW_APP_FOR_TASK
            }
            override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("unexpected handoff")
            override fun status(text: String?) = Unit
        }
        val safety = SafetyGate({ PhonePolicies() }, tasks, { ui })
        repeat(2) {
            val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
            val verdict = safety.checkPlanApps(mapOf("example.app" to "Example"))
            assertTrue(safety.resolve(verdict, SerialWorker.Scope(), owner) is SafetyGate.Result.Go)
            now += 3 * 60_000L + 1
        }
        assertEquals(1, confirmations)
    }
}
