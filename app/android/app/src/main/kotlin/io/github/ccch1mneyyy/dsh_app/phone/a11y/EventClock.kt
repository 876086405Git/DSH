package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.os.Looper
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaitClock

/**
 * Counts accessibility events (delivered on the main thread) so a worker thread can
 * wait for a new observation after an action without polling the tree.
 * Waiting on the main thread would block event delivery, so there it returns at once.
 */
internal class EventClock(private val uptimeMillis: () -> Long = SystemClock::uptimeMillis) : RuntimeWaitClock {
    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
    private val lock = Object() // java.lang.Object for wait / notifyAll

    @Volatile var count = 0L
        private set

    /** Last event that can move a coordinate target within its window. */
    @Volatile var coordinateRevision = 0L
        private set

    @Volatile var lastAt = 0L
        private set

    @Volatile var lastPackage: String? = null
        private set

    /** Package → [count] at its latest content/text-change event. */
    private val contentAt = java.util.concurrent.ConcurrentHashMap<String, Long>()

    fun tick(packageName: CharSequence?, eventType: Int?) {
        val content = eventType == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED ||
            eventType == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED
        synchronized(lock) {
            count++
            if (content || eventType == AccessibilityEvent.TYPE_VIEW_SCROLLED) coordinateRevision = count
            lastAt = uptimeMillis()
            if (packageName != null) {
                val pkg = packageName.toString()
                lastPackage = pkg
                if (content) contentAt[pkg] = count
            }
            lock.notifyAll()
        }
    }

    /**
     * The app reported a content or text change after [since]. Some apps draw what matters
     * (a calculator's display) in views whose text never reaches the tree, but still send these.
     */
    fun contentChangedSince(packageName: String?, since: Long): Boolean =
        packageName != null && (contentAt[packageName] ?: Long.MIN_VALUE) > since

    override fun nowMs(): Long = uptimeMillis()

    override fun stamp(): RuntimeWaitClock.Stamp = synchronized(lock) {
        RuntimeWaitClock.Stamp(count, lastAt)
    }

    override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
        if (Looper.myLooper() == Looper.getMainLooper()) return
        synchronized(lock) {
            while (count == since) {
                val left = deadlineMs - uptimeMillis()
                if (left <= 0 || cancelled()) return
                // Cancellation is checked without recapturing the tree between events.
                lock.wait(minOf(left, 100))
            }
        }
    }

    /** Sleeps up to [ms] in short slices, waking early on [cancelled]. */
    fun pause(ms: Long, cancelled: () -> Boolean = { false }) {
        if (Looper.myLooper() == Looper.getMainLooper()) return
        val end = uptimeMillis() + ms
        synchronized(lock) {
            while (true) {
                val left = end - uptimeMillis()
                if (left <= 0 || cancelled()) return
                lock.wait(minOf(left, 50))
            }
        }
    }
}
