package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.os.Looper
import android.os.SystemClock
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaitClock

/**
 * Counts accessibility events (delivered on the main thread) so a worker thread can
 * wait for a new observation after an action without polling the tree.
 * Waiting on the main thread would block event delivery, so there it returns at once.
 */
internal class EventClock : RuntimeWaitClock {
    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
    private val lock = Object() // java.lang.Object for wait / notifyAll

    @Volatile var count = 0L
        private set

    /** Revision of the latest content/text event, including events without a package name. */
    @Volatile var contentRevision = 0L
        private set

    @Volatile var lastAt = 0L
        private set

    @Volatile var lastPackage: String? = null
        private set

    /** Package → [count] at its latest content/text-change event. */
    private val contentAt = java.util.concurrent.ConcurrentHashMap<String, Long>()

    fun tick(packageName: CharSequence?, content: Boolean = false) {
        synchronized(lock) {
            count++
            if (content) contentRevision = count
            lastAt = SystemClock.uptimeMillis()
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

    override fun nowMs(): Long = SystemClock.uptimeMillis()

    override fun stamp(): RuntimeWaitClock.Stamp = synchronized(lock) {
        RuntimeWaitClock.Stamp(count, lastAt)
    }

    override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
        if (Looper.myLooper() == Looper.getMainLooper()) return
        synchronized(lock) {
            while (count == since) {
                val left = deadlineMs - SystemClock.uptimeMillis()
                if (left <= 0 || cancelled()) return
                // Cancellation is checked without recapturing the tree between events.
                lock.wait(minOf(left, 100))
            }
        }
    }

    /** Sleeps up to [ms] in short slices, waking early on [cancelled]. */
    fun pause(ms: Long, cancelled: () -> Boolean = { false }) {
        if (Looper.myLooper() == Looper.getMainLooper()) return
        val end = SystemClock.uptimeMillis() + ms
        synchronized(lock) {
            while (true) {
                val left = end - SystemClock.uptimeMillis()
                if (left <= 0 || cancelled()) return
                lock.wait(minOf(left, 50))
            }
        }
    }
}
