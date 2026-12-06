package io.github.ccch1mneyyy.dsh_app.phone

import java.util.Base64

/** Fixed MAIN-only commands accepted by the debug UI. The broadcast cannot choose a tool or a caller. */
internal class PhoneProbeCommand private constructor(val tool: String, val args: Map<String, Any?>) {
    companion object {
        val names = setOf("screen", "tap", "type", "scroll", "key", "tapxy", "open", "collect")

        fun from(cmd: String, text: (String) -> String?, number: (String) -> Int?, flag: (String) -> Boolean): PhoneProbeCommand {
            fun screen() = requireNotNull(text("sid")).also { require(it.matches(Regex("s[0-9]+"))) }
            fun id() = requireNotNull(number("id")).also { require(it > 0) }
            val args: Map<String, Any?> = when (cmd) {
                "screen" -> mapOf("detail" to flag("detail"), "image" to flag("image"))
                "tap" -> mapOf("screen" to screen(), "id" to id(), "long" to flag("long"))
                "type" -> mapOf("screen" to screen(), "id" to id(), "text" to text("text").orEmpty(), "submit" to flag("submit"))
                "scroll" -> buildMap {
                    put("screen", screen())
                    put("direction", (text("dir") ?: "down").lowercase().also { require(it in PhoneToolCatalog.DIRECTIONS) })
                    number("id")?.let { require(it > 0); put("id", it) }
                }
                "key" -> buildMap {
                    put("key", (text("key") ?: "back").lowercase().also { require(it in PhoneToolCatalog.KEYS) })
                    if (text("sid") != null) put("screen", screen())
                }
                "tapxy" -> mapOf("observation" to screen(), "x" to requireNotNull(number("x")), "y" to requireNotNull(number("y")))
                "open" -> mapOf("app" to requireNotNull(text("pkg")).also { require(it.isNotBlank()) })
                "collect" -> buildMap {
                    put("screen", screen())
                    put("list", id())
                    number("pages")?.let { put("max_pages", it) }
                    text("until")?.let { put("until", it) }
                }
                else -> throw IllegalArgumentException()
            }
            return PhoneProbeCommand(if (cmd == "tapxy") PhoneToolCatalog.TAP_XY else cmd, args)
        }
    }
}

internal data class PhoneProbeCollection(val pages: Int, val stop: String, val count: Int)
internal data class PhoneProbeFacts(val id: String, val pkg: String?, val secure: Boolean, val poor: Boolean, val screenText: String, val hadOcr: Boolean, val collection: PhoneProbeCollection?)

/** The native formatter quotes ambiguous labels. Skip JSON strings, including input values, while finding row starts. */
internal object ProbeDisplayedRow {
    private val tokens = Regex("""("(?:\\.|[^"\\])*")|(?:^| {3})(?:\+?⚠?|列表 )\[(\d+)](?= |$)""")

    fun find(text: String, id: Int): String? {
        var found: String? = null
        for (line in text.lineSequence().map(String::trimStart)) {
            val rows = tokens.findAll(line).filter { it.groups[2] != null }.toList()
            for ((i, row) in rows.withIndex()) if (row.groupValues[2] == id.toString()) {
                if (found != null) return null
                found = line.substring(row.range.first, rows.getOrNull(i + 1)?.range?.first ?: line.length).trim()
            }
        }
        return found
    }
}

internal data class PhoneProbeReply(val text: String, val image: ByteArray?, val mime: String?, val error: Boolean, val facts: PhoneProbeFacts? = null) {
    fun body(cmd: String): String = when {
        error -> "ok=false msg=$text"
        cmd == "screen" && facts != null -> "id=${facts.id} pkg=${facts.pkg} secure=${facts.secure} hidden=false poor=${facts.poor} image=${image?.size ?: 0}B ${mime.orEmpty()}\n$text"
        cmd == "collect" && facts?.collection != null -> facts.collection.let { "pages=${it.pages} stop=${it.stop} items=${it.count}\n$text" }
        facts != null && text.endsWith(facts.screenText) -> {
            val message = text.removeSuffix(facts.screenText).trimEnd()
            "ok=true msg=$message\n----\nid=${facts.id}\n${facts.screenText}"
        }
        else -> "ok=true msg=$text"
    }

    companion object {
        /** Read only the selected, fully encoded MCP reply, including its filtered image. */
        fun from(line: String): PhoneProbeReply {
            val result = (Json.parse(line) as? Map<*, *>)?.get("result") as? Map<*, *> ?: error("probe reply unavailable")
            val content = (result["content"] as? List<*>)?.filterIsInstance<Map<*, *>>() ?: error("probe reply unavailable")
            val text = content.single { it["type"] == "text" }["text"] as String
            val image = content.singleOrNull { it["type"] == "image" }
            return PhoneProbeReply(text, image?.let { Base64.getDecoder().decode(it["data"] as String) },
                image?.get("mimeType") as? String, result["isError"] == true)
        }
    }
}
