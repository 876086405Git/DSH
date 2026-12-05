package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules

/** Observation identity is separate from an action target's stable fingerprint. */
internal class ScreenObservation(
    val packageName: String?,
    windows: List<UiWindow>,
    val screen: Box,
    val keyboardShown: Boolean?,
    val unavailable: Boolean,
    val incomplete: Boolean,
    val elements: List<String>,
    coordinateOcclusions: List<Box> = emptyList(),
    val imagePackages: Set<String>? = windows.mapNotNull { it.packageName }.toSet(),
) {
    private val secretBounds = secretFieldBounds(windows)
    val hasSecretFields = secretBounds.isNotEmpty()
    val poorTree = windows.isNotEmpty() && ScreenFormat.textCount(windows) < ScreenFormat.POOR_TREE
    val readableTree = !unavailable && !incomplete && elements.isNotEmpty()
    private data class Window(val id: Int, val kind: WindowKind, val packageName: String?, val title: String?, val bounds: Box)
    // The index and observation keys use the same flatten order. Retain masked keys/bounds, not the raw tree.
    private val indexed = if (readableTree) ScreenFormat.index(windows) else emptyList()
    private val coordinateElements = indexed.map { it.bounds }.zip(elements)
    private data class CoordinateDescription(val windowId: Int, val bounds: Box, val description: String)
    // Description is an independent identity field even when the displayed text takes precedence.
    // These private values are never returned as model text or included in an observation key.
    private val coordinateDescriptions = buildList {
        if (indexed.isEmpty()) return@buildList
        val indexedBounds = indexed.map { it.windowId to it.bounds }.toSet()
        fun visit(node: UiNode, windowId: Int) {
            if ((windowId to node.bounds) in indexedBounds)
                node.desc?.let { add(CoordinateDescription(windowId, node.bounds, it)) }
            node.children.forEach { visit(it, windowId) }
        }
        windows.forEach { window -> window.root?.let { visit(it, window.id) } }
    }
    private data class CoordinateRisk(val windowId: Int, val bounds: Box, val words: Set<String>, val secret: Boolean)
    // A displayed label can hide description/hint facts, including on folded ancestors.
    // Keep only shared-classifier facts, never the raw fields or a whole-screen eligibility gate.
    private val coordinateRisks = buildList {
        if (!readableTree) return@buildList
        fun visit(node: UiNode, windowId: Int) {
            val fields = listOfNotNull(node.text, node.desc, node.hint, node.viewId)
            val words = fields.mapNotNull { SafetyRules.sensitiveWord(it) }.toSet() +
                listOfNotNull(SafetyRules.sensitiveWord(null, node.viewId))
            val secret = node.password || fields.any { SafetyRules.isSecret(it) } || SafetyRules.isSecret(null, node.viewId)
            if (words.isNotEmpty() || secret) add(CoordinateRisk(windowId, node.bounds, words, secret))
            node.children.forEach { visit(it, windowId) }
        }
        windows.forEach { window -> window.root?.let { visit(it, window.id) } }
    }
    private val windows = windows.map { Window(it.id, it.kind, it.packageName, it.title, it.bounds) }
    private val coordinateOcclusions = coordinateOcclusions.toList()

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

    /** The gesture keeps both endpoint neighbourhoods and the full native secret path. */
    fun reusableCoordinates(previous: ScreenObservation, x: Int, y: Int, x2: Int, y2: Int,
                            secretFieldsUnlocked: Boolean): Boolean =
        coordinatePointMatches(previous, x, y) &&
            (x == x2 && y == y2 || coordinatePointMatches(previous, x2, y2)) &&
            (secretFieldsUnlocked || !secretFieldsOnPath(previous, x, y, x2, y2))

    fun secretFieldsOnPath(previous: ScreenObservation, x: Int, y: Int, x2: Int, y2: Int): Boolean {
        // The old image may mask a field that moved; an unreadable extent cannot prove separation.
        fun intersects(bounds: List<Box>) = bounds.any {
            it.right <= it.left || it.bottom <= it.top || it.isEmpty || it.intersectsSegment(x, y, x2, y2)
        }
        return intersects(secretBounds) || intersects(previous.secretBounds)
    }

    fun reusableCoordinates(previous: ScreenObservation, x: Int, y: Int): Boolean =
        reusableCoordinates(previous, x, y, x, y, false)

    /** Only a readable tree can ignore changes outside the target neighbourhood. */
    private fun coordinatePointMatches(previous: ScreenObservation, x: Int, y: Int): Boolean {
        if (packageName == null || packageName != previous.packageName || screen != previous.screen ||
            !screen.contains(x, y) || incomplete || previous.incomplete ||
            imagePackages == null || previous.imagePackages == null || !previous.imagePackages.containsAll(imagePackages))
            return false
        if (!readableTree || !previous.readableTree)
            return sameState(previous) && coordinateOcclusions == previous.coordinateOcclusions
        val region = Box(x - screen.width / 8, y - screen.height / 8,
            x + screen.width / 8 + 1, y + screen.height / 8 + 1).intersect(screen)
        fun localWindows(observation: ScreenObservation) = observation.windows.mapNotNull { window ->
            window.bounds.intersect(region).takeUnless { it.isEmpty }?.let { area ->
                window.copy(title = null, bounds = area)
            }
        }
        fun localElements(observation: ScreenObservation) = observation.coordinateElements.filter {
            !it.first.intersect(region).isEmpty
        }
        fun localOcclusions(observation: ScreenObservation) = observation.coordinateOcclusions.mapNotNull {
            it.intersect(region).takeUnless(Box::isEmpty)
        }
        fun localRisks(observation: ScreenObservation) = observation.coordinateRisks.filter {
            !it.bounds.intersect(region).isEmpty
        }
        fun localDescriptions(observation: ScreenObservation) = observation.coordinateDescriptions.filter {
            !it.bounds.intersect(region).isEmpty
        }
        val currentKeys = localElements(this)
        val previousKeys = localElements(previous)
        return localWindows(this) == localWindows(previous) && currentKeys == previousKeys &&
            localOcclusions(this) == localOcclusions(previous) && localRisks(this) == localRisks(previous) &&
            localDescriptions(this) == localDescriptions(previous)
    }

    /** A swipe uses both absolute endpoints from the original image mapping. */
    fun reusableCoordinates(previous: ScreenObservation, start: Pair<Int, Int>, end: Pair<Int, Int>?,
                            secretFieldsUnlocked: Boolean = false): Boolean =
        reusableCoordinates(previous, start.first, start.second, end?.first ?: start.first,
            end?.second ?: start.second, secretFieldsUnlocked)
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
