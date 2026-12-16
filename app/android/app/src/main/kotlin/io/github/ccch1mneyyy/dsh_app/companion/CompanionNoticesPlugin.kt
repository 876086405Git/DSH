package io.github.ccch1mneyyy.dsh_app.companion

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/** Exposes settings and a pull-based inbox. Signals contain only an epoch, even during engine startup. */
class CompanionNoticesPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var appContext: Context
    private lateinit var channel: MethodChannel
    private val main = Handler(Looper.getMainLooper())
    private var boundNotices: CompanionNotices? = null
    @Volatile private var attached = false

    private fun bindNotices(instance: CompanionNotices): CompanionNotices {
        boundNotices?.let { return it }
        boundNotices = instance
        instance.signal = { epoch -> if (attached) channel.invokeMethod("noticeSignal", mapOf("epoch" to epoch)) }
        return instance
    }

    private fun ensureNotices(): CompanionNotices = bindNotices(CompanionNotices.get(appContext))

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        attached = true
        channel = MethodChannel(binding.binaryMessenger, "dsh/companion")
        channel.setMethodCallHandler(this)
        activePlugin = this
        // Defer component check off DshFlutterEngine.getOrCreate(); instantiate CompanionNotices only if enabled.
        checkExecutor.execute {
            val enabled = isNoticeListenerEnabled(appContext)
            noticeComponentEnabled = enabled
            if (!enabled) return@execute
            main.post {
                if (attached) ensureNotices().refreshBinding()
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        if (activePlugin === this) activePlugin = null
        boundNotices?.signal = null
        boundNotices = null
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            val notices = ensureNotices()
            val value: Any? = when (call.method) {
                "notices.status" -> notices.status()
                "notices.setEnabled" -> {
                    val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                    noticeComponentEnabled = enabled
                    notices.setEnabled(enabled)
                    notices.status()
                }
                "notices.setLevel" -> {
                    notices.setLevel(requireNotNull(call.argument<String>("pkg")), requireNotNull(call.argument<String>("level")))
                    notices.status()
                }
                "notices.recentApps" -> notices.recentApps()
                "notices.pending" -> notices.pending()
                "notices.takeBatch" -> notices.take(
                    requireNotNull(call.argument<String>("pkg")), requireNotNull(call.argument<List<String>>("keys")),
                    requireNotNull(call.argument<Number>("epoch")).toLong())
                "notices.record" -> notices.record(requireNotNull(call.argument<Number>("epoch")).toLong(),
                    call.argument<Int>("judged") ?: 0, call.argument<Int>("said") ?: 0)
                else -> return result.notImplemented()
            }
            result.success(value)
        } catch (_: IllegalArgumentException) {
            result.error("invalid_notice_arguments", null, null)
        } catch (error: Exception) {
            result.error("notice_platform_failed", error.javaClass.simpleName, null)
        }
    }

    companion object {
        @Volatile private var activePlugin: CompanionNoticesPlugin? = null
        @Volatile private var noticeComponentEnabled: Boolean? = null
        private val checkExecutor by lazy {
            Executors.newSingleThreadExecutor { r -> Thread(r, "dsh-companion-notices-init").apply { isDaemon = true } }
        }

        private fun isNoticeListenerEnabled(context: Context): Boolean = runCatching {
            context.packageManager.getComponentEnabledSetting(ComponentName(context, NoticeListener::class.java)) ==
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        }.getOrDefault(false)

        /** Called on MainActivity.onResume(): skips all Binder/SharedPreferences work when disabled. */
        internal fun refreshBindingIfEnabled(context: Context) {
            val plugin = activePlugin
            val bound = plugin?.boundNotices
            if (bound != null) {
                if (noticeComponentEnabled != false) bound.refreshBinding()
                return
            }
            if (noticeComponentEnabled == false) return
            val app = context.applicationContext
            checkExecutor.execute {
                val enabled = isNoticeListenerEnabled(app)
                noticeComponentEnabled = enabled
                if (!enabled) return@execute
                Handler(Looper.getMainLooper()).post {
                    val current = activePlugin
                    if (current != null && current.attached) current.ensureNotices().refreshBinding()
                    else CompanionNotices.get(app).refreshBinding()
                }
            }
        }
    }
}
