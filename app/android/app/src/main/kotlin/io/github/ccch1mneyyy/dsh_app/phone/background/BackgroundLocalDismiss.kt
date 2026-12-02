package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.SensitiveWords

/** Private automatic-tap checks; ordinary explicit actions retain their existing confirmation rules. */
internal object BackgroundLocalDismiss {
    fun validRequest(op: String?, present: Boolean, value: Any?): Boolean = !present ||
        op == Proto.OP_TAP && value is Int && value == 1

    fun descriptionSafe(description: String?): Boolean =
        SensitiveWords.confirmHit(description, null) == null &&
            SensitiveWords.secretHit(null, description, null) == null

    /** A secret outside the emitted element prefix still prevents automatic dismissal. */
    fun contextSafe(complete: Boolean, singleWindow: Boolean, hasSecrets: Boolean): Boolean =
        complete && singleWindow && !hasSecrets

    /** Used on the same fresh native tree that resolves the original element fingerprint. */
    fun freshTargetSafe(complete: Boolean, flags: Int, states: List<String>, singleWindow: Boolean, hasSecrets: Boolean): Boolean =
        contextSafe(complete, singleWindow, hasSecrets) && flags and Proto.FLAG_DISMISS_DESCRIPTION_SAFE != 0 &&
            flags and Proto.FLAG_CLICKABLE != 0 &&
            flags and (Proto.FLAG_PASSWORD or Proto.FLAG_SECRET or Proto.FLAG_EDITABLE or Proto.FLAG_SENSITIVE) == 0 &&
            "不可用" !in states // l10n:keep native state matcher
}
