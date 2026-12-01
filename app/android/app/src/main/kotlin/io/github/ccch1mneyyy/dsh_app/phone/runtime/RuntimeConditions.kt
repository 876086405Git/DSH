package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind

/** Conditions have already had their numbered selectors bound to literals. */
internal object RuntimeConditions {
    fun check(condition: PlanCondition, current: RuntimeFrame, before: RuntimeFrame?): ConditionCheck = when (condition) {
        is PlanCondition.Exists -> when (val found = resolve(condition.selector, current)) {
            is SelectorResolution.Found -> ConditionCheck.Met
            is SelectorResolution.Ambiguous -> if (found.scope) ConditionCheck.Ambiguous(found.candidates) else ConditionCheck.Met
            SelectorResolution.NotFound -> ConditionCheck.Pending
        }
        is PlanCondition.Gone -> when (val found = resolve(condition.selector, current)) {
            is SelectorResolution.Found -> ConditionCheck.Pending
            is SelectorResolution.Ambiguous -> if (found.scope) ConditionCheck.Ambiguous(found.candidates) else ConditionCheck.Pending
            SelectorResolution.NotFound -> met(current.complete && current.formatted.hidden == 0)
        }
        is PlanCondition.App -> met(current.snapshot.packageName == condition.packageName)
        PlanCondition.Changed -> met(before != null && before.complete && current.complete &&
            (before.snapshot.packageName != current.snapshot.packageName || before.observationKeys != current.observationKeys))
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
            val results = condition.conditions.map { check(it, current, before) }
            if (ConditionCheck.Met in results) ConditionCheck.Met
            else results.filterIsInstance<ConditionCheck.Ambiguous>().firstOrNull() ?: ConditionCheck.Pending
        }
        is PlanCondition.AllOf -> {
            val results = condition.conditions.map { check(it, current, before) }
            results.filterIsInstance<ConditionCheck.Ambiguous>().firstOrNull()
                ?: met(results.all { it == ConditionCheck.Met })
        }
    }

    private fun resolve(selector: PlanSelector, frame: RuntimeFrame) = PhoneSelector.resolve(selector, frame.formatted)
    private fun met(value: Boolean) = if (value) ConditionCheck.Met else ConditionCheck.Pending
}
