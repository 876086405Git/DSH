package io.github.ccch1mneyyy.dsh_app.phone.a11y

/** Native snapshots tied to the capture lifetime. The UI can abort without waiting for a tree walk. */
internal class MainScreenPublications<T : Any> {
    @Volatile var generation = 0L
        private set
    @Volatile var latest: T? = null
        private set
    @Volatile private var delivered = emptyList<Pair<String, T>>()

    @Synchronized fun abort() {
        generation++
        latest = null
        delivered = emptyList()
    }

    @Synchronized fun publish(captured: Long?, snapshot: T): Boolean {
        if (captured != generation) return false
        latest = snapshot
        return true
    }

    @Synchronized fun deliver(id: String, snapshot: T, nativeOnly: T): Boolean {
        if (latest !== snapshot) return false
        delivered = listOf(id to nativeOnly) + delivered.filter { it.first != id }.take(1)
        return true
    }

    fun returned(id: String): T? = delivered.firstOrNull { it.first == id }?.second
}
