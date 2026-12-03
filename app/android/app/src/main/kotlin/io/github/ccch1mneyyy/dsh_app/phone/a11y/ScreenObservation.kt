package io.github.ccch1mneyyy.dsh_app.phone.a11y

/** Observation identity is separate from an action target's stable fingerprint. */
internal class ScreenObservation(
    val packageName: String?,
    windows: List<UiWindow>,
    val screen: Box,
    val keyboardShown: Boolean?,
    val unavailable: Boolean,
    val incomplete: Boolean,
    val elements: List<String>,
) {
    // A masked screenshot does not authorize gestures on a password/code page, even after approval.
    val hasSecretFields = secretFieldBounds(windows).isNotEmpty()
    val poorTree = windows.isNotEmpty() && ScreenFormat.textCount(windows) < ScreenFormat.POOR_TREE
    private data class Window(val id: Int, val kind: WindowKind, val packageName: String?, val title: String?, val bounds: Box)
    private val windows = windows.map { Window(it.id, it.kind, it.packageName, it.title, it.bounds) }

    /** Captured windows are top-most first; an unknown upper window cannot borrow a lower app. */
    fun packageAt(x: Int, y: Int): String? =
        windows.firstOrNull { it.bounds.contains(x, y) }?.packageName?.takeIf { it.isNotBlank() }

    /** Equality of observed state, including an unreadable state; not evidence of action success. */
    fun sameState(previous: ScreenObservation): Boolean =
        packageName == previous.packageName && windows == previous.windows && screen == previous.screen &&
            keyboardShown == previous.keyboardShown && unavailable == previous.unavailable &&
            incomplete == previous.incomplete && elements == previous.elements &&
            hasSecretFields == previous.hasSecretFields

    fun comparableTo(previous: ScreenObservation): Boolean =
        !unavailable && !previous.unavailable && !incomplete && !previous.incomplete &&
            elements.isNotEmpty() && previous.elements.isNotEmpty()

    fun sameContext(previous: ScreenObservation): Boolean =
        packageName != null && packageName == previous.packageName && windows.isNotEmpty() &&
            windows == previous.windows && screen == previous.screen

    fun changedFrom(previous: ScreenObservation): Boolean =
        !sameContext(previous) || elements != previous.elements || keyboardShown != previous.keyboardShown

    fun keyboardChange(previous: ScreenObservation): String? {
        val sameWindows = packageName != null && packageName == previous.packageName &&
            windows.map { it.id to it.packageName } == previous.windows.map { it.id to it.packageName }
        if (!sameWindows) return null
        return when {
            previous.keyboardShown == true && keyboardShown == false -> ScreenVerdict.KEYBOARD_HIDDEN
            previous.keyboardShown == false && keyboardShown == true -> ScreenVerdict.KEYBOARD_SHOWN
            else -> null
        }
    }

    /** A canvas may have no numbered elements, but still has a usable, stable image viewport. */
    fun reusableCoordinates(previous: ScreenObservation): Boolean =
        !unavailable && !previous.unavailable && !incomplete && !previous.incomplete &&
            !hasSecretFields && !previous.hasSecretFields &&
            keyboardShown != null && keyboardShown == previous.keyboardShown &&
            sameContext(previous) && elements == previous.elements
}

/** The displayed comparison and the physical dispatch observation have different lifetimes. */
internal class ActionObservations(
    val published: ScreenObservation?,
    val beforeDispatch: ScreenObservation?,
) {
    // A screen that changed before the action cannot establish a response to that action.
    // Without a dispatch observation, keep the original waiting allowance.
    val waitBaseline: ScreenObservation? get() = beforeDispatch
    val previousPoorTree: Boolean get() = (beforeDispatch ?: published)?.poorTree == true
}

/** Existing per-page allowances, including the extra window after a repeated page. */
internal class CollectionWaitPolicy(repeatedPage: Boolean) {
    private val loadingMs = if (repeatedPage) 800L else 0L
    val firstMs = 1_200L + loadingMs
    val quietMs = 350L + loadingMs
    val timeoutMs = 3_000L + loadingMs
    // Two equal rows may still be a loading placeholder. Keep the existing page window.
    val allowEarlyStable = false
}
