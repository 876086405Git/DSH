package io.github.ccch1mneyyy.dsh_app.phone.background

/**
 * Empties a secondary task virtual display before VirtualDisplay.release() so removing a display
 * created without DESTROY_CONTENT_ON_REMOVAL does not reparent its apps onto the main screen or
 * stall teardown forever when apps or OEM launcher stubs remain attached.
 */
internal object BackgroundDisplayRelease {
    const val DEFAULT_DISPLAY_ID = 0
    const val DRAIN_TIMEOUT_MS = 1_000L
    const val POLL_MS = 50L

    data class RootTask(val displayId: Int, val taskId: Int, val childTaskIds: IntArray)

    /** Leaf tasks first, then root task, strictly scoped to [displayId] (> default display). */
    fun taskIdsForDisplay(displayId: Int, rows: List<RootTask>): List<Int> {
        if (displayId <= DEFAULT_DISPLAY_ID) return emptyList()
        val ids = LinkedHashSet<Int>()
        for (row in rows) {
            if (row.displayId != displayId) continue
            for (childId in row.childTaskIds) if (childId >= 0) ids += childId
            if (row.taskId >= 0) ids += row.taskId
        }
        return ids.toList()
    }

    /**
     * Removes tasks on [displayId] and waits boundedly for ATMS to report it empty.
     * Never throws: an unreadable query or an unremovable OEM stub must not strand VirtualDisplay.release().
     */
    fun drainDisplayTasks(
        displayId: Int,
        readTasks: () -> List<RootTask>,
        removeTask: (Int) -> Boolean,
        nowMs: () -> Long,
        sleepMs: (Long) -> Unit,
        timeoutMs: Long = DRAIN_TIMEOUT_MS,
    ): Boolean {
        if (displayId <= DEFAULT_DISPLAY_ID) return true
        val deadline = nowMs() + timeoutMs.coerceAtLeast(0L)
        val attempted = HashSet<Int>()
        val pendingRemoval = HashSet<Int>()
        while (true) {
            val rows = runCatching(readTasks).getOrElse { return false }
            if (rows.isEmpty()) return true
            val ids = taskIdsForDisplay(displayId, rows)
            for (id in ids) {
                if (attempted.add(id) && runCatching { removeTask(id) }.getOrDefault(false)) {
                    pendingRemoval += id
                }
            }
            if (ids.none { it in pendingRemoval }) return false
            val remaining = deadline - nowMs()
            if (remaining <= 0L) return false
            sleepMs(minOf(POLL_MS, remaining))
        }
    }
}
