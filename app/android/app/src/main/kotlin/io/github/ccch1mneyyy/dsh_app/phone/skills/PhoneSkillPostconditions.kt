package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanParser
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhoneSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCondition
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeConditions
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.SelectorResolution

/** Call-local alternatives from actual captures; the compiler retains only a sanitized condition. */
internal object PhoneSkillPostconditions {
    fun observe(action: PlanAction, target: PlanSelector.Literal?, next: PlanSelector?,
                before: RuntimeFrame?, after: RuntimeFrame?): List<PlanCondition> {
        if (after == null || after.snapshot.secure || after.snapshot.hidden || after.hasSecretFields) return emptyList()
        val facts = linkedSetOf<PlanCondition>()
        fun add(condition: PlanCondition) {
            if (facts.size < PhonePlanParser.MAX_CONDITION_ITEMS &&
                RuntimeConditions.check(condition, after, before) == ConditionCheck.Met) facts += condition
        }
        fun appeared(condition: PlanCondition.Exists): Boolean = before != null &&
            RuntimeConditions.check(PlanCondition.Gone(condition.selector), before, null,
                listOf(before, after), allowPartial = false) == ConditionCheck.Met
        if (action is PlanAction.Type && !action.submit && target != null) {
            val found = PhoneSelector.resolve(target, after.formatted) as? SelectorResolution.Found
            if (found?.element?.kind == ElementKind.INPUT && found.element.value == action.text)
                add(PlanCondition.TextEquals(target, action.text))
        }
        if (next != null) {
            val found = PhoneSelector.resolve(next, after.formatted) as? SelectorResolution.Found
            if (found != null && found.element.coordinate == null) {
                val literal = PhoneSelector.bind(PlanSelector.Id(after.snapshot.id, found.element.id),
                    after.snapshot.id, after.formatted)?.publicLiteral()
                if (literal != null) {
                    val condition = PlanCondition.Exists(literal)
                    if (action is PlanAction.Read || action is PlanAction.Open || appeared(condition)) add(condition)
                }
            }
        }
        if (before == null) return facts.toList()
        for (element in after.formatted.elements) {
            if (facts.size == PhonePlanParser.MAX_CONDITION_ITEMS) break
            if (element.coordinate != null || element.kind == ElementKind.INPUT || element.label.isBlank() ||
                element.password || element.secret) continue
            val literal = PhoneSelector.bind(PlanSelector.Id(after.snapshot.id, element.id),
                after.snapshot.id, after.formatted)?.publicLiteral() ?: continue
            val condition = PlanCondition.Exists(literal)
            if (appeared(condition)) add(condition)
        }
        // Keep a text-free, independently verified alternative if all visible results echo inputs.
        if (before.observationMetadataKeys == after.observationMetadataKeys &&
            RuntimeConditions.check(PlanCondition.Changed, after, before, allowPartial = false) == ConditionCheck.Met) {
            if (facts.size == PhonePlanParser.MAX_CONDITION_ITEMS) facts.remove(facts.last())
            facts += PlanCondition.Changed
        }
        return facts.toList()
    }
}
