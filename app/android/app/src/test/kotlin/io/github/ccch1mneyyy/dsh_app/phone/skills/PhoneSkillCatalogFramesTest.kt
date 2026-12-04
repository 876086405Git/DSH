package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.McpServer
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillCatalogFramesTest {
    private val limit = 2 * 1024 * 1024
    private val catalog = mapOf("op" to "catalog", "catalogParts" to 1L)

    private fun frames(params: Map<String, Any>, reply: String): List<String> = buildList {
        PhoneSkillCatalogFrames.send(McpServer.Dispatch.Skills(7L, params), reply, ::add)
    }

    @Test fun ordinaryRepliesAndAnExactlyFullCatalogUseOneUnchangedFrame() {
        val full = McpServer.result(7L, mapOf("description" to "x"))
        val small = full.replace("\"x\"", "\"" + "x".repeat(limit - full.length) + "\"")
        assertEquals(limit, small.length + 1)
        assertEquals(listOf(small), frames(catalog, small))
        val over = small.replace("xxx\"", "xxxx\"")
        assertEquals(limit + 1, over.length + 1)
        assertEquals(listOf(over), frames(mapOf("op" to "catalog"), over))
        assertEquals(listOf(over), frames(mapOf("op" to "get", "catalogParts" to 1L), over))
        assertTrue(frames(catalog, over).size > 1)
    }

    @Test fun fragmentsPreserveTheEntireSnapshotAcrossUtf8AndJsonEscaping() {
        val prefix = McpServer.result(7L, "").substringBeforeLast('"')
        val size = 512 * 1024
        val text = "x".repeat(size - 1 - prefix.length) + "📒" + "\"\\\n\u2028".repeat(200000)
        val reply = McpServer.result(7L, text)
        assertTrue(reply[size-1].isHighSurrogate() && reply[size].isLowSurrogate())
        val lines = frames(catalog, reply)
        assertTrue(lines.size > 2 && lines.all { it.length + 1 <= limit })
        val restored = buildString {
            for ((i, line) in lines.dropLast(1).withIndex()) {
                val frame = Json.parse(line.toByteArray().toString(Charsets.UTF_8)) as Map<*, *>
                assertEquals("dsh-go/phone-skills/catalog-part", frame["method"])
                val part = frame["params"] as Map<*, *>
                assertEquals(7L, part["id"]); assertEquals(i.toLong(), part["index"])
                assertEquals(reply.length.toLong(), part["units"])
                append(part["text"] as String)
            }
        }
        assertEquals(reply, restored)
        assertEquals(McpServer.result(7L, mapOf("catalogParts" to lines.size - 1)), lines.last())
    }
}
