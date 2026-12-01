package io.github.ccch1mneyyy.dsh_app.phone.runtime

import org.junit.Assert.*
import org.junit.Test

class RuntimeLaunchWaitTest {
    private class Clock(events: List<Pair<Long, String>>, var value: String = "before") : RuntimeWaitClock {
        private val events = ArrayDeque(events)
        var now = 0L
        var reads = 0
        var revision = 0L
        var lastEvent = 0L
        override fun nowMs() = now
        override fun stamp() = RuntimeWaitClock.Stamp(revision, lastEvent)
        override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
            if (revision != since) return
            val event = events.firstOrNull()
            now = minOf(deadlineMs, event?.first ?: Long.MAX_VALUE)
            if (event != null && event.first == now) {
                value = events.removeFirst().second
                lastEvent = now
                revision++
            }
        }
        fun read(): String { reads++; return value }
    }

    private fun await(clock: Clock, timeoutMs: Long = 3_000): RuntimeWaitResult<String> {
        var initial: String? = null
        return RuntimeWaiter(clock).await(
            since = 0, firstMs = 1_200, quietMs = 300, timeoutMs = timeoutMs,
            cancelled = { false }, read = { clock.read().also { if (initial == null) initial = it } },
            ready = { it.isNotEmpty() }, same = { a, b -> a == b }, changed = { it != initial }, fixedFallback = true)
    }

    @Test fun unchangedLaunchesKeepTheOriginalFixedWindowWithOrWithoutEvents() {
        val cases = listOf(emptyList(), listOf(20L to "before"),
            (20L..3_000L step 20).map { it to "before" })
        for (events in cases) {
            val clock = Clock(events)
            val result = await(clock)
            assertEquals(1_200L, result.waitMs)
            assertEquals(WaitedFor.STABLE, result.waitedFor)
        }
    }

    @Test fun aPageAlreadyChangedBeforeTheWaitDoesNotCountAsALaunchResponse() {
        val clock = Clock(emptyList(), "different from the old published page")
        val result = await(clock)
        assertEquals(1_200L, result.waitMs)
        assertEquals(2, clock.reads)
    }

    @Test fun aRealChangeDuringTheWaitCanStillFinishAfterItsConfirmation() {
        val clock = Clock(listOf(20L to "after"))
        val result = await(clock)
        assertEquals(120L, result.waitMs)
        assertEquals(WaitedFor.STABLE, result.waitedFor)
        assertEquals(3, clock.reads)
    }

    @Test fun anEmptyLaunchFrameIsNotReportedAsStableAtTheFixedDeadline() {
        val clock = Clock(emptyList(), "")
        val result = await(clock)
        assertEquals(1_200L, result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertEquals(2, clock.reads)
    }

    @Test fun anExplicitShorterDeadlineStillBoundsTheFallback() {
        val clock = Clock(emptyList())
        val result = await(clock, timeoutMs = 200)
        assertEquals(200L, result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
        assertEquals(2, clock.reads)
    }
}
