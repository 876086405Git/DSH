package io.github.ccch1mneyyy.dsh_app.files.saf

/** Defers invalid IDs until the framework has transferred a call's exact URI grants. */
class SafDocumentRevocations(private val revoke: (String) -> Unit) {
    private val pending = ThreadLocal<MutableSet<String>>()

    fun invalidate(id: String) {
        val current = pending.get()
        if (current == null) revoke(id) else current += id
    }

    fun <T> call(action: () -> T): T {
        val previous = pending.get()
        val current = linkedSetOf<String>()
        pending.set(current)
        var actionFailure: Throwable? = null
        try {
            return action()
        } catch (error: Throwable) {
            actionFailure = error
            throw error
        } finally {
            if (previous == null) pending.remove() else pending.set(previous)
            var failure: Exception? = null
            for (id in current) {
                try { revoke(id) }
                catch (error: Exception) {
                    if (failure == null) failure = error else failure.addSuppressed(error)
                }
            }
            if (failure != null) {
                if (actionFailure == null) throw failure
                actionFailure.addSuppressed(failure)
            }
        }
    }

    companion object {
        /** Accepts URI path segments already decoded by Android, without decoding IDs again. */
        fun isRetiredGrant(oldId: SafDocumentId, segments: List<String>): Boolean {
            val value = when {
                segments.size == 2 && (segments[0] == "document" || segments[0] == "tree") -> segments[1]
                segments.size == 4 && segments[0] == "tree" && segments[2] == "document" -> segments[3]
                else -> return false
            }
            val granted = try { SafDocumentId.parse(value) }
            catch (_: IllegalArgumentException) { return false }
            return granted == oldId || granted.isDescendantOf(oldId)
        }

        fun affectedIds(id: SafDocumentId, entryGuestPath: String): Set<String> {
            val result = linkedSetOf<String>()
            for (path in linkedSetOf(id.guestPath, entryGuestPath)) {
                for (scope in SafScope.entries) {
                    val root = scope.guestRoot.trimEnd('/')
                    if (path == root || path.startsWith("$root/")) {
                        result += SafDocumentId.of(scope, path.removePrefix(root).trimStart('/')).toString()
                    }
                }
            }
            return result
        }

        fun ancestors(id: SafDocumentId): List<SafDocumentId> = generateSequence(id) { it.parent() }.toList()
    }
}
