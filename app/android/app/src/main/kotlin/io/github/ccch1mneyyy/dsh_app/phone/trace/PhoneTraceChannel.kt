package io.github.ccch1mneyyy.dsh_app.phone.trace

import android.os.Handler
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

/** Separate read-only channel: no phone arguments, policy changes, or execution entry point. */
class PhoneTraceChannel(messenger: BinaryMessenger, private val main: Handler, private val io: Executor,
    private val read: () -> List<Map<String, Any?>>) {
    @Volatile private var closed = false
    private val channel = MethodChannel(messenger, "dsh/phone/trace")

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("list", "read")) { result.notImplemented(); return@setMethodCallHandler }
            val id = if (call.method == "read") (call.arguments as? Map<*, *>)?.get("trace_id") as? String else null
            if (call.method == "read" && id == null) {
                result.error("invalid_trace", "A trace ID is required", null)
                return@setMethodCallHandler
            }
            io.execute {
                val value = runCatching {
                    val records = read()
                    if (call.method == "list") records.map { record -> record.filterKeys { it in SUMMARY } }
                    else records.firstOrNull { it["trace_id"] == id }
                }
                main.post {
                    if (!closed) value.fold(result::success) { result.error("trace_read_failed", "Could not read phone counters", null) }
                }
            }
        }
    }

    fun close() { closed = true; channel.setMethodCallHandler(null) }

    companion object {
        private val SUMMARY = setOf("trace_id", "task_id", "start_ms", "end_ms", "completed", "call_count",
            "calls_truncated", "waits_truncated", "persisted", "storage_error")
    }
}
