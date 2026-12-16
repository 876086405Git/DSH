package io.github.ccch1mneyyy.dsh_app.notify

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationChannelGroup
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.phone.PhoneNotificationMarker
import io.github.ccch1mneyyy.dsh_app.theme.ThemeAccent
import java.security.SecureRandom

/** Pure delivery plan for one chat notification post, unit-tested on the JVM. */
internal data class AlertDeliveryPlan(
    val channelId: String,
    val onlyAlertOnce: Boolean,
    val cancelExistingFirst: Boolean,
    val colorArgb: Int,
    val category: String?,
)

internal fun computeAlertDelivery(
    kind: String,
    attention: Boolean,
    reAlert: Boolean,
    isReveal: Boolean,
    processing: Boolean,
    previousChannelId: String?,
    accentColor: Int,
): AlertDeliveryPlan {
    val failed = !attention && kind == ChatNotifier.KIND_FAILED
    val channelId = when {
        attention -> ChatNotifier.CHANNEL_ATTENTION
        failed -> ChatNotifier.CHANNEL_FAILED
        else -> ChatNotifier.CHANNEL_DONE
    }
    val onlyAlertOnce = isReveal || processing || !reAlert
    // Cancel existing (tag, id) before posting when re-alerting across a channel change
    // (e.g. done -> failed on key="turn") so Android routes the alert to the new channel
    // with fresh sound, vibration, and heads-up.
    val cancelExistingFirst = !onlyAlertOnce && previousChannelId != null && previousChannelId != channelId
    val colorArgb = if (failed) ChatNotifier.FAILED_COLOR_ARGB else accentColor
    val category = when {
        attention -> Notification.CATEGORY_REMINDER
        failed -> Notification.CATEGORY_ERROR
        else -> null
    }
    return AlertDeliveryPlan(
        channelId = channelId,
        onlyAlertOnce = onlyAlertOnce,
        cancelExistingFirst = cancelExistingFirst,
        colorArgb = colorArgb,
        category = category,
    )
}

/** Selects up to [maxLines] recent visible summary lines, keeping active children in order. */
internal fun selectSummaryInboxLines(
    linesById: Map<Int, String>,
    activeIds: Set<Int>,
    justPostedId: Int? = null,
    maxLines: Int = ChatNotifier.MAX_SUMMARY_LINES,
): List<String> {
    if (linesById.isEmpty() || maxLines <= 0) return emptyList()
    val filtered = if (activeIds.isEmpty()) {
        linesById.values.toList()
    } else {
        linesById.entries
            .filter { (id, _) -> id in activeIds || id == justPostedId }
            .map { it.value }
            .ifEmpty { linesById.values.toList() }
    }
    return filtered.takeLast(maxLines)
}

/** How [ChatNotifier.finishAction] resolves a Dart `actionResult` callback. */
internal enum class FinishActionMode {
    /** This shade notification's own button was tapped: replace with allowed/declined/expired/failed status. */
    SHOW_RESULT,
    /** Answered from another surface (e.g. LiveActivity) and resolved/expired: cancel matching shade notification. */
    CANCEL_SHADE,
    /** No in-flight shade decision and action failed/unknown: leave shade notification intact for retry. */
    IGNORE,
}

internal fun decideFinishAction(hasOwnDecision: Boolean, result: String): FinishActionMode = when {
    hasOwnDecision -> FinishActionMode.SHOW_RESULT
    result == "handled" || result == "gone" -> FinishActionMode.CANCEL_SHADE
    else -> FinishActionMode.IGNORE
}

/**
 * Chat notifications: a turn ended, or the agent waits for an approval or an
 * answer. Flutter decides *whether* to notify (settings, foreground, which conversation is open);
 * this class owns the channels, per-conversation grouping, lock-screen redaction and the tap.
 *
 * Identity: one conversation is one group. Every notification of it carries the tag
 * `dsh-chat|<group>` (group = `<host>|<sessionId>`, built by Flutter) and an id derived from
 * its key (`turn`, or the approval / question event id), so a newer turn replaces the older one
 * and a redelivered request updates in place. With two or more in a group a silent summary
 * (id [SUMMARY_ID]) bundles them.
 *
 * Lock screen: every notification is VISIBILITY_PRIVATE with a public version ("DSH Go · 有一轮完成了"),
 * which Android shows when the person's lock-screen setting hides sensitive content. Posted while
 * the device is locked, the notification itself carries only that public text whatever the
 * setting, and gets its real title and text once the person unlocks (USER_PRESENT), silently.
 *
 * Kept apart from the engine (`dsh-runtime`) and phone-control (`dsh-phone-confirm`) channels.
 */
class ChatNotifier(private val app: Context) {

    /** One notification as Flutter describes it. */
    data class Post(
        val group: String,
        val key: String,
        /** Approval or question: the high-importance, heads-up channel. */
        val attention: Boolean,
        val title: String,
        val text: String,
        /** Lock-screen text ("有一轮完成了"): no session title, no content. */
        val publicText: String,
        val sessionId: String,
        /** `HostRef.encode()` of the host the conversation lives on. */
        val host: String,
        val kind: String,
        val eventId: String?,
        val canApprove: Boolean = false,
        val fullText: String? = null,
        /** True for fresh alerts (rings/vibrates/heads-up even if key matches); false for reconnect re-announcements. */
        val reAlert: Boolean = true,
    )

    private val nm = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val keyguard = app.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager

    /** Whether notifications can show at all, per channel. Creates the channels first. */
    fun status(): Map<String, Any> {
        ensureChannels()
        val groupBlocked = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
            nm.getNotificationChannelGroup(GROUP_ID)?.isBlocked == true
        fun open(id: String) = !groupBlocked &&
            (nm.getNotificationChannel(id)?.importance ?: NotificationManager.IMPORTANCE_DEFAULT) !=
            NotificationManager.IMPORTANCE_NONE
        return mapOf(
            "enabled" to nm.areNotificationsEnabled(),
            "done" to open(CHANNEL_DONE),
            "failed" to open(CHANNEL_FAILED),
            "attention" to open(CHANNEL_ATTENTION),
        )
    }

    fun show(post: Post) = show(post, System.currentTimeMillis(), isReveal = false)

    private fun show(post: Post, postedAt: Long, isReveal: Boolean = false) {
        ensureChannels()
        val tag = tagOf(post.group)
        val id = idOf(post.key)
        // Redelivery keeps the first decision and the owner of its timeout.
        val processing = post.canApprove && actions[tag to id]?.let {
            it.post.key == post.key && it.decision != null
        } == true
        val previousChannelId = postedChannels[tag to id] ?: runCatching {
            nm.activeNotifications.firstOrNull { it.tag == tag && it.id == id }?.notification?.channelId
        }.getOrNull()
        val plan = computeAlertDelivery(
            kind = post.kind,
            attention = post.attention,
            reAlert = post.reAlert,
            isReveal = isReveal,
            processing = processing,
            previousChannelId = previousChannelId,
            accentColor = ThemeAccent.notificationColor(app),
        )
        val channel = plan.channelId
        val locked = keyguard.isKeyguardLocked
        val public = Notification.Builder(app, channel)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setColor(plan.colorArgb)
            .setContentTitle(PhoneNotificationMarker.label(AppStrings.APP_NAME))
            .setContentText(post.publicText)
            .build()
        val (title, text) = when {
            locked -> AppStrings.APP_NAME to post.publicText
            processing -> post.title to AppStrings.get(app, R.string.notify_action_processing)
            else -> post.title to post.text
        }
        val builder = Notification.Builder(app, channel)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setColor(plan.colorArgb)
            .setContentTitle(PhoneNotificationMarker.label(title))
            .setContentText(text)
            .setStyle(Notification.BigTextStyle().bigText(if (locked || processing) text else post.fullText ?: text))
            .setWhen(postedAt)
            .setShowWhen(true)
            .setAutoCancel(true)
            // Only suppress re-alerting on unlock reveals, in-flight approval updates, or explicit reAlert == false.
            .setOnlyAlertOnce(plan.onlyAlertOnce)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setGroup(tag)
            .setContentIntent(openIntent(post, tag, id))
        plan.category?.let(builder::setCategory)
        // The floating pet is out and its bubble says 做完了 (never silences failed or attention).
        if (!isReveal && !processing) {
            io.github.ccch1mneyyy.dsh_app.pet.ResultSilence.apply(
                builder = builder,
                group = tag,
                attention = post.attention,
                sessionId = post.sessionId,
                kind = post.kind,
                context = app,
                channelId = channel,
            )
        }
        // Approval buttons, in the approval card's order; not on the lock screen.
        if (!processing) {
            if (post.canApprove) actions[tag to id] = ActionEntry(post, postedAt) else actions.remove(tag to id)
        }
        if (post.canApprove && !locked && !processing) {
            for ((label, decision) in listOf(AppStrings.get(app, R.string.notify_decline) to "rejected", AppStrings.get(app, R.string.notify_allow_once) to "allowed-once")) {
                val action = Notification.Action.Builder(null, PhoneNotificationMarker.label(label), actionIntent(post, decision))
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) action.setAuthenticationRequired(true)
                builder.addAction(action.build())
            }
        }
        if (plan.cancelExistingFirst) nm.cancel(tag, id)
        nm.notify(tag, id, builder.build())
        postedChannels[tag to id] = channel
        val empty = synchronized(deferred) {
            if (locked) deferred[tag to id] = post to postedAt else deferred.remove(tag to id)
            deferred.isEmpty()
        }
        if (locked) watchUnlock() else if (empty) unwatchUnlock()
        val summaryLine = when {
            locked -> null
            processing -> AppStrings.get(app, R.string.notify_action_processing)
            else -> post.text.ifBlank { post.title }
        }
        val entry = summaries.getOrPut(tag) {
            SummaryEntry(
                title = if (locked) AppStrings.APP_NAME else post.title,
                channel = channel,
                sessionId = post.sessionId,
                host = post.host,
                kind = post.kind,
                colorArgb = plan.colorArgb,
            )
        }
        entry.title = if (locked) AppStrings.APP_NAME else post.title
        entry.channel = channel
        entry.sessionId = post.sessionId
        entry.host = post.host
        entry.kind = post.kind
        entry.colorArgb = plan.colorArgb
        if (summaryLine != null) {
            entry.lines.remove(id)
            entry.lines[id] = summaryLine
        } else {
            entry.lines.remove(id)
        }
        // The new child may not be listed yet: count it explicitly.
        updateSummary(tag, children(tag, exclude = id) + 1, justPostedId = id)
    }

    fun cancel(group: String, key: String) {
        val tag = tagOf(group)
        val id = idOf(key)
        // Answered from its own buttons: the result replaces it (finishAction).
        if (actions[tag to id]?.decision != null) return
        actions.remove(tag to id)
        postedChannels.remove(tag to id)
        summaries[tag]?.lines?.remove(id)
        nm.cancel(tag, id)
        val empty = synchronized(deferred) {
            deferred.remove(tag to id)
            deferred.isEmpty()
        }
        if (empty) unwatchUnlock()
        updateSummary(tag, children(tag, exclude = id))
    }

    fun cancelGroup(group: String) {
        val tag = tagOf(group)
        for (n in nm.activeNotifications) if (n.tag == tag) nm.cancel(tag, n.id)
        actions.keys.removeAll { it.first == tag }
        postedChannels.keys.removeAll { it.first == tag }
        nm.cancel(tag, SUMMARY_ID)
        summaries.remove(tag)
        val empty = synchronized(deferred) {
            deferred.keys.removeAll { it.first == tag }
            deferred.isEmpty()
        }
        if (empty) unwatchUnlock()
    }

    /** Unlocked: give the notifications posted while locked their real content (no sound). */
    private fun reveal() {
        val pending = synchronized(deferred) { deferred.values.toList().also { deferred.clear() } }
        unwatchUnlock()
        if (pending.isEmpty()) return
        val active = nm.activeNotifications.map { it.tag to it.id }.toSet()
        for ((post, postedAt) in pending) {
            if ((tagOf(post.group) to idOf(post.key)) in active) show(post, postedAt, isReveal = true)
        }
    }

    private fun watchUnlock() {
        synchronized(deferred) {
            if (unlockReceiver != null) return
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context, intent: Intent) = ChatNotifier(context.applicationContext).reveal()
            }
            val filter = IntentFilter(Intent.ACTION_USER_PRESENT)
            val registered = runCatching {
                if (Build.VERSION.SDK_INT >= 33) {
                    // SystemUI may use its own UID. USER_PRESENT is protected: only the
                    // system can send it, so exporting this single-action receiver is safe.
                    app.applicationContext.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
                } else {
                    @Suppress("UnspecifiedRegisterReceiverFlag")
                    app.applicationContext.registerReceiver(receiver, filter)
                }
            }.isSuccess
            if (registered) unlockReceiver = receiver
        }
    }

    private fun unwatchUnlock() {
        val receiver = synchronized(deferred) {
            if (deferred.isNotEmpty()) return
            val current = unlockReceiver
            unlockReceiver = null
            current
        } ?: return
        runCatching { app.applicationContext.unregisterReceiver(receiver) }
    }

    fun cancelAll() {
        for (n in nm.activeNotifications) if (n.tag?.startsWith(TAG_PREFIX) == true) nm.cancel(n.tag, n.id)
        summaries.clear()
        actions.clear()
        postedChannels.clear()
        synchronized(deferred) { deferred.clear() }
        unwatchUnlock()
    }

    /** The system page where the person turns DSH's notifications (or one channel) back on. */
    fun settingsIntent(channel: String?): Intent {
        val id = when (channel) {
            "done" -> CHANNEL_DONE
            "failed" -> CHANNEL_FAILED
            "attention" -> CHANNEL_ATTENTION
            else -> null
        }
        val intent = if (id != null && nm.areNotificationsEnabled()) {
            ensureChannels()
            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_CHANNEL_ID, id)
        } else {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
        }
        return intent.putExtra(Settings.EXTRA_APP_PACKAGE, app.packageName)
    }

    /** Fallback when a ROM has no notification settings page: the app's info page. */
    fun detailsIntent(): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", app.packageName, null))

    /**
     * The tap payload if [intent] came from one of our notifications, else null. Clears it from
     * the intent, so re-attaching the activity (rotation) doesn't route twice.
     */
    fun takeTap(intent: Intent?): Map<String, Any?>? {
        if (intent?.action != ACTION_OPEN) return null
        val ok = intent.getStringExtra(EXTRA_TOKEN) == token()
        val tap = mapOf(
            "sessionId" to intent.getStringExtra(EXTRA_SESSION),
            "host" to intent.getStringExtra(EXTRA_HOST),
            "kind" to intent.getStringExtra(EXTRA_KIND),
            "eventId" to intent.getStringExtra(EXTRA_EVENT),
        )
        intent.action = null
        intent.replaceExtras(Bundle())
        // MainActivity is exported: only intents carrying our secret are taps of ours.
        return if (ok && !tap["sessionId"].isNullOrEmpty()) tap else null
    }

    fun ensureChannels(localeOverride: String? = null) {
        // Refresh localized labels; Android preserves user-controlled channel behavior.
        // An app can't raise a channel's importance once created: the old IMPORTANCE_DEFAULT
        // "一轮结束" channel goes, and the heads-up one lives under a new id.
        nm.deleteNotificationChannel(LEGACY_CHANNEL_DONE)
        nm.createNotificationChannelGroup(NotificationChannelGroup(GROUP_ID, AppStrings.getForLocale(app, localeOverride, R.string.notify_group_chats)))
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_DONE, AppStrings.getForLocale(app, localeOverride, R.string.notify_channel_done), NotificationManager.IMPORTANCE_HIGH).apply {
                description = AppStrings.getForLocale(app, localeOverride, R.string.notify_channel_done_description)
                group = GROUP_ID
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_FAILED, AppStrings.getForLocale(app, localeOverride, R.string.notify_channel_failed), NotificationManager.IMPORTANCE_HIGH).apply {
                description = AppStrings.getForLocale(app, localeOverride, R.string.notify_channel_failed_description)
                group = GROUP_ID
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            },
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ATTENTION, AppStrings.getForLocale(app, localeOverride, R.string.notify_channel_attention), NotificationManager.IMPORTANCE_HIGH).apply {
                description = AppStrings.getForLocale(app, localeOverride, R.string.notify_channel_attention_description)
                group = GROUP_ID
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            },
        )
        LiveActivity.refreshChannelIfExists(app, localeOverride = localeOverride)
    }

    private fun children(tag: String, exclude: Int): Int =
        nm.activeNotifications.count { it.tag == tag && it.id != SUMMARY_ID && it.id != exclude }

    /** Posts, refreshes or removes the group's summary for [count] children (with InboxStyle & tap route). */
    private fun updateSummary(tag: String, count: Int, justPostedId: Int? = null) {
        val entry = summaries[tag]
        if (count < 2 || entry == null) {
            nm.cancel(tag, SUMMARY_ID)
            if (count == 0) summaries.remove(tag)
            return
        }
        val locked = keyguard.isKeyguardLocked
        val countText = AppStrings.plural(app, R.plurals.notify_reminder_count, count, count)
        val public = Notification.Builder(app, entry.channel)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setColor(entry.colorArgb)
            .setContentTitle(PhoneNotificationMarker.label(AppStrings.APP_NAME))
            .setContentText(AppStrings.plural(app, R.plurals.notify_reminders, count, count))
            .build()
        val builder = Notification.Builder(app, entry.channel)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setColor(entry.colorArgb)
            .setContentTitle(PhoneNotificationMarker.label(if (locked) AppStrings.APP_NAME else entry.title))
            .setContentText(countText)
            .setGroup(tag)
            .setGroupSummary(true)
            .setGroupAlertBehavior(Notification.GROUP_ALERT_CHILDREN)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(
                sessionIntent(
                    sessionId = entry.sessionId,
                    host = entry.host,
                    kind = entry.kind,
                    eventId = null,
                    requestCode = 31 * tag.hashCode() + SUMMARY_ID,
                ),
            )
        if (!locked) {
            val activeIds = runCatching {
                nm.activeNotifications.asSequence()
                    .filter { it.tag == tag && it.id != SUMMARY_ID }
                    .map { it.id }
                    .toSet()
            }.getOrDefault(emptySet())
            val lines = selectSummaryInboxLines(entry.lines, activeIds, justPostedId, MAX_SUMMARY_LINES)
            if (lines.isNotEmpty()) {
                val inbox = Notification.InboxStyle()
                    .setBigContentTitle(PhoneNotificationMarker.label(entry.title))
                    .setSummaryText(countText)
                for (line in lines) inbox.addLine(line)
                builder.setStyle(inbox)
            }
        }
        nm.notify(tag, SUMMARY_ID, builder.build())
    }

    private fun openIntent(post: Post, tag: String, id: Int): PendingIntent =
        sessionIntent(post.sessionId, post.host, post.kind, post.eventId, 31 * tag.hashCode() + id)

    /**
     * A tap that opens [sessionId] on [host], the way a chat notification's does (it carries the
     * secret [takeTap] checks). Full route data distinguishes PendingIntents even when their
     * [requestCode] hashes collide; extras alone do not participate in identity.
     */
    fun sessionIntent(sessionId: String, host: String, kind: String, eventId: String?, requestCode: Int): PendingIntent {
        val intent = Intent(app, MainActivity::class.java)
            .setAction(ACTION_OPEN)
            .setData(Uri.Builder().scheme("dsh-notify").authority("open")
                .appendQueryParameter("host", host)
                .appendQueryParameter("session", sessionId)
                .appendQueryParameter("kind", kind)
                .apply { if (eventId != null) appendQueryParameter("event", eventId) }
                .build())
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(EXTRA_TOKEN, token())
            .putExtra(EXTRA_SESSION, sessionId)
            .putExtra(EXTRA_HOST, host)
            .putExtra(EXTRA_KIND, kind)
            .putExtra(EXTRA_EVENT, eventId)
        return PendingIntent.getActivity(app, requestCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun actionIntent(post: Post, decision: String): PendingIntent {
        val intent = Intent(app, NotifyActionReceiver::class.java)
            // Unique per button, so no two notifications' buttons share a PendingIntent.
            .setData(Uri.Builder().scheme("dsh-notify").authority("action").appendPath(post.group).appendPath(post.key).appendPath(decision).build())
            .putExtra("group", post.group)
            .putExtra("key", post.key)
            .putExtra("decision", decision)
        return PendingIntent.getBroadcast(app, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /**
     * An approval button was tapped: hand the decision to Flutter, which answers the Host and
     * reports back through [finishAction]. Buttons of a notification posted by an earlier process
     * find no entry and do nothing.
     */
    fun receiveAction(intent: Intent) {
        val group = intent.getStringExtra("group") ?: return
        val key = intent.getStringExtra("key") ?: return
        val decision = intent.getStringExtra("decision") ?: return
        val identity = tagOf(group) to idOf(key)
        val entry = actions[identity] ?: return actionStatus(identity, null, AppStrings.get(app, R.string.notify_action_failed))
        if (entry.decision != null) return
        if (keyguard.isKeyguardLocked) {
            // Before Android 12 a button can't ask for the unlock: post it again without buttons until then.
            show(entry.post, entry.postedAt, isReveal = true)
            return
        }
        entry.decision = decision
        actionStatus(identity, entry.post, AppStrings.get(app, R.string.notify_action_processing))
        val sent = NotifyPlugin.dispatchAction(
            buildApprovalActionPayload(
                host = entry.post.host,
                group = group,
                sessionId = entry.post.sessionId,
                requestId = entry.post.eventId ?: key,
                decision = decision,
                key = key,
            ),
        )
        if (!sent) return finishAction(group, key, "failed")
        Handler(Looper.getMainLooper()).postDelayed({ if (actions[identity] === entry) finishAction(group, key, "failed") }, 20_000)
    }

    /** Flutter's answer for a tapped button: `handled`, `gone` (no longer pending) or `failed`. */
    fun finishAction(group: String, key: String, result: String) {
        LiveActivity.clearApprovalIfMatches(app, key)
        val identity = tagOf(group) to idOf(key)
        val entry = actions[identity]?.takeIf { it.decision != null }
        when (decideFinishAction(hasOwnDecision = entry != null, result = result)) {
            FinishActionMode.IGNORE -> return
            FinishActionMode.CANCEL_SHADE -> {
                // Approved or expired from another surface (e.g. LiveActivity): clear the matching shade
                // notification immediately so stale approval buttons do not linger.
                cancel(group, key)
                return
            }
            FinishActionMode.SHOW_RESULT -> Unit
        }
        val active = entry ?: return
        actions.remove(identity)
        val text = when (result) {
            "handled" -> if (active.decision == "allowed-once") AppStrings.get(app, R.string.notify_action_allowed) else AppStrings.get(app, R.string.notify_action_declined)
            "gone" -> AppStrings.get(app, R.string.notify_action_expired)
            else -> AppStrings.get(app, R.string.notify_action_failed)
        }
        val expire = result == "handled"
        actionStatus(identity, active.post, text, expire = expire)
        if (expire) {
            val tag = identity.first
            postedChannels.remove(identity)
            summaries[tag]?.lines?.remove(identity.second)
            val appCtx = app.applicationContext
            // Reconcile the group summary shortly after the 1s timeout clears the handled child.
            Handler(Looper.getMainLooper()).postDelayed({
                runCatching {
                    val refreshed = ChatNotifier(appCtx)
                    refreshed.updateSummary(tag, refreshed.children(tag, exclude = SUMMARY_ID))
                }
            }, SUMMARY_RECONCILE_DELAY_MS)
        }
    }

    /** Replaces an approval notification with a short, silent status; tapping it opens the conversation. */
    private fun actionStatus(identity: Pair<String, Int>, post: Post?, text: String, expire: Boolean = false) {
        ensureChannels()
        val builder = Notification.Builder(app, CHANNEL_ATTENTION)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setColor(ThemeAccent.notificationColor(app))
            .setContentTitle(PhoneNotificationMarker.label(if (keyguard.isKeyguardLocked) AppStrings.APP_NAME else post?.title ?: AppStrings.APP_NAME))
            .setContentText(text)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setGroup(identity.first)
        // A cold action has no Post; retain the existing notification's route.
        val tap = post?.let { openIntent(it, identity.first, identity.second) }
            ?: nm.activeNotifications.firstOrNull { it.tag == identity.first && it.id == identity.second }
                ?.notification?.contentIntent
        if (tap != null) builder.setContentIntent(tap)
        if (expire) builder.setTimeoutAfter(1_000)
        nm.notify(identity.first, identity.second, builder.build())
    }

    /** Per-install secret proving a launch intent came from our own PendingIntent. */
    private fun token(): String = synchronized(tokenLock) {
        val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.getString(PREF_TOKEN, null)?.let { return@synchronized it }
        val bytes = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val fresh = bytes.joinToString("") { "%02x".format(it) }
        prefs.edit().putString(PREF_TOKEN, fresh).apply()
        fresh
    }

    companion object {
        const val CHANNEL_DONE = "dsh-chat-done-2"
        const val CHANNEL_FAILED = "dsh-chat-failed"
        private const val LEGACY_CHANNEL_DONE = "dsh-chat-done"
        const val CHANNEL_ATTENTION = "dsh-chat-attention"
        const val KIND_FAILED = "failed"
        const val FAILED_COLOR_ARGB = 0xFFD94848.toInt()
        const val MAX_SUMMARY_LINES = 5
        private const val GROUP_ID = "dsh-chat"
        private const val TAG_PREFIX = "dsh-chat|"
        private const val SUMMARY_ID = 0
        private const val SUMMARY_RECONCILE_DELAY_MS = 1_200L

        /** An approval notification with buttons; [decision] is set once one was tapped. */
        private class ActionEntry(val post: Post, val postedAt: Long) {
            var decision: String? = null
        }

        /** Per-group summary metadata (latest child wins) and ordered recent child lines. */
        private class SummaryEntry(
            var title: String,
            var channel: String,
            var sessionId: String,
            var host: String,
            var kind: String,
            var colorArgb: Int,
            val lines: LinkedHashMap<Int, String> = LinkedHashMap(),
        )

        /** Approval notifications of this process, by (tag, id). Main thread only. */
        private val actions = HashMap<Pair<String, Int>, ActionEntry>()

        /** Last channel used for each active `(tag, id)` so channel switches cancel-before-post cleanly. */
        private val postedChannels = HashMap<Pair<String, Int>, String>()

        const val ACTION_OPEN = "io.github.ccch1mneyyy.dsh_app.OPEN_SESSION"
        private const val EXTRA_TOKEN = "dsh.notify.token"
        private const val EXTRA_SESSION = "dsh.notify.session"
        private const val EXTRA_HOST = "dsh.notify.host"
        private const val EXTRA_KIND = "dsh.notify.kind"
        private const val EXTRA_EVENT = "dsh.notify.event"
        private const val PREFS = "dsh_notify"
        private const val PREF_TOKEN = "tap_token"
        // The UI notifier and dsh-live worker create different ChatNotifier instances.
        private val tokenLock = Any()

        /**
         * Per group: conversation metadata and recent lines its summary uses (latest child wins).
         * Process-wide, so a new Flutter engine still updates the summaries of the old one.
         */
        private val summaries = HashMap<String, SummaryEntry>()

        /** Posted while locked, shown redacted: (tag, id) → the post and its time. */
        private val deferred = HashMap<Pair<String, Int>, Pair<Post, Long>>()

        /** Process-wide USER_PRESENT receiver, registered on the first locked post. */
        @Volatile private var unlockReceiver: BroadcastReceiver? = null

        fun tagOf(group: String) = TAG_PREFIX + group

        fun idOf(key: String): Int {
            val h = key.hashCode()
            return if (h == SUMMARY_ID) 1 else h
        }
    }
}
