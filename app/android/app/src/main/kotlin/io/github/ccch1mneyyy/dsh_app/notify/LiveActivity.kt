package io.github.ccch1mneyyy.dsh_app.notify

import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.pet.PetOverlay
import io.github.ccch1mneyyy.dsh_app.phone.PhoneControl
import io.github.ccch1mneyyy.dsh_app.phone.PhoneNotificationMarker
import io.github.ccch1mneyyy.dsh_app.phone.a11y.IconPainter
import io.github.ccch1mneyyy.dsh_app.phone.a11y.StatusLines
import io.github.ccch1mneyyy.dsh_app.runtime.DshService
import io.github.ccch1mneyyy.dsh_app.runtime.VendorSettings
import io.github.ccch1mneyyy.dsh_app.theme.ThemeAccent

/** Decision for a null (idle) update while an island notification may be active. */
internal enum class LiveNullAction { CANCEL_NOW, HOLD }

/**
 * Pure decision for null updates: when an active [LiveContent.Kind.RUNNING] session leaves the run
 * list while Dart's 1.5s `doneHold` is pending, hold briefly so the island updates seamlessly into
 * `done`/`failed` instead of vanishing and reappearing. Disabled, explicit clear, non-running
 * states, or hold expiry cancel immediately.
 */
internal fun decideNullTransition(
    permitted: Boolean,
    explicitClear: Boolean,
    currentShown: LiveContent?,
    holdExpired: Boolean,
): LiveNullAction {
    if (!permitted || explicitClear || holdExpired) return LiveNullAction.CANCEL_NOW
    return if (currentShown?.kind == LiveContent.Kind.RUNNING) LiveNullAction.HOLD else LiveNullAction.CANCEL_NOW
}

/** Pure throttle wait calculation between consecutive live notification posts. */
internal fun throttleDelayMs(
    lastPostedAtMs: Long,
    nowMs: Long,
    minGapMs: Long = LiveActivity.MIN_GAP_MS,
    immediate: Boolean = false,
): Long = if (immediate) 0L else (lastPostedAtMs + minGapMs - nowMs).coerceAtLeast(0L)

/** Pure capability/permission snapshot returned by `liveStatus`. */
internal data class LiveStatusSnapshot(
    val supported: Boolean,
    val allowed: Boolean,
    val settings: Boolean,
    val xiaomiFocus: Boolean,
    val canPromote: Boolean,
    val focusAllowed: Boolean,
    val channelBlocked: Boolean,
    val focusNeedsEnable: Boolean,
    val backend: String,
    val promotable: Boolean?,
    val sdk: Int,
    val vendor: String?,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "supported" to supported,
        "allowed" to allowed,
        "settings" to settings,
        "xiaomiFocus" to xiaomiFocus,
        "canPromote" to canPromote,
        "focusAllowed" to focusAllowed,
        "channelBlocked" to channelBlocked,
        "focusNeedsEnable" to focusNeedsEnable,
        "backend" to backend,
        "promotable" to promotable,
        "sdk" to sdk,
        "vendor" to vendor,
    )
}

internal fun computeLiveStatus(
    canPromote: Boolean,
    promotionPageAvailable: Boolean,
    focusProtocol: Int,
    focusAllowed: Boolean,
    channelBlocked: Boolean,
    promotable: Boolean?,
    sdk: Int,
    vendor: String?,
): LiveStatusSnapshot {
    val focusNeedsEnable = focusProtocol >= 1 && !focusAllowed && !canPromote
    val supported = canPromote || promotionPageAvailable || focusAllowed || focusNeedsEnable
    val allowed = (canPromote || focusAllowed) && !channelBlocked
    val settings = promotionPageAvailable || focusNeedsEnable || (supported && channelBlocked)
    val backend = when {
        canPromote && focusAllowed -> "android16+xiaomi_focus"
        canPromote -> "android16"
        focusAllowed -> "xiaomi_focus"
        else -> "none"
    }
    return LiveStatusSnapshot(
        supported = supported,
        allowed = allowed,
        settings = settings,
        xiaomiFocus = focusAllowed,
        canPromote = canPromote,
        focusAllowed = focusAllowed,
        channelBlocked = channelBlocked,
        focusNeedsEnable = focusNeedsEnable,
        backend = backend,
        promotable = promotable,
        sdk = sdk,
        vendor = vendor,
    )
}

/**
 * Pure island-support calculation for phone control's 「用系统灵动岛显示」 switch.
 * Never hardcode-excludes Pixel, Samsung One UI 8+, or Global vivo OriginOS 6 when [canPromote] is true.
 */
internal fun computeIslandSupport(
    vendor: String?,
    canPromote: Boolean,
    focusAllowed: Boolean,
    enabled: Boolean,
    posts: Boolean,
): Pair<Boolean, Boolean> {
    val hasIsland = vendor in LiveActivity.ISLAND_VENDORS || focusAllowed || canPromote
    val shows = enabled && posts && (focusAllowed || canPromote)
    return hasIsland to shows
}

/** Builds the unified Wire Contract B + legacy approval action event payload. */
internal fun buildApprovalActionPayload(
    host: String,
    group: String,
    sessionId: String,
    requestId: String,
    decision: String,
    key: String = requestId,
): Map<String, Any?> = mapOf(
    "kind" to "approval",
    "host" to host,
    "group" to group,
    "key" to key,
    "sessionId" to sessionId,
    "eventId" to requestId,
    "requestId" to requestId,
    "decision" to decision,
)

/** Header subText badge (`"+N"`) for concurrent runs/pending items when unlocked. */
internal fun liveBadgeSubText(badgeCount: Int, locked: Boolean): String? =
    if (!locked && badgeCount > 0) "+$badgeCount" else null

/** Formats expanded [Notification.BigTextStyle] body with `"+N"` badge when unlocked and non-duplicate. */
internal fun formatLiveExpandedBody(
    bodyText: String,
    badgeCount: Int,
    locked: Boolean,
    processingApproval: Boolean,
): String {
    val badge = liveBadgeSubText(badgeCount, locked)
    if (badge == null || processingApproval) return bodyText
    if (bodyText.isEmpty()) return badge
    if (bodyText.contains(badge)) return bodyText
    return "$bodyText · $badge"
}

/**
 * The live activity: one ongoing notification (channel [CHANNEL], id [ID]) while DSH works, waits
 * on the person or drives the phone, asking Android 16 to promote it to a Live Update: the status
 * bar chip, the top of the shade, the lock screen. HyperOS 3.1+, ColorOS 16, MagicOS 10, Pixel,
 * One UI 8+, and QPR1+ Global OriginOS draw promoted notifications in their islands/chips;
 * HyperOS's focus template rides along where SystemUI takes it ([XiaomiFocus]).
 *
 * Posted only where it is more than one more ongoing notification: promotion allowed for this app
 * (`canPostPromotedNotifications`, Android 16 QPR1+), or HyperOS taking the focus template.
 *
 * Promotion checks the notification and the `POST_PROMOTED_NOTIFICATIONS` permission, not the
 * target SDK, so targetSdk 28 is no obstacle; [EXTRA_REQUEST_PROMOTED_ONGOING] and
 * [ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS] are kept as string literals so SDK 36.0/36.1
 * differences never break compilation. Updates run on one background thread, at most one post per
 * [MIN_GAP_MS] (NotificationManager drops bursts); a running turn briefly holds for [RESULT_HOLD_MS]
 * on idle transitions so `done`/`failed` updates in place without flicker.
 */
object LiveActivity {
    private const val TAG = "DshLive"

    const val CHANNEL = "dsh-live"
    const val ID = 3083

    /** `Notification.EXTRA_REQUEST_PROMOTED_ONGOING` (string literal for SDK 36.0/36.1 compatibility). */
    const val EXTRA_REQUEST_PROMOTED_ONGOING = "android.requestPromotedOngoing"

    /** `Settings.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS` (string literal). */
    const val ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS = "android.settings.APP_NOTIFICATION_PROMOTION_SETTINGS"

    const val ACTION_LIVE_STOP = "io.github.ccch1mneyyy.dsh_app.LIVE_STOP"
    const val ACTION_LIVE_APPROVAL = "io.github.ccch1mneyyy.dsh_app.LIVE_APPROVAL"

    private const val PREFS = "dsh_live"
    private const val K_ENABLED = "enabled"
    internal const val MIN_GAP_MS = 600L
    internal const val RESULT_HOLD_MS = 2_200L
    private const val REFRESH_MS = 4 * 60_000L
    private const val TIMEOUT_MS = 10 * 60_000L
    private const val ENDING_TIMEOUT_MS = 15_000L
    private const val APPROVAL_TIMEOUT_MS = 20_000L
    private const val PORTRAIT_DP = 64
    private const val ISLAND_TTL_MS = 60_000L

    /** Vendors whose SystemUI draws promoted notifications in a hardware island even before promotion is toggled on. */
    internal val ISLAND_VENDORS = setOf(VendorSettings.XIAOMI, VendorSettings.OPPO, VendorSettings.HONOR)

    private data class RenderKey(
        val content: LiveContent,
        val locked: Boolean,
        val processingApproval: Boolean,
        val color: Int,
    )

    private val handler: Handler by lazy { Handler(HandlerThread("dsh-live").apply { start() }.looper) }

    @Volatile private var app: Context? = null
    @Volatile private var agent: LiveContent? = null
    @Volatile private var packId: String? = null
    @Volatile private var forceNext = false
    @Volatile private var lastPromotable: Boolean? = null

    // Live thread only.
    private var shown: LiveContent? = null
    private var shownKey: RenderKey? = null
    /** Unknown at start: a post of an earlier process may still be up. */
    private var posted = true
    private var postedAt = 0L
    private var holdScheduled = false
    private var phoneTask = 0L
    private var phoneSince = 0L
    private var portraitKey: String? = null
    private var portrait: Bitmap? = null

    // Shared across main (BroadcastReceiver) and live thread.
    private val approvalLock = Any()
    private var pendingApprovalId: String? = null
    private var approvalTimeout: Runnable? = null

    private val unlockLock = Any()
    private var unlockReceiver: BroadcastReceiver? = null

    /** The app DSH works in and its icon as the island shows it (the floating bar found it; [setPhoneIcon]). */
    @Volatile private var phoneIcon: Pair<String, Bitmap>? = null

    /** Whether the phone's own island shows the live activity; null until checked ([islandShows]). */
    @Volatile private var island: Boolean? = null
    @Volatile private var islandAt = 0L
    @Volatile private var islandChecking = false

    /** Told (on the live thread) when [islandShows] changes. */
    @Volatile var islandListener: (() -> Unit)? = null

    private val applyNow = Runnable { apply() }
    private val holdCancel = Runnable {
        holdScheduled = false
        apply(fromHoldTimeout = true)
    }
    private val repost = Runnable {
        shownKey = null
        apply()
    }

    /**
     * Dart's part: whether the live activity is on ([enabled], kept for phone control while no
     * engine runs), the pet pack the pictures come from, what the agent is doing (null: nothing),
     * and [forceRefresh] (invalidates caches and reposts immediately even if content matches).
     */
    fun update(
        context: Context,
        enabled: Boolean,
        packId: String?,
        agent: LiveContent?,
        forceRefresh: Boolean = false,
    ) {
        val ctx = attach(context)
        val prefs = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (prefs.getBoolean(K_ENABLED, true) != enabled) prefs.edit().putBoolean(K_ENABLED, enabled).apply()
        this.packId = packId?.takeIf { it.isNotEmpty() && it != "none" }
        this.agent = agent
        if (forceRefresh) {
            XiaomiFocus.invalidate()
            islandAt = 0L
            forceNext = true
        }
        refresh(ctx, immediate = forceRefresh)
    }

    /** Explicitly clears any active live notification immediately without waiting for [RESULT_HOLD_MS]. */
    fun clear(context: Context) {
        attach(context)
        this.agent = null
        forceNext = false
        handler.removeCallbacks(applyNow)
        handler.post { apply(explicitClear = true) }
    }

    /**
     * A brought pet's files changed (imported again, removed): its cached portrait is stale though
     * its id isn't. Drawn again from the files, and a post showing it is redone. Any thread.
     */
    fun forgetPack(context: Context, pack: String) {
        val ctx = attach(context)
        handler.post {
            if (portraitKey?.startsWith("$pack/") != true) return@post
            portraitKey = null
            portrait = null
            // The post carries the old picture; the same content would not be posted again.
            shownKey = null
            refresh(ctx)
        }
    }

    /** Something it shows changed: post the latest within [MIN_GAP_MS] of the last post (or now if [immediate]). Any thread. */
    fun refresh(context: Context, immediate: Boolean = false) {
        attach(context)
        handler.removeCallbacks(applyNow)
        val wait = throttleDelayMs(postedAt, SystemClock.elapsedRealtime(), MIN_GAP_MS, immediate)
        handler.postDelayed(applyNow, wait)
    }

    /**
     * What the person's phone offers, including channel health, Focus readiness, backend, and last
     * `hasPromotableCharacteristics()` diagnostic. Pass [fresh] = true when returning from settings
     * to bypass the 60s HyperOS binder cache. Call off the main thread.
     */
    fun status(context: Context, fresh: Boolean = false): Map<String, Any?> {
        val ctx = attach(context)
        if (fresh) {
            XiaomiFocus.invalidate()
            islandAt = 0L
        }
        val canPost = canPromote(ctx)
        val page = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA &&
            settingsIntent(ctx).resolveActivity(ctx.packageManager) != null
        val focusProtocol = XiaomiFocus.protocol(ctx)
        val focusAllowed = XiaomiFocus.allowed(ctx, fresh = fresh)
        val channelBlocked = !posts(ctx)
        val vendor = VendorSettings.vendorOf(Build.MANUFACTURER, Build.BRAND)
        return computeLiveStatus(
            canPromote = canPost,
            promotionPageAvailable = page,
            focusProtocol = focusProtocol,
            focusAllowed = focusAllowed,
            channelBlocked = channelBlocked,
            promotable = lastPromotable,
            sdk = Build.VERSION.SDK_INT,
            vendor = vendor,
        ).toMap()
    }

    /**
     * The phone's own island / promoted chip shows the live activity now. Read from a cache any
     * thread may use; checked again on the live thread when stale, [islandListener] hearing a change.
     */
    fun islandShows(context: Context): Boolean {
        val ctx = attach(context)
        if ((island == null || SystemClock.elapsedRealtime() - islandAt > ISLAND_TTL_MS) && !islandChecking) {
            islandChecking = true
            handler.post { checkIsland(ctx) }
        }
        return island == true
    }

    /**
     * For the phone-control settings page: `vendor` (this phone has an island or promoted chip the
     * live activity can use) and `shows` (it does now). Call off the main thread.
     */
    fun islandSupport(context: Context): Map<String, Any?> {
        val ctx = attach(context)
        val canPost = canPromote(ctx)
        val focusAllowed = XiaomiFocus.allowed(ctx)
        val (hasIsland, shows) = computeIslandSupport(
            vendor = VendorSettings.vendorOf(Build.MANUFACTURER, Build.BRAND),
            canPromote = canPost,
            focusAllowed = focusAllowed,
            enabled = enabled(ctx),
            posts = posts(ctx),
        )
        updateIslandCache(shows)
        return mapOf("vendor" to hasIsland, "shows" to shows)
    }

    private fun checkIsland(ctx: Context, fresh: Boolean = false): Boolean {
        val (_, shows) = computeIslandSupport(
            vendor = VendorSettings.vendorOf(Build.MANUFACTURER, Build.BRAND),
            canPromote = canPromote(ctx),
            focusAllowed = XiaomiFocus.allowed(ctx, fresh = fresh),
            enabled = enabled(ctx),
            posts = posts(ctx),
        )
        updateIslandCache(shows)
        return shows
    }

    private fun updateIslandCache(shows: Boolean) {
        islandAt = SystemClock.elapsedRealtime()
        islandChecking = false
        if (island != shows) {
            island = shows
            islandListener?.invoke()
        }
    }

    /**
     * The icon of the app DSH works in ([label]), as the floating bar draws it: a rounded square,
     * for the island. Any thread; drawn once per app.
     */
    fun setPhoneIcon(context: Context, label: String, icon: Drawable) {
        if (phoneIcon?.first == label) return
        val ctx = attach(context)
        val px = (PORTRAIT_DP * ctx.resources.displayMetrics.density).toInt().coerceIn(96, 256)
        val bitmap = runCatching {
            Bitmap.createBitmap(px, px, Bitmap.Config.ARGB_8888).also { b ->
                IconPainter().draw(Canvas(b), icon.constantState?.newDrawable(ctx.resources)?.mutate() ?: icon, px / 2f, px / 2f, px.toFloat(), 1f)
            }
        }.getOrNull() ?: return
        phoneIcon = label to bitmap
        refresh(ctx)
    }

    /** The system page with this app's 「实时活动」 switch (Android 16 QPR1+); check it resolves. */
    fun settingsIntent(context: Context): Intent =
        Intent(ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)

    /** Direct channel settings intent when `dsh-live` itself is silenced/minimized while notifications are on. */
    fun blockedChannelSettingsIntent(context: Context): Intent? {
        val ctx = attach(context)
        val manager = nm(ctx)
        if (!manager.areNotificationsEnabled()) return null
        val ch = manager.getNotificationChannel(CHANNEL) ?: return null
        if (ch.importance > NotificationManager.IMPORTANCE_MIN) return null
        return Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName)
            .putExtra(Settings.EXTRA_CHANNEL_ID, CHANNEL)
    }

    /** Handles a Stop button tap from the running live activity (BroadcastReceiver on main thread). */
    fun receiveStop(context: Context, intent: Intent) {
        attach(context)
        val host = intent.getStringExtra("host")?.takeIf { it.isNotEmpty() } ?: return
        val sessionId = intent.getStringExtra("sessionId")?.takeIf { it.isNotEmpty() } ?: return
        NotifyPlugin.emitLiveStop(host, sessionId)
    }

    /** Handles an Approve / Decline button tap from the waiting live activity (BroadcastReceiver on main thread). */
    fun receiveApproval(context: Context, intent: Intent) {
        val ctx = attach(context)
        val host = intent.getStringExtra("host")?.takeIf { it.isNotEmpty() } ?: return
        val sessionId = intent.getStringExtra("sessionId")?.takeIf { it.isNotEmpty() } ?: return
        val requestId = intent.getStringExtra("requestId")?.takeIf { it.isNotEmpty() } ?: return
        val decision = intent.getStringExtra("decision")
            ?.takeIf { it == "allowed-once" || it == "rejected" } ?: return
        val group = intent.getStringExtra("group")?.takeIf { it.isNotEmpty() }
            ?: LiveContent.groupFor(host, sessionId)
        if (isLocked(ctx)) {
            // Pre-API 31 actions cannot enforce unlock: repost without buttons until unlock.
            forceNext = true
            refresh(ctx, immediate = true)
            return
        }
        synchronized(approvalLock) {
            if (pendingApprovalId == requestId) return
            pendingApprovalId = requestId
        }
        val sent = NotifyPlugin.dispatchAction(
            buildApprovalActionPayload(host, group, sessionId, requestId, decision),
        )
        if (!sent) {
            clearApprovalIfMatches(ctx, requestId)
            return
        }
        refresh(ctx, immediate = true)
        val timeout = Runnable {
            var cleared = false
            synchronized(approvalLock) {
                if (pendingApprovalId == requestId) {
                    pendingApprovalId = null
                    approvalTimeout = null
                    cleared = true
                }
            }
            if (cleared) apply()
        }
        synchronized(approvalLock) {
            approvalTimeout?.let(handler::removeCallbacks)
            approvalTimeout = timeout
        }
        handler.postDelayed(timeout, APPROVAL_TIMEOUT_MS)
    }

    /** Clears in-flight approval state when Dart finishes answering [requestId]. Any thread. */
    fun clearApprovalIfMatches(context: Context, requestId: String) {
        var cleared = false
        synchronized(approvalLock) {
            if (pendingApprovalId == requestId) {
                pendingApprovalId = null
                approvalTimeout?.let(handler::removeCallbacks)
                approvalTimeout = null
                cleared = true
            }
        }
        if (cleared) refresh(context, immediate = true)
    }

    /** Refreshes `dsh-live` channel name/description if it already exists (no-op on unsupported devices). */
    fun refreshChannelIfExists(context: Context, localeOverride: String? = null) {
        val ctx = attach(context)
        val manager = nm(ctx)
        if (manager.getNotificationChannel(CHANNEL) != null) {
            ensureChannel(ctx, manager, forceUpdate = true, localeOverride = localeOverride)
        }
    }

    /** Creates `dsh-live` or updates its localized label/description when changed or [forceUpdate] is true. */
    fun ensureChannel(
        ctx: Context,
        nm: NotificationManager = nm(ctx),
        forceUpdate: Boolean = false,
        localeOverride: String? = null,
    ) {
        val expectedName = AppStrings.getForLocale(ctx, localeOverride, R.string.live_channel)
        val expectedDesc = AppStrings.getForLocale(ctx, localeOverride, R.string.live_channel_description)
        val existing = nm.getNotificationChannel(CHANNEL)
        if (existing != null &&
            !forceUpdate &&
            existing.name?.toString() == expectedName &&
            existing.description == expectedDesc
        ) {
            return
        }
        // Default importance keeps its status bar icon where nothing promotes it (HyperOS's focus
        // path); it never makes a sound: an update is not news. Re-calling createNotificationChannel
        // refreshes name/description while preserving user-controlled importance and mute settings.
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL, expectedName, NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = expectedDesc
                setSound(null, null)
                enableVibration(false)
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
            },
        )
    }

    private fun attach(context: Context): Context = context.applicationContext.also { app = it }

    private fun enabled(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean(K_ENABLED, true)

    private fun canPromote(ctx: Context): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA &&
        runCatching { nm(ctx).canPostPromotedNotifications() }.getOrDefault(false)

    private fun nm(ctx: Context) = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun isLocked(ctx: Context): Boolean = runCatching {
        (ctx.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager)?.isKeyguardLocked == true
    }.getOrDefault(false)

    /** Notifications are allowed and the live channel is above 最低 (a minimum-importance channel is never promoted to the island). */
    private fun posts(ctx: Context): Boolean = runCatching {
        val nm = nm(ctx)
        nm.areNotificationsEnabled() &&
            (nm.getNotificationChannel(CHANNEL)?.importance ?: NotificationManager.IMPORTANCE_DEFAULT) > NotificationManager.IMPORTANCE_MIN
    }.getOrDefault(false)

    private fun cancelHold() {
        if (holdScheduled) {
            handler.removeCallbacks(holdCancel)
            holdScheduled = false
        }
    }

    private fun clearPendingApproval() {
        synchronized(approvalLock) {
            pendingApprovalId = null
            approvalTimeout?.let(handler::removeCallbacks)
            approvalTimeout = null
        }
    }

    private fun apply(fromHoldTimeout: Boolean = false, explicitClear: Boolean = false) {
        val ctx = app ?: return
        val forced = forceNext
        if (forced) {
            forceNext = false
            shownKey = null
        }
        checkIsland(ctx, fresh = forced)
        val permitted = enabled(ctx) && (canPromote(ctx) || XiaomiFocus.allowed(ctx))
        val content = if (permitted) LiveContent.pick(phoneContent(ctx), agent) else null
        if (content == null) {
            when (decideNullTransition(permitted, explicitClear, shown, fromHoldTimeout)) {
                LiveNullAction.HOLD -> {
                    if (!holdScheduled) {
                        holdScheduled = true
                        handler.postDelayed(holdCancel, RESULT_HOLD_MS)
                    }
                    return
                }
                LiveNullAction.CANCEL_NOW -> {
                    cancelHold()
                    handler.removeCallbacks(repost)
                    unwatchUnlock(ctx)
                    clearPendingApproval()
                    if (posted) nm(ctx).cancel(ID)
                    posted = false
                    shown = null
                    shownKey = null
                    return
                }
            }
        }
        cancelHold()
        val processingApproval = synchronized(approvalLock) {
            if (pendingApprovalId != null && pendingApprovalId != content.requestId) {
                pendingApprovalId = null
                approvalTimeout?.let(handler::removeCallbacks)
                approvalTimeout = null
            }
            content.requestId != null && content.requestId == pendingApprovalId
        }
        val locked = isLocked(ctx)
        val color = content.accentArgb ?: ThemeAccent.notificationColor(ctx)
        val renderKey = RenderKey(content, locked, processingApproval, color)
        if (!forced && renderKey == shownKey) return
        val ok = runCatching { post(ctx, content, locked, processingApproval, color) }
            .onFailure { err -> Log.w(TAG, "post live activity failed (kind=${content.kind.wire})", err) }
            .isSuccess
        if (!ok) return
        posted = true
        shown = content
        shownKey = renderKey
        postedAt = SystemClock.elapsedRealtime()
        if (locked && (content.canApprove || XiaomiFocus.allowed(ctx))) {
            watchUnlock(ctx)
        } else {
            unwatchUnlock(ctx)
        }
        handler.removeCallbacks(repost)
        if (!content.ending) handler.postDelayed(repost, REFRESH_MS)
    }

    private fun phoneContent(ctx: Context): LiveContent? {
        val task = PhoneControl.peek()?.liveTask() ?: return null
        if (task.id != phoneTask) {
            phoneTask = task.id
            phoneSince = System.currentTimeMillis()
        }
        val title = AppStrings.get(ctx, R.string.phone_running)
        // 「微信 · 点「发送」」: the line without its 「DSH 正在操作 · 」, after the app.
        val line = task.line?.let {
            StatusLines(AppStrings.get(ctx, R.string.phone_waived_status), AppStrings.get(ctx, R.string.phone_acting)).parse(it).text
        }
        val chip = AppStrings.get(ctx, if (task.paused) R.string.live_chip_paused else R.string.live_chip_phone)
        return LiveContent(
            kind = LiveContent.Kind.PHONE,
            title = title,
            text = listOfNotNull(task.app, line).joinToString(" · "),
            chip = chip,
            publicText = title,
            sinceMs = phoneSince,
            packId = packId,
            mood = "working",
            phoneTaskId = task.id,
            phonePaused = task.paused,
            iconApp = task.app?.takeIf { it == phoneIcon?.first },
            focusChip = chip,
        )
    }

    private fun post(
        ctx: Context,
        c: LiveContent,
        locked: Boolean,
        processingApproval: Boolean,
        color: Int,
    ) {
        val nm = nm(ctx)
        ensureChannel(ctx, nm, localeOverride = c.locale)
        // Phone control shows the app DSH works in; otherwise the pet doing what the activity says.
        val picture = c.iconApp?.let { app -> phoneIcon?.takeIf { it.first == app }?.second }
            ?: c.packId?.let { portraitOf(ctx, it, c.mood) }
        val bodyText = if (processingApproval) {
            AppStrings.getForLocale(ctx, c.locale, R.string.notify_action_processing)
        } else {
            c.text
        }
        val badgeSubText = if (processingApproval) null else liveBadgeSubText(c.badgeCount, locked)
        val expandedBody = formatLiveExpandedBody(bodyText, c.badgeCount, locked, processingApproval)
        val builder = Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setColor(color)
            .setContentTitle(PhoneNotificationMarker.label(c.title))
            .setContentText(bodyText.ifEmpty { null })
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(if (c.busy) Notification.CATEGORY_PROGRESS else Notification.CATEGORY_STATUS)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion(ctx, c, color))
            .setContentIntent(openIntent(ctx, c))
            .setTimeoutAfter(if (c.ending) ENDING_TIMEOUT_MS else TIMEOUT_MS)
            .addExtras(Bundle().apply { putBoolean(EXTRA_REQUEST_PROMOTED_ONGOING, true) })
        badgeSubText?.let(builder::setSubText)
        val since = c.sinceMs
        if (since != null && !c.ending) builder.setWhen(since).setShowWhen(true).setUsesChronometer(true) else builder.setShowWhen(false)
        picture?.let(builder::setLargeIcon)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            builder.setStyle(
                if (c.busy) {
                    Notification.ProgressStyle()
                        .setProgressSegments(listOf(Notification.ProgressStyle.Segment(1).setColor(color)))
                        .setProgressIndeterminate(true)
                } else {
                    Notification.BigTextStyle().bigText(expandedBody)
                },
            )
            c.chipWords?.let(builder::setShortCriticalText)
        } else if (c.busy) {
            builder.setProgress(0, 0, true)
        } else {
            builder.setStyle(Notification.BigTextStyle().bigText(expandedBody))
        }

        val focusActions = ArrayList<Pair<XiaomiFocus.ActionRef, Notification.Action>>(2)
        fun registerAction(plainTitle: String, action: Notification.Action) {
            builder.addAction(action)
            val key = "${XiaomiFocus.ACTION_PREFIX}${focusActions.size}"
            focusActions.add(XiaomiFocus.ActionRef(key, plainTitle) to action)
        }

        when {
            c.kind == LiveContent.Kind.PHONE && c.phoneTaskId != null -> {
                // 暂停 / 继续 first, as on the floating bar; 停止 after it.
                val pause = PendingIntent.getService(
                    ctx, ID + 1, DshService.phonePauseIntent(ctx, c.phoneTaskId, !c.phonePaused),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                val pauseLabel = AppStrings.getForLocale(ctx, c.locale, if (c.phonePaused) R.string.live_phone_resume else R.string.live_phone_pause)
                registerAction(pauseLabel, Notification.Action.Builder(null, PhoneNotificationMarker.label(pauseLabel), pause).build())
                val stop = PendingIntent.getService(
                    ctx, ID, DshService.phoneStopIntent(ctx, c.phoneTaskId),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
                )
                val stopLabel = AppStrings.getForLocale(ctx, c.locale, R.string.service_stop_phone)
                registerAction(stopLabel, Notification.Action.Builder(null, PhoneNotificationMarker.label(stopLabel), stop).build())
            }
            c.canStop && !c.host.isNullOrBlank() && !c.sessionId.isNullOrBlank() -> {
                val stopLabel = AppStrings.getForLocale(ctx, c.locale, R.string.overlay_stop)
                val stopPi = liveStopIntent(ctx, c.host, c.sessionId)
                registerAction(stopLabel, Notification.Action.Builder(null, PhoneNotificationMarker.label(stopLabel), stopPi).build())
            }
            c.canApprove && !locked && !processingApproval -> {
                val declineLabel = c.declineLabel ?: AppStrings.getForLocale(ctx, c.locale, R.string.notify_decline)
                val approveLabel = c.approveLabel ?: AppStrings.getForLocale(ctx, c.locale, R.string.notify_allow_once)
                for ((idx, pair) in listOf(declineLabel to "rejected", approveLabel to "allowed-once").withIndex()) {
                    val (label, decision) = pair
                    val actionBuilder = Notification.Action.Builder(
                        null,
                        PhoneNotificationMarker.label(label),
                        liveApprovalIntent(ctx, c, decision, ID + 4 + idx),
                    )
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) actionBuilder.setAuthenticationRequired(true)
                    registerAction(label, actionBuilder.build())
                }
            }
        }

        val icon = picture?.let(Icon::createWithBitmap) ?: Icon.createWithResource(ctx, R.mipmap.ic_launcher)
        XiaomiFocus.apply(ctx, builder, c, icon, locked = locked, actions = focusActions)
        val notification = builder.build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) {
            lastPromotable = runCatching {
                Notification::class.java.getMethod("hasPromotableCharacteristics").invoke(notification) as? Boolean
            }.getOrNull()
        }
        nm.notify(ID, notification)
    }

    /** The lock screen's version when it hides sensitive content: no title, no line. */
    private fun publicVersion(ctx: Context, c: LiveContent, color: Int): Notification {
        val builder = Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setColor(color)
            .setContentTitle(PhoneNotificationMarker.label(AppStrings.APP_NAME))
            .setContentText(c.publicText)
            .setOngoing(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA) c.chipWords?.let(builder::setShortCriticalText)
        return builder.build()
    }

    private fun openIntent(ctx: Context, c: LiveContent): PendingIntent {
        // Phone control: 回到 DSH Go, pausing a task on the person's own screen first.
        if (c.kind == LiveContent.Kind.PHONE && c.phoneTaskId != null) {
            return PendingIntent.getService(ctx, ID + 2, DshService.phoneBackIntent(ctx, c.phoneTaskId), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        }
        val session = c.sessionId
        val host = c.host
        if (session != null && host != null) return ChatNotifier(ctx).sessionIntent(session, host, "live", c.eventId, ID)
        return PendingIntent.getActivity(
            ctx, ID, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private fun liveStopIntent(ctx: Context, host: String, sessionId: String): PendingIntent {
        val intent = Intent(ctx, NotifyActionReceiver::class.java)
            .setAction(ACTION_LIVE_STOP)
            .setData(
                Uri.Builder().scheme("dsh-notify").authority("live-stop")
                    .appendQueryParameter("host", host)
                    .appendQueryParameter("session", sessionId)
                    .build(),
            )
            .putExtra("host", host)
            .putExtra("sessionId", sessionId)
        return PendingIntent.getBroadcast(ctx, ID + 3, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun liveApprovalIntent(ctx: Context, c: LiveContent, decision: String, requestCode: Int): PendingIntent {
        val requestId = c.requestId!!
        val host = c.host!!
        val sessionId = c.sessionId!!
        val group = c.notifyGroup() ?: LiveContent.groupFor(host, sessionId)
        val intent = Intent(ctx, NotifyActionReceiver::class.java)
            .setAction(ACTION_LIVE_APPROVAL)
            .setData(
                Uri.Builder().scheme("dsh-notify").authority("live-approval")
                    .appendPath(requestId)
                    .appendPath(decision)
                    .build(),
            )
            .putExtra("host", host)
            .putExtra("sessionId", sessionId)
            .putExtra("requestId", requestId)
            .putExtra("group", group)
            .putExtra("decision", decision)
        return PendingIntent.getBroadcast(ctx, requestCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun watchUnlock(ctx: Context) {
        synchronized(unlockLock) {
            if (unlockReceiver != null) return
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(context: Context, intent: Intent) {
                    val appCtx = context.applicationContext
                    unwatchUnlock(appCtx)
                    forceNext = true
                    refresh(appCtx, immediate = true)
                }
            }
            val filter = IntentFilter(Intent.ACTION_USER_PRESENT)
            val registered = runCatching {
                if (Build.VERSION.SDK_INT >= 33) {
                    ctx.applicationContext.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
                } else {
                    @Suppress("UnspecifiedRegisterReceiverFlag")
                    ctx.applicationContext.registerReceiver(receiver, filter)
                }
            }.isSuccess
            if (registered) unlockReceiver = receiver
        }
    }

    private fun unwatchUnlock(ctx: Context) {
        val receiver = synchronized(unlockLock) {
            val current = unlockReceiver
            unlockReceiver = null
            current
        } ?: return
        runCatching { ctx.applicationContext.unregisterReceiver(receiver) }
    }

    /** The pet doing what the activity says, in the shade and in HyperOS's island. */
    private fun portraitOf(ctx: Context, pack: String, mood: String): Bitmap? {
        val key = "$pack/$mood"
        if (key == portraitKey) return portrait
        val px = (PORTRAIT_DP * ctx.resources.displayMetrics.density).toInt().coerceIn(96, 256)
        portrait = PetOverlay.portrait(pack, mood, px)
        portraitKey = key
        return portrait
    }
}
