package io.github.ccch1mneyyy.dsh_app.notify

import android.app.KeyguardManager
import android.app.Notification
import android.content.Context
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.runtime.VendorSettings
import java.util.Locale

/**
 * HyperOS 焦点通知 / 超级岛: the live activity's notification with a `miui.focus.param` template,
 * its picture (`miui.focus.pics`), and optional actions (`miui.focus.actions`)
 * (dev.mi.com/xiaomihyperos/documentation/detail?pId=2131, limits pId=2146).
 *
 * Only for an app SystemUI lets through (`canShowFocus`): domestic HyperOS grants that after
 * Xiaomi's review of a store-listed app, global builds behind a per-app switch. Without it the
 * extras would be dead weight, so they stay off. HyperOS 3.1+ also puts plain Live Updates in the
 * island ([LiveActivity]), which needs none of this.
 */
object XiaomiFocus {
    const val EXTRA_PARAM = "miui.focus.param"
    const val EXTRA_PICS = "miui.focus.pics"
    const val EXTRA_ACTIONS = "miui.focus.actions"
    const val PIC_ICON = "miui.focus.pic_icon"
    const val ACTION_PREFIX = "miui.focus.action_"

    /** Stable business ID across running -> waiting -> done so HyperOS updates the same capsule in place. */
    const val BUSINESS_ID = "dsh_live"

    private const val PROTOCOL_SETTING = "notification_focus_protocol"
    private const val PROVIDER = "content://miui.statusbar.notification.public"
    private const val CHECK_TTL_MS = 60_000L

    /** The template's cap, in UTF-8 bytes. */
    const val PARAM_MAX_BYTES = 3072

    /** The island's text areas hold at most ~6 short characters without clipping. */
    const val ISLAND_CHARS = 6
    private const val MAX_ACTIONS = 2

    /** Reference to one action placed into `miui.focus.actions`. Pure so JVM tests cover it. */
    data class ActionRef(val key: String, val title: String)

    @Volatile private var checked: Pair<Long, Boolean>? = null

    private val shortEnglish = mapOf(
        "working" to "Work",
        "thinking" to "Think",
        "approve" to "Wait",
        "approval" to "Wait",
        "waiting" to "Wait",
        "confirm" to "Wait",
        "question" to "Ask",
        "reply" to "Ask",
        "answer" to "Ask",
        "helpers" to "Help",
        "juggling" to "Help",
        "subagents" to "Help",
        "tidying" to "Tidy",
        "sweeping" to "Tidy",
        "compacting" to "Tidy",
        "failed" to "Fail",
        "error" to "Fail",
        "acting" to "Run",
        "running" to "Run",
        "phone" to "Phone",
        "paused" to "Pause",
        "done" to "Done",
        "finished" to "Done",
        "completed" to "Done",
    )

    private fun kindFallback(kind: LiveContent.Kind): String = when (kind) {
        LiveContent.Kind.PHONE -> "Phone"
        LiveContent.Kind.WAITING -> "Wait"
        LiveContent.Kind.RUNNING -> "Run"
        LiveContent.Kind.DONE -> "Done"
        LiveContent.Kind.FAILED -> "Fail"
    }

    /**
     * Word-safe short chip (<= [ISLAND_CHARS]) for HyperOS `bigIslandArea` / `aodTitle`.
     * Uses `focusChip` first, then `chip`, avoiding mid-word English truncation ("Working" -> "Work", never "Workin").
     * When [locked] is true, never falls back to conversation [LiveContent.title].
     */
    fun shortWord(c: LiveContent, locked: Boolean = false): String {
        val candidate = c.focusChip?.trim()?.takeIf { it.isNotEmpty() }
            ?: c.chip?.trim()?.takeIf { it.isNotEmpty() }
            ?: if (locked) return kindFallback(c.kind) else c.title.trim().takeIf { it.isNotEmpty() }
            ?: return kindFallback(c.kind)
        return fitIslandWord(candidate, c.kind)
    }

    internal fun fitIslandWord(raw: String, kind: LiveContent.Kind): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return kindFallback(kind)
        if (trimmed.length <= ISLAND_CHARS) return trimmed
        shortEnglish[trimmed.lowercase(Locale.ROOT)]?.let { return it }
        val hasAsciiWord = trimmed.any { it in 'A'..'Z' || it in 'a'..'z' }
        if (hasAsciiWord) {
            val firstWord = trimmed.split(Regex("[\\s·,.:/\\-]+")).firstOrNull { it.isNotEmpty() }
            if (firstWord != null) {
                shortEnglish[firstWord.lowercase(Locale.ROOT)]?.let { return it }
                if (firstWord.length <= ISLAND_CHARS) return firstWord
            }
            return kindFallback(kind)
        }
        return trimmed.take(ISLAND_CHARS)
    }

    /**
     * The template for [c]: the pet (or the app icon) and the short chip in the island, the title
     * and line in the card. When [locked] is true, conversation title/text/actions are redacted to
     * [LiveContent.publicText] and [AppStrings.APP_NAME] so HyperOS lock screens never leak private content.
     * Long titles and lines are cut to stay within [PARAM_MAX_BYTES].
     */
    fun param(
        c: LiveContent,
        locked: Boolean = false,
        protocolVersion: Int = 1,
        actions: List<ActionRef> = emptyList(),
    ): String {
        val word = shortWord(c, locked = locked)
        val proto = protocolVersion.coerceIn(1, 3)
        val visibleActions = if (locked) emptyList() else actions.take(MAX_ACTIONS)
        var title = if (locked) AppStrings.APP_NAME else c.title
        var text = if (locked) c.publicText else c.text
        while (true) {
            val json = Json.write(template(c, word, title, text, proto, visibleActions, locked))
            if (json.toByteArray(Charsets.UTF_8).size <= PARAM_MAX_BYTES || (title.length <= 8 && text.isEmpty())) return json
            if (text.isNotEmpty()) text = text.take(text.length / 2) else title = title.take(title.length / 2)
        }
    }

    private fun template(
        c: LiveContent,
        word: String,
        title: String,
        text: String,
        protocolVersion: Int,
        actions: List<ActionRef>,
        locked: Boolean,
    ): Map<String, Any?> {
        val pic = mapOf("type" to 1, "pic" to PIC_ICON)
        val bigIsland = LinkedHashMap<String, Any?>().apply {
            put(
                "imageTextInfoLeft",
                mapOf(
                    "type" to 1,
                    "picInfo" to pic,
                    "textInfo" to mapOf("title" to word),
                ),
            )
            if (c.badgeCount > 0) {
                put("textInfo", mapOf("title" to "+${c.badgeCount}"))
            }
        }
        val ticker = if (locked) {
            text.ifEmpty { word }
        } else {
            "$word · $title"
        }
        val v2 = LinkedHashMap<String, Any?>().apply {
            put("protocol", protocolVersion)
            put("business", BUSINESS_ID)
            put("updatable", true)
            put("enableFloat", false)
            put("ticker", ticker)
            put("aodTitle", word)
            put(
                "param_island",
                mapOf(
                    "islandProperty" to 1,
                    "bigIslandArea" to bigIsland,
                    "smallIslandArea" to mapOf("picInfo" to pic),
                ),
            )
            put("baseInfo", mapOf("type" to 2, "title" to title, "content" to text))
            if (actions.isNotEmpty()) {
                put(
                    "actions",
                    actions.map { ref ->
                        mapOf(
                            "type" to 0,
                            "action" to ref.key,
                            "actionTitle" to ref.title,
                        )
                    },
                )
            }
        }
        return mapOf("param_v2" to v2)
    }

    /** Clears the 60s `canShowFocus` cache so the next check queries SystemUI immediately. */
    fun invalidate() {
        checked = null
    }

    /** Adds the focus template to [builder] when SystemUI takes it from this app. Call off the main thread. */
    fun apply(
        context: Context,
        builder: Notification.Builder,
        c: LiveContent,
        picture: Icon,
        locked: Boolean = isKeyguardLocked(context),
        actions: List<Pair<ActionRef, Notification.Action>> = emptyList(),
    ) {
        if (!allowed(context)) return
        val visibleActions = if (locked) emptyList() else actions.take(MAX_ACTIONS)
        val proto = protocol(context).coerceAtLeast(1)
        val json = param(c, locked = locked, protocolVersion = proto, actions = visibleActions.map { it.first })
        builder.addExtras(
            Bundle().apply {
                putString(EXTRA_PARAM, json)
                putBundle(EXTRA_PICS, Bundle().apply { putParcelable(PIC_ICON, picture) })
                if (visibleActions.isNotEmpty()) {
                    putBundle(
                        EXTRA_ACTIONS,
                        Bundle().apply {
                            for ((ref, action) in visibleActions) putParcelable(ref.key, action)
                        },
                    )
                }
            },
        )
    }

    /**
     * SystemUI shows this app's focus notifications. A binder call into SystemUI, cached for a
     * minute unless [fresh] is true: call off the main thread.
     */
    fun allowed(context: Context, fresh: Boolean = false): Boolean {
        val now = SystemClock.elapsedRealtime()
        if (!fresh) {
            checked?.let { (at, ok) -> if (now - at < CHECK_TTL_MS) return ok }
        }
        val ok = protocol(context) >= 1 && canShowFocus(context)
        checked = now to ok
        return ok
    }

    /** 1: HyperOS 1, 2: HyperOS 2, 3: HyperOS 3 (超级岛); 0 elsewhere. */
    fun protocol(context: Context): Int {
        if (VendorSettings.vendorOf(Build.MANUFACTURER, Build.BRAND) != VendorSettings.XIAOMI) return 0
        return runCatching { Settings.System.getInt(context.contentResolver, PROTOCOL_SETTING, 0) }.getOrDefault(0)
    }

    private fun isKeyguardLocked(context: Context): Boolean = runCatching {
        (context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager)?.isKeyguardLocked == true
    }.getOrDefault(false)

    private fun canShowFocus(context: Context): Boolean = runCatching {
        val extras = Bundle().apply { putString("package", context.packageName) }
        context.contentResolver.call(Uri.parse(PROVIDER), "canShowFocus", null, extras)?.getBoolean("canShowFocus", false) == true
    }.getOrDefault(false)
}
