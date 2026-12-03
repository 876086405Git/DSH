package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement

sealed interface SelectorResolution {
    data class Found(
        val element: ScreenElement,
        val resolved: PlanSelector.Literal,
        /** Whether this observation supports recording the bound target as the public predicate. */
        internal val recordable: Boolean = true,
    ) : SelectorResolution
    data object NotFound : SelectorResolution
    /** An unresolved scope or ordinal cannot establish an exists/gone condition either. */
    data class Ambiguous(val candidates: List<PlanCandidate>, val scope: Boolean = false) : SelectorResolution
}

/** Literal matching over the already formatted screen; no native tree reads. */
object PhoneSelector {
    /**
     * Numbered selectors belong to [referenceId], not to the current screen's numbering.
     * Bind them to literal attributes there before looking for the current target.
     */
    fun resolve(
        selector: PlanSelector,
        current: FormattedScreen,
        referenceId: String? = null,
        reference: FormattedScreen = current,
        complete: Boolean = true,
    ): SelectorResolution {
        val literal = bind(selector, referenceId, reference) ?: return SelectorResolution.NotFound
        return Elements(current.elements, complete).resolve(literal)
    }

    /** Freeze ids without requiring surrounding literal targets to exist before execution. */
    internal fun bind(
        selector: PlanSelector,
        referenceId: String?,
        reference: FormattedScreen,
    ): PlanSelector.Literal? {
        val source = Elements(reference.elements)
        fun bind(value: PlanSelector, remainingDepth: Int): PlanSelector.Literal? {
            if (remainingDepth < 1) return null
            return when (value) {
                is PlanSelector.Id -> if (value.screen != referenceId) null
                    else source.byId[value.id]?.let { source.literal(it, remainingDepth) }
                is PlanSelector.Literal -> if (value.within == null) value else {
                    bind(value.within, remainingDepth - 1)?.let { value.copy(within = it) }
                }
            }
        }
        return bind(selector, PhonePlanParser.MAX_DEPTH)
    }

    private class Elements(val elements: List<ScreenElement>, val complete: Boolean = true) {
        val byId = elements.associateBy { it.id }

        fun resolve(selector: PlanSelector.Literal, wireNames: Boolean = false): SelectorResolution {
            if (!complete && selector.index != null) {
                val candidates = when (val visible = resolve(selector.copy(index = null), wireNames)) {
                    is SelectorResolution.Found -> listOf(candidate(visible.element))
                    is SelectorResolution.Ambiguous -> visible.candidates
                    SelectorResolution.NotFound -> emptyList()
                }
                return SelectorResolution.Ambiguous(candidates, scope = true)
            }
            val bound = selector.bound
            if (!wireNames && bound != null) {
                return when (val found = resolve(bound, wireNames = true)) {
                    is SelectorResolution.Found -> {
                        val public = selector.publicLiteral()
                        val parent = selector.within?.let { resolve(it as PlanSelector.Literal) }
                        val chosen = resolve(public)
                        // Compare each predicate inside its own scope, before its outer ordinal.
                        val publicCandidates = candidateIds(if (public.index == null) chosen
                            else resolve(public.copy(index = null)))
                        val wireCandidates = candidateIds(if (bound.index == null) found
                            else resolve(bound.copy(index = null), wireNames = true))
                        found.copy(resolved = public, recordable =
                            (parent == null || parent is SelectorResolution.Found && parent.recordable) &&
                                chosen is SelectorResolution.Found && chosen.element.id == found.element.id &&
                                publicCandidates != null && publicCandidates == wireCandidates)
                    }
                    else -> found
                }
            }
            val parent = selector.within?.let {
                when (val found = resolve(it as PlanSelector.Literal, wireNames)) {
                    is SelectorResolution.Found -> found
                    is SelectorResolution.Ambiguous -> return found.copy(scope = true)
                    else -> return found
                }
            }
            val matches = matching(selector, wireNames).filter { parent == null || inside(it, parent.element) }
            val chosen = if (selector.index == null) matches else listOfNotNull(matches.getOrNull(selector.index))
            return when (chosen.size) {
                0 -> SelectorResolution.NotFound
                1 -> SelectorResolution.Found(chosen.single(), selector.publicLiteral(), parent?.recordable ?: true)
                else -> SelectorResolution.Ambiguous(chosen.map(::candidate))
            }
        }

        private fun candidateIds(result: SelectorResolution): List<Int>? = when (result) {
            is SelectorResolution.Found -> listOf(result.element.id)
            is SelectorResolution.Ambiguous -> if (result.scope) null else result.candidates.map { it.id }
            SelectorResolution.NotFound -> null
        }

        /** Produce a selector that names this exact element in the reference screen. */
        fun literal(element: ScreenElement, remainingDepth: Int, wireNames: Boolean = false): PlanSelector.Literal {
            // Each predicate owns its ordinal; public aliases can add matches to the wire name.
            fun bound(selector: PlanSelector.Literal) = if (!wireNames && element.selectorName != null)
                selector.copy(bound = literal(element, remainingDepth, wireNames = true)) else selector
            val base = PlanSelector.Literal(
                text = (element.selectorName ?: element.label).takeIf { it.isNotEmpty() },
                viewId = element.viewId?.takeIf { it.isNotEmpty() && it.length <= PhonePlanParser.MAX_SELECTOR_CHARS },
                role = role(element),
            )
            var selector = base
            var matches = matching(base, wireNames)
            if (matches.size == 1) return bound(selector)
            // Existing `in` clauses and generated ancestors share the parser's depth budget.
            if (remainingDepth > 1) {
                for (id in listOfNotNull(element.parentId, element.listId).distinct()) {
                    val parent = byId[id] ?: continue // Page budgeting may omit an enclosing element.
                    val scoped = matching(base, wireNames).filter { inside(it, parent) }
                    if (scoped.size < matches.size) {
                        selector = base.copy(within = literal(parent, remainingDepth - 1, wireNames))
                        matches = scoped
                        if (matches.size == 1) return bound(selector)
                    }
                }
            }
            return bound(selector.copy(index = matches.indexOfFirst { it.id == element.id }))
        }

        private fun matching(selector: PlanSelector.Literal, wireNames: Boolean = false) = elements.filter { element ->
            val name = if (wireNames) element.selectorName ?: element.label else element.label
            (selector.text == null || selector.text == name || !wireNames && selector.text == element.selectorName) &&
                (selector.desc == null || selector.desc == element.description) &&
                (selector.viewId == null || selector.viewId == element.viewId) &&
                (selector.role == null || selector.role == element.role || selector.role == role(element))
        }

        private fun inside(element: ScreenElement, parent: ScreenElement): Boolean {
            if (element.windowId != parent.windowId) return false
            var ancestor = element.parentId ?: element.listId
            while (ancestor != null) {
                if (ancestor == parent.id) return true
                val next = byId[ancestor] ?: return false
                ancestor = next.parentId ?: next.listId
            }
            return false
        }

        private fun candidate(element: ScreenElement): PlanCandidate {
            val region = buildList {
                add("window=w${element.windowId}")
                element.listId?.let(byId::get)?.let { add("list=${it.label.ifEmpty { "[${it.id}]" }}") }
                element.parentId?.let(byId::get)?.let { add("row=${it.label.ifEmpty { "[${it.id}]" }}") }
            }.joinToString(" · ")
            return PlanCandidate(element.id, element.label, role(element), region)
        }
    }

    /** Fixed aliases for ScreenFormat's roles; unknown role text remains literal. */
    private fun role(element: ScreenElement): String = when (element.kind) {
        ElementKind.INPUT -> "input"
        ElementKind.LIST -> "list"
        // l10n:keep native role aliases
        ElementKind.ITEM -> when (element.role) {
            "按钮" -> "button"
            "标签" -> "tab"
            "文本" -> "text"
            "图片" -> "image"
            "标题" -> "heading"
            "开关" -> "switch"
            "勾选框" -> "checkbox"
            "单选" -> "radio"
            "滑块" -> "slider"
            "下拉框" -> "combobox"
            "链接" -> "link"
            "" -> "item"
            else -> element.role
        }
    }
}
