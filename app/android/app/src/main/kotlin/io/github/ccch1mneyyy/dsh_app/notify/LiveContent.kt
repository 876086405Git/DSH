package io.github.ccch1mneyyy.dsh_app.notify

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.Json

/**
 * What the live activity says: one ongoing notification Android 16 promotes to a Live Update (the
 * status bar chip, the top of the shade, the lock screen), and that HyperOS, ColorOS, MagicOS and
 * One UI draw in their islands / chips. Pure, so the JVM tests cover it.
 *
 * Two sources: phone control (native, [LiveActivity] builds it) and the agent's runs (reduced in
 * Dart, `lib/notify/live_activity.dart`, from the same signals as the pet). Phone control wins:
 * DSH driving the phone is what the person must be able to see and stop.
 */
data class LiveContent(
    val kind: Kind,
    val title: String,
    val text: String,
    /** The chip's words (`shortCriticalText`); null: the chip shows the run's clock. */
    val chip: String?,
    /** What the lock screen shows when it hides sensitive content. */
    val publicText: String,
    /** Wall-clock start: the chronometer counts from it; null: no clock. */
    val sinceMs: Long? = null,
    /** The pet pack whose picture goes with it; null: none chosen. */
    val packId: String? = null,
    /** The pet state (Clawd's names) the picture shows. */
    val mood: String = "idle",
    /** The conversation a tap opens; null opens the app. */
    val sessionId: String? = null,
    val host: String? = null,
    val eventId: String? = null,
    /** Phone control: the task its 停止操作 stops (never whichever is selected at tap time). */
    val phoneTaskId: Long? = null,
    /** Phone control: paused, so its key says 继续. */
    val phonePaused: Boolean = false,
    /** Phone control: the app whose icon goes with it (the island shows it), once there is one; null: the pet or DSH's own. */
    val iconApp: String? = null,
    /** Concise 2-6 char label for Xiaomi HyperOS bigIslandArea; avoids mid-word clipping. */
    val focusChip: String? = null,
    /** Pending approval request ID when [kind] is [Kind.WAITING] and inline approve/deny applies. */
    val requestId: String? = null,
    /** Optional localized labels for inline approval buttons; falls back to AppStrings. */
    val approveLabel: String? = null,
    val declineLabel: String? = null,
    /** True while any session is still running across connected hosts. */
    val hasActiveRuns: Boolean = (kind == Kind.PHONE || kind == Kind.RUNNING),
    /** Theme accent ARGB int; part of equality so palette changes trigger immediate repost. */
    val accentArgb: Int? = null,
    /** Extra concurrent runs or pending items (0 = single). */
    val badgeCount: Int = 0,
    /** App locale ("zh" | "en" | "ja" | "ru" | "es" | "ko"); part of equality so language changes trigger immediate repost. */
    val locale: String? = null,
    /** Whether Dart permits stopping this running session inline (defaults true for legacy callers). */
    val stopAllowed: Boolean = true,
) {
    enum class Kind(val wire: String) {
        PHONE("phone"),
        WAITING("waiting"),
        RUNNING("running"),
        DONE("done"),
        FAILED("failed");

        companion object {
            fun parse(wire: Any?): Kind? = values().firstOrNull { it.wire == wire }
        }
    }

    /** Still going: an indeterminate bar, refreshed while it lasts. */
    val busy: Boolean get() = kind == Kind.PHONE || kind == Kind.RUNNING

    /** A finish, shown for a moment: posted with a short timeout in case no update follows. */
    val ending: Boolean get() = kind == Kind.DONE || kind == Kind.FAILED

    /** The status bar chip's words; null while a run counts up, so the chip shows its clock. */
    val chipWords: String? get() = if (kind == Kind.RUNNING && sinceMs != null) null else chip

    /** Whether an inline Stop action can be shown on this agent run. */
    val canStop: Boolean
        get() = kind == Kind.RUNNING &&
            stopAllowed &&
            !host.isNullOrBlank() &&
            !sessionId.isNullOrBlank()

    /** Whether inline Approve / Decline actions can be shown (unlocked only). */
    val canApprove: Boolean
        get() = kind == Kind.WAITING &&
            !requestId.isNullOrEmpty() &&
            !host.isNullOrEmpty() &&
            !sessionId.isNullOrEmpty()

    /** Matches Dart's `notifyGroup(host, sessionId)` (`<hostKind>:<hostId>|<sessionId>`). */
    fun notifyGroup(): String? {
        val sid = sessionId?.takeIf { it.isNotEmpty() } ?: return null
        val h = host?.takeIf { it.isNotEmpty() } ?: return "live|$sid"
        return groupFor(h, sid)
    }

    companion object {
        /** The agent's live activity as Dart sends it; null for a missing or malformed one. */
        fun fromMap(m: Map<*, *>?, extras: Map<*, *>? = null): LiveContent? {
            m ?: return null
            val kind = Kind.parse(m["kind"])?.takeIf { it != Kind.PHONE } ?: return null
            val title = (m["title"] as? String)?.takeIf { it.isNotBlank() } ?: return null
            fun raw(key: String): Any? = m[key] ?: extras?.get(key)
            fun str(key: String, max: Int) = (raw(key) as? String)?.takeIf { it.isNotEmpty() }?.take(max)
            fun trimmed(key: String, max: Int) = (raw(key) as? String)?.trim()?.takeIf { it.isNotEmpty() }?.take(max)
            return LiveContent(
                kind = kind,
                title = title.take(TITLE_MAX),
                text = str("text", TEXT_MAX).orEmpty(),
                chip = str("chip", CHIP_MAX),
                publicText = str("publicText", TEXT_MAX) ?: title.take(TITLE_MAX),
                sinceMs = (raw("sinceMs") as? Number)?.toLong()?.takeIf { it > 0 },
                packId = str("packId", 64)?.takeIf { it != "none" },
                mood = str("mood", 32) ?: "idle",
                sessionId = str("sessionId", 200),
                host = str("host", 400),
                eventId = str("eventId", 200),
                focusChip = trimmed("focusChip", FOCUS_CHIP_MAX),
                requestId = if (kind == Kind.WAITING) trimmed("requestId", 200) else null,
                approveLabel = trimmed("approveLabel", ACTION_LABEL_MAX),
                declineLabel = trimmed("declineLabel", ACTION_LABEL_MAX),
                hasActiveRuns = (raw("hasActiveRuns") as? Boolean) ?: (kind == Kind.RUNNING),
                accentArgb = (raw("accentArgb") as? Number)?.toInt(),
                badgeCount = (raw("badgeCount") as? Number)?.toInt()?.coerceAtLeast(0) ?: 0,
                locale = AppStrings.supportedLanguage(trimmed("locale", 16)),
                stopAllowed = (raw("canStop") as? Boolean) ?: true,
            )
        }

        /** Phone control first, then the agent. */
        fun pick(phone: LiveContent?, agent: LiveContent?): LiveContent? = phone ?: agent

        /** Derives `<hostKind>:<hostId>|<sessionId>` from an encoded HostRef JSON string. */
        fun groupFor(hostEncoded: String, sessionId: String): String {
            val parsed = runCatching { Json.parse(hostEncoded) as? Map<*, *> }.getOrNull()
            val kind = (parsed?.get("kind") as? String)?.takeIf { it.isNotEmpty() }
            val id = (parsed?.get("id") as? String)?.takeIf { it.isNotEmpty() }
            return if (kind != null && id != null) "$kind:$id|$sessionId" else "live|$sessionId"
        }

        const val TITLE_MAX = 80
        const val TEXT_MAX = 160
        /** Android shows a chip's text whole up to about seven characters. */
        const val CHIP_MAX = 12
        const val FOCUS_CHIP_MAX = 12
        const val ACTION_LABEL_MAX = 32
    }
}
