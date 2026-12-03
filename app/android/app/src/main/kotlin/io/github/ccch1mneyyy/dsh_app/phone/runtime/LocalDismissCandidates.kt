package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.SensitiveWords
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement

/**
 * Literal controls unique among the displayed elements, like numbered action targets.
 * Selection never grants permission, dispatches a tap, or proves an absent control is gone.
 */
internal object LocalDismissCandidates {
    private val labels = setOf(
        "跳过", "以后再说", "我知道了", "暂不升级", // l10n:keep external UI matcher
        "Skip", "Not now", "Got it", "Remind me later",
    )
    // Background elements transmit the classified role, but no separate checkable flag.
    private val checkRoles = setOf("开关", "勾选框", "单选", "switch", "checkbox", "radio") // l10n:keep external UI matcher

    fun find(frame: RuntimeFrame): ScreenElement? {
        if (!frame.complete || frame.formatted.hidden != 0 || frame.snapshot.secure || frame.snapshot.hidden || frame.hasSecretFields) return null
        return frame.formatted.elements.filter { element ->
            element.kind == ElementKind.ITEM && element.clickable && element.enabled && !element.editable &&
                !element.checkable && element.role !in checkRoles && !element.password && !element.secret &&
                element.label in labels && element.nativeDismissAllowed && !element.nativeSensitive && element.sensitiveWord == null &&
                SensitiveWords.confirmHit(element.label, element.viewId) == null &&
                SensitiveWords.confirmHit(element.fullText, null) == null &&
                SensitiveWords.confirmHit(element.description, null) == null &&
                SensitiveWords.secretHit(element.label, element.description, element.viewId) == null
        }.singleOrNull()
    }
}
