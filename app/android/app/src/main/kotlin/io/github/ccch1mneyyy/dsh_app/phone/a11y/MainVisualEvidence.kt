package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import io.github.ccch1mneyyy.dsh_app.phone.VisualNode
import io.github.ccch1mneyyy.dsh_app.phone.VisualTargets
import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo

/** Native rules take precedence; same-image OCR may add a known risk, never erase native facts. */
internal fun mainCoordinateSafetyTarget(screenId: String, elements: List<ScreenElement>, x: Int, y: Int,
                                        ocrScreen: FormattedScreen? = null): TargetInfo? {
    fun label(element: ScreenElement): String {
        val name = element.ocrText ?: element.unclippedLabel ?: element.label
        val description = element.unclippedDescription ?: element.description
        return if (SafetyRules.sensitiveWord(name, element.viewId) == null &&
            SafetyRules.sensitiveWord(description) != null) description!! else name
    }
    val hits = elements.filter { it.bounds.contains(x, y) }
    val element = hits.firstOrNull {
        it.password || it.secret || (it.editable && SafetyRules.isSecret(label(it), it.viewId))
    } ?: hits.firstOrNull { SafetyRules.sensitiveWord(label(it), it.viewId) != null }
        ?: return ocrScreen?.let { mainCoordinateSafetyTarget(screenId, it.elements, x, y) }
    return TargetInfo(screenId, element.id, element.role, label(element), element.packageName, null,
        element.password, element.secret, element.editable, element.viewId,
        inputLabel = element.label.takeIf { element.editable && it.isNotBlank() }, coordinate = element.coordinate)
}

/** Plain bounded evidence from the same captured tree as the image. No native nodes escape. */
internal class MainVisualEvidence(window: UiWindow, screen: Box, complete: Boolean, private val occlusions: List<Box>) {
    private val nodes = ArrayList<VisualNode>()
    private val eligible: List<Int>
    init {
        var oversized = false
        fun visit(node: UiNode, parent: Int) {
            if (nodes.size > 600 || oversized) return
            if (listOf(node.text, node.desc, node.hint, node.viewId).any { (it?.length ?: 0) > 4096 }) {
                oversized = true; return // Unknown, never truncate a raw field into an ordinary label.
            }
            val index = nodes.size
            nodes += VisualNode(parent, node.className, node.bounds.visual(), true, node.enabled,
                node.clickable, node.actionClick, node.rawChildCount, node.editable, node.checkable,
                node.password, node.longClickable, node.scrollable, node.text, node.desc, node.hint, node.viewId)
            node.children.forEach { visit(it, index) }
        }
        window.root?.let { visit(it, -1) }
        eligible = VisualTargets.eligible(nodes, window.bounds.intersect(screen).visual(), complete && !oversized)
    }
    fun target(x: Int, y: Int): VisualNode? = eligible.map { nodes[it] }.singleOrNull { node ->
        node.bounds.contains(x, y) && occlusions.none { it.visual().overlaps(node.bounds) }
    }
    private fun Box.visual() = VisualBounds(left, top, right, bottom)
}
