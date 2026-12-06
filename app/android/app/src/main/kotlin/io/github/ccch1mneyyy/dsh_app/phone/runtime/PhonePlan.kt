package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen

/** Parsed once at the tool boundary; execution uses these types directly. */
data class PhonePlan(
    val steps: List<PlanStep>,
    val screen: PhoneScreen = PhoneScreen.MAIN,
    /** Input normalization only; never an observation or action receipt. */
    val warnings: List<String> = emptyList(),
) {
    /** Call-owned native state. Copies used for recording never retain the prepared skill. */
    internal var invocation: PlanInvocation? = null
        private set

    internal fun attachInvocation(value: PlanInvocation): PhonePlan {
        check(invocation == null)
        invocation = value
        return this
    }
}

data class PlanStep(
    val action: PlanAction,
    val expect: PlanCondition? = null,
    val optional: Boolean = false,
    val timeoutMs: Long? = null,
)

sealed interface PlanAction {
    data class Open(val target: OpenTarget) : PlanAction
    data class Tap(val on: PlanSelector, val long: Boolean = false) : PlanAction
    data class Type(val text: String, val on: PlanSelector? = null, val submit: Boolean = false) : PlanAction
    data class Scroll(val direction: PhoneAction.Direction, val on: PlanSelector? = null) : PlanAction
    data class Key(val key: PhoneAction.GlobalKey) : PlanAction
    data class Wait(val until: PlanCondition) : PlanAction
    data class Collect(val on: PlanSelector, val maxPages: Int = 10, val until: String? = null) : PlanAction
    data object Read : PlanAction
}

sealed interface OpenTarget {
    data class App(val app: String) : OpenTarget
    data class Url(val url: String) : OpenTarget
}

sealed interface PlanSelector {
    data class Id(val screen: String, val id: Int) : PlanSelector
    data class Literal(
        val text: String? = null,
        val desc: String? = null,
        val viewId: String? = null,
        val role: String? = null,
        val within: PlanSelector? = null,
        /** Zero-based index among matches in the screen's reading order. */
        val index: Int? = null,
        /** Number-derived background identity; the outer fields remain a public literal. */
        internal val bound: Literal? = null,
    ) : PlanSelector {
        internal fun publicLiteral(): Literal {
            val parent = (within as? Literal)?.publicLiteral() ?: within
            return if (bound == null && parent === within) this else copy(within = parent, bound = null)
        }
    }
}

sealed interface PlanCondition {
    data class Exists(val selector: PlanSelector) : PlanCondition
    data class Gone(val selector: PlanSelector) : PlanCondition
    data class App(val packageName: String) : PlanCondition
    data object Changed : PlanCondition
    data class TextEquals(val selector: PlanSelector, val text: String) : PlanCondition
    data class AnyOf(val conditions: List<PlanCondition>) : PlanCondition
    data class AllOf(val conditions: List<PlanCondition>) : PlanCondition
}

/** Keep runtime-only selector bindings out of published condition equality and recording. */
internal fun PlanCondition.publicCondition(): PlanCondition = when (this) {
    is PlanCondition.Exists -> copy(selector = (selector as? PlanSelector.Literal)?.publicLiteral() ?: selector)
    is PlanCondition.Gone -> copy(selector = (selector as? PlanSelector.Literal)?.publicLiteral() ?: selector)
    is PlanCondition.TextEquals -> copy(selector = (selector as? PlanSelector.Literal)?.publicLiteral() ?: selector)
    is PlanCondition.AnyOf -> copy(conditions = conditions.map { it.publicCondition() })
    is PlanCondition.AllOf -> copy(conditions = conditions.map { it.publicCondition() })
    else -> this
}

val PlanAction.name: String
    get() = when (this) {
        is PlanAction.Open -> "open"
        is PlanAction.Tap -> "tap"
        is PlanAction.Type -> "type"
        is PlanAction.Scroll -> "scroll"
        is PlanAction.Key -> "key"
        is PlanAction.Wait -> "wait"
        is PlanAction.Collect -> "collect"
        PlanAction.Read -> "read"
    }
