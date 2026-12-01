package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import java.util.PriorityQueue

/** A single deterministic device timeline. Only the worker (or the idle model) advances it. */
internal class BenchmarkClock {
    private data class Event(val at: Long, val order: Long, val accessibility: Boolean, val apply: () -> Unit)
    private val events = PriorityQueue(compareBy<Event>({ it.at }, { it.order }))
    private var nextOrder = 0L
    @Volatile var now = 1L
        private set
    var eventCount = 0L
        private set
    var lastEventAt = 0L
        private set
    var waitMs = 0L
        private set

    fun schedule(afterMs: Long, accessibility: Boolean = true, apply: () -> Unit = {}) {
        require(afterMs >= 0)
        events += Event(now + afterMs, nextOrder++, accessibility, apply)
    }

    fun advance(ms: Long) {
        require(ms >= 0)
        val end = now + ms
        while (events.peek()?.at?.let { it <= end } == true) {
            val event = events.remove()
            now = event.at
            event.apply()
            if (event.accessibility) {
                eventCount++
                lastEventAt = now
            }
        }
        now = end
    }

    fun waitFor(ms: Long) {
        waitMs += ms
        advance(ms)
    }

    /**
     * Discrete-event form of the baseline EventClock.settle contract. This does not execute
     * Android's EventClock: it removes Object.wait/uptime/Looper, retaining its two deadlines.
     */
    fun settle(since: Long, firstMs: Long = 1_500, quietMs: Long = 300, maxMs: Long = 3_000): Boolean {
        val start = now
        val firstDeadline = start + minOf(firstMs, maxMs)
        val deadline = start + maxMs
        while (eventCount == since && now < firstDeadline) {
            val next = minOf(events.peek()?.at ?: firstDeadline, firstDeadline)
            waitFor(next - now)
        }
        if (eventCount == since) return false
        while (now < deadline && now < lastEventAt + quietMs) {
            val next = minOf(events.peek()?.at ?: deadline, lastEventAt + quietMs, deadline)
            waitFor(next - now)
        }
        return true
    }
}
