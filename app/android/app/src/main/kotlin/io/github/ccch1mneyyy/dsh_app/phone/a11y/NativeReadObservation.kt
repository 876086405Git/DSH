package io.github.ccch1mneyyy.dsh_app.phone.a11y

import java.security.MessageDigest

/** Facts from this native traversal, independent of public numbering and image coverage. */
class NativeReadObservation internal constructor(
    internal val nodes: List<Node>,
    internal val elements: Map<Int, Int>,
) {
    internal data class Key(val window: Int, val packageName: String?, val bounds: Box,
                   val className: String, val viewId: String?) {
        val usable: Boolean get() = !packageName.isNullOrBlank() && !bounds.isEmpty
    }

    internal data class Value(val layout: String, val own: String, val subtree: String? = null)

    internal data class Node(val key: Key, val parent: Int, val complete: Boolean,
                    val outputComplete: Boolean = true, val value: Value? = null)

    /** Parent indices share one linear array; no per-node copies of ancestor paths. */
    internal class Builder {
        private val nodes = ArrayList<Node>()
        private val elements = LinkedHashMap<Int, Int>()

        fun add(key: Key, parent: Int, complete: Boolean): Int {
            require(parent in -1 until nodes.size)
            nodes += Node(key, parent, complete)
            return nodes.lastIndex
        }

        fun complete(node: Int, complete: Boolean) { nodes[node] = nodes[node].copy(complete = complete) }

        fun element(id: Int, node: Int, value: Value? = null) {
            elements[id] = node
            if (value != null) this.value(node, value)
        }

        fun value(node: Int, value: Value) { nodes[node] = nodes[node].copy(value = value) }

        fun omitted(node: Int) { nodes[node] = nodes[node].copy(outputComplete = false) }

        fun build(): NativeReadObservation {
            val result = nodes.toMutableList()
            // A failed child or an omitted row affects its ancestors, never its completed siblings.
            for (index in result.indices.reversed()) {
                val child = result[index]
                if (!child.complete && child.value?.subtree != null)
                    result[index] = child.copy(value = child.value.copy(subtree = null))
                if (child.parent >= 0) {
                    val parent = result[child.parent]
                    result[child.parent] = parent.copy(
                        complete = parent.complete && child.complete,
                        outputComplete = parent.outputComplete && child.outputComplete)
                }
            }
            return NativeReadObservation(result, elements.toMap())
        }
    }

    /** Compare only a unique common native region and values with the same source layout. */
    internal fun changedFrom(before: NativeReadObservation): Boolean {
        val old = before.uniqueNodes()
        return uniqueNodes().any { (key, node) ->
            val previous = old[key]?.value
            val current = node.value
            current != null && previous != null && current.layout == previous.layout &&
                (current.own != previous.own ||
                    current.subtree != null && previous.subtree != null && current.subtree != previous.subtree)
        }
    }

    private val unique by lazy {
        val singletons = LinkedHashMap<Key, Node>()
        val duplicates = HashSet<Key>()
        for (node in nodes) {
            val key = node.key
            if (!key.usable || key in duplicates) continue
            if (singletons.put(key, node) != null) {
                singletons.remove(key)
                duplicates.add(key)
            }
        }
        singletons
    }

    internal fun uniqueNodes(): Map<Key, Node> = unique

    /** The union of known targets' ancestor regions, once per condition, without old text/values. */
    internal data class Region(val key: Key, val parent: Int, val unique: Boolean)
    internal data class Targets(val regions: List<Region>, val indices: List<Int>)

    internal fun targets(elements: List<Int>): Targets? {
        val selected = elements.map { this.elements[it] ?: return null }
        if (selected.isEmpty() || selected.any { !nodes[it].key.usable }) return null
        val keep = BooleanArray(nodes.size)
        for (target in selected) {
            var index = target
            while (index >= 0 && !keep[index]) { keep[index] = true; index = nodes[index].parent }
        }
        val mapped = IntArray(nodes.size) { -1 }
        val regions = ArrayList<Region>()
        for (index in nodes.indices) if (keep[index]) {
            val node = nodes[index]
            mapped[index] = regions.size
            regions += Region(node.key, if (node.parent < 0) -1 else mapped[node.parent], node.key in unique)
        }
        return Targets(regions, selected.map { mapped[it] })
    }

    internal fun covers(targets: Targets): Boolean = targets.indices.isNotEmpty() && targets.indices.all { target ->
        val bounds = targets.regions[target].key.bounds
        var index = target
        var read = false
        while (index >= 0 && !read) {
            val region = targets.regions[index]
            val box = region.key.bounds
            read = region.unique && box.left <= bounds.left && box.top <= bounds.top &&
                box.right >= bounds.right && box.bottom >= bounds.bottom &&
                unique[region.key]?.let { it.complete && it.outputComplete } == true
            index = region.parent
        }
        read
    }

    internal fun sameRegion(element: Int, targets: Targets): Boolean {
        val node = elements[element]?.let(nodes::get) ?: return false
        val original = targets.indices.singleOrNull()?.let(targets.regions::get) ?: return false
        return original.unique && node.key == original.key && unique[node.key] != null
    }

    internal fun closed(element: Int): Boolean = elements[element]?.let(nodes::get)?.let {
        unique[it.key] != null && it.complete && it.outputComplete
    } == true

    internal fun withValues(values: Map<Int, Value>): NativeReadObservation {
        val updated = nodes.toMutableList()
        for ((id, value) in values) elements[id]?.let { index -> updated[index] = updated[index].copy(value = value) }
        return NativeReadObservation(updated, elements)
    }

    companion object {
        /** Fixed-size retained evidence. Different digests prove different fields; equal digests
         * supply no positive change evidence. UTF-16 preserves even unpaired native code units. */
        internal fun digestFields(values: List<Any?>): String {
            val digest = MessageDigest.getInstance("SHA-256")
            val buffer = ByteArray(1024)
            fun integer(value: Int) {
                for (shift in 24 downTo 0 step 8) digest.update((value ushr shift).toByte())
            }
            integer(values.size)
            for (value in values) {
                val text = value?.toString()
                integer(text?.length ?: -1)
                if (text == null) continue
                var used = 0
                for (char in text) {
                    buffer[used++] = (char.code ushr 8).toByte()
                    buffer[used++] = char.code.toByte()
                    if (used == buffer.size) { digest.update(buffer); used = 0 }
                }
                if (used > 0) digest.update(buffer, 0, used)
            }
            return digest.digest().joinToString("") { "%02x".format(it) }
        }
    }
}

/** Tracks actual child-slot results; child counts or a nonempty rectangle alone prove nothing. */
internal class SubtreeRead(private val childSlots: Int) {
    private var visited = 0
    private var childrenComplete = true
    fun child(complete: Boolean) { visited++; childrenComplete = childrenComplete && complete }
    val complete: Boolean get() = childSlots >= 0 && visited == childSlots && childrenComplete
}
