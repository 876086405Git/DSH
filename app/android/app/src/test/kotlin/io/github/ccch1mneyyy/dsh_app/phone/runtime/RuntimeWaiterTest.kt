package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ActionObservations
import io.github.ccch1mneyyy.dsh_app.phone.a11y.CollectionWaitPolicy
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenObservation
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenVerdict
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiNode
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiWindow
import io.github.ccch1mneyyy.dsh_app.phone.a11y.WindowKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RuntimeWaiterTest {
    private data class Event(val at: Long, val content: String)
    private class Clock(events: List<Event>, var content: String = "old") : RuntimeWaitClock {
        private val events = ArrayDeque(events)
        var now = 0L
        var reads = 0
        var stopAt: Long? = null
        private var revision = 0L
        private var lastAt = 0L
        override fun nowMs() = now
        override fun stamp() = RuntimeWaitClock.Stamp(revision, lastAt)
        override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
            if (revision != since) return
            val event = events.firstOrNull()
            val at = minOf(deadlineMs, event?.at ?: Long.MAX_VALUE, stopAt ?: Long.MAX_VALUE)
            check(at >= now) { "wait cannot go backwards: $at < $now" }
            now = at
            if (event != null && event.at == at) {
                content = events.removeFirst().content
                lastAt = at
                revision++
            }
        }
        fun read(): String { reads++; return content }
    }

    private fun wait(clock: Clock, expect: ((String) -> Boolean)? = null, unfinishedMs: Long = 0) =
        RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { clock.stopAt?.let { clock.now >= it } == true }, read = clock::read,
            ready = { it.isNotEmpty() }, same = { a, b -> a == b }, changed = { it != "old" },
            expect = expect, unfinishedMs = unfinishedMs)

    private fun observation(content: String, textNodes: Int = 5): ScreenObservation {
        val bounds = Box(0, 0, 400, 800)
        return ScreenObservation("example.app", listOf(UiWindow(1, WindowKind.APP,
            "example.app", null, bounds, UiNode(bounds = bounds, children = (0 until textNodes).map {
                UiNode(text = "line $it", bounds = bounds)
            }))), bounds, false, false, false, listOf(content))
    }

    @Test fun aPageChangedBeforeDispatchDoesNotMasqueradeAsTheActionsResponse() {
        val published = observation("published page")
        val dispatch = observation("page before click")
        val baseline = ActionObservations(published, dispatch).waitBaseline
        val clock = Clock(listOf(Event(500, "click response")), "page before click")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = { observation(clock.read()) }, ready = { true },
            same = { a, b -> a.sameState(b) }, changed = { baseline != null && !it.sameState(baseline) })
        assertEquals("must wait for the actual post-click response", observation("click response").elements, result.value.elements)
        assertEquals(600L, result.waitMs)
        assertEquals(3, clock.reads)
    }

    @Test fun aPublishedSnapshotCannotSupplyAMissingPhysicalDispatchBaseline() {
        for (first in listOf(800L, 1_500L)) {
            val baseline = ActionObservations(observation("published page"), null).waitBaseline
            val clock = Clock(emptyList(), "page before key or launch")
            val result = RuntimeWaiter(clock).await(since = 0, firstMs = first, quietMs = 300, timeoutMs = 3_000,
                cancelled = { false }, read = { observation(clock.read()) }, ready = { true },
                same = { a, b -> a.sameState(b) }, changed = { baseline != null && !it.sameState(baseline) })
            assertEquals(first, result.waitMs)
            assertEquals(2, clock.reads)
        }
    }

    @Test fun aChangedRowOnANonRepeatedPageAlsoRetainsTheOriginalQuietWindow() {
        val policy = CollectionWaitPolicy(repeatedPage = false)
        val clock = Clock(listOf(Event(20, "first item|placeholder"), Event(200, "first item|second item")), "first item")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = policy.firstMs,
            quietMs = policy.quietMs, timeoutMs = policy.timeoutMs,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { policy.allowEarlyStable && it != "first item" })
        assertEquals(listOf("first item", "second item"), result.value.split('|'))
        assertEquals(550L, result.waitMs)
    }

    @Test fun anOldCanvasObservationCannotMakeTheNewActionsEmptyTreeUsable() {
        val observations = ActionObservations(observation("old canvas", 0), observation("before click"))
        assertFalse(observations.previousPoorTree)
        val clock = Clock(listOf(Event(250, "loaded")), "")
        val baseline = observations.waitBaseline!!
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = { val content = clock.read(); observation(content, if (content.isEmpty()) 0 else 5) },
            ready = { !it.poorTree || observations.previousPoorTree }, same = { a, b -> a.sameState(b) },
            changed = { !it.sameState(baseline) }, unfinishedMs = 1_600)
        assertEquals(listOf("loaded"), result.value.elements)
        assertEquals(350L, result.waitMs)
        assertEquals(3, clock.reads)
    }

    @Test fun aLoadingRowCannotUseTheLastCollectionPageBeforeItsDataArrives() {
        val policy = CollectionWaitPolicy(repeatedPage = true)
        val clock = Clock(listOf(Event(20, "first item|loading"), Event(500, "first item|second item")), "first item")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = policy.firstMs,
            quietMs = policy.quietMs, timeoutMs = policy.timeoutMs,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { policy.allowEarlyStable && it != "first item" })
        // This is the last admitted page; returning a placeholder here cannot be repaired by another scroll.
        val lastPage = result.value.split('|')
        assertEquals(listOf("first item", "second item"), lastPage)
        assertTrue("the old repeated-page loading allowance must not disappear", result.waitMs >= 1_150L)
    }

    @Test fun changedPageFinishesAfterTwoEqualObservations() {
        val clock = Clock(listOf(Event(20, "new")))
        val result = wait(clock)
        assertEquals(120L, result.waitMs)
        assertEquals(WaitedFor.STABLE, result.waitedFor)
        assertEquals("new", result.value)
        assertEquals(3, clock.reads)
        assertEquals(320L, legacyWait(listOf(20)))
    }

    @Test fun noEventAndNoResponseKeepsTheOriginalAllowance() {
        val clock = Clock(emptyList())
        assertEquals(legacyWait(emptyList()), wait(clock).waitMs)
        assertEquals(1_500L, clock.now)
        assertEquals(2, clock.reads)
    }

    @Test fun aFirstKeyWithoutAPreActionObservationKeepsTheOriginalAllowance() {
        val clock = Clock(emptyList(), "current screen")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { false }) // No pre-action observation is not evidence of a changed screen.
        assertEquals(legacyWait(emptyList()), result.waitMs)
        assertEquals(1_500L, result.waitMs)
        assertEquals(2, clock.reads)
    }

    @Test fun synchronousChangeWithoutAnEventDoesNotWaitForAnEventThatWillNeverCome() {
        val clock = Clock(emptyList(), "new")
        assertEquals(100L, wait(clock).waitMs)
        assertEquals(2, clock.reads)
        assertEquals(1_500L, legacyWait(emptyList()))
    }

    @Test fun duplicateContentEventsDoNotResetAChangedObservation() {
        val events = (20L..3_000L step 20).map { Event(it, "new") }
        val clock = Clock(events)
        assertEquals(120L, wait(clock).waitMs)
        assertEquals(3_000L, legacyWait(events.map { it.at }))
        assertEquals(7, clock.reads)
    }

    @Test fun duplicateEventsWithoutAVisibleResponseDoNotFinishEarlierThanBefore() {
        val events = (20L..3_000L step 20).map { Event(it, "old") }
        val clock = Clock(events)
        val result = wait(clock)
        assertEquals(legacyWait(events.map { it.at }), result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertEquals("old", result.value)
    }

    @Test fun changingContentRestartsTheTwoSampleConfirmation() {
        val clock = Clock(listOf(Event(20, "first"), Event(90, "second"), Event(170, "final")))
        assertEquals(270L, wait(clock).waitMs)
        assertEquals("final", clock.content)
    }

    @Test fun anEmptyStartupTreeDoesNotCountAsStable() {
        val events = listOf(Event(20, ""), Event(250, "loaded"))
        val clock = Clock(events, "")
        val result = wait(clock, unfinishedMs = 1_600)
        assertEquals(350L, result.waitMs)
        assertEquals("loaded", result.value)
        assertEquals(WaitedFor.STABLE, result.waitedFor)
        assertEquals(550L, legacyWait(events.map { it.at }))
    }

    @Test fun aTreeThatStaysEmptyRetainsTheOldRetryBudgetWithoutPeriodicReads() {
        val clock = Clock(emptyList(), "")
        val result = wait(clock, unfinishedMs = 1_600)
        assertEquals(3_100L, result.waitMs)
        assertEquals(legacyWait(emptyList()) + 4 * 400L, result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertEquals(3, clock.reads)
    }

    @Test fun slowEmptyReadsCannotRestartTheWholeUnfinishedAllowance() {
        for (readyAt in listOf(4_300L, 4_599L, 4_600L, 4_700L, null)) {
            val events = listOfNotNull(Event(1_800, ""), readyAt?.let { Event(it, "ready") })
            val clock = Clock(events, "")
            val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300,
                timeoutMs = 3_000, unfinishedMs = 1_600, cancelled = { false },
                read = {
                    if (clock.reads == 0) {
                        // An event arrives during capture; its cursor requests the second read.
                        clock.awaitChange(0, 1_900) { false }
                        clock.now = 1_900
                    } else if (clock.reads == 1) clock.now += 1_900
                    clock.read()
                }, ready = { it.isNotEmpty() }, same = { a, b -> a == b }, changed = { false })
            val inTime = readyAt != null && readyAt < 4_600
            assertEquals("event at $readyAt", if (inTime) WaitedFor.STABLE else WaitedFor.TIMEOUT, result.waitedFor)
            assertEquals("event at $readyAt", minOf(readyAt ?: Long.MAX_VALUE, 4_600L), result.waitMs)
            assertEquals("event at $readyAt", 3, clock.reads)
        }
    }

    @Test fun anUnusableReadWithoutRetryAllowanceDoesNotSpinAtTheFirstDeadline() {
        val clock = Clock(emptyList(), "")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = { clock.now += 5; clock.read() }, ready = { false },
            same = { a, b -> a == b }, changed = { true })
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertEquals(1_505L, result.waitMs)
        assertEquals(2, clock.reads)
    }

    @Test fun aPartialResultGetsOneFreshReadInsideTheOriginalWindow() {
        for (refresh in listOf(false, true)) {
            val clock = Clock(emptyList(), "partial")
            val result = RuntimeWaiter(clock).await(since = 0, firstMs = 250, quietMs = 150, timeoutMs = 3_000,
                cancelled = { false }, read = { clock.read(); if (clock.reads == 3) "complete" else "partial" },
                ready = { it == "complete" }, same = { a, b -> a == b }, changed = { true },
                refreshIncomplete = refresh)
            assertEquals(if (refresh) "complete" else "partial", result.value)
            assertEquals(if (refresh) 3 else 2, clock.reads)
            assertEquals(250L, result.waitMs)
            assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        }
    }

    @Test fun aPartialRefreshDoesNotStartAnotherWaitOrCrossAnExpiredWindow() {
        for (timeout in listOf(250L, 3_000L)) {
            val clock = Clock(emptyList(), "partial")
            val result = RuntimeWaiter(clock).await(since = 0, firstMs = 250, quietMs = 150, timeoutMs = timeout,
                cancelled = { false }, read = clock::read, ready = { false },
                same = { a, b -> a == b }, changed = { true }, refreshIncomplete = true)
            assertEquals("partial", result.value)
            assertEquals(if (timeout == 250L) 2 else 3, clock.reads)
            assertEquals(250L, result.waitMs)
            assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        }
    }

    @Test fun aPartialRefreshUsesOnlyTheRemainingCaptureBudget() {
        val clock = Clock(emptyList(), "partial")
        val budgets = mutableListOf<Long>()
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 250, quietMs = 150, timeoutMs = 300,
            cancelled = { false }, read = {
                val budget = (300 - clock.now).coerceAtMost(2_000)
                budgets += budget
                clock.read()
                if (clock.reads == 3) clock.now += budget
                "partial"
            }, ready = { false }, same = { a, b -> a == b }, changed = { true }, refreshIncomplete = true)
        assertEquals(listOf(300L, 50L, 50L), budgets)
        assertEquals(3, clock.reads)
        assertEquals(300L, result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
    }

    @Test fun collectionKeepsItsLoadingAllowanceEvenWhenItemsChange() {
        val policy = CollectionWaitPolicy(repeatedPage = true)
        val clock = Clock(listOf(Event(20, "loading"), Event(500, "loaded")))
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = policy.firstMs,
            quietMs = policy.quietMs, timeoutMs = policy.timeoutMs,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { policy.allowEarlyStable && it == "loaded" })
        assertEquals(1_650L, result.waitMs)
        assertEquals("loaded", result.value)
        assertEquals(4, clock.reads)
    }

    @Test fun anUnreadableStateCanSettleWithoutPretendingItVerifiesAnAction() {
        val bounds = Box(0, 0, 400, 800)
        val before = ScreenObservation("example.app", listOf(UiWindow(1, WindowKind.APP,
            "example.app", null, bounds, null)), bounds, false, false, false, listOf("button"))
        // A hidden root has no readable window or package, but that metadata can still stop changing.
        val hidden = ScreenObservation(null, emptyList(), bounds, null, true, false, emptyList())
        val clock = Clock(listOf(Event(20, "hidden")))
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = { if (clock.read() == "hidden") hidden else before },
            ready = { true }, same = { a, b -> a.sameState(b) }, changed = { !it.sameState(before) })
        assertEquals(120L, result.waitMs)
        assertEquals(3, clock.reads)
        assertFalse(result.value.comparableTo(before))
        assertFalse(result.value.reusableCoordinates(before))
        assertEquals(ScreenVerdict.UNVERIFIABLE, ScreenVerdict.note(result.value.comparableTo(before),
            result.value.changedFrom(before), null, false))
    }

    @Test fun anAlreadyUnreadableStateIsNotEvidenceOfAResponse() {
        val before = ScreenObservation(null, emptyList(), Box(0, 0, 400, 800), null,
            true, false, emptyList())
        val clock = Clock(emptyList())
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = { clock.read(); before }, ready = { true },
            same = { a, b -> a.sameState(b) }, changed = { !it.sameState(before) })
        assertEquals(1_500L, result.waitMs)
        assertEquals(2, clock.reads)
        assertFalse(result.value.comparableTo(before))
    }

    @Test fun aConditionFinishesOnTheMatchingEvent() {
        val clock = Clock(listOf(Event(350, "done")))
        val result = wait(clock, expect = { it == "done" })
        assertEquals(350L, result.waitMs)
        assertEquals(WaitedFor.EXPECT, result.waitedFor)
        assertEquals(2, clock.reads)
    }

    @Test fun aConditionAlreadySatisfiedDoesNotWait() {
        val clock = Clock(emptyList(), "done")
        assertEquals(0L, wait(clock, expect = { it == "done" }).waitMs)
        assertEquals(1, clock.reads)
    }

    @Test fun aMissingConditionOnlyReadsInitiallyAndAtItsDeadline() {
        val clock = Clock(emptyList())
        val result = wait(clock, expect = { it == "done" })
        assertEquals(3_000L, result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertEquals(2, clock.reads)
    }

    @Test fun aLateEventDuringReadIsNotLost() {
        val clock = Clock(listOf(Event(20, "done")))
        var first = true
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = {
                val old = clock.read()
                if (first) { first = false; clock.awaitChange(0, 20) { false } }
                old
            }, ready = { true }, same = { a, b -> a == b }, changed = { true }, expect = { it == "done" })
        assertEquals(20L, result.waitMs)
        assertEquals(2, clock.reads)
    }

    @Test fun aMatchingConditionMustFinishWithinTheWaitAndRespectCancellation() {
        val clock = Clock(emptyList(), "done")
        fun checkAt(end: Long, cancel: Boolean): RuntimeWaitResult<String> {
            clock.now = 0
            var cancelled = false
            return RuntimeWaiter(clock).await(since = 0, firstMs = 300, quietMs = 100, timeoutMs = 100,
                cancelled = { cancelled }, read = clock::read, ready = { true }, same = { a, b -> a == b },
                changed = { true }, expect = { clock.now = end; cancelled = cancel; true })
        }
        assertEquals(WaitedFor.EXPECT, checkAt(100, false).waitedFor)
        assertEquals(WaitedFor.TIMEOUT, checkAt(101, false).waitedFor)
        try {
            checkAt(25, true)
            throw AssertionError("expected cancellation")
        } catch (_: InterruptedException) {
            assertEquals(3, clock.reads)
        }
    }

    @Test fun cancellationWhileCheckingAStableTreeStopsTheWait() {
        val clock = Clock(emptyList(), "ready")
        var cancelled = false
        var secondReadChecks = 0
        try {
            RuntimeWaiter(clock).await(since = 0, firstMs = 300, quietMs = 100, timeoutMs = 500,
                cancelled = { cancelled }, read = clock::read, ready = {
                    if (clock.reads == 2 && ++secondReadChecks == 2) cancelled = true
                    true
                }, same = { a, b -> a == b }, changed = { true })
            throw AssertionError("expected cancellation")
        } catch (_: InterruptedException) {
            assertEquals(2, clock.reads)
        }
    }

    @Test fun repeatedEventsDuringMatchingReadsDoNotExtendTheConditionWait() {
        val clock = Clock((1..40).map { Event(it * 5L, "ready") }, "ready")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 60, quietMs = 30, timeoutMs = 200,
            cancelled = { false }, read = {
                clock.read().also { clock.awaitChange(clock.stamp().count, clock.now + 5) { false } }
            }, ready = { true }, same = { a, b -> a == b }, changed = { true }, expect = { it == "ready" })
        assertEquals(WaitedFor.EXPECT, result.waitedFor)
        assertEquals(1, clock.reads)
        assertEquals(5L, result.waitMs)
    }

    @Test fun cancellationStopsBeforeAnotherRead() {
        val clock = Clock(emptyList()).apply { stopAt = 80 }
        try {
            wait(clock, expect = { false })
            throw AssertionError("expected cancellation")
        } catch (_: InterruptedException) {
            assertEquals(80L, clock.now)
            assertEquals(1, clock.reads)
        }
    }

    @Test fun readsConsumeTheSameDeadline() {
        val clock = Clock(emptyList())
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 100,
            cancelled = { false }, read = { clock.now += 101; "done" }, ready = { true },
            same = { a, b -> a == b }, changed = { true }, expect = { it == "done" })
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertTrue(result.waitMs >= 100)
    }

    @Test fun aLocalCandidateYieldsOnItsEventWithoutClaimingThePendingCondition() {
        val clock = Clock(listOf(Event(20, "跳过")))
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { it != "old" }, expect = { it == "done" }, yieldForLocalAction = { it == "跳过" })
        assertEquals("跳过", result.value)
        assertEquals(20L, result.waitMs)
        assertEquals(2, clock.reads)
        assertEquals(WaitedFor.NONE, result.waitedFor)
        assertTrue(result.yieldedForLocalAction)
    }

    @Test fun anExistingCandidateDoesNotNeedAStabilityRead() {
        val clock = Clock(emptyList(), "跳过")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { true }, yieldForLocalAction = { it == "跳过" })
        assertEquals(0L, result.waitMs)
        assertEquals(1, clock.reads)
        assertEquals(WaitedFor.NONE, result.waitedFor)
        assertTrue(result.yieldedForLocalAction)
    }

    @Test fun aReadableDismissalCanYieldEvenWhenThePageIsTooSparseForStability() {
        val clock = Clock(emptyList(), "跳过")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = { clock.now = 1_500; clock.read() }, ready = { false },
            same = { a, b -> a == b }, changed = { true }, yieldForLocalAction = { it == "跳过" })
        assertEquals(1_500L, result.waitMs)
        assertEquals(1, clock.reads)
        assertEquals(WaitedFor.NONE, result.waitedFor)
        assertTrue(result.yieldedForLocalAction)
    }

    @Test fun theActualConditionWinsBeforeLocalCandidateDetection() {
        val clock = Clock(emptyList(), "跳过")
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { true }, expect = { it == "跳过" },
            yieldForLocalAction = { error("the requested condition already finished") })
        assertEquals(0L, result.waitMs)
        assertEquals(WaitedFor.EXPECT, result.waitedFor)
        assertFalse(result.yieldedForLocalAction)
        assertEquals(1, clock.reads)
    }

    @Test fun aMissedCandidatePreservesTheOriginalReadAndWaitCounts() {
        val clock = Clock(listOf(Event(20, "new")))
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 3_000,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { it != "old" }, yieldForLocalAction = { false })
        assertEquals(120L, result.waitMs)
        assertEquals(3, clock.reads)
        assertEquals(WaitedFor.STABLE, result.waitedFor)
        assertFalse(result.yieldedForLocalAction)
    }

    @Test fun aReadThatUsesTheDeadlineCannotYieldItsLocalCandidate() {
        val clock = Clock(emptyList())
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 100,
            cancelled = { false }, read = { clock.now = 100; clock.read() }, ready = { true },
            same = { a, b -> a == b }, changed = { true }, expect = { false },
            yieldForLocalAction = { error("no local action after the deadline") })
        assertEquals(100L, result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertFalse(result.yieldedForLocalAction)
    }

    @Test fun cancellationDuringAConditionCheckPreventsLocalCandidateDetection() {
        val clock = Clock(emptyList())
        var cancelled = false
        try {
            RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 100,
                cancelled = { cancelled }, read = clock::read, ready = { true },
                same = { a, b -> a == b }, changed = { true }, expect = { cancelled = true; false },
                yieldForLocalAction = { error("no local action after cancellation") })
            throw AssertionError("expected cancellation")
        } catch (_: InterruptedException) {
            assertEquals(1, clock.reads)
        }
    }

    @Test fun candidateDetectionCannotRunPastTheDeadlineAndStillYield() {
        val clock = Clock(emptyList())
        val result = RuntimeWaiter(clock).await(since = 0, firstMs = 1_500, quietMs = 300, timeoutMs = 100,
            cancelled = { false }, read = clock::read, ready = { true }, same = { a, b -> a == b },
            changed = { true }, yieldForLocalAction = { clock.now = 100; true })
        assertEquals(100L, result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertFalse(result.yieldedForLocalAction)
    }

    /** The original first-event/quiet-gap policy, driven by the same event timeline. */
    private fun legacyWait(events: List<Long>): Long {
        var last = 0L
        var at = 0
        while (at == 0) {
            val next = events.getOrNull(at)
            if (next == null || next > 1_500) return 1_500
            last = next
            at++
        }
        while (true) {
            val end = minOf(last + 300, 3_000)
            val next = events.getOrNull(at)
            if (next == null || next >= end) return end
            last = next
            at++
        }
    }
}
