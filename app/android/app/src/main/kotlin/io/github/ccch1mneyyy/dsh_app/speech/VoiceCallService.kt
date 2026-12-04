package io.github.ccch1mneyyy.dsh_app.speech

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings

/** Pure state transitions for [VoiceCallService] (tested directly on JVM). */
internal class VoiceCallServiceState {
    var active: Boolean = false
        private set
    var startPending: Boolean = false
        private set
    var running: Boolean = false
        private set
    var title: String = ""
        private set
    var muted: Boolean = false
        private set
    var startedAtMs: Long = 0L
        private set

    fun beginStart(title: String?, muted: Boolean, nowMs: Long): Boolean {
        this.title = title?.trim()?.take(120).orEmpty()
        this.muted = muted
        if (!active) startedAtMs = nowMs
        active = true
        if (running || startPending) return false
        startPending = true
        return true
    }

    fun onStartDispatchFailed() {
        startPending = false
        active = false
    }

    /** Returns whether the service should stay active after foreground promotion. */
    fun onForegroundPromoted(): Boolean {
        startPending = false
        if (!active) return false
        running = true
        return true
    }

    fun onForegroundPromotionFailed() {
        startPending = false
        running = false
        active = false
    }

    fun updateMuted(muted: Boolean): Boolean {
        if (this.muted == muted) return false
        this.muted = muted
        return running
    }

    fun stop(): Boolean {
        val wasRunning = running
        active = false
        startPending = false
        running = false
        return wasRunning
    }
}

/**
 * Microphone foreground service that keeps an active voice call alive while the app is
 * backgrounded or the screen is off, with mute and hang-up controls in the notification shade.
 */
class VoiceCallService : Service() {
    interface Callbacks {
        fun onToggleMute()
        fun onHangUp()
        fun onBackgroundChanged(active: Boolean)
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        when (intent.action) {
            ACTION_TOGGLE_MUTE -> {
                if (running === this && state.active) callbacks?.onToggleMute()
                else if (running !== this) stopSelf(startId)
                return START_NOT_STICKY
            }
            ACTION_HANG_UP -> {
                val cb = callbacks
                stopServiceSelf()
                cb?.onHangUp()
                return START_NOT_STICKY
            }
            ACTION_START -> {
                // Always satisfy Android's startForegroundService contract first, even if the call
                // ended before onStartCommand ran.
                try {
                    promoteForeground(buildNotification())
                } catch (error: RuntimeException) {
                    Log.w(TAG, "Could not promote voice call service to foreground", error)
                    val cb = callbacks
                    callbacks = null
                    state.onForegroundPromotionFailed()
                    cb?.onBackgroundChanged(false)
                    stopSelf(startId)
                    return START_NOT_STICKY
                }
                if (!state.onForegroundPromoted()) {
                    stopForegroundCompat()
                    stopSelf(startId)
                    return START_NOT_STICKY
                }
                running = this
                acquireWakeLock()
                callbacks?.onBackgroundChanged(true)
                return START_NOT_STICKY
            }
            else -> {
                if (running !== this) stopSelf(startId)
                return START_NOT_STICKY
            }
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiping the app away from recents ends the call instead of keeping the mic open invisibly.
        val cb = callbacks
        stopServiceSelf()
        cb?.onHangUp()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseWakeLock()
        if (running === this) {
            val cb = callbacks
            callbacks = null
            running = null
            state.stop()
            cb?.onBackgroundChanged(false)
        }
        super.onDestroy()
    }

    private fun promoteForeground(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        runCatching {
            val power = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:voice-call").apply {
                setReferenceCounted(false)
                acquire()
            }
        }.onFailure { error ->
            Log.w(TAG, "Could not acquire voice call wake lock", error)
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) runCatching { it.release() } }
        wakeLock = null
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) stopForeground(STOP_FOREGROUND_REMOVE)
        else @Suppress("DEPRECATION") stopForeground(true)
    }

    private fun stopServiceSelf() {
        releaseWakeLock()
        state.stop()
        callbacks = null
        if (running === this) running = null
        stopForegroundCompat()
        stopSelf()
    }

    private fun refreshNotification() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification())
    }

    private fun buildNotification(): Notification {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                AppStrings.get(this, R.string.voice_call_channel),
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = AppStrings.get(this@VoiceCallService, R.string.voice_call_channel_description)
                setShowBadge(false)
            },
        )
        val open = PendingIntent.getActivity(
            this,
            NOTIFICATION_ID,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val toggleMute = PendingIntent.getService(
            this,
            ACTION_MUTE_REQUEST_CODE,
            Intent(this, VoiceCallService::class.java).setAction(ACTION_TOGGLE_MUTE),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val hangUp = PendingIntent.getService(
            this,
            ACTION_HANG_UP_REQUEST_CODE,
            Intent(this, VoiceCallService::class.java).setAction(ACTION_HANG_UP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val title = state.title.ifEmpty { AppStrings.get(this, R.string.voice_call_title) }
        val status = AppStrings.get(this, if (state.muted) R.string.voice_call_muted else R.string.voice_call_running)
        val muteLabel = AppStrings.get(this, if (state.muted) R.string.voice_call_unmute else R.string.voice_call_mute)
        val hangUpLabel = AppStrings.get(this, R.string.voice_call_hang_up)
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setContentTitle(title)
            .setContentText(status)
            .setCategory(Notification.CATEGORY_CALL)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(true)
            .setWhen(state.startedAtMs)
            .setUsesChronometer(true)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null, muteLabel, toggleMute).build())
            .addAction(Notification.Action.Builder(null, hangUpLabel, hangUp).build())
            .build()
    }

    companion object {
        private const val TAG = "DshVoiceCall"
        private const val CHANNEL_ID = "dsh-voice-call"
        private const val NOTIFICATION_ID = 3094
        private const val ACTION_MUTE_REQUEST_CODE = 3095
        private const val ACTION_HANG_UP_REQUEST_CODE = 3096
        const val ACTION_START = "io.github.ccch1mneyyy.dsh_app.VOICE_CALL_START"
        const val ACTION_TOGGLE_MUTE = "io.github.ccch1mneyyy.dsh_app.VOICE_CALL_TOGGLE_MUTE"
        const val ACTION_HANG_UP = "io.github.ccch1mneyyy.dsh_app.VOICE_CALL_HANG_UP"

        // All SpeechPlugin and Service callbacks run on the main thread.
        private val state = VoiceCallServiceState()
        private var running: VoiceCallService? = null
        private var callbacks: Callbacks? = null

        val isRunning: Boolean get() = running != null && state.active

        fun start(context: Context, title: String?, muted: Boolean, callbacks: Callbacks): Boolean {
            this.callbacks = callbacks
            val needsServiceStart = state.beginStart(title, muted, System.currentTimeMillis())
            val current = running
            if (!needsServiceStart) {
                current?.refreshNotification()
                return true
            }
            return try {
                val intent = Intent(context.applicationContext, VoiceCallService::class.java).setAction(ACTION_START)
                val started = context.applicationContext.startForegroundService(intent) != null
                if (!started) {
                    state.onStartDispatchFailed()
                    this.callbacks = null
                }
                started
            } catch (error: RuntimeException) {
                Log.w(TAG, "Could not start voice call foreground service", error)
                state.onStartDispatchFailed()
                this.callbacks = null
                false
            }
        }

        fun updateMuted(muted: Boolean) {
            if (state.updateMuted(muted)) {
                running?.refreshNotification()
            }
        }

        fun stop() {
            callbacks = null
            val current = running
            state.stop()
            current?.stopServiceSelf()
        }
    }
}
