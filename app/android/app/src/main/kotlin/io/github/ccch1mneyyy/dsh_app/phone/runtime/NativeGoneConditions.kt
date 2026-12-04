package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.NativeReadObservation

/** Absence covers the selector's whole search scope, not only its targets' former locations. */
internal object NativeGoneConditions {
    data class Origin(val selector: PlanSelector.Literal, val targets: NativeReadObservation.Targets,
                      val scope: Origin?)

    fun capture(selector: PlanSelector, frame: RuntimeFrame): Origin? {
        if (frame.snapshot.hidden || frame.mayOmitScope(selector)) return null
        val native = frame.formatted.nativeRead ?: return null
        val literal = selector as? PlanSelector.Literal ?: return null
        val effective = literal.bound ?: literal
        val ids = when (val found = PhoneSelector.resolve(literal, frame.formatted,
                complete = frame.complete && frame.targetComplete && frame.formatted.hidden == 0)) {
            is SelectorResolution.Found -> listOf(found.element.id)
            is SelectorResolution.Ambiguous -> if (found.scope) return null else found.candidates.map { it.id }
            SelectorResolution.NotFound -> return null
        }
        val targets = native.targets(ids) ?: return null
        val scope = effective.within?.let { capture(it, frame) ?: return null }
        return Origin(literal, targets, scope)
    }

    fun gone(origin: Origin, current: RuntimeFrame): Boolean {
        if (origin.scope != null && current.mayOmitTargetWindows) return false
        val native = current.formatted.nativeRead ?: return false
        if (PhoneSelector.resolve(origin.selector, current.formatted,
                complete = current.complete && current.targetComplete && current.formatted.hidden == 0) != SelectorResolution.NotFound) return false
        val scope = origin.scope
        if (scope != null) {
            when (val found = PhoneSelector.resolve(scope.selector, current.formatted,
                complete = current.complete && current.targetComplete && current.formatted.hidden == 0)) {
                SelectorResolution.NotFound -> return gone(scope, current)
                is SelectorResolution.Ambiguous -> return false
                is SelectorResolution.Found -> {
                    // A matching row may move into an unread or omitted part of this container.
                    // Reading its old cell proves nothing about the rest of the match set.
                    return native.sameRegion(found.element.id, scope.targets) && native.closed(found.element.id)
                }
            }
        }
        // Without an explicit scope, every formatted region remains a possible match location.
        return current.complete && current.targetComplete && current.formatted.hidden == 0
    }

    /** Invocation-local region facts only. A partial prefix cannot erase another known region. */
    class Evidence {
        val origins = mutableMapOf<PlanSelector, List<Origin>>()

        fun remember(selector: PlanSelector, frame: RuntimeFrame, replaceComplete: Boolean = true) {
            if (frame.mayOmitScope(selector)) return
            val origin = capture(selector, frame)
            val complete = replaceComplete && frame.complete && frame.targetComplete && frame.formatted.hidden == 0 && !frame.snapshot.hidden
            if (origin != null) {
                origins[selector] = if (complete) listOf(origin) else (origins[selector].orEmpty() + origin).distinct()
            } else if (complete && PhoneSelector.resolve(selector, frame.formatted,
                complete = frame.complete && frame.targetComplete && frame.formatted.hidden == 0) == SelectorResolution.NotFound) {
                origins[selector] = emptyList()
            }
        }
    }
}
