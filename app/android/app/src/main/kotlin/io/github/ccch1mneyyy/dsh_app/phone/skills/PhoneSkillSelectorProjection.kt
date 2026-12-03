package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.text.Normalizer

/** Only conflicts seen in an existing dispatch capture; absence is not proof of uniqueness. */
internal object PhoneSkillSelectorProjection {
    fun mayBeClipped(selector: PlanSelector.Literal): Boolean {
        var current: PlanSelector.Literal? = selector
        while (current != null) {
            if (listOfNotNull(current.text, current.desc, current.viewId).any {
                '…' in it || Normalizer.normalize(it, Normalizer.Form.NFKC).contains("%E2%80%A6", ignoreCase = true)
            }) return true
            current = current.within as? PlanSelector.Literal
        }
        return false
    }

    fun observe(selector: PlanSelector.Literal, target: ScreenElement, frame: RuntimeFrame?): List<Int> {
        if (frame == null || !frame.complete || frame.formatted.hidden != 0 || target.coordinate != null) return emptyList()
        val found = PhoneSelector.resolve(selector, frame.formatted) as? SelectorResolution.Found ?: return emptyList()
        // Background attachments omit dismissal permission metadata, which is not target identity.
        if (found.element.observationKey != target.observationKey || found.element.coordinate != null) return emptyList()
        return buildList {
            var current: PlanSelector.Literal? = selector
            while (current != null) {
                val original = current
                var conflicts = 0
                for (mask in 0..7) {
                    val projected = original.copy(text = original.text.takeIf { mask and 1 != 0 },
                        desc = original.desc.takeIf { mask and 2 != 0 },
                        viewId = original.viewId.takeIf { mask and 4 != 0 }, index = null)
                    if (PhoneSelector.resolve(projected, frame.formatted) is SelectorResolution.Ambiguous)
                        conflicts = conflicts or (1 shl mask)
                }
                add(conflicts)
                current = original.within as? PlanSelector.Literal
            }
        }
    }

    fun conflicts(facts: List<Int>, depth: Int, fields: Map<String, Any?>): Boolean {
        val mask = (if ("text" in fields) 1 else 0) or (if ("desc" in fields) 2 else 0) or
            (if ("view_id" in fields) 4 else 0)
        return (facts.getOrNull(depth) ?: 0) and (1 shl mask) != 0
    }
}
