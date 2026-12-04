package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.NativeReadObservation
import java.nio.ByteBuffer
import java.nio.CharBuffer
import java.nio.charset.CodingErrorAction

/** Optional traversal facts. Missing, oversized or malformed metadata leaves coverage unknown. */
internal object BackgroundReadObservation {
    private const val MAX_BYTES = 64 * 1024
    private const val MAX_NODES = 600

    /** The same emitted prefix defines both ids and the regions whose output was omitted. */
    fun encodePrefix(builder: NativeReadObservation.Builder, nodes: List<Int>, count: Int): ByteArray? {
        if (count !in 0..nodes.size || nodes.any { it < 0 }) return null
        for ((index, node) in nodes.withIndex()) {
            if (index < count) builder.element(index + 1, node) else builder.omitted(node)
        }
        return encode(builder.build())
    }

    fun encode(observed: NativeReadObservation): ByteArray? = try {
        encodeChecked(observed)
    } catch (_: Exception) { null }

    private fun encodeChecked(observed: NativeReadObservation): ByteArray? {
        if (observed.nodes.size > MAX_NODES || observed.elements.size > MAX_NODES) return null
        if (observed.nodes.any { node -> listOf(node.key.packageName, node.key.className, node.key.viewId)
                .any { it != null && it.length > 4096 } }) return null
        val strings = linkedMapOf<String, Int>()
        fun string(value: String?): Int = value?.let { strings.getOrPut(it) { strings.size } } ?: -1
        val rows = observed.nodes.map { node ->
            val key = node.key
            listOf(node.parent, key.window, string(key.packageName), string(key.className), string(key.viewId),
                key.bounds.left, key.bounds.top, key.bounds.right, key.bounds.bottom,
                node.complete, node.outputComplete)
        }
        if (strings.keys.sumOf { it.length.toLong() } > MAX_BYTES) return null
        val elements = (1..observed.elements.size).map { observed.elements[it] ?: return null }
        val json = Json.write(listOf(1, strings.keys.toList(), rows, elements))
        val buffer = Charsets.UTF_8.newEncoder().onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT).encode(CharBuffer.wrap(json))
        if (buffer.remaining() > MAX_BYTES) return null
        return ByteArray(buffer.remaining()).also { buffer.get(it) }
    }

    fun decode(raw: Any?, count: Int): NativeReadObservation? {
        return try {
        val bytes = raw as? ByteArray ?: return null
        if (bytes.size > MAX_BYTES || count !in 0..MAX_NODES) return null
        val text = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes)).toString()
        val value = Json.parseStrict(text, maxDepth = 4) as? List<*> ?: return null
        if (value.size != 4 || value[0] != 1L) return null
        val strings = value[1] as? List<*> ?: return null
        if (strings.size > MAX_NODES * 3 || strings.any { it !is String || it.length > 4096 }) return null
        val rows = value[2] as? List<*> ?: return null
        val elements = value[3] as? List<*> ?: return null
        if (rows.size > MAX_NODES || elements.size != count) return null
        fun integer(value: Any?): Int? = (value as? Long)?.takeIf { it in Int.MIN_VALUE.toLong()..Int.MAX_VALUE.toLong() }?.toInt()
        val builder = NativeReadObservation.Builder()
        for ((index, rawRow) in rows.withIndex()) {
            val row = rawRow as? List<*> ?: return null
            if (row.size != 11) return null
            val parent = integer(row[0])?.takeIf { it in -1 until index } ?: return null
            val window = integer(row[1]) ?: return null
            val names = (2..4).map { integer(row[it])?.takeIf { name -> name in -1 until strings.size } ?: return null }
            if (names[1] < 0) return null
            val bounds = (5..8).map { integer(row[it]) ?: return null }
            val complete = row[9] as? Boolean ?: return null
            val output = row[10] as? Boolean ?: return null
            val node = builder.add(NativeReadObservation.Key(window, strings.getOrNull(names[0]) as? String,
                Box(bounds[0], bounds[1], bounds[2], bounds[3]), strings[names[1]] as String,
                strings.getOrNull(names[2]) as? String), parent, complete)
            if (!output) builder.omitted(node)
        }
        val indices = elements.map { integer(it)?.takeIf { index -> index in rows.indices } ?: return null }
        if (indices.distinct().size != indices.size) return null
        indices.forEachIndexed { index, node -> builder.element(index + 1, node) }
        builder.build()
        } catch (_: Exception) { null }
    }
}
