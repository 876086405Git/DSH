package io.github.ccch1mneyyy.dsh_app.phone.runtime

import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

class RuntimeDriverWaitTest {
    @Test fun aLocalActionYieldClearsAnEarlierReasonWithoutChangingTheBudget() {
        val waits = RuntimeDriverWait()
        val result = waits.within(RuntimeWait({ 1_000 }, timeoutMs = 200)) {
            val scope = waits.current()!!
            scope.record(20, WaitedFor.EXPECT, listOf(PlanCandidate(1, "same", "button")))
            scope.record(5, WaitedFor.NONE)
            scope.recordLocalActionYield()
            assertEquals(175L, scope.limit(3_000))
            "retained frame"
        }
        assertEquals(25L, result.waitMs)
        assertEquals(WaitedFor.NONE, result.waitedFor)
        assertTrue(result.candidates.isEmpty())
        assertTrue(result.yieldedForLocalAction)
        assertFalse(waits.within(RuntimeWait({ 1_000 })) { "next invocation" }.yieldedForLocalAction)
    }

    @Test fun nestedLocalActionYieldsPropagateOnBothExitPaths() {
        for (fail in listOf(false, true)) {
            val waits = RuntimeDriverWait()
            val result = waits.within(RuntimeWait({ 1_000 })) {
                val outer = waits.current()!!
                outer.record(20, WaitedFor.STABLE)
                val invoke = {
                    waits.within(RuntimeWait({ 100 })) {
                        waits.current()!!.record(7, WaitedFor.NONE)
                        waits.current()!!.recordLocalActionYield()
                        if (fail) throw IllegalStateException("closed")
                    }
                }
                if (fail) assertThrows(IllegalStateException::class.java) { invoke() } else invoke()
                assertSame(outer, waits.current())
            }
            assertEquals(27L, result.waitMs)
            assertEquals(WaitedFor.NONE, result.waitedFor)
            assertTrue(result.yieldedForLocalAction)
            assertNull(waits.current())
        }
    }

    @Test fun multipleDriverWaitsAreCountedOnceAndKeepTheLastMeaningfulReason() {
        val waits = RuntimeDriverWait()
        val candidates = listOf(PlanCandidate(3, "same", "button"))
        val result = waits.within(RuntimeWait({ 1_000 })) {
            val scope = waits.current()!!
            scope.record(20, WaitedFor.STABLE)
            scope.record(5, WaitedFor.NONE)
            scope.record(30, WaitedFor.EXPECT, candidates)
            "action receipt"
        }
        assertEquals("action receipt", result.value)
        assertEquals(55L, result.waitMs)
        assertEquals(WaitedFor.EXPECT, result.waitedFor)
        assertEquals(candidates, result.candidates)
        assertNull(waits.current())
    }

    @Test fun aNestedScopeRestoresItsCallerAndPropagatesItsWaitAndStopOnBothExitPaths() {
        for (fail in listOf(false, true)) {
            val waits = RuntimeDriverWait()
            val original = RuntimeWait({ 1_000 })
            val nested = RuntimeWait({ 100 })
            val stop = RuntimeStop(PlanOutcome.SENSITIVE, "protected capture")
            val result = waits.within(original) {
                val outer = waits.current()!!
                outer.record(20, WaitedFor.STABLE)
                val invoke = {
                    waits.within(nested) {
                        assertSame(nested, waits.current()!!.request)
                        waits.current()!!.record(30, WaitedFor.EXPECT)
                        waits.current()!!.recordStop(stop)
                        if (fail) throw IllegalStateException("closed")
                    }
                }
                if (fail) assertThrows(IllegalStateException::class.java) { invoke() } else invoke()
                assertSame(outer, waits.current())
                assertSame(original, waits.current()!!.request)
                assertSame(stop, outer.stop)
                outer.record(5, WaitedFor.NONE)
            }
            assertEquals(55L, result.waitMs)
            assertEquals(WaitedFor.EXPECT, result.waitedFor)
            assertSame(stop, result.stop)
            assertNull(waits.current())
        }
    }

    @Test fun theFirstStopWinsOverLaterAndNestedStopsWithoutLeakingToTheNextInvocation() {
        val waits = RuntimeDriverWait()
        val first = RuntimeStop(PlanOutcome.SENSITIVE, "first protected capture")
        val later = RuntimeStop(PlanOutcome.DENIED, "later refusal")
        val result = waits.within(RuntimeWait({ 1_000 })) {
            val outer = waits.current()!!
            outer.recordStop(first)
            outer.recordStop(later)
            val nested = waits.within(RuntimeWait({ 100 })) {
                waits.current()!!.recordStop(later)
                "nested receipt"
            }
            assertSame(later, nested.stop)
            assertSame(first, outer.stop)
            "outer receipt"
        }
        assertSame(first, result.stop)
        assertEquals("outer receipt", result.value)
        assertNull(waits.current())
        val next = waits.within(RuntimeWait({ 1_000 })) { "next receipt" }
        assertNull(next.stop)
    }

    @Test fun repeatedWaitsCannotResetTheExplicitStepBudgetOrTheTotalBudget() {
        val waits = RuntimeDriverWait()
        var remaining = 1_000L
        waits.within(RuntimeWait({ remaining }, timeoutMs = 200)) {
            val scope = waits.current()!!
            assertEquals(200L, scope.limit(3_000))
            scope.record(150, WaitedFor.STABLE)
            assertEquals(50L, scope.limit(3_000))
            remaining = 20
            assertEquals(20L, scope.limit(3_000))
            scope.record(50, WaitedFor.TIMEOUT)
            assertEquals(0L, scope.limit(3_000))
        }
        waits.within(RuntimeWait({ 4_000 })) {
            waits.current()!!.record(900, WaitedFor.STABLE)
            // No per-step override: each existing phase retains its own default window.
            assertEquals(1_200L, waits.current()!!.limit(1_200))
        }
    }

    @Test fun unmeasuredCountersStayUnknownAndMeasuredCountersAccumulate() {
        val waits = RuntimeDriverWait()
        val unknown = waits.within(RuntimeWait({ 1_000 })) { "unmeasured" }
        assertNull(unknown.waitEventCount)
        assertNull(unknown.treeNodeVisits)
        val measured = waits.within(RuntimeWait({ 1_000 })) {
            waits.current()!!.recordEvents(0)
            waits.current()!!.recordNodes(3)
            waits.within(RuntimeWait({ 500 })) {
                waits.current()!!.recordEvents(2)
                waits.current()!!.recordNodes(7)
            }
            waits.current()!!.recordEvents(1)
        }
        assertEquals(3L, measured.waitEventCount)
        assertEquals(10L, measured.treeNodeVisits)
    }

    @Test fun concurrentWorkersCannotBorrowEachOthersConditions() {
        val waits = RuntimeDriverWait()
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val failure = AtomicReference<Throwable?>()
        val first = RuntimeWait({ 100 })
        val second = RuntimeWait({ 200 })
        val thread = Thread {
            try {
                waits.within(first) {
                    entered.countDown()
                    check(release.await(2, TimeUnit.SECONDS))
                    assertSame(first, waits.current()!!.request)
                }
                assertNull(waits.current())
            } catch (error: Throwable) { failure.set(error) }
        }
        thread.start()
        try {
            assertTrue(entered.await(2, TimeUnit.SECONDS))
            assertNull(waits.current())
            waits.within(second) { assertSame(second, waits.current()!!.request) }
            assertNull(waits.current())
        } finally {
            release.countDown()
            thread.join(2_000)
        }
        assertFalse(thread.isAlive)
        failure.get()?.let { throw AssertionError(it) }
    }
}
