package io.github.ccch1mneyyy.dsh_app.pet

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.media.AudioManager
import android.os.SystemClock
import java.util.concurrent.ConcurrentHashMap

/**
 * 「做完了」 notifications while the floating pet says it and can give audible/tactile feedback:
 * still posted, but no heads-up, no sound, no vibration. 「出错了」「等你确认 / 回答」 and test
 * notifications always alert loudly so failures and approvals are never missed.
 */
object ResultSilence {
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val KEY_FEEL_SOUNDS = "flutter.feel.sounds"
    private const val KEY_FEEL_HAPTICS = "flutter.feel.haptics"
    private const val KIND_FAILED = "failed"
    private const val KIND_TEST = "test"

    /** The pet is out, lit, not hidden by the system, and bubbles are on. */
    fun petSpeaks(visibility: Visibility, attached: Boolean, systemShown: Boolean, quiet: Boolean): Boolean =
        visibility == Visibility.SHOWN && attached && systemShown && !quiet

    /**
     * True when [PetAlert] will actually produce audible/tactile feedback standing in for a
     * heads-up notification:
     * - On normal ringer with an audible channel, `Feel.prefs.sounds` must be on (otherwise
     *   silencing the notification leaves the user with zero sound and zero heads-up).
     * - On vibrate/silent ringer or silent channel, at least sound or haptics must be on.
     */
    fun petWillGiveFeedback(
        feelSounds: Boolean,
        feelHaptics: Boolean,
        ringerNormal: Boolean = true,
        channelHasSound: Boolean = true,
    ): Boolean {
        if (!feelSounds && !feelHaptics) return false
        if (ringerNormal && channelHasSound && !feelSounds) return false
        return true
    }

    /**
     * Whether a chat notification goes out silently.
     * Approvals/questions ([attention]), turn failures (`kind == "failed"`), and test alerts
     * (`kind == "test"`) are NEVER silenced; `done` is silenced only when the floating pet is
     * speaking AND [petFeedbackEnabled] confirms [PetAlert] will actually provide feedback.
     */
    fun silenced(
        attention: Boolean,
        petSpeaks: Boolean,
        kind: String = "",
        petFeedbackEnabled: Boolean = true,
    ): Boolean {
        if (attention) return false
        if (kind == KIND_FAILED || kind == KIND_TEST) return false
        return petSpeaks && petFeedbackEnabled
    }

    /**
     * Conversations whose result notification went out ringing, and when (uptime ms): the screen
     * came on in the second her bubble waits for a next round, and the bubble that follows for
     * that conversation has been rung for.
     */
    private val audible = ConcurrentHashMap<String, Long>()

    fun rangFor(sessionId: String?, now: Long, withinMs: Long): Boolean =
        sessionId != null && audible[sessionId]?.let { now - it < withinMs } == true

    /**
     * Silences [builder] when [silenced]: how NotificationCompat's setSilent does it on every API
     * level — a group child that only lets its summary alert. (Channels own sound and vibration
     * from API 26, the minimum here, so the group rule is the whole switch.) [group] is the group
     * the notification already has; it is set again so the rule can't apply to an ungrouped one.
     */
    fun apply(
        builder: Notification.Builder,
        group: String,
        attention: Boolean,
        sessionId: String,
        kind: String = "",
        context: Context? = null,
        channelId: String? = null,
    ) {
        val feedbackEnabled = if (context != null) readPetFeedbackEnabled(context, channelId) else true
        if (!silenced(attention, PetOverlay.speaksForResults, kind = kind, petFeedbackEnabled = feedbackEnabled)) {
            if (!attention) {
                val now = SystemClock.uptimeMillis()
                audible.entries.removeIf { now - it.value > 60_000 }
                audible[sessionId] = now
            }
            return
        }
        builder.setGroup(group).setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
    }

    private fun readPetFeedbackEnabled(context: Context, channelId: String?): Boolean = runCatching {
        val app = context.applicationContext ?: context
        val prefs = app.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
        val feelSounds = prefs.getBoolean(KEY_FEEL_SOUNDS, true)
        val feelHaptics = prefs.getBoolean(KEY_FEEL_HAPTICS, true)
        val ringer = app.getSystemService(AudioManager::class.java)?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL
        val nm = app.getSystemService(NotificationManager::class.java)
        val channelHasSound = channelId?.let { nm?.getNotificationChannel(it)?.sound != null } ?: true
        petWillGiveFeedback(
            feelSounds = feelSounds,
            feelHaptics = feelHaptics,
            ringerNormal = ringer == AudioManager.RINGER_MODE_NORMAL,
            channelHasSound = channelHasSound,
        )
    }.getOrDefault(true)
}
