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

    @Test fun warningSnapshotsBelongOnlyToThePlanKnownBeforeCompletion() {
        val prepared = PhonePlanParser.parse("""{"steps":[{"do":"read","extra":true}]}""")
        for (lateBind in listOf(false, true)) {
            val recorded = mutableListOf<PhonePlanResult>()
            val completion = PlanCallCompletion { _, _, result, _, _ -> recorded += result }
            if (!lateBind) completion.bind(owner(), prepared)
            val expected = if (lateBind) emptyList() else prepared.warnings
            assertEquals(expected, completion.warnings)
            val terminal = PhonePlanResult(PlanOutcome.TIMEOUT, 1, warnings = completion.warnings)
            assertSame(terminal, completion.closeOnce(terminal))
            if (lateBind) completion.bind(owner(), prepared)
            assertEquals(expected, completion.warnings)
            assertSame(terminal, recorded.single())
            assertSame(terminal, completion.closeOnce(PhonePlanResult(PlanOutcome.DONE)))
            assertEquals(1, recorded.size)
            assertFalse(completion.begin())
        }
    }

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

    @Test fun refusalAfterTheCallerSnapshotReachesBothCompletionConsumers() {
        for (lateBind in listOf(false, true)) {
            val finished = mutableListOf<PhonePlanResult>()
            val recorded = mutableListOf<PhonePlanResult>()
            val invocation = PlanInvocation()
            invocation.attach(finish = finished::add)
            val prepared = plan().attachInvocation(invocation)
            val completion = PlanCallCompletion { _, _, result, _, _ -> recorded += result }
            if (!lateBind) completion.bind(owner(), prepared)
            val snapshot = PhonePlanResult(PlanOutcome.TIMEOUT, 1)

            completion.markSourceReadDenied()
            completion.closeOnce(snapshot)
            if (lateBind) completion.bind(owner(), prepared)

            assertTrue(recorded.single().sourceReadDenied)
            assertEquals(snapshot, recorded.single().copy(sourceReadDenied = false))
            assertSame(recorded.single(), finished.single())
            assertFalse(completion.begin())
            completion.closeOnce(PhonePlanResult(PlanOutcome.DONE))
            assertEquals(1, recorded.size)
            assertEquals(1, finished.size)
        }
    }

    @Test fun aRefusalAfterCloseCannotReviseTheTerminalOfALateReady() {
        val finished = mutableListOf<PhonePlanResult>()
        val recorded = mutableListOf<PhonePlanResult>()
        val invocation = PlanInvocation()
        invocation.attach(finish = finished::add)
        val completion = PlanCallCompletion { _, _, result, _, _ -> recorded += result }
        val snapshot = PhonePlanResult(PlanOutcome.TIMEOUT, 1)
        completion.closeOnce(snapshot)
        completion.markSourceReadDenied()
        completion.bind(owner(), plan().attachInvocation(invocation))
        completion.closeOnce(PhonePlanResult(PlanOutcome.DONE, sourceReadDenied = true))

        assertSame(snapshot, recorded.single())
        assertSame(snapshot, finished.single())
        assertFalse(recorded.single().sourceReadDenied)
        assertFalse(completion.begin())
    }

    @Test fun anUnchangedTerminalRetainsItsIdentityWithOrWithoutARefusal() {
        for ((denied, marked) in listOf(false to false, true to false, true to true)) {
            val finished = mutableListOf<PhonePlanResult>()
            val recorded = mutableListOf<PhonePlanResult>()
            val invocation = PlanInvocation()
            invocation.attach(finish = finished::add)
            val completion = PlanCallCompletion { _, _, result, _, _ -> recorded += result }
            completion.bind(owner(), plan().attachInvocation(invocation))
            val snapshot = PhonePlanResult(PlanOutcome.TIMEOUT, 1, sourceReadDenied = denied)
            if (marked) completion.markSourceReadDenied()
            completion.closeOnce(snapshot)

            assertSame(snapshot, recorded.single())
            assertSame(snapshot, finished.single())
        }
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
