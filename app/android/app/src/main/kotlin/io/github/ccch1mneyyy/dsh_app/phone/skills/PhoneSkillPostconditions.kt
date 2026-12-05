package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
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
    data class Observed(val facts: List<PlanCondition>, val repairRegionFacts: Set<Int> = emptySet())
    val none = Observed(emptyList())

    private fun within(element: ScreenElement?, regions: Set<Int>, screen: FormattedScreen): Boolean {
        var current = element
        while (current != null) {
            if (current.id in regions) return true
            current = (current.parentId ?: current.listId)?.let(screen::element)
        }
        return false
    }

    /** A region unique at dispatch may have multiple instances after the action. */
    private fun regionIds(selector: PlanSelector.Literal, screen: FormattedScreen): Set<Int> {
        val outer = (selector.within as? PlanSelector.Literal)?.let { regionIds(it, screen) }
        val ids = when (val match = PhoneSelector.resolve(selector.copy(within = null), screen)) {
            is SelectorResolution.Found -> listOf(match.element.id)
            is SelectorResolution.Ambiguous -> match.candidates.map { it.id }
            SelectorResolution.NotFound -> return emptySet()
        }
        if (outer == null) return ids.toSet()
        return ids.filterTo(mutableSetOf()) { id ->
            val e = screen.element(id)
            within((e?.parentId ?: e?.listId)?.let(screen::element), outer, screen)
        }
    }

    fun observe(action: PlanAction, target: PlanSelector.Literal?, next: PlanSelector?,
                before: RuntimeFrame?, after: RuntimeFrame?): List<PlanCondition> =
        observe(action, target, next, before, after, null).facts

    fun observe(action: PlanAction, target: PlanSelector.Literal?, next: PlanSelector?,
                before: RuntimeFrame?, after: RuntimeFrame?, repairRegion: PlanSelector.Literal?): Observed {
        if (after == null || after.snapshot.secure || after.snapshot.hidden || after.hasSecretFields) return none
        val facts = linkedSetOf<PlanCondition>()
        val regions = repairRegion?.let { regionIds(it, after.formatted) }.orEmpty()
        val regional = if (regions.isEmpty()) null else mutableSetOf<PlanCondition>()
        fun add(condition: PlanCondition, source: ScreenElement? = null) {
            if (facts.size >= PhonePlanParser.MAX_CONDITION_ITEMS ||
                RuntimeConditions.check(condition, after, before) != ConditionCheck.Met) return
            val added = facts.add(condition)
            // A globally unique label can lose its enclosing list when bound to a literal.
            // Take membership from the actual source; an outside witness keeps a duplicate fact.
            if (regional != null && source != null) {
                if (!within(source, regions, after.formatted)) regional.remove(condition)
                else if (added) regional.add(condition)
            }
        }
        fun observed(): Observed {
            val all = facts.toList()
            return if (regional.isNullOrEmpty()) Observed(all) else
                Observed(all, all.indices.filterTo(mutableSetOf()) { all[it] in regional })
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
                    if (action is PlanAction.Read || action is PlanAction.Open || appeared(condition)) add(condition, found.element)
                }
            }
        }
        if (before == null) return observed()
        for (element in after.formatted.elements) {
            if (facts.size == PhonePlanParser.MAX_CONDITION_ITEMS) break
            if (element.coordinate != null || element.kind == ElementKind.INPUT || element.label.isBlank() ||
                element.password || element.secret) continue
            val literal = PhoneSelector.bind(PlanSelector.Id(after.snapshot.id, element.id),
                after.snapshot.id, after.formatted)?.publicLiteral() ?: continue
            val condition = PlanCondition.Exists(literal)
            if (appeared(condition)) add(condition, element)
        }
        // Keep a text-free, independently verified alternative if all visible results echo inputs.
        if (before.observationMetadataKeys == after.observationMetadataKeys &&
            RuntimeConditions.check(PlanCondition.Changed, after, before, allowPartial = false) == ConditionCheck.Met) {
            if (facts.size == PhonePlanParser.MAX_CONDITION_ITEMS) facts.remove(facts.last())
            facts += PlanCondition.Changed
        }
        return observed()
    }
}
