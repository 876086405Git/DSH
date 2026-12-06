package io.github.ccch1mneyyy.dsh_app.phone

/** One call's absolute elapsedRealtime deadline, checked only before a new physical action. */
internal class ActionDeadline(
    val deadlineElapsedMs: Long?,
    private val nowElapsedMs: () -> Long,
) {
    @Volatile var blocked: Boolean = false
        private set
    private var actionAttempted = false

    class Reached(val actionAttempted: Boolean) : RuntimeException()

    fun permits(): Boolean {
        if (blocked) return false
        val deadline = deadlineElapsedMs ?: return true
        if (nowElapsedMs() < deadline) return true
        blocked = true
        return false
    }

    fun check() {
        if (!permits()) throw Reached(actionAttempted)
    }

    /** Call before the first event only; an admitted DOWN keeps its existing MOVE/UP sequence. */
    fun beforeAction() {
        check()
        actionAttempted = true
    }
}
