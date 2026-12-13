package io.github.ccch1mneyyy.dsh_app.phone

import java.util.UUID

/** The logical interruption record only. No payload, replay or physical-resource receipts.
 * Its storage lock never calls Tasks, the registry, listeners or UI. status() is memory-only.
 * A record left by an earlier process is only a hint: that process can never save its end state,
 * so refusing calls until it was acknowledged locked phone control for good (#3621). */
class PhoneTaskJournal(
    private val read: () -> String?,
    private val commit: (String) -> Boolean,
    private val processInstance: String = PROCESS_INSTANCE,
    /** Non-blocking write for a later action of a committed record. Losing it only makes the
     * hint show an earlier action; a later commit carries the in-memory state anyway. */
    private val save: (String) -> Unit = { commit(it) },
    private val clock: () -> Long = System::currentTimeMillis,
) {
    class Record internal constructor(val token: String, val process: String,
        val taskId: Long, val lifecycle: Long, val startedAt: Long,
        val tool: String = "", val detail: String = "", val at: Long = startedAt)
    private val lock = Any()
    private var loaded = false
    private var attempted = false
    private var records = emptyList<Record>()
    private val failedClears = mutableSetOf<String>()
    private var batch = emptySet<String>()
    private var batchToken: String? = null
    private var corruptToken: String? = null
    private var error: String? = null
    @Volatile private var summary: Map<String, Any?> = mapOf(
        "version" to 1, "state" to "loading", "count" to 0, "batchToken" to null, "error" to null, "last" to null)

    fun status(): Map<String, Any?> = summary
    fun record(owner: PhoneTasks.Owner) = Record(UUID.randomUUID().toString(), processInstance,
        owner.taskId, owner.lifecycle, clock())

    fun load(): Boolean = synchronized(lock) { loadLocked() }
    private fun loadLocked(): Boolean {
        if (loaded) return true
        if (attempted) return false
        attempted = true
        val raw = try { read() } catch (_: Exception) { error = "loadFailed"; publish(); return false }
        return try {
            records = if (raw == null) emptyList() else decode(raw)
            loaded = true
            error = null
            publish()
            true
        } catch (_: Exception) {
            corruptToken = UUID.randomUUID().toString()
            error = null
            publish()
            false
        }
    }

    /** Runs on the bridge call thread, before Begin/prepare and outside all task locks.
     * Only storage that cannot be read or written refuses; an earlier process's records never do. */
    fun refusal(): String? = synchronized(lock) {
        if (!loadLocked() || error != null) STORAGE_MESSAGE else null
    }

    /** The first action of a scope is committed before it runs. Later actions of the same scope
     * only refresh what the hint shows and never refuse the call. */
    fun mark(record: Record, tool: String, detail: String): Boolean = synchronized(lock) {
        if (!loadLocked() || error != null) return false
        val acting = Record(record.token, record.process, record.taskId, record.lifecycle, record.startedAt, tool, detail, clock())
        val index = records.indexOfFirst { it.token == record.token }
        if (index >= 0) {
            records = records.toMutableList().also { it[index] = acting }
            try { save(encode(records)) } catch (_: Exception) {}
            return true
        }
        // Unacknowledged hints of earlier processes make room for new work instead of refusing it.
        val evicted = records.filter { it.process != processInstance }.sortedBy { it.at }
            .take((records.size + 1 - MAX_RECORDS).coerceAtLeast(0)).map { it.token }.toSet()
        val next = records.filterNot { it.token in evicted } + acting
        if (next.size > MAX_RECORDS) { error = "writeFailed"; publish(); return false }
        write(next)
    }

    /** Caller has proved this exact scope's body and strict cleanup finished. Even an unconfirmed
     * mark is removed with a real commit: a failed prior write is not evidence of absence. */
    fun clear(record: Record): Boolean = synchronized(lock) {
        if (!loadLocked()) return false
        val ok = write(records.filterNot { it.token == record.token })
        if (ok) failedClears.remove(record.token) else failedClears.add(record.token)
        error = if (ok && failedClears.isEmpty()) null else "writeFailed"
        publish()
        ok
    }

    fun acknowledge(token: String): Boolean = synchronized(lock) {
        if (token == corruptToken) {
            val ok = persist(emptyList())
            if (ok) { loaded = true; corruptToken = null }
            error = if (ok) null else "writeFailed"
            publish()
            return ok
        }
        if (!loaded || error != null || token != batchToken || batch.isEmpty()) return false
        write(records.filterNot { it.process != processInstance && it.token in batch })
    }

    /** Retry an actual read or persist the last known snapshot after a failed transaction.
     * Failed ACK is not replayed; the original visible batch still needs its user's ACK. */
    fun retryStorage(): Boolean = synchronized(lock) {
        if (corruptToken != null) return false
        if (!loaded) { attempted = false; return loadLocked() }
        if (error == null) true else write(records)
    }

    private fun encode(next: List<Record>) = Json.write(mapOf("version" to 1, "records" to next.map { r -> mapOf(
        "token" to r.token, "processInstance" to r.process, "taskId" to r.taskId,
        "lifecycle" to r.lifecycle, "startedAt" to r.startedAt, "tool" to r.tool, "detail" to r.detail, "at" to r.at) }))

    private fun persist(next: List<Record>): Boolean = try { commit(encode(next)) } catch (_: Exception) { false }

    private fun write(next: List<Record>): Boolean {
        val ok = persist(next)
        if (ok) { records = next; error = if (failedClears.isEmpty()) null else "writeFailed" } else error = "writeFailed"
        publish()
        return ok
    }

    private fun publish() {
        val old = records.filter { it.process != processInstance }.map { it.token }.toSet()
        if (old != batch) { batch = old; batchToken = if (old.isEmpty()) null else UUID.randomUUID().toString() }
        val state = when {
            corruptToken != null -> "corrupt"
            error != null -> "error"
            loaded -> "ready"
            else -> "loading"
        }
        val last = records.filter { it.token in batch }.maxByOrNull { it.at }.takeIf { state == "ready" }
        summary = mapOf("version" to 1, "state" to state, "count" to batch.size,
            "batchToken" to (corruptToken ?: batchToken.takeIf { state == "ready" }), "error" to error,
            "last" to last?.let { mapOf("tool" to it.tool, "detail" to it.detail, "at" to it.at) })
    }

    private fun decode(raw: String): List<Record> {
        val root = Json.parse(raw) as? Map<*, *> ?: error("format")
        require(root.keys == setOf("version", "records") && root["version"] == 1L)
        val list = root["records"] as? List<*> ?: error("records")
        require(list.size <= MAX_RECORDS)
        val decoded = list.map { item ->
            val m = item as? Map<*, *> ?: error("record")
            // 1.9.0 wrote no action keys; its records still decode and show only their time.
            require(m.keys - ACTION_KEYS == setOf("token", "processInstance", "taskId", "lifecycle", "startedAt"))
            fun uuid(key: String): String = (m[key] as? String)?.takeIf {
                runCatching { UUID.fromString(it).toString() == it }.getOrDefault(false)
            } ?: error("uuid")
            fun number(key: String): Long = (m[key] as? Long)?.takeIf { it >= 0 } ?: error("number")
            val startedAt = number("startedAt")
            Record(uuid("token"), uuid("processInstance"), number("taskId"), number("lifecycle"), startedAt,
                m["tool"] as? String ?: "", m["detail"] as? String ?: "", m["at"]?.let { number("at") } ?: startedAt)
        }
        require(decoded.map { it.token }.distinct().size == decoded.size)
        return decoded
    }

    companion object {
        private val PROCESS_INSTANCE = UUID.randomUUID().toString()
        private const val MAX_RECORDS = 256
        private val ACTION_KEYS = setOf("tool", "detail", "at")
        // Typed text, share text and notification bodies are never kept.
        private val DETAIL_KEYS = listOf("command", "app", "url", "skill", "kind", "key", "direction", "dir", "target_text")
        private const val DETAIL_MAX = 120
        private val WHITESPACE = Regex("\\s+")
        private val SHELL_BREAKS = Regex("[;&|()]+")
        private val PROGRAM = Regex("[A-Za-z0-9_./+-]+")
        // Escapes and quoted spans, an unterminated quote running to the end. Each becomes a quote
        // mark that stays inside its word, so that word never passes PROGRAM.
        private val QUOTED = Regex("""(?s)\\.|'[^']*'?|"(?:\\.|[^"\\])*"?""")

        /** What the call was about to do, for the hint after a crash. Never credentials: a shell
         * command keeps only its program names and a URL only its scheme and host. */
        fun detail(args: Map<*, *>): String {
            val text = summarize(args)?.replace(WHITESPACE, " ") ?: return ""
            if (text.length <= DETAIL_MAX) return text
            // Never persist half of a surrogate pair.
            return text.take(if (text[DETAIL_MAX - 1].isHighSurrogate()) DETAIL_MAX - 1 else DETAIL_MAX) + "…"
        }

        // A local plan nests its actions; its first described step says where it was acting.
        private fun summarize(args: Map<*, *>): String? = DETAIL_KEYS.firstNotNullOfOrNull { key ->
            val value = (args[key] as? String)?.trim()?.takeIf { it.isNotEmpty() } ?: return@firstNotNullOfOrNull null
            when (key) { "command" -> programs(value); "url" -> site(value); else -> value }.takeIf { it.isNotEmpty() }
        } ?: (args["steps"] as? List<*>)?.firstNotNullOfOrNull { step -> (step as? Map<*, *>)?.let(::summarize) }

        private fun programs(command: String) = command.replace(QUOTED, "'").split(SHELL_BREAKS)
            .mapNotNull { part -> part.trim().split(WHITESPACE).firstOrNull { it.isNotEmpty() && '=' !in it } }
            .filter(PROGRAM::matches).distinct().joinToString(" ")

        private fun site(url: String) = runCatching { java.net.URI(url) }.getOrNull()
            ?.let { listOfNotNull(it.scheme, it.host).joinToString("://") }.orEmpty()

        // l10n:keep agent storage result
        const val STORAGE_MESSAGE = "无法保存或读取手机任务记录，本次未执行。请打开 DSH Go，在「设置 → 手机操控」页顶部的任务记录卡片上点按钮修复（不是系统的无障碍设置页）。"
    }
}
