package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class PlanInvocationTest {
    private fun owner() = (PhoneTasks().begin() as PhoneTasks.Begin.Go).owner
    private fun plan() = PhonePlan(listOf(PlanStep(PlanAction.Read)))

    @Test fun anInterruptedPreparationReturnsItsLateReadyExactlyOnce() {
        val invocation = PlanInvocation()
        val stopped = PhonePlanResult(PlanOutcome.STOPPED, 1)
        var begins = 0
        val closed = mutableListOf<PhonePlanResult>()
        assertTrue(invocation.closeOnce(stopped))
        invocation.attach({ begins++ }, closed::add)
        assertFalse(invocation.begin())
        assertFalse(invocation.closeOnce(PhonePlanResult(PlanOutcome.DONE)))
        assertEquals(0, begins)
        assertEquals(listOf(stopped), closed)
    }

    @Test fun bodyTimeoutAndLateCompletionUseTheSameTerminalAndOriginalOwner() {
        val invocation = PlanInvocation()
        val prepared = plan().attachInvocation(invocation)
        val original = owner()
        val finished = mutableListOf<PhonePlanResult>()
        val recorded = mutableListOf<Triple<PhoneTasks.Owner, PhonePlan, PhonePlanResult>>()
        invocation.attach(finish = finished::add)
        val completion = PlanCallCompletion { who, source, result, _, _ -> recorded += Triple(who, source, result) }
        val timeout = PhonePlanResult(PlanOutcome.TIMEOUT, 1)
        completion.closeOnce(timeout)
        completion.bind(original, prepared)
        assertFalse(completion.begin())
        completion.closeOnce(PhonePlanResult(PlanOutcome.DONE))
        assertEquals(listOf(timeout), finished)
        assertEquals(1, recorded.size)
        assertSame(original, recorded.single().first)
        assertSame(prepared, recorded.single().second)
        assertSame(timeout, recorded.single().third)
    }

    @Test fun closeWhileTheOldBodyRunsCannotStartOrAccountAgain() {
        val executor = Executors.newSingleThreadExecutor()
        try {
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val invocation = PlanInvocation()
            var begins = 0
            val outcomes = mutableListOf<PlanOutcome>()
            invocation.attach({ begins++ }) { outcomes += it.outcome }
            val task = executor.submit {
                assertTrue(invocation.begin())
                entered.countDown()
                assertTrue(release.await(2, TimeUnit.SECONDS))
                invocation.closeOnce(PhonePlanResult(PlanOutcome.DONE))
            }
            assertTrue(entered.await(2, TimeUnit.SECONDS))
            assertTrue(invocation.closeOnce(PhonePlanResult(PlanOutcome.TIMEOUT, 1)))
            release.countDown()
            task.get(2, TimeUnit.SECONDS)
            assertFalse(invocation.begin())
            assertEquals(1, begins)
            assertEquals(listOf(PlanOutcome.TIMEOUT), outcomes)
        } finally { executor.shutdownNow() }
    }

    @Test fun twoCallsWithTheSameOwnerKeepDistinctPreparedObjects() {
        val original = owner()
        val first = PlanInvocation()
        val second = PlanInvocation()
        val firstResults = mutableListOf<PlanOutcome>()
        val secondResults = mutableListOf<PlanOutcome>()
        first.attach(finish = { firstResults += it.outcome })
        second.attach(finish = { secondResults += it.outcome })
        val a = PlanCallCompletion { _, _, _, _, _ -> }
        val b = PlanCallCompletion { _, _, _, _, _ -> }
        a.bind(original, plan().attachInvocation(first))
        b.bind(original, plan().attachInvocation(second))
        b.closeOnce(PhonePlanResult(PlanOutcome.DONE))
        a.closeOnce(PhonePlanResult(PlanOutcome.STOPPED, 1))
        assertEquals(listOf(PlanOutcome.STOPPED), firstResults)
        assertEquals(listOf(PlanOutcome.DONE), secondResults)
    }

    @Test fun aRecordingCopyDoesNotRetainThePreparedSkill() {
        val invocation = PlanInvocation()
        invocation.attach(finish = {})
        val prepared = plan().attachInvocation(invocation)
        val recorded = prepared.copy()
        assertNull(recorded.invocation)
        assertEquals(prepared, recorded)
        assertEquals(prepared.toString(), recorded.toString())
    }
}
