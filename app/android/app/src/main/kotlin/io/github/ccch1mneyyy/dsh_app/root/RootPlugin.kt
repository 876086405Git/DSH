package io.github.ccch1mneyyy.dsh_app.root

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Flutter bridge for plugin-gated Android Root capabilities:
 * `MethodChannel("dsh/root")` and `EventChannel("dsh/root/events")`.
 */
class RootPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private lateinit var appContext: Context
    private lateinit var methodChannel: MethodChannel
    private lateinit var eventChannel: EventChannel
    private val main = Handler(Looper.getMainLooper())
    private var io = Executors.newCachedThreadPool { r -> Thread(r, "dsh-root-plugin").apply { isDaemon = true } }
    private var eventSink: RootController.EventSink? = null
    @Volatile private var attached = false

    private val controller: RootController get() = RootController.get(appContext)

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = true
        appContext = binding.applicationContext
        if (io.isShutdown) {
            io = Executors.newCachedThreadPool { r -> Thread(r, "dsh-root-plugin").apply { isDaemon = true } }
        }
        methodChannel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
        eventChannel = EventChannel(binding.binaryMessenger, EVENTS_CHANNEL).also { it.setStreamHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink?.let { RootController.peek()?.removeSink(it) }
        eventSink = null
        io.shutdown()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        RootController.get(appContext).attachActivity(binding.activity)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivity() {
        RootController.peek()?.attachActivity(null)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink?.let { RootController.peek()?.removeSink(it) }
        if (events == null) {
            eventSink = null
            return
        }
        val sink = RootController.EventSink { payload ->
            if (attached) runCatching { events.success(payload) }
        }
        eventSink = sink
        val ctrl = controller
        ctrl.addSink(sink)
        io.execute {
            val snapshot = mapOf("kind" to "gate") + ctrl.status()
            main.post { if (attached && eventSink === sink) runCatching { events.success(snapshot) } }
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink?.let { RootController.peek()?.removeSink(it) }
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> async(result) { controller.status() }
            "refreshGate" -> async(result) { controller.refreshGate() }
            "authorize" -> async(result) { controller.authorize() }
            "setBridgeEnabled" -> {
                val enabled = when (val raw = call.arguments) {
                    is Boolean -> raw
                    is Map<*, *> -> raw["enabled"] as? Boolean
                    else -> null
                }
                if (enabled == null) {
                    result.error("invalidArguments", "Expected enabled boolean", null)
                } else {
                    async(result) { controller.setBridgeEnabled(enabled) }
                }
            }
            "setPolicy" -> {
                val args = call.arguments as? Map<*, *>
                val policy = args?.get("policy") as? String
                val ttlMs = when (val raw = args?.get("ttlMs")) {
                    is Int -> raw.toLong()
                    is Long -> raw
                    else -> null
                }
                if (policy == null) {
                    result.error("invalidArguments", "Expected policy string", null)
                } else {
                    async(result) { controller.setPolicy(policy, ttlMs) }
                }
            }
            "revokeAll" -> async(result) { controller.revokeAll() }
            "ptyEnvironment" -> result.success(controller.pty.environment())
            "ptyShells" -> async(result) { controller.pty.shells() }
            "ptyList" -> async(result) { controller.pty.list() }
            "ptyCreate" -> {
                val args = call.arguments as? Map<*, *>
                val id = args?.get("id") as? String
                if (id.isNullOrBlank()) {
                    result.error("invalidArguments", "Missing terminal id", null)
                    return
                }
                val cols = asInt(args["cols"]) ?: 80
                val rows = asInt(args["rows"]) ?: 24
                val shellPath = args["shellPath"] as? String
                val cwd = args["cwd"] as? String
                asyncPty(result) { controller.pty.create(id, cols, rows, shellPath, cwd) }
            }
            "ptyRename" -> {
                val args = call.arguments as? Map<*, *>
                val id = args?.get("id") as? String
                val title = args?.get("title") as? String
                if (id.isNullOrBlank() || title == null) {
                    result.error("invalidArguments", "Missing id or title", null)
                } else {
                    async(result) { controller.pty.rename(id, title) }
                }
            }
            "ptyClose" -> {
                val id = extractId(call.arguments)
                if (id == null) result.error("invalidArguments", "Missing id", null)
                else async(result) { controller.pty.close(id) }
            }
            "ptyRetain" -> {
                val id = extractId(call.arguments)
                if (id == null) result.error("invalidArguments", "Missing id", null)
                else async(result) { controller.pty.retain(id) }
            }
            "ptyWrite" -> {
                val args = call.arguments as? Map<*, *>
                val id = args?.get("id") as? String
                val raw = args?.get("data")
                val bytes = when (raw) {
                    is ByteArray -> raw
                    is String -> raw.toByteArray(Charsets.UTF_8)
                    else -> null
                }
                if (id.isNullOrBlank() || bytes == null) {
                    result.error("invalidArguments", "Missing id or data", null)
                } else {
                    async(result) { controller.pty.write(id, bytes) }
                }
            }
            "ptyResize" -> {
                val args = call.arguments as? Map<*, *>
                val id = args?.get("id") as? String
                val cols = asInt(args?.get("cols"))
                val rows = asInt(args?.get("rows"))
                val xpx = asInt(args?.get("xpx")) ?: 0
                val ypx = asInt(args?.get("ypx")) ?: 0
                if (id.isNullOrBlank() || cols == null || rows == null) {
                    result.error("invalidArguments", "Missing id, cols or rows", null)
                } else {
                    async(result) { controller.pty.resize(id, cols, rows, xpx, ypx) }
                }
            }
            "ptySignal" -> {
                val args = call.arguments as? Map<*, *>
                val id = args?.get("id") as? String
                val signal = asInt(args?.get("signal"))
                if (id.isNullOrBlank() || signal == null) {
                    result.error("invalidArguments", "Missing id or signal", null)
                } else {
                    async(result) { controller.pty.signal(id, signal) }
                }
            }
            "ptyAttach" -> {
                val id = extractId(call.arguments)
                if (id == null) result.error("invalidArguments", "Missing id", null)
                else asyncPty(result) { controller.pty.attach(id) }
            }
            "ptyDetach" -> {
                val args = call.arguments as? Map<*, *>
                val id = extractId(call.arguments)
                val attachmentId = args?.get("attachmentId") as? String
                if (id == null) result.error("invalidArguments", "Missing id", null)
                else async(result) { controller.pty.detach(id, attachmentId) }
            }
            else -> result.notImplemented()
        }
    }

    private fun async(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val value = work()
                main.post { if (attached) result.success(value) }
            } catch (e: Exception) {
                main.post { if (attached) result.error("rootError", e.message ?: "Root error", null) }
            }
        }
    }

    private fun asyncPty(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val value = work()
                main.post { if (attached) result.success(value) }
            } catch (e: RootPtyException) {
                main.post { if (attached) result.error(e.code, e.message, null) }
            } catch (e: Exception) {
                main.post { if (attached) result.error("ptyError", e.message ?: "PTY error", null) }
            }
        }
    }

    private fun extractId(raw: Any?): String? = when (raw) {
        is String -> raw.takeIf { it.isNotBlank() }
        is Map<*, *> -> (raw["id"] as? String)?.takeIf { it.isNotBlank() }
        else -> null
    }

    private fun asInt(raw: Any?): Int? = when (raw) {
        is Int -> raw
        is Long -> raw.toInt()
        else -> null
    }

    companion object {
        const val CHANNEL = "dsh/root"
        const val EVENTS_CHANNEL = "dsh/root/events"
    }
}
