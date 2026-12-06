package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaitClock
import java.util.PriorityQueue
import java.util.concurrent.atomic.AtomicBoolean

/** A single deterministic device timeline. Only the worker (or the idle model) advances it. */
internal class BenchmarkClock : RuntimeWaitClock {
    private data class Event(val at: Long, val order: Long, val accessibility: Boolean,
        val type: String, val noise: Boolean, val apply: () -> Unit)
    data class Delivered(val atMs: Long, val type: String, val duringWait: Boolean, val fixtureNoise: Boolean)
    private val events = PriorityQueue(compareBy<Event>({ it.at }, { it.order }))
    private val delivered = mutableListOf<Delivered>()
    private var nextOrder = 0L
    private var waiting = false
    private val advancing = AtomicBoolean()
    private val timeMs = linkedMapOf("main_model" to 0L, "fast_model" to 0L, "capture" to 0L,
        "dispatch" to 0L, "device_wait" to 0L, "user_wait" to 0L, "unallocated" to 0L)
    @Volatile var now = 1L
        private set
    var eventCount = 0L
        private set
    var lastEventAt = 0L
        private set
    var waitMs = 0L
        private set

    fun schedule(afterMs: Long, accessibility: Boolean = true, type: String = "content_changed",
                 fixtureNoise: Boolean = false, apply: () -> Unit = {}) {
        require(afterMs >= 0)
        require(type in setOf("content_changed", "window_changed", "text_changed"))
        events += Event(now + afterMs, nextOrder++, accessibility, type, fixtureNoise, apply)
    }

    fun advance(ms: Long, category: String = "unallocated") {
        require(ms >= 0)
        require(category in timeMs)
        check(advancing.compareAndSet(false, true)) { "Nested or concurrent benchmark clock advance" }
        try {
            val end = now + ms
            while (events.peek()?.at?.let { it <= end } == true) {
                val event = events.remove()
                now = event.at
                event.apply()
                if (event.accessibility) {
                    eventCount++
                    lastEventAt = now
                    delivered += Delivered(now - 1, event.type, waiting, event.noise)
                }
            }
            now = end
            timeMs[category] = timeMs.getValue(category) + ms
        } finally { advancing.set(false) }
    }

    fun timeTotals(): Map<String, Long> {
        check(!advancing.get() && timeMs.values.sum() == now - 1) { "Incomplete benchmark time accounting" }
        return timeMs.toMap()
    }

    fun waitFor(ms: Long) {
        waitMs += ms
        check(!waiting)
        waiting = true
        try { advance(ms, "device_wait") } finally { waiting = false }
    }

    fun deliveredEvents(): List<Delivered> = delivered.toList()

    override fun nowMs() = now
    override fun stamp() = RuntimeWaitClock.Stamp(eventCount, lastEventAt)

    override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
        while (eventCount == since && now < deadlineMs && !cancelled()) {
            val next = minOf(events.peek()?.at ?: deadlineMs, deadlineMs)
            // A silent frame update advances the device but does not wake the production waiter.
            waitFor(next - now)
        }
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
