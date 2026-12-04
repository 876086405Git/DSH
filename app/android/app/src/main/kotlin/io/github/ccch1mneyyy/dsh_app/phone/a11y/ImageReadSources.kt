package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.view.accessibility.AccessibilityWindowInfo

/** Source metadata is usable only with an event-stable capture and the actual screenshot API scope. */
internal object ImageReadSources {
    fun knownPackages(cap: Capture, shot: Shot, ownPackage: String): Set<String>? {
        if (shot.bytes == null && shot.observation == null) return emptySet()
        val packages = windowPackages(cap.imageWindows, shot, ownPackage) ?: return null
        val windowId = shot.capturedWindowId
        if (cap.windows.any { content -> (windowId == null || content.id == windowId) &&
            cap.imageWindows.none { it.id == content.id && it.packageName == content.packageName } }) return null
        return packages
    }

    fun windowPackages(windows: List<CapturedImageWindow>, shot: Shot, ownPackage: String): Set<String>? {
        val windowId = shot.capturedWindowId
        val sources = windows.filter { window ->
            if (windowId != null) window.id == windowId
            else !(window.type == AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY &&
                window.packageName == ownPackage && window.id in shot.hiddenOverlayWindowIds)
        }
        if (sources.isEmpty() || sources.any { it.packageName.isNullOrBlank() }) return null
        return sources.mapNotNull { it.packageName }.toSet()
    }
}
