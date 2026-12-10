package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.Json

/** A completed-task ring. The caller runs storage on one IO lane, never in a task listener. */
class PhoneTraceStore(private val read: () -> String?, private val commit: (String) -> Boolean) {
    private var records: List<Map<String, Any?>>? = null
    var failed = false
        private set

    @Synchronized fun all(): List<Map<String, Any?>> {
        records?.let { return it }
        try {
            val raw = read()
            val decoded = if (raw == null) emptyList() else {
                val root = Json.parseStrict(raw, maxDepth = 10) as? Map<*, *> ?: error("trace format")
                require(root["schema_version"] == 1L)
                val tasks = root["tasks"] as? List<*> ?: error("trace tasks")
                require(tasks.size <= MAX_TASKS)
                tasks.map { decode(it as? Map<*, *> ?: error("trace task")) }
            }
            records = decoded
            failed = false
            return decoded
        } catch (_: Exception) {
            failed = true
            error("Could not read phone counters")
        }
    }

    /** Older processes contribute disk-only rows. Current rows follow this process's sealing order,
     * including memory-only records, then its active tasks. Elapsed clocks can reset across boots. */
    internal fun recordsWithCurrent(trace: PhoneTrace): List<Map<String, Any?>> {
        val saved = runCatching { all() }.getOrDefault(emptyList())
        val records = saved.associateByTo(linkedMapOf()) { it["trace_id"] }
        val persisted = records.keys.toSet()
        for (row in trace.current()) {
            val id = row["trace_id"]
            records.remove(id) // Reinsert even persisted rows at their current position.
            records[id] = row
        }
        return records.values.toList().takeLast(MAX_TASKS).asReversed().map {
            it + mapOf("persisted" to (it["trace_id"] in persisted), "storage_error" to failed)
        }
    }

    @Synchronized fun append(task: Map<String, Any?>): Boolean {
        val before = try { all() } catch (_: IllegalStateException) { return false }
        val next = (before.filterNot { it["trace_id"] == task["trace_id"] } + task).takeLast(MAX_TASKS)
        val ok = try { commit(Json.write(mapOf("schema_version" to 1, "tasks" to next))) } catch (_: Exception) { false }
        failed = !ok
        if (ok) records = next
        return ok
    }

    companion object {
        const val MAX_TASKS = 50
        private val TOOLS = setOf("apps", "open", "intent", "calendar_list", "notify", "clipboard", "screen", "collect",
            "tap", "type", "scroll", "key", "tap_xy", "handoff", "android_shell", "diagnostics", "replay", "run", "task", "unknown")
        private val OUTCOMES = setOf("success", "error", "denied", "stopped")
        private val STEP_TIMINGS = listOf("resolve_ms", "act_ms", "wait_ms")
        private val STEP_COUNTERS = listOf("wait_event_count", "tree_node_visits")
        private val WAIT_REASONS = setOf("expect", "expected", "condition", "stable", "settled", "timeout", "none")
        private val WAIT_KINDS = setOf("confirm", "handoff", "pause")

        // Disk is an input boundary too: copying an unknown field here could export application text.
        private fun decode(raw: Map<*, *>): Map<String, Any?> {
            fun number(m: Map<*, *>, key: String, nullable: Boolean = false): Long? {
                val value = m[key]
                if (nullable && value == null) return null
                return (value as? Long)?.takeIf { it >= 0 } ?: error("trace number")
            }
            fun flag(m: Map<*, *>, key: String): Boolean = m[key] as? Boolean ?: error("trace flag")
            fun id(m: Map<*, *>, key: String, nullable: Boolean = false): String? {
                if (nullable && m[key] == null) return null
                return (m[key] as? String)?.takeIf { it.length in 1..256 && it.none { c -> c < ' ' } } ?: error("trace id")
            }
            fun choice(m: Map<*, *>, key: String, allowed: Set<String>): String =
                (m[key] as? String)?.takeIf { it in allowed } ?: error("trace category")
            require(raw["schema_version"] == 1L && raw["source"] == "runtime_counter" && flag(raw, "completed"))
            val start = checkNotNull(number(raw, "start_ms"))
            val end = checkNotNull(number(raw, "end_ms"))
            require(end >= start)
            val calls = raw["calls"] as? List<*> ?: error("trace calls")
            val waits = raw["user_waits"] as? List<*> ?: error("trace waits")
            require(calls.size <= PhoneTrace.MAX_CALLS && waits.size <= PhoneTrace.MAX_WAITS)
            var stepsLeft = PhoneTrace.MAX_STEPS_PER_TASK
            val decodedCalls = calls.map { value ->
                val m = value as? Map<*, *> ?: error("trace call")
                val a = checkNotNull(number(m, "start_ms"))
                val b = checkNotNull(number(m, "end_ms"))
                require(a >= start && b in a..end)
                val steps = m["steps"] as? List<*> ?: error("trace steps")
                require(steps.size <= stepsLeft)
                stepsLeft -= steps.size
                linkedMapOf(
                    "call_id" to id(m, "call_id", true),
                    "tool" to choice(m, "tool", TOOLS),
                    "start_ms" to a, "end_ms" to b,
                    "user_wait_ms" to number(m, "user_wait_ms", true),
                    "outcome" to choice(m, "outcome", OUTCOMES),
                    "response_chars" to number(m, "response_chars"), "has_image" to flag(m, "has_image"),
                    "steps_truncated" to flag(m, "steps_truncated"),
                    "steps" to steps.map { step ->
                        val item = step as? Map<*, *> ?: error("trace step")
                        linkedMapOf<String, Any?>("index" to number(item, "index")).apply {
                            for (key in STEP_TIMINGS) if (item.containsKey(key)) put(key, number(item, key, nullable = key != "resolve_ms"))
                            if (item.containsKey("completed")) put("completed", flag(item, "completed"))
                            for (key in STEP_COUNTERS) if (item.containsKey(key)) put(key, number(item, key, nullable = true))
                            if (item.containsKey("waited_for")) put("waited_for", choice(item, "waited_for",
                                WAIT_REASONS))
                        }
                    },
                )
            }
            val decodedWaits = waits.map { value ->
                val m = value as? Map<*, *> ?: error("trace wait")
                val a = checkNotNull(number(m, "start_ms"))
                val b = checkNotNull(number(m, "end_ms"))
                require(a >= start && b in a..end)
                mapOf("start_ms" to a, "end_ms" to b, "kind" to choice(m, "kind", WAIT_KINDS))
            }
            return linkedMapOf(
                "schema_version" to 1, "source" to "runtime_counter", "clock" to "android_elapsed_realtime",
                "trace_id" to id(raw, "trace_id"), "task_id" to number(raw, "task_id", true),
                "session_id" to id(raw, "session_id", true), "run_id" to id(raw, "run_id", true),
                "start_ms" to start, "end_ms" to end, "completed" to true,
                "call_count" to number(raw, "call_count"), "calls_truncated" to flag(raw, "calls_truncated"),
                "waits_truncated" to flag(raw, "waits_truncated"), "user_wait_ms" to number(raw, "user_wait_ms", true),
                "user_waits" to decodedWaits, "calls" to decodedCalls,
            )
        }
    }
}
