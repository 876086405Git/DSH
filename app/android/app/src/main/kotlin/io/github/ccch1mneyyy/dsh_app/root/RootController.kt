package io.github.ccch1mneyyy.dsh_app.root

import android.app.Activity
import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.files.GuestFiles
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.PhoneControl
import io.github.ccch1mneyyy.dsh_app.update.privileged.SelfUpdateRoot
import java.io.File
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Process-wide orchestrator for plugin-gated Root capabilities:
 * [RootAccessGate], resident UID 0 [RootHostDaemon], local [RootHostBridge],
 * interactive [RootPtyManager], native [RootConfirmation], and native-only approval policy.
 */
class RootController internal constructor(
    private val app: Context,
    private val prefs: SharedPreferences,
    val gate: RootAccessGate,
    private val daemon: RootHostDaemon,
    private val postMain: (Runnable) -> Boolean,
    enableAbstractSocket: Boolean = true,
    registerLifecycle: Boolean = true,
) {
    fun interface EventSink {
        fun emit(event: Map<String, Any?>)
    }

    private data class AuditEntry(
        val at: Long,
        val client: String,
        val method: String,
        val target: String,
        val outcome: String,
    ) {
        fun toMap(): Map<String, Any?> = linkedMapOf(
            "at" to at,
            "client" to client,
            "method" to method,
            "target" to target,
            "outcome" to outcome,
        )
    }

    private val scheduler = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "dsh-root-ctrl").apply { isDaemon = true }
    }
    private val sinks = CopyOnWriteArraySet<EventSink>()
    private val stateLock = Any()
    private val auditLock = Any()
    private val auditLog = ArrayDeque<AuditEntry>()

    private val confirmationLazy = lazy { RootConfirmation(app, Handler(Looper.getMainLooper())) }
    val confirmation: RootConfirmation get() = confirmationLazy.value
    internal val pty = RootPtyManager(app, { gate.isUnlocked() }, ::emitEvent)

    @Volatile private var logger: (String) -> Unit = {}
    @Volatile private var rootfs: File? = null
    @Volatile private var engineRunning = false
    @Volatile private var authorized = false
    @Volatile private var bridgeEnabled = prefs.getBoolean(K_BRIDGE_ENABLED, false)
    // Timed session never survives process restart; only askEveryTime / askForWrites persist.
    @Volatile private var policy: RootApprovalPolicy =
        when (prefs.getString(K_POLICY, null)) {
            RootApprovalPolicy.ASK_FOR_WRITES.wire -> RootApprovalPolicy.ASK_FOR_WRITES
            else -> RootApprovalPolicy.ASK_EVERY_TIME
        }
    @Volatile private var sessionExpiresAt: Long? = null
    private var timedSessionGen = 0L
    private var sessionExpiryFuture: ScheduledFuture<*>? = null
    private var screenReceiver: BroadcastReceiver? = null
    private var lastPublishedEndpoint: RootGuest.Endpoint? = null

    private val bridgeBackend = object : RootHostBridge.Backend {
        override fun isGateUnlocked(): Boolean = gate.current().unlocked
        override fun isBridgeEnabled(): Boolean = bridgeEnabled
        override fun isLocked(): Boolean = RootConfirmation.defaultIsLocked(app)
        override fun policy(): RootApprovalPolicy = effectivePolicy()
        override fun sessionExpiresAt(): Long? = sessionExpiresAt
        override fun statusPayload(): Map<String, Any?> = bridgeStatusMap()
        override fun confirm(
            client: String,
            method: String,
            summary: String,
            stillWanted: () -> Boolean,
        ): RootConfirmation.Outcome {
            val detail = formatConfirmDetail(client, method, summary)
            return confirmation.confirm(RootConfirmation.Request(client, detail), stillWanted)
        }

        override fun execute(
            jobId: String,
            command: String,
            timeoutMs: Long,
            cwd: String?,
            maxOutputBytes: Int,
            stillWanted: () -> Boolean,
        ): Map<String, Any?> {
            if (!gate.current().unlocked) throw RootDaemonException(RootAccessGate.REASON_PLUGIN_REQUIRED)
            val result = daemon.executeCommand(jobId, command, timeoutMs, cwd, maxOutputBytes, stillWanted)
            authorized = true
            return result
        }

        override fun cancelJob(jobId: String) = daemon.cancelJob(jobId)

        override fun fsCall(op: String, params: Map<String, Any?>, stillWanted: () -> Boolean): Map<String, Any?> {
            if (!gate.current().unlocked) throw RootDaemonException(RootAccessGate.REASON_PLUGIN_REQUIRED)
            val result = daemon.call(op, params, stillWanted = stillWanted)
            authorized = true
            return result
        }

        override fun recordAudit(client: String, method: String, target: String, outcome: String) {
            appendAudit(client, method, target, outcome)
        }
    }

    internal val bridge = RootHostBridge(bridgeBackend, { logger(it) }, enableAbstractSocket = enableAbstractSocket)

    private val lifecycleCallbacks = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityResumed(activity: Activity) {
            if (activity is MainActivity) confirmation.onActivityResumed(activity)
        }
        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
        override fun onActivityStarted(activity: Activity) = Unit
        override fun onActivityPaused(activity: Activity) = Unit
        override fun onActivityStopped(activity: Activity) = Unit
        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
        override fun onActivityDestroyed(activity: Activity) = Unit
    }

    init {
        if (registerLifecycle) {
            (app as? Application)?.registerActivityLifecycleCallbacks(lifecycleCallbacks)
        }
        gate.addRevocationListener { reason, _ ->
            cascadeRevoke(reason)
        }
        gate.addStateListener { state ->
            scheduler.execute {
                syncBridgeWithState(state)
                emitGateStatus()
            }
        }
    }

    fun addSink(sink: EventSink) {
        sinks.add(sink)
    }

    fun removeSink(sink: EventSink) {
        sinks.remove(sink)
    }

    fun attachActivity(activity: Activity?) {
        confirmation.attachActivity(activity)
    }

    fun status(): Map<String, Any?> {
        val g = gate.current()
        val effective = effectivePolicy()
        return linkedMapOf(
            "unlocked" to g.unlocked,
            "safeModeBlocked" to g.safeModeBlocked,
            "reasonCode" to g.reasonCode,
            "providers" to g.providers.toList(),
            "revision" to g.revision,
            "authorized" to (g.unlocked && (authorized || daemon.connected)),
            "bridgeEnabled" to (g.unlocked && bridgeEnabled),
            "bridgeListening" to bridge.listening,
            "policy" to effective.wire,
            "sessionExpiresAt" to if (effective == RootApprovalPolicy.TIMED_SESSION) sessionExpiresAt else null,
            "activePtyCount" to pty.activeCount(),
            "ptyHelperAvailable" to pty.helperAvailable(),
            "audit" to recentAudit(),
        )
    }

    fun refreshGate(): Map<String, Any?> {
        val state = gate.refresh()
        syncBridgeWithState(state)
        emitGateStatus()
        return status()
    }

    fun authorize(): Map<String, Any?> {
        val epoch = gate.revocationEpoch
        val g = gate.refresh()
        if (!g.unlocked) {
            return mapOf(
                "ok" to false,
                "errorCode" to (g.reasonCode ?: RootAccessGate.REASON_PLUGIN_REQUIRED),
                "status" to status(),
            )
        }
        return try {
            val uid = daemon.connect()
            val stillUnlocked = synchronized(stateLock) {
                if (!gate.current().unlocked || gate.revocationEpoch != epoch) {
                    false
                } else {
                    authorized = true
                    bridgeEnabled = true
                    prefs.edit().putBoolean(K_BRIDGE_ENABLED, true).apply()
                    true
                }
            }
            if (!stillUnlocked) {
                daemon.disconnect()
                return mapOf("ok" to false, "errorCode" to RootAccessGate.REASON_PLUGIN_REQUIRED, "status" to status())
            }
            val bridgeOk = syncBridgeWithState(gate.current())
            emitGateStatus()
            if (!bridgeOk) {
                return mapOf("ok" to false, "uid" to uid, "errorCode" to "bridgeStartFailed", "status" to status())
            }
            mapOf("ok" to true, "uid" to uid, "errorCode" to null, "status" to status())
        } catch (e: RootDaemonException) {
            authorized = false
            emitGateStatus()
            mapOf("ok" to false, "errorCode" to e.code, "status" to status())
        } catch (_: Exception) {
            authorized = false
            emitGateStatus()
            mapOf("ok" to false, "errorCode" to "unavailable", "status" to status())
        }
    }

    fun setBridgeEnabled(enabled: Boolean): Map<String, Any?> {
        val epoch = gate.revocationEpoch
        val g = gate.refresh()
        if (enabled && !g.unlocked) {
            return mapOf(
                "ok" to false,
                "errorCode" to (g.reasonCode ?: RootAccessGate.REASON_PLUGIN_REQUIRED),
                "status" to status(),
            )
        }
        val committed = synchronized(stateLock) {
            if (enabled && (!gate.current().unlocked || gate.revocationEpoch != epoch)) {
                false
            } else {
                bridgeEnabled = enabled
                prefs.edit().putBoolean(K_BRIDGE_ENABLED, enabled).apply()
                true
            }
        }
        if (!committed) {
            val latest = gate.current()
            return mapOf(
                "ok" to false,
                "errorCode" to (latest.reasonCode ?: RootAccessGate.REASON_PLUGIN_REQUIRED),
                "status" to status(),
            )
        }
        val bridgeOk = syncBridgeWithState(gate.current())
        emitGateStatus()
        if (!bridgeOk) {
            return mapOf("ok" to false, "errorCode" to "bridgeStartFailed", "status" to status())
        }
        return mapOf("ok" to true, "errorCode" to null, "status" to status())
    }

    fun setPolicy(rawPolicy: String, ttlMs: Long? = null): Map<String, Any?> {
        val next = RootApprovalPolicy.parse(rawPolicy)
            ?: return mapOf("ok" to false, "errorCode" to "invalidArguments", "status" to status())
        val epoch = gate.revocationEpoch
        val g = gate.refresh()
        if (next != RootApprovalPolicy.ASK_EVERY_TIME && !g.unlocked) {
            return mapOf(
                "ok" to false,
                "errorCode" to (g.reasonCode ?: RootAccessGate.REASON_PLUGIN_REQUIRED),
                "status" to status(),
            )
        }
        val committed = synchronized(stateLock) {
            if (next != RootApprovalPolicy.ASK_EVERY_TIME &&
                (!gate.current().unlocked || gate.revocationEpoch != epoch)
            ) {
                false
            } else {
                clearTimedSessionLocked()
                policy = next
                when (next) {
                    RootApprovalPolicy.ASK_EVERY_TIME, RootApprovalPolicy.ASK_FOR_WRITES -> {
                        prefs.edit().putString(K_POLICY, next.wire).apply()
                    }
                    RootApprovalPolicy.TIMED_SESSION -> {
                        // Never persist timedSession across process restarts.
                        prefs.edit().putString(K_POLICY, RootApprovalPolicy.ASK_EVERY_TIME.wire).apply()
                        val boundedTtl = (ttlMs ?: DEFAULT_SESSION_TTL_MS).coerceIn(MIN_SESSION_TTL_MS, MAX_SESSION_TTL_MS)
                        val expires = System.currentTimeMillis() + boundedTtl
                        val gen = ++timedSessionGen
                        sessionExpiresAt = expires
                        sessionExpiryFuture = scheduler.schedule(
                            { expireTimedSession("expired", gen) },
                            boundedTtl,
                            TimeUnit.MILLISECONDS,
                        )
                        registerScreenLockRevokerLocked(gen)
                        showTimedSessionNotification()
                    }
                }
                true
            }
        }
        if (!committed) {
            val latest = gate.current()
            return mapOf(
                "ok" to false,
                "errorCode" to (latest.reasonCode ?: RootAccessGate.REASON_PLUGIN_REQUIRED),
                "status" to status(),
            )
        }
        emitGateStatus()
        return mapOf("ok" to true, "errorCode" to null, "status" to status())
    }

    fun revokeAll(reason: String = "revoked"): Map<String, Any?> {
        cascadeRevoke(reason)
        return mapOf("ok" to true, "status" to status())
    }

    // ── RuntimeController lifecycle hooks ───────────────────────────────────────

    fun prepareLaunch(rootfs: File, safe: Boolean, log: (String) -> Unit) {
        logger = log
        this.rootfs = rootfs
        engineRunning = !safe
        val state = gate.refresh()
        if (safe) {
            cascadeRevoke(RootAccessGate.REASON_SAFE_MODE)
            RootGuest.clearConfig(rootfs)
            return
        }
        syncBridgeWithState(state)
    }

    fun onEngineReady() {
        val state = gate.refresh()
        syncBridgeWithState(state)
        val token = bridge.endpoint?.token ?: return
        scheduler.schedule({ checkBridgeReached(token) }, 5L, TimeUnit.SECONDS)
    }

    fun onEngineStopped() {
        engineRunning = false
        stopBridgeAndClearConfig()
        emitGateStatus()
    }

    fun onProfileChanged() {
        scheduler.execute {
            val state = gate.refresh()
            syncBridgeWithState(state)
            emitGateStatus()
        }
    }

    // ── Internal orchestration ──────────────────────────────────────────────────

    private fun cascadeRevoke(reason: String) {
        synchronized(stateLock) {
            clearTimedSessionLocked()
            bridgeEnabled = false
            policy = RootApprovalPolicy.ASK_EVERY_TIME
            authorized = false
            prefs.edit().remove(K_BRIDGE_ENABLED).remove(K_POLICY).apply()
        }
        stopBridgeAndClearConfig()
        daemon.disconnect()
        runCatching { SelfUpdateRoot.revokeAll() }
        runCatching { PhoneControl.peek()?.revokeRootShell() }
        pty.killAll(reason)
        if (confirmationLazy.isInitialized()) confirmation.cancelAll()
        emitGateStatus()
    }

    private fun syncBridgeWithState(state: RootAccessGate.GateState): Boolean {
        val dir = rootfs ?: GuestFiles.rootfs(app)
        synchronized(bridge) {
            if (!state.unlocked || !gate.current().unlocked || !bridgeEnabled || !engineRunning) {
                stopBridgeAndClearConfigLocked(dir)
                return true
            }
            if (bridge.listening) {
                val ep = bridge.endpoint ?: return false
                if (lastPublishedEndpoint != ep) {
                    return try {
                        RootGuest.writeConfig(dir, ep)
                        lastPublishedEndpoint = ep
                        true
                    } catch (e: Exception) {
                        logger("[dsh-app] root bridge: config publish failed (${e.message})")
                        false
                    }
                }
                return true
            }
            return try {
                val withTcp = prefs.getBoolean(K_TCP_FALLBACK, false)
                val ep = bridge.start(withTcp = withTcp)
                RootGuest.writeConfig(dir, ep)
                lastPublishedEndpoint = ep
                if (ep.tcpPort == null) {
                    scheduler.schedule({ checkBridgeReached(ep.token) }, 5L, TimeUnit.SECONDS)
                }
                true
            } catch (e: Exception) {
                logger("[dsh-app] root bridge: start failed (${e.message})")
                stopBridgeAndClearConfigLocked(dir)
                false
            }
        }
    }

    private fun stopBridgeAndClearConfig(dir: File? = rootfs ?: GuestFiles.rootfs(app)) {
        synchronized(bridge) {
            stopBridgeAndClearConfigLocked(dir)
        }
    }

    private fun stopBridgeAndClearConfigLocked(dir: File?) {
        bridge.stop()
        lastPublishedEndpoint = null
        if (dir != null) RootGuest.clearConfig(dir)
    }

    private fun checkBridgeReached(token: String) {
        val dir = rootfs ?: return
        synchronized(bridge) {
            if (!bridge.listening || bridge.authenticatedConnections > 0) return
            val ep = bridge.endpoint ?: return
            if (ep.token != token) return
            if (ep.tcpPort != null && lastPublishedEndpoint == ep) return
            runCatching {
                val next = bridge.addTcp() ?: return
                RootGuest.writeConfig(dir, next)
                lastPublishedEndpoint = next
                prefs.edit().putBoolean(K_TCP_FALLBACK, true).apply()
            }
        }
    }

    private fun effectivePolicy(): RootApprovalPolicy {
        val (current, exp, gen) = synchronized(stateLock) {
            Triple(policy, sessionExpiresAt, timedSessionGen)
        }
        if (current == RootApprovalPolicy.TIMED_SESSION) {
            if (exp == null || System.currentTimeMillis() >= exp || RootConfirmation.defaultIsLocked(app)) {
                expireTimedSession("expired", gen)
                return synchronized(stateLock) { policy }
            }
        }
        return current
    }

    private fun expireTimedSession(reason: String, expectedGen: Long) {
        val changed = synchronized(stateLock) {
            if (policy != RootApprovalPolicy.TIMED_SESSION || timedSessionGen != expectedGen) false
            else {
                clearTimedSessionLocked()
                policy = RootApprovalPolicy.ASK_EVERY_TIME
                true
            }
        }
        if (changed) {
            appendAudit("native", "root.session", reason, "locked")
            emitGateStatus()
        }
    }

    private fun clearTimedSessionLocked() {
        timedSessionGen++
        sessionExpiryFuture?.cancel(false)
        sessionExpiryFuture = null
        sessionExpiresAt = null
        screenReceiver?.let {
            runCatching { app.unregisterReceiver(it) }
            screenReceiver = null
        }
        cancelTimedSessionNotification()
    }

    private fun registerScreenLockRevokerLocked(sessionGen: Long) {
        if (screenReceiver != null) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (intent?.action == Intent.ACTION_SCREEN_OFF) {
                    expireTimedSession("screenOff", sessionGen)
                }
            }
        }
        val filter = IntentFilter(Intent.ACTION_SCREEN_OFF)
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                app.registerReceiver(receiver, filter)
            }
            screenReceiver = receiver
        }
    }

    private fun showTimedSessionNotification() {
        val nm = app.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (!nm.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_SESSION,
                    AppStrings.get(app, R.string.root_session_channel),
                    NotificationManager.IMPORTANCE_LOW,
                ),
            )
        }
        val openIntent = Intent(app, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pi = PendingIntent.getActivity(
            app,
            NOTIFY_SESSION_ID,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(app, CHANNEL_SESSION)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(app)
        }
        nm.notify(
            NOTIFY_SESSION_ID,
            builder.setSmallIcon(R.drawable.ic_stat_dsh)
                .setContentTitle(AppStrings.get(app, R.string.root_session_notify_title))
                .setContentText(AppStrings.get(app, R.string.root_session_notify_text))
                .setOngoing(true)
                .setContentIntent(pi)
                .build(),
        )
    }

    private fun cancelTimedSessionNotification() {
        runCatching {
            val nm = app.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            nm.cancel(NOTIFY_SESSION_ID)
        }
    }

    private fun bridgeStatusMap(): Map<String, Any?> {
        val g = gate.current()
        val effective = effectivePolicy()
        return linkedMapOf(
            "unlocked" to g.unlocked,
            "bridgeEnabled" to (g.unlocked && bridgeEnabled),
            "policy" to effective.wire,
            "authorized" to (g.unlocked && (authorized || daemon.connected)),
            "activePty" to pty.activeCount(),
            "sessionExpiresAt" to if (effective == RootApprovalPolicy.TIMED_SESSION) sessionExpiresAt else null,
            "audit" to recentAudit(),
        )
    }

    private fun formatConfirmDetail(client: String, method: String, summary: String): String = when (method) {
        "root.exec" -> AppStrings.get(app, R.string.root_confirm_exec, client, summary)
        else -> AppStrings.get(app, R.string.root_confirm_fs_op, client, method, summary)
    }

    private fun appendAudit(client: String, method: String, target: String, outcome: String) {
        val entry = AuditEntry(System.currentTimeMillis(), client, method, target.take(160), outcome)
        synchronized(auditLock) {
            auditLog.addLast(entry)
            while (auditLog.size > MAX_AUDIT_ENTRIES) auditLog.removeFirst()
        }
    }

    private fun recentAudit(): List<Map<String, Any?>> = synchronized(auditLock) {
        auditLog.map { it.toMap() }
    }

    private fun emitGateStatus() {
        emitEvent(mapOf("kind" to "gate") + status())
    }

    private fun emitEvent(event: Map<String, Any?>, onDelivered: (() -> Unit)? = null) {
        if (sinks.isEmpty()) {
            onDelivered?.invoke()
            return
        }
        val posted = postMain(Runnable {
            try {
                for (sink in sinks) {
                    runCatching { sink.emit(event) }
                }
            } finally {
                onDelivered?.invoke()
            }
        })
        if (!posted) {
            onDelivered?.invoke()
        }
    }

    internal fun shutdownForTest() {
        stopBridgeAndClearConfig()
        daemon.disconnect()
        pty.killAll("shutdown")
        scheduler.shutdownNow()
    }

    companion object {
        internal const val PREFS = "dsh_root_v1"
        internal const val K_BRIDGE_ENABLED = "bridgeEnabled"
        internal const val K_POLICY = "policy"
        private const val K_TCP_FALLBACK = "tcpFallback"
        private const val CHANNEL_SESSION = "dsh-root-session"
        private const val NOTIFY_SESSION_ID = 4202
        private const val MAX_AUDIT_ENTRIES = 50
        private const val MIN_SESSION_TTL_MS = 60_000L
        private const val DEFAULT_SESSION_TTL_MS = 15L * 60_000L
        private const val MAX_SESSION_TTL_MS = 60L * 60_000L

        @Volatile private var instance: RootController? = null

        fun get(context: Context): RootController =
            instance ?: synchronized(this) {
                instance ?: run {
                    val app = context.applicationContext
                    val main = Handler(Looper.getMainLooper())
                    RootController(
                        app = app,
                        prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE),
                        gate = RootAccessGate.get(app),
                        daemon = RootHostDaemon(app),
                        postMain = { r -> main.post(r) },
                    )
                }.also { instance = it }
            }

        fun peek(): RootController? = instance
    }
}
