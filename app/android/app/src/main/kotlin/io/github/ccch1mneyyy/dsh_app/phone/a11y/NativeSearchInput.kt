package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.os.Build
import android.view.accessibility.AccessibilityNodeInfo
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules

/** SearchView's editor may expose AutoCompleteTextView; qualify its native parent, never its id. */
internal object NativeSearchInput {
    fun matches(node: AccessibilityNodeInfo, imeSearch: Boolean = false): Boolean =
        try { knownSearchInput(node, imeSearch) } catch (_: Exception) { false }

    private fun knownSearchInput(node: AccessibilityNodeInfo, imeSearch: Boolean): Boolean {
        if (SafetyRules.isSearchInput(node.className?.toString(), imeSearch)) return true
        val window = node.windowId
        val pkg = node.packageName?.toString() ?: return false
        var parent = node.parent
        repeat(16) {
            val current = parent ?: return false
            parent = null
            try {
                if (current.windowId != window || current.packageName?.toString() != pkg) return false
                if (SafetyRules.isSearchInput(current.className?.toString())) return true
                parent = current.parent
            } finally {
                @Suppress("DEPRECATION")
                if (Build.VERSION.SDK_INT < 33) current.recycle()
            }
        }
        @Suppress("DEPRECATION")
        if (Build.VERSION.SDK_INT < 33) parent?.recycle()
        return false
    }
}
