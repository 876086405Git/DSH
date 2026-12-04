package io.github.ccch1mneyyy.dsh_app.phone

/** Visible on both the collapsed title and detached actions; never used to grant access. */
internal object PhoneNotificationMarker {
    private const val PREFIX = "[DSH]" // l10n:keep accessibility ownership marker

    fun label(text: CharSequence): String = "$PREFIX $text"

    /** App content and RemoteInput drafts are never attribution evidence. */
    fun onChrome(viewId: String?, editable: Boolean, text: CharSequence?,
                 description: CharSequence?): Boolean {
        if (editable) return false
        if (viewId == null || !viewId.startsWith("android:id/") && !viewId.startsWith("com.android.systemui:id/")) return false
        return viewId.substringAfterLast('/') in chromeSlots && (present(text) || present(description))
    }

    private val chromeSlots = setOf("title", "conversation_text_title", "conversation_title",
        "action0", "action_text", "notification_action_text", "short_critical_text")

    fun present(text: CharSequence?): Boolean = text?.startsWith(PREFIX, ignoreCase = true) == true
}
