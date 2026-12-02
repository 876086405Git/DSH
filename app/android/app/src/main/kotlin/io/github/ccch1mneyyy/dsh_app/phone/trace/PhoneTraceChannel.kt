package io.github.ccch1mneyyy.dsh_app.phone.trace

import android.os.Handler
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

/** Separate read-only channel: no phone arguments, policy changes, or execution entry point. */
class PhoneTraceChannel(messenger: BinaryMessenger, private val main: Handler, private val io: Executor,
    private val read: () -> List<Map<String, Any?>>,
    private val readSelfCheck: (String) -> Map<String, Any?>?) {
    @Volatile private var closed = false
    private val channel = MethodChannel(messenger, "dsh/phone/trace")

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method !in setOf("list", "read", "readSelfCheck")) { result.notImplemented(); return@setMethodCallHandler }
            val idKey = if (call.method == "readSelfCheck") "run_handle" else "trace_id"
            val id = (call.arguments as? Map<*, *>)?.get(idKey) as? String
            if (call.method != "list" && id == null) {
                result.error("invalid_trace", "A trace ID is required", null)
                return@setMethodCallHandler
            }
            io.execute {
                val value = runCatching {
                    if (call.method == "readSelfCheck") readSelfCheck(checkNotNull(id))
                    else {
                        val records = read()
                        if (call.method == "list") records.map { record -> record.filterKeys { it in SUMMARY } }
                        else records.firstOrNull { it["trace_id"] == id }
                    }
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
