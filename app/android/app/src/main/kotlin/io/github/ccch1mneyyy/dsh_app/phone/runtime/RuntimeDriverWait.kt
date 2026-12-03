package io.github.ccch1mneyyy.dsh_app.phone.runtime

/** The existing action result plus time already spent inside its driver waits. */
data class RuntimeDriverResult<T>(
    val value: T,
    val waitMs: Long = 0,
    val waitedFor: WaitedFor = WaitedFor.NONE,
    val candidates: List<PlanCandidate> = emptyList(),
    val waitEventCount: Long? = null,
    val treeNodeVisits: Long? = null,
    val stop: RuntimeStop? = null,
    val yieldedForLocalAction: Boolean = false,
)

/** Invocation-local requirements; a shared driver must not inherit another worker's condition. */
internal class RuntimeDriverWait {
    companion object {
        internal const val DEFAULT_CONDITION_MS = 8_000L
    }

    internal class Scope(val request: RuntimeWait) {
        var waitMs = 0L
            private set
        var waitedFor = WaitedFor.NONE
            private set
        var candidates: List<PlanCandidate> = emptyList()
            private set
        var waitEventCount: Long? = null
            private set
        var treeNodeVisits: Long? = null
            private set
        var stop: RuntimeStop? = null
            private set
        var yieldedForLocalAction = false
            private set

        fun recordStop(value: RuntimeStop) { if (stop == null) stop = value }

        /** The retained frame needs host handling; no condition or stability was established. */
        fun recordLocalActionYield() {
            yieldedForLocalAction = true
            waitedFor = WaitedFor.NONE
            candidates = emptyList()
        }

        fun recordEvents(count: Long) { waitEventCount = (waitEventCount ?: 0) + count }
        fun recordNodes(count: Long) { treeNodeVisits = (treeNodeVisits ?: 0) + count }

        fun limit(defaultMs: Long): Long = minOf(request.remainingMs(),
            request.timeoutMs?.let { (it - waitMs).coerceAtLeast(0) } ?: defaultMs).coerceAtLeast(0)

        fun record(elapsedMs: Long, reason: WaitedFor, candidates: List<PlanCandidate> = emptyList()) {
            waitMs += elapsedMs.coerceAtLeast(0)
            if (reason != WaitedFor.NONE) {
                waitedFor = reason
                this.candidates = candidates
            }
        }

        fun <T> result(value: T) = RuntimeDriverResult(value, waitMs, waitedFor, candidates, waitEventCount,
            treeNodeVisits, stop, yieldedForLocalAction)
    }

    private val local = ThreadLocal<Scope?>()
    fun current(): Scope? = local.get()

    fun <T> within(request: RuntimeWait, block: () -> T): RuntimeDriverResult<T> {
        val previous = local.get()
        val scope = Scope(request)
        local.set(scope)
        try {
            return scope.result(block())
        } finally {
            if (previous == null) local.remove() else {
                local.set(previous)
                previous.record(scope.waitMs, scope.waitedFor, scope.candidates)
                scope.waitEventCount?.let(previous::recordEvents)
                scope.treeNodeVisits?.let(previous::recordNodes)
                scope.stop?.let(previous::recordStop)
                if (scope.yieldedForLocalAction) previous.recordLocalActionYield()
            }
        }
    }
}
