package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.ActionDeadline
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.LockSupport

/** The actual one-shot coordinate start posted to main. Never waits or calls Binder under its lock. */
internal class CoordinateDispatch(
    private val caller: Thread,
    private val current: () -> Boolean,
    private val admission: ((() -> Boolean) -> Boolean),
    private val deadline: ActionDeadline? = null,
    private val revalidate: () -> Boolean = { true },
    private val dispatch: () -> Boolean,
) : Runnable {
    private enum class Phase { QUEUED, CLAIMED, CANCELLED, FINISHED }
    private val lock = Any()
    private var phase = Phase.QUEUED
    private val done = CountDownLatch(1)
    @Volatile private var sent = false

    override fun run() {
        // A window event may require a fresh local tree. Never do that IO under Tasks/ticket locks.
        if (synchronized(lock) { phase != Phase.QUEUED || caller.isInterrupted }) { cancelQueued(); return }
        val ready = try { revalidate() } catch (_: Throwable) { false }
        if (!ready) { cancelQueued(); return }
        // admission owns the original Tasks lock; claim only reads memory and owns this ticket.
        val claimed = try { admission {
            synchronized(lock) {
                if (phase != Phase.QUEUED || caller.isInterrupted || !current()) false
                else { phase = Phase.CLAIMED; true }
            }
        }
        } catch (_: Throwable) { cancelQueued(); return }
        if (!claimed) { cancelQueued(); return }
        try { sent = deadline?.permits() != false && dispatch() } catch (_: Throwable) { sent = false }
        finally { synchronized(lock) { phase = Phase.FINISHED }; done.countDown(); LockSupport.unpark(caller) }
    }

    fun cancelQueued(): Boolean = synchronized(lock) {
        if (phase != Phase.QUEUED) return false
        phase = Phase.CANCELLED; done.countDown(); LockSupport.unpark(caller); true
    }

    /** Once claimed, drain this same start body; interruption never re-posts or cancels half a start. */
    fun awaitStart(timeoutMs: Long): Boolean {
        var interrupted = false
        val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs)
        try {
            while (done.count != 0L) {
                if (Thread.currentThread().isInterrupted) {
                    // park does NOT clear the interrupt bit. First seal QUEUED under the
                    // same lock as claim, then clear it only to drain an already-claimed body.
                    cancelQueued()
                    interrupted = true
                    Thread.interrupted()
                }
                if (done.count == 0L) break
                val remaining = deadline - System.nanoTime()
                if (remaining <= 0L) {
                    cancelQueued()
                    if (done.count != 0L) LockSupport.park(this) // CLAIMED: the original body must finish.
                } else LockSupport.parkNanos(this, remaining)
            }
            return sent
        } finally {
            cancelQueued() // A reused worker cannot reactivate a late queued Runnable.
            if (interrupted) Thread.currentThread().interrupt()
        }
    }
}

/** A rejected admission never reached the physical send and must not claim a partial effect. */
internal fun coordinateFailureMessage(attempted: Boolean): String = if (attempted)
    "系统未确认手势完成；可能已产生部分效果，请先读屏，不要直接重试。" // l10n:keep agent gesture result
else "没有发出手势，请重新读屏（带截图）后再试。" // l10n:keep agent gesture result
