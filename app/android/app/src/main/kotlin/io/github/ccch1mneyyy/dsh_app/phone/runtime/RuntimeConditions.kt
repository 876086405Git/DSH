package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind

/** Conditions have already had their numbered selectors bound to literals. */
internal object RuntimeConditions {
    fun check(condition: PlanCondition, current: RuntimeFrame, before: RuntimeFrame?,
              selectorFrames: List<RuntimeFrame> = listOfNotNull(before),
              knownOcrSelectors: Set<PlanSelector> = emptySet(),
              nativeOrigins: Map<PlanSelector, List<NativeGoneConditions.Origin>> = emptyMap(),
              allowPartial: Boolean = true): ConditionCheck = when (condition) {
        is PlanCondition.Exists -> when (val found = resolve(condition.selector, current)) {
            is SelectorResolution.Found -> ConditionCheck.Met
            is SelectorResolution.Ambiguous -> if (found.scope) ConditionCheck.Ambiguous(found.candidates) else ConditionCheck.Met
            SelectorResolution.NotFound -> ConditionCheck.Pending
        }
        is PlanCondition.Gone -> when (val found = resolve(condition.selector, current)) {
            is SelectorResolution.Found -> ConditionCheck.Pending
            is SelectorResolution.Ambiguous -> if (found.scope) ConditionCheck.Ambiguous(found.candidates) else ConditionCheck.Pending
            SelectorResolution.NotFound -> {
                val origins = nativeOrigins[condition.selector]
                    ?: selectorFrames.mapNotNull { NativeGoneConditions.capture(condition.selector, it) }
                met(condition.selector !in knownOcrSelectors && !ocrSelector(condition.selector, selectorFrames + current) &&
                    (current.complete && current.formatted.hidden == 0 ||
                        allowPartial && !current.snapshot.hidden && origins.isNotEmpty() &&
                            origins.all { NativeGoneConditions.gone(it, current) }))
            }
        }
        is PlanCondition.App -> met(current.snapshot.packageName == condition.packageName)
        PlanCondition.Changed -> met(before != null &&
            (before.complete && current.complete &&
                (before.snapshot.packageName != current.snapshot.packageName || before.observationKeys != current.observationKeys) ||
                allowPartial && (!before.complete || !current.complete) && !before.snapshot.hidden && !current.snapshot.hidden &&
                    current.formatted.nativeRead?.let { now -> before.formatted.nativeRead?.let(now::changedFrom) } == true))
        is PlanCondition.TextEquals -> when (val found = resolve(condition.selector, current)) {
            SelectorResolution.NotFound -> ConditionCheck.Pending
            is SelectorResolution.Ambiguous -> ConditionCheck.Ambiguous(found.candidates)
            is SelectorResolution.Found -> {
                val element = found.element
                val value = if (element.kind == ElementKind.INPUT) element.value else element.label
                met(value != null && value == condition.text)
            }
        }
        is PlanCondition.AnyOf -> {
            val results = condition.conditions.map { check(it, current, before, selectorFrames, knownOcrSelectors, nativeOrigins, allowPartial) }
            if (ConditionCheck.Met in results) ConditionCheck.Met
            else results.filterIsInstance<ConditionCheck.Ambiguous>().firstOrNull() ?: ConditionCheck.Pending
        }
        is PlanCondition.AllOf -> {
            val results = condition.conditions.map { check(it, current, before, selectorFrames, knownOcrSelectors, nativeOrigins, allowPartial) }
            results.filterIsInstance<ConditionCheck.Ambiguous>().firstOrNull()
                ?: met(results.all { it == ConditionCheck.Met })
        }
    }

    private fun resolve(selector: PlanSelector, frame: RuntimeFrame) = PhoneSelector.resolve(selector, frame.formatted,
        complete = frame.complete && frame.targetComplete && frame.formatted.hidden == 0)

    fun usesOcr(selector: PlanSelector, frame: RuntimeFrame): Boolean = ocrSelector(selector, listOf(frame))

    /** A native-only read cannot establish absence of a previously recognized visual region. */
    private fun ocrSelector(selector: PlanSelector, frames: List<RuntimeFrame>): Boolean {
        if (selector is PlanSelector.Literal && (selector.role == "文字区域" || // l10n:keep native role
                selector.within?.let { ocrSelector(it, frames) } == true)) return true
        return frames.any { frame ->
            // Public V lines and withheld OCR only prevent an absence claim. Neither set
            // creates a target; qualified native selectors still use resolve.
            val visualText = selector is PlanSelector.Literal && selector.text != null &&
                selector.desc == null && selector.viewId == null && selector.role == null && selector.within == null &&
                (selector.text in frame.formatted.readOnlyOcrTexts || selector.text in frame.unpublishedOcrTexts)
            visualText || when (val found = resolve(selector, frame)) {
                is SelectorResolution.Found -> found.element.coordinate != null
                is SelectorResolution.Ambiguous -> found.candidates.any { frame.formatted.element(it.id)?.coordinate != null }
                SelectorResolution.NotFound -> false
            }
        }
    }

    private fun met(value: Boolean) = if (value) ConditionCheck.Met else ConditionCheck.Pending
}
