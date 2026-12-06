package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import io.github.ccch1mneyyy.dsh_app.phone.VisualNode
import java.nio.ByteBuffer
import java.security.MessageDigest

/** One native tree's hashes and geometry; no raw field text survives with the image receipt. */
internal class BackgroundCoordinateContext(nodes: List<Node>, eligible: List<Int>) {
    private val nodes = nodes.toList()
    private val eligible = eligible.toList()

    class Node(val parentIndex: Int, val bounds: VisualBounds,
               private val fullHash: ByteArray, private val fixedHash: ByteArray,
               val safeTextChange: Boolean) {
        fun sameContent(other: Node) = fullHash.contentEquals(other.fullHash)
        fun sameFacts(other: Node) = fixedHash.contentEquals(other.fixedHash)
    }

    fun ordinaryTapMatches(current: BackgroundCoordinateContext?, x: Int, y: Int): Boolean {
        if (current == null || nodes.size != current.nodes.size || eligible != current.eligible ||
            nodes.indices.any { !nodes[it].sameFacts(current.nodes[it]) }) return false
        val target = eligible.singleOrNull { nodes[it].bounds.contains(x, y) } ?: return false
        if (current.eligible.singleOrNull { current.nodes[it].bounds.contains(x, y) } != target) return false
        var index = target
        while (index >= 0) {
            if (!nodes[index].sameContent(current.nodes[index])) return false
            index = nodes[index].parentIndex
        }
        return nodes.indices.all { i ->
            val before = nodes[i]; val after = current.nodes[i]
            before.sameContent(after) || before.safeTextChange && after.safeTextChange &&
                !before.bounds.overlaps(nodes[target].bounds) && !after.bounds.overlaps(current.nodes[target].bounds)
        }
    }

    companion object {
        /** fields: full text, description, hint, view id, class and package from this native node. */
        fun record(whole: MessageDigest, fields: List<String?>, metadata: IntArray, facts: VisualNode): Node {
            val full = MessageDigest.getInstance("SHA-256")
            val fixed = MessageDigest.getInstance("SHA-256")
            // Keep the old whole-tree bytes exactly; long fields enter the hashes without truncation.
            for ((index, field) in fields.withIndex()) {
                val bytes = field?.toByteArray(Charsets.UTF_8)
                val size = ByteBuffer.allocate(4).putInt(bytes?.size ?: -1).array()
                whole.update(size); full.update(size)
                if (index >= 2) fixed.update(size)
                if (bytes != null) {
                    whole.update(bytes); full.update(bytes)
                    if (index >= 2) fixed.update(bytes)
                }
            }
            val flags = ByteBuffer.allocate(metadata.size * 4).apply { metadata.forEach { putInt(it) } }.array()
            whole.update(flags); full.update(flags); fixed.update(flags)
            val safeTextChange = facts.className == "android.widget.TextView" && facts.visible &&
                facts.bounds.valid && facts.rawChildCount == 0 && !facts.clickable && !facts.actionClick && !facts.longClickable &&
                !facts.editable && !facts.checkable && !facts.scrollable && !facts.password &&
                !backgroundVisualSensitive(fields[0], fields[1], fields[2], fields[3]) &&
                fields.take(4).none { SafetyRules.isSecret(it) }
            return Node(facts.parentIndex, facts.bounds, full.digest(), fixed.digest(), safeTextChange)
        }
    }
}
