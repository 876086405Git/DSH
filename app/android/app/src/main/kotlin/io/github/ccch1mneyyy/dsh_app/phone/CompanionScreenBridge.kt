package io.github.ccch1mneyyy.dsh_app.phone

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.companion.CompanionConversationNotification
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.a11y.PhoneA11yService
import java.time.LocalDate
import java.time.Instant
import java.time.ZoneId
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import org.json.JSONObject

private class ScreenSampleLease(val id: String, val generation: Long, val at: Long,
    val packageName: String, val accessibility: PhoneA11yService?) {
    // ScreenSettings reads and writes this under its quota lock.
    var countWhenShown = false
}

/** The two local phone-channel entries for optional, read-only companionship. */
class CompanionScreenBridge(context: Context, private val control: PhoneControl, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val shared = settings(app)
    private val owner = Any()
    private val main = Handler(Looper.getMainLooper())
    private val events = EventChannel(messenger, "dsh/companion_screen/state")
    private var sink: EventChannel.EventSink? = null
    @Volatile private var closed = false
    @Volatile private var latest: ScreenSampleLease? = null
    private val changed: () -> Unit = {
        main.post { if (!closed) sink?.success(snapshot()) }
    }

    init {
        shared.listeners.add(changed)
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                sink = events; events.success(snapshot())
            }
            override fun onCancel(arguments: Any?) { sink = null }
        })
    }

    fun close() {
        if (closed) return
        closed = true
        latest = null
        shared.resident(owner, false)
        shared.listeners.remove(changed)
        events.setStreamHandler(null)
        sink = null
    }

    fun state(args: Map<*, *>?): Map<String, Any?> {
        if (closed) return mapOf("enabled" to false, "status" to "detached")
        when (args?.get("op") ?: "get") {
            "get" -> {}
            "resident" -> {
                shared.resident(owner, args?.get("active") == true)
                // Turned on together with 她一直在: the recording consent waited for her to be around.
                if (shared.active(owner, shared.generation) && shared.takeCaptureWanted() &&
                    !PhoneA11yService.isConnected()) shared.requestCapture()
            }
            "configure" -> {
                val was = shared.enabled
                if (!shared.configure(args!!)) return snapshot() + mapOf("error" to "invalid_or_unsaved_settings")
                // Turning her back on also ends a 先别吵 still running.
                if (!was && shared.enabled) resume()
            }
            "pause" -> shared.pause()
            "mute" -> shared.mute()
            "unmute" -> resume()
            "request_projection" -> requestProjection()
            "request_usage_access" -> {
                app.startActivity(Intent(android.provider.Settings.ACTION_USAGE_ACCESS_SETTINGS)
                    .setData(android.net.Uri.parse("package:${app.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            "permit" -> {
                val lease = latest
                val tier = args?.get("tier") as? String
                val allowed = lease != null && args?.get("sample_id") == lease.id && current(lease) &&
                    (tier == "cheap" || tier == "serious") && shared.permit(tier!!, lease)
                return snapshot() + mapOf("allowed" to allowed)
            }
            "finish" -> {
                val lease = latest
                val outcome = args?.get("outcome")
                if (lease == null || args?.get("sample_id") != lease.id ||
                    !(outcome == "shown" || outcome == "skipped" && current(lease)))
                    return snapshot() + mapOf("finished" to false)
                // The line already reached her window. A later pause/lock/TTL must not erase it.
                // This entry and sample run on the same plugin worker; consume the ID once.
                latest = null
                if (lease.accessibility != null) lease.accessibility.companionScreenFinish(lease.id)
                else CompanionScreenProjectionService.finish(app, lease.id)
                val saved = shared.finishQuota(lease, shown = outcome == "shown")
                if (outcome == "shown") shared.silence(null, lease.generation)
                return snapshot() + mapOf("finished" to true) +
                    if (saved) emptyMap() else mapOf("error" to "usage_not_saved")
            }
            "note" -> {
                (args?.get("scene") as? String)?.let(shared::note)
                if (args?.containsKey("reason") == true) {
                    val epoch = args["generation"]
                    val reason = args["reason"]
                    if ((epoch is Int || epoch is Long) &&
                        (reason == null || reason is String && reason in ScreenSettings.SILENT_REASONS)) {
                        shared.silence(reason as String?, (epoch as Number).toLong())
                    }
                }
            }
            "cost" -> {
                val id = args?.get("request_id") as? String
                val at = (args?.get("at_ms") as? Number)?.toLong()
                val amount = (args?.get("estimated_cny") as? Number)?.toDouble()
                if (id != null && at != null && (amount == null || amount.isFinite() && amount >= 0)) {
                    shared.cost(id, at, amount)
                }
            }
            else -> return snapshot() + mapOf("error" to "invalid_operation")
        }
        return snapshot()
    }

    /** PhonePlugin calls this on its existing blocking-work lane, never main. */
    fun sample(args: Map<*, *>? = null): Map<String, Any?> {
        val validation = args?.get("validate")
        if (validation != null) {
            val lease = latest
            if (validation !is String || lease == null || lease.id != validation || !current(lease)) return status("stale")
            val requireIdle = args?.get("require_idle") == true
            val valid = if (lease.accessibility != null) {
                PhoneA11yService.instance === lease.accessibility &&
                    lease.accessibility.companionScreenCurrent(control, shared.excluded, lease.packageName, requireIdle)
            } else !requireIdle && CompanionScreenProjectionService.permitsCurrent(app, control, shared.excluded, lease.packageName)
            return status(if (valid && current(lease)) "valid" else "stale")
        }
        val generation = shared.generation
        fun live() = !closed && shared.active(owner, generation) && !control.isLocked()
        if (args?.get("probe") == true) {
            if (args.keys != setOf("probe")) return status("invalid_arguments")
            if (!live()) return status("inactive")
            if (control.shownControls() != null) return status("phone_busy")
            val service = PhoneA11yService.instance
            if (service == null && !CompanionScreenProjectionService.running) return status("projection_required")
            val pkg = if (service != null) service.companionForegroundPackage()
                else CompanionScreenProjectionService.foregroundPackage(app)
            if (!live()) return status("inactive")
            return if (pkg == null) status("unknown_application")
                else status("active") + mapOf("package_name" to pkg)
        }
        if (args != null && args.isNotEmpty() && (args.keys.any { it !in setOf("image", "generation") } ||
            args["image"] !is Boolean)) return status("invalid_arguments")
        val image = args?.get("image") == true
        val requestedGeneration = args?.get("generation")
        if (image && ((requestedGeneration as? Number)?.toLong() != generation ||
            requestedGeneration !is Int && requestedGeneration !is Long)) return status("stale")
        if (image && (!shared.visionEnabled || shared.visionSelection == null || shared.visionHost == null))
            return status("image_not_enabled")
        if (!live()) return status("inactive")
        val sampleId = UUID.randomUUID().toString()
        latest = null
        val service = PhoneA11yService.instance
        val result = if (service != null) service.companionScreenSample(control, shared.excluded, ::live, sampleId, image)
            else CompanionScreenProjectionService.sample(app, control, shared.excluded, ::live, sampleId)
        if (!live()) return status("inactive")
        if (result["status"] != "observed") {
            if (result["status"] in setOf("projection_required", "usage_access_required")) {
                main.post { if (!closed) shared.silence("permission_required", generation) }
            }
            return result
        }
        val pkg = result["package_name"] as? String ?: return status("unknown_application")
        val lease = ScreenSampleLease(sampleId, generation, System.currentTimeMillis(), pkg, service)
        latest = lease
        val observedAt = (result["observed_at_ms"] as Number).toLong()
        main.post { if (!closed) shared.observed(observedAt, generation) }
        // UsageEvents/OCR do not establish all pixel sources without a11y.
        // Projection keeps its original text-only capability after opt-in.
        return result + mapOf("sample_id" to lease.id) + if (image && service == null)
            mapOf("image" to null, "image_status" to "source_metadata_unavailable") else emptyMap()
    }

    private fun current(lease: ScreenSampleLease): Boolean {
        val now = System.currentTimeMillis()
        return !closed && latest === lease && now >= lease.at && now - lease.at <= 60000 &&
            shared.active(owner, lease.generation) && !control.isLocked()
    }

    private fun resume() {
        shared.unmute()
        if (!PhoneA11yService.isConnected()) requestProjection()
    }

    private fun requestProjection() {
        if (shared.active(owner, shared.generation)) shared.requestCapture() else shared.wantCapture()
    }

    private fun snapshot(): Map<String, Any?> = shared.snapshot() + mapOf(
        "accessibility" to PhoneA11yService.isConnected(),
        "image_capture_supported" to (PhoneA11yService.isConnected() && Build.VERSION.SDK_INT in 34..37),
        "image_capture_os" to (Build.VERSION.SDK_INT in 34..37),
        "projection_active" to CompanionScreenProjectionService.running,
        "usage_access" to CompanionScreenProjectionService.hasUsageAccess(app))

    private fun status(value: String): Map<String, Any?> = mapOf("status" to value)

    companion object {
        @Volatile private var state: ScreenSettings? = null
        private fun settings(context: Context): ScreenSettings = state ?: synchronized(this) {
            state ?: ScreenSettings(context.applicationContext).also { settings ->
                state = settings
                // The conversation notification's 「先别看屏幕」 follows the switch, wherever it was flipped.
                var shown = settings.enabled
                settings.listeners.add {
                    if (settings.enabled != shown) {
                        shown = settings.enabled
                        CompanionConversationNotification.refresh(context.applicationContext)
                    }
                }
            }
        }
        fun isEnabled(context: Context): Boolean = settings(context).enabled
        fun pause(context: Context) = settings(context).pause()

        /** 再陪我看 from her float: on again with any 先别吵 ended; without accessibility the system asks to record. */
        fun watch(context: Context) {
            val shared = settings(context)
            if (!shared.configure(mapOf("enabled" to true))) return
            shared.unmute()
            if (PhoneA11yService.isConnected()) return
            if (shared.active(shared.generation)) shared.requestCapture() else shared.wantCapture()
        }
        internal fun generation(context: Context): Long = settings(context).captureGeneration
        internal fun captureAllowed(context: Context, generation: Long): Boolean = settings(context).captureActive(generation)
        internal fun changed(context: Context) = settings(context).signal()
        internal fun captureEnded(context: Context, generation: Long) = settings(context).captureEnded(generation)
    }
}

class CompanionScreenPauseReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_PAUSE) return
        CompanionScreenBridge.pause(context)
        android.widget.Toast.makeText(context, AppStrings.get(context, R.string.pet_companion_unwatched),
            android.widget.Toast.LENGTH_SHORT).show()
    }
    companion object { const val ACTION_PAUSE = "io.github.ccch1mneyyy.dsh_app.COMPANION_SCREEN_PAUSE" }
}

/** One process authority backed by settings; capture pixels/text are never persisted. */
private class ScreenSettings(private val app: Context) {
    private val prefs = app.getSharedPreferences("companion_screen", Context.MODE_PRIVATE)
    private val lock = Any()
    val listeners = CopyOnWriteArrayList<() -> Unit>()
    @Volatile var enabled = prefs.getBoolean("enabled", false)
        private set
    @Volatile var visionEnabled = prefs.getBoolean("vision_enabled", false)
        private set
    @Volatile var visionSelection = readVisionSelection(prefs.getString("vision_selection", null))
        private set
    @Volatile var visionHost = prefs.getString("vision_host", null)?.takeIf { validChoice(it, 512) }
        private set
    @Volatile var generation = 0L
        private set
    /** A settings change invalidates model observations, not a live OS consent. */
    @Volatile var captureGeneration = 0L
        private set
    // Every configure saved the old chat-app default too; read that copy as the new default.
    @Volatile var excluded = prefs.getStringSet("excluded_packages", null)?.toSet()
        ?.takeUnless { it == OLD_DEFAULT_EXCLUDED } ?: DEFAULT_EXCLUDED
        private set
    private var residentOwner: Any? = null
    private var frequency = prefs.getString("frequency", "normal")!!
    // The person's limit on lines an hour; 0, the default, is none. Every configure saved
    // the old defaults 6 and 12 before anyone could choose, so those copies read as none too.
    private var seriousPerHour = prefs.getInt("serious_per_hour", 0).takeUnless { it == 6 || it == 12 } ?: 0
    private var mutedUntil = prefs.getLong("muted_until_ms", 0)
    private var muteClearPending = false
    private var day = prefs.getString("activity_day", "")!!
    private var activities = prefs.getStringSet("activities", emptySet())!!.toSet()
    private var serious = readTimes("serious")
    private var seriousClockCorrectionPending = false
    private var costDay = prefs.getString("cost_day", "")!!
    private var costs = runCatching { JSONObject(prefs.getString("costs", "{}")!!) }.getOrElse { JSONObject() }
    private var lastObservedAt: Long? = null
    private var lastSilentReason: String? = null

    private fun readTimes(key: String): MutableList<Long> = prefs.getString(key, "")!!.split(',')
        .mapNotNull { it.toLongOrNull() }.toMutableList()

    fun signal() { listeners.forEach { it() } }

    /** Each explicit enable/retry asks the system for a new session. No cached consent Intent or
     * automatic restart is reused. */
    /** Watching was turned on before she was around: ask for the recording once she is. */
    @Volatile private var captureWanted = false

    fun wantCapture() { captureWanted = enabled }

    fun takeCaptureWanted(): Boolean = captureWanted.also { captureWanted = false }

    fun requestCapture() {
        // Asked now: a request still waiting for her must not ask again later.
        captureWanted = false
        CompanionScreenProjectionService.stop(app)
        beginCapture()
        try {
            app.startActivity(Intent(app, CompanionScreenProjectionActivity::class.java)
                .putExtra("generation", captureGeneration).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: Exception) { signal() }
    }

    fun beginCapture() {
        synchronized(lock) { generation++; captureGeneration++ }
        signal()
    }

    fun captureEnded(expected: Long) {
        val changed = synchronized(lock) {
            if (captureGeneration != expected) false else { generation++; captureGeneration++; true }
        }
        if (changed) signal()
    }

    fun captureActive(epoch: Long): Boolean = synchronized(lock) {
        residentOwner != null && enabled && epoch == captureGeneration && System.currentTimeMillis() >= mutedUntil
    }

    fun active(owner: Any, epoch: Long): Boolean = synchronized(lock) {
        residentOwner === owner && active(epoch)
    }

    fun active(epoch: Long): Boolean = synchronized(lock) {
        residentOwner != null && enabled && epoch == generation && System.currentTimeMillis() >= mutedUntil
    }

    fun resident(owner: Any, active: Boolean) {
        val changed = synchronized(lock) {
            if (active) {
                if (residentOwner === owner) false else { residentOwner = owner; generation++; captureGeneration++; true }
            } else if (residentOwner === owner) { residentOwner = null; generation++; captureGeneration++; true } else false
        }
        if (changed) {
            if (!active) CompanionScreenProjectionService.stop(app)
            signal()
        }
    }

    fun configure(args: Map<*, *>): Boolean {
        val result = synchronized(lock) {
            if (args.keys.any { it !in setOf("op", "enabled", "frequency", "excluded_packages", "serious_per_hour",
                    "vision_enabled", "vision_selection", "vision_host") }) return false
            val on = args["enabled"] ?: enabled
            val pictures = args["vision_enabled"] ?: visionEnabled
            val selected = if (args.containsKey("vision_selection"))
                readVisionSelection(args["vision_selection"]) ?: return false else visionSelection
            val host = args["vision_host"] ?: visionHost
            val mode = args["frequency"] ?: frequency
            val apps = args["excluded_packages"] ?: excluded.toList()
            val limit = args["serious_per_hour"] ?: seriousPerHour
            if (on !is Boolean || pictures !is Boolean || host != null && (host !is String || !validChoice(host, 512)) ||
                mode !in setOf("quiet", "normal", "chatty", "live") || apps !is List<*> ||
                apps.any { it !is String || it.isBlank() } || limit !is Int || limit !in 0..60) return false
            val packages = apps.map { it as String }.toSet()
            val selectedHost = host as String?
            val saved = prefs.edit().putBoolean("enabled", on).putString("frequency", mode as String)
                .putBoolean("vision_enabled", pictures).putString("vision_selection", selected?.let { JSONObject(it).toString() })
                .putString("vision_host", selectedHost)
                .putStringSet("excluded_packages", packages).putInt("serious_per_hour", limit).commit()
            if (!saved) { enabled = false; generation++; captureGeneration++; return@synchronized false }
            if (enabled != on) captureGeneration++
            visionEnabled = pictures; visionSelection = selected; visionHost = selectedHost
            enabled = on; frequency = mode; excluded = packages; seriousPerHour = limit; generation++
            true
        }
        if (!enabled) CompanionScreenProjectionService.stop(app)
        signal()
        return result
    }

    fun pause() {
        synchronized(lock) { enabled = false; generation++; captureGeneration++; prefs.edit().putBoolean("enabled", false).commit() }
        CompanionScreenProjectionService.stop(app)
        signal()
    }

    fun mute() {
        synchronized(lock) {
            mutedUntil = System.currentTimeMillis() + 3600000; generation++; captureGeneration++
            prefs.edit().putLong("muted_until_ms", mutedUntil).commit()
        }
        CompanionScreenProjectionService.stop(app)
        signal()
    }

    fun unmute() {
        val changed = synchronized(lock) {
            if (mutedUntil == 0L && !muteClearPending) return
            val wasMuted = mutedUntil > System.currentTimeMillis()
            mutedUntil = 0
            muteClearPending = !prefs.edit().putLong("muted_until_ms", 0).commit()
            if (wasMuted) { generation++; captureGeneration++ }
            wasMuted
        }
        if (changed) signal()
    }

    private fun recentSerious(now: Long): MutableList<Long> {
        if (serious.any { it > now }) {
            // The clock moved back. Keep each existing charge for at most one
            // corrected hour, including after the next process restart.
            serious.replaceAll { it.coerceAtMost(now) }
            seriousClockCorrectionPending = true
        }
        if (seriousClockCorrectionPending) {
            seriousClockCorrectionPending = !prefs.edit().putString("serious", serious.joinToString(",")).commit()
        }
        return serious.filter { it > now - 3600000 }.toMutableList()
    }

    /** Glances are never limited. A line ("serious") is checked against the persisted count only
     * under an hourly limit the person chose. */
    fun permit(tier: String, lease: ScreenSampleLease): Boolean {
        synchronized(lock) {
            if (tier == "cheap" || seriousPerHour == 0) return true
            if (recentSerious(System.currentTimeMillis()).size < seriousPerHour) {
                lease.countWhenShown = true
                return true
            }
            lastSilentReason = "quota"
        }
        signal()
        return false
    }

    /** Consume this admission once, including when a settings change preceded acknowledgement. */
    fun finishQuota(lease: ScreenSampleLease, shown: Boolean): Boolean = synchronized(lock) {
        if (!lease.countWhenShown) return true
        lease.countWhenShown = false
        if (!shown) return true
        val now = System.currentTimeMillis()
        val entries = recentSerious(now)
        entries.add(now)
        // The observed line still counts in this process if saving preferences fails;
        // the next check writes the list again.
        serious = entries
        prefs.edit().putString("serious", entries.joinToString(",")).commit()
            .also { seriousClockCorrectionPending = !it }
    }

    fun observed(at: Long, epoch: Long) {
        synchronized(lock) {
            if (generation != epoch) return
            lastObservedAt = at
        }
        signal()
    }

    fun silence(reason: String?, epoch: Long) {
        synchronized(lock) {
            if (generation != epoch || lastSilentReason == reason) return
            lastSilentReason = reason
        }
        signal()
    }

    fun note(scene: String) {
        if (scene !in SCENES) return
        synchronized(lock) {
            rollDay()
            activities = activities + scene
            prefs.edit().putString("activity_day", day).putStringSet("activities", activities).apply()
        }
        signal()
    }

    fun snapshot(): Map<String, Any?> = synchronized(lock) {
        rollDay()
        val values = costs.keys().asSequence().map { costs.opt(it) }.toList()
        // A request without a known price leaves the rest counted: the total is then a floor.
        val estimated = values.filterIsInstance<Number>().sumOf { it.toDouble() }
        mapOf("enabled" to enabled, "generation" to generation, "resident_active" to (residentOwner != null),
            "vision_enabled" to visionEnabled, "vision_selection" to visionSelection, "vision_host" to visionHost,
            "frequency" to frequency, "excluded_packages" to excluded.sorted(), "serious_per_hour" to seriousPerHour,
            "muted_until_ms" to mutedUntil,
            "last_observed_at_ms" to lastObservedAt,
            "last_silent_reason" to lastSilentReason,
            "today_activities" to activities.sorted(),
            "today_estimated_cny" to estimated,
            "today_cost_partial" to values.any { it !is Number })
    }

    fun cost(id: String, at: Long, amount: Double?) {
        val today = LocalDate.now().toString()
        if (Instant.ofEpochMilli(at).atZone(ZoneId.systemDefault()).toLocalDate().toString() != today) return
        synchronized(lock) {
            rollDay()
            // Revisions replace the same request estimate; they are not added twice.
            costs.put(id, amount ?: JSONObject.NULL)
            prefs.edit().putString("cost_day", costDay).putString("costs", costs.toString()).apply()
        }
        signal()
    }

    /** Drop yesterday's local summary on first access, including after restart. */
    private fun rollDay() {
        val today = LocalDate.now().toString()
        if (day == today && costDay == today) return
        if (day != today) { day = today; activities = emptySet() }
        if (costDay != today) { costDay = today; costs = JSONObject() }
        prefs.edit().putString("activity_day", day).putStringSet("activities", activities)
            .putString("cost_day", costDay).putString("costs", costs.toString()).apply()
    }

    companion object {
        private fun validChoice(value: String, limit: Int = 256): Boolean = value.isNotBlank() &&
            value.length <= limit && value.none { it < ' ' || it == '\u007f' }
        private fun readVisionSelection(value: Any?): Map<String, String>? {
            val map = when (value) {
                is Map<*, *> -> value
                is String -> runCatching { JSONObject(value).let { json ->
                    json.keys().asSequence().associateWith { json.get(it) }
                } }.getOrNull()
                else -> null
            } ?: return null
            if (map.keys.any { it !in setOf("provider", "model", "reasoningEffort") } ||
                map["provider"] !is String || map["model"] !is String ||
                map.values.any { it !is String || !validChoice(it) }) return null
            return map.entries.associate { it.key as String to it.value as String }
        }
        // Existing PhonePolicies continue to supply banks/payment exclusions. The person
        // switched watching on themselves, so chat apps are not skipped on top of that.
        val DEFAULT_EXCLUDED = emptySet<String>()
        private val OLD_DEFAULT_EXCLUDED = setOf("com.tencent.mm", "com.tencent.mobileqq", "com.whatsapp",
            "org.telegram.messenger", "org.thoughtcrime.securesms")
        val SCENES = setOf("gaming", "coding", "video", "reading", "chatting", "idle", "other")
        val SILENT_REASONS = setOf("no_model", "quota", "request_failed", "permission_required")
    }
}
