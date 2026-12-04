package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualScope

/** Short memory only: neither this monitor nor its callers invoke Driver/Tasks/UI under it. */
internal class MainVisualState(private val driverEpoch: Any) {
    private var current: VisualScope.Main? = null
    private var published: Pair<String, VisualScope.Main?>? = null
    private var imageId: String? = null
    private var accepted = false
    private var imageReadableTree = false
    /** Window transitions reported by accessibility events; no capture needed, known scope or not. */
    private var transitions = 0L

    @Synchronized fun observed(windowId: Int?, packageName: String?): VisualScope.Main? {
        if (windowId == null || windowId < 0 || packageName.isNullOrBlank()) current = null
        else if (current?.windowId != windowId || current?.packageName != packageName)
            current = VisualScope.Main(driverEpoch, Any(), windowId, packageName)
        return current
    }
    @Synchronized fun publish(id: String) {
        published = id to current
        imageId = null
        accepted = false
    }
    @Synchronized fun scope(id: String): VisualScope.Main? =
        published?.takeIf { it.first == id && it.second === current }?.second
    /** A fresh local comparison binds dispatch to now; it does not renew the published image's visual grant. */
    @Synchronized fun currentScope(): VisualScope.Main? = current
    @Synchronized fun isCurrent(scope: VisualScope.Main?, transitions: Long): Boolean =
        current === scope && this.transitions == transitions
    @Synchronized fun transitions(): Long = transitions
    /** Read only after an intervening event, outside this monitor; the caller checks the returned revision at claim. */
    fun revalidateCoordinates(capturedTransitions: Long, readableTree: Boolean = true,
                              readLocal: () -> Boolean): Long? {
        val observedTransitions = transitions()
        return if (observedTransitions == capturedTransitions || readableTree && readLocal()) observedTransitions else null
    }
    /** Only a readable tree can compare its target after an event. A canvas keeps the old lifetime. */
    @Synchronized fun windowChanged() {
        transitions++
        if (!imageReadableTree) { imageId = null; accepted = false }
    }
    /** A changed window list must not let a newly opened app enter an image's old source policy. */
    fun candidate(id: String, capturedTransitions: Long, readableTree: Boolean = true,
                  packages: Set<String> = emptySet(), completedTransitions: Long = capturedTransitions,
                  readPackages: () -> Set<String>? = { null }): Boolean {
        // A later enumeration cannot identify a transient window that supplied the pixels.
        if (completedTransitions != capturedTransitions) return false
        val revision = transitions()
        if (revision != capturedTransitions) {
            if (!readableTree) return false
            val currentPackages = try { readPackages() }
                catch (e: InterruptedException) { throw e }
                catch (_: Exception) { null }
                ?: return false
            if (!packages.containsAll(currentPackages)) return false
        }
        return synchronized(this) {
            if (published?.first != id || transitions != revision) false
            else {
                imageId = id
                imageReadableTree = readableTree
                accepted = false
                true
            }
        }
    }
    @Synchronized fun accept(id: String) { if (imageId == id && published?.first == id) accepted = true }
    @Synchronized fun reject(id: String) {
        if (imageId == id) { imageId = null; accepted = false }
    }
    @Synchronized fun imageAccepted(id: String): Boolean = accepted && imageId == id && published?.first == id
    @Synchronized fun consume(id: String): Boolean {
        if (!imageAccepted(id)) return false
        imageId = null; accepted = false
        return true
    }
    @Synchronized fun invalidate() {
        current = null; published = null; imageId = null; accepted = false
    }
}
