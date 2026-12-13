package io.github.ccch1mneyyy.dsh_app.phone.background

import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock

/** Owns the actual peer connection from registration through the final live node and close. */
internal class TreeTransactions<C : Any>(private val close: (C) -> Boolean) {
    class CleanupPending : Exception()
    private val lock = ReentrantLock()
    private var pending: Pair<Any, C>? = null

    // A new request may finish the previous teardown, never repeat its body. A reentrant
    // call is still inside a live transaction, not a chance to close its connection.
    private fun drain(): Boolean {
        if (lock.holdCount != 1) return false
        val old = pending ?: return true
        val closed = try { close(old.second) } catch (_: Exception) { false }
        if (!closed) return false
        pending = null
        return true
    }

    // Preview polling must not issue unregister RPCs on every frame.
    fun isIdle(): Boolean = lock.withLock { pending == null }
    fun ready(): Boolean = lock.withLock { drain() }
    fun closeOwned(scope: Any): Boolean = lock.withLock {
        pending?.first !== scope || drain()
    }

    fun <T> read(scope: Any, create: () -> C, body: (C) -> T): T = lock.withLock {
        if (!drain()) throw CleanupPending()
        val connection = create()
        pending = scope to connection
        try { body(connection) }
        finally {
            if (!drain()) throw CleanupPending()
        }
    }
}
