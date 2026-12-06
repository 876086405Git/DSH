package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement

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
            SelectorResolution.NotFound -> if (current.mayOmitScope(condition.selector)) ConditionCheck.Pending else {
                val origins = nativeOrigins[condition.selector]
                    ?: selectorFrames.mapNotNull { NativeGoneConditions.capture(condition.selector, it) }
                met(condition.selector !in knownOcrSelectors && !ocrSelector(condition.selector, selectorFrames + current) &&
                    (current.complete && current.targetComplete && current.formatted.hidden == 0 ||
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

    /** On the dispatch capture, Pending alone does not prove the expectation false. */
    fun atDispatch(condition: PlanCondition, frame: RuntimeFrame, evaluate: (PlanCondition) -> ConditionCheck): Boolean? {
        fun membership(opposite: PlanCondition) = when {
            evaluate(condition) == ConditionCheck.Met -> true
            evaluate(opposite) == ConditionCheck.Met -> false
            else -> null
        }
        fun combine(children: List<PlanCondition>, decisive: Boolean): Boolean? {
            var unknown = false
            for (child in children) when (atDispatch(child, frame, evaluate)) {
                decisive -> return decisive
                null -> unknown = true
                else -> Unit
            }
            return if (unknown) null else !decisive
        }
        return when (condition) {
            is PlanCondition.Exists -> membership(PlanCondition.Gone(condition.selector))
            is PlanCondition.Gone -> membership(PlanCondition.Exists(condition.selector))
            is PlanCondition.App -> frame.snapshot.packageName?.let { it == condition.packageName }
            // A capture has not changed relative to itself.
            PlanCondition.Changed -> false
            is PlanCondition.AnyOf -> combine(condition.conditions, decisive = true)
            is PlanCondition.AllOf -> combine(condition.conditions, decisive = false)
            is PlanCondition.TextEquals -> when (val found = resolve(condition.selector, frame)) {
                is SelectorResolution.Found -> {
                    val element = found.element
                    val value = if (element.kind == ElementKind.INPUT) element.value else element.label
                    value?.let { it == condition.text }?.takeIf {
                        it || frame.complete && frame.targetComplete && frame.formatted.hidden == 0
                    }
                }
                SelectorResolution.NotFound -> false.takeIf { evaluate(PlanCondition.Gone(condition.selector)) == ConditionCheck.Met }
                is SelectorResolution.Ambiguous -> null
            }
        }
    }

    /** Only direct exists/gone expectations are eligible for passive recovery. The ordinary
     * condition check establishes absence. Any observed presence must have an app-owned native row. */
    fun recoveryPackage(condition: PlanCondition, frame: RuntimeFrame, met: Boolean,
                        nativeOrigins: Map<PlanSelector, List<NativeGoneConditions.Origin>>): String? {
        val pkg = frame.snapshot.packageName?.takeIf { it.isNotBlank() } ?: return null
        val read = frame.formatted.nativeRead
        fun owned(element: ScreenElement): Boolean {
            if (element.coordinate != null) return false
            val owner = element.packageName ?: read?.elements?.get(element.id)?.let { read.nodes[it].key.packageName }
            return owner == pkg
        }
        val selector = when (condition) {
            is PlanCondition.Exists -> condition.selector
            is PlanCondition.Gone -> condition.selector
            else -> return null
        }
        val present = (condition is PlanCondition.Exists) == met
        if (!present) {
            val visible = read?.nodes?.any { it.parent < 0 && it.key.packageName == pkg } == true ||
                frame.formatted.elements.any(::owned)
            if (!visible) return null
            if (frame.complete && frame.targetComplete && frame.formatted.hidden == 0) return pkg
            // A partial global search cannot establish absence. An explicit, still visible native
            // scope can: the same witnessed container must cover every one of its current children.
            val origins = nativeOrigins[selector].orEmpty()
            return pkg.takeIf { read != null && origins.isNotEmpty() && origins.all { origin ->
                val scope = origin.scope ?: return@all false
                val matched = (resolve(scope.selector, frame) as? SelectorResolution.Found)?.element
                matched != null && owned(matched) && origin.targets.regions.all { it.key.packageName == pkg } &&
                    read.sameRegion(matched.id, scope.targets) && read.closed(matched.id)
            } }
        }
        return pkg.takeIf {
            when (val match = resolve(selector, frame)) {
                is SelectorResolution.Found -> owned(match.element)
                is SelectorResolution.Ambiguous -> !match.scope && match.candidates.any { candidate ->
                    frame.formatted.element(candidate.id)?.let(::owned) == true
                }
                SelectorResolution.NotFound -> false
            }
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
