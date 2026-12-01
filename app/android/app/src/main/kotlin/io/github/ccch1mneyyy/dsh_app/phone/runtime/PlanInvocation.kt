package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks

/** One prepared skill, including preparation that completes after its caller was interrupted. */
internal class PlanInvocation {
    private data class Hooks(val begin: () -> Unit, val finish: (PhonePlanResult) -> Unit)
    private var hooks: Hooks? = null
    private var attached = false
    private var started = false
    private var closed = false
    private var pending: PhonePlanResult? = null

    /** begin is memory-only; finish only submits to the original skill worker. */
    fun attach(begin: () -> Unit = {}, finish: (PhonePlanResult) -> Unit) {
        val late = synchronized(this) {
            check(!attached)
            attached = true
            if (closed) pending.also { pending = null }
            else { hooks = Hooks(begin, finish); null }
        }
        late?.let(finish)
    }

    fun begin(): Boolean = synchronized(this) {
        if (closed) return false
        check(attached)
        if (!started) {
            // Serialize the memory-only trace cursor with finish; it cannot appear after close.
            started = true
            checkNotNull(hooks).begin()
        }
        true
    }

    fun closeOnce(result: PhonePlanResult): Boolean {
        val finish = synchronized(this) {
            if (closed) return false
            closed = true
            val callback = hooks?.finish
            hooks = null
            if (!attached) pending = result
            callback
        }
        finish?.invoke(result)
        return true
    }
}

/** A call-local rendezvous. A timeout can precede the plan prepared by the old worker body. */
internal class PlanCallCompletion(
    private val cursor: (PhoneTasks.Owner) -> Int? = { null },
    private val record: (PhoneTasks.Owner, PhonePlan, PhonePlanResult, Int?, Int?) -> Unit,
) {
    private data class Bound(val owner: PhoneTasks.Owner, val plan: PhonePlan, val start: Int?)
    private data class Delivery(val bound: Bound, val result: PhonePlanResult, val end: Int?)
    private var bound: Bound? = null
    private var attached = false
    private var closed = false
    private var terminal: PhonePlanResult? = null

    fun bind(owner: PhoneTasks.Owner, plan: PhonePlan) {
        val delivery = synchronized(this) {
            check(!attached)
            attached = true
            val value = Bound(owner, plan, cursor(owner))
            if (closed) Delivery(value, checkNotNull(terminal), value.start).also { terminal = null }
            else { bound = value; null }
        }
        delivery?.let(::deliver)
    }

    fun begin(): Boolean = synchronized(this) {
        if (closed) return false
        // Both begins are memory-only. Close cannot win in between the call's check and
        // its prepared invocation's start cursor, then allow that invocation to start late.
        bound?.plan?.invocation?.begin() ?: true
    }

    fun closeOnce(result: PhonePlanResult) {
        val delivery = synchronized(this) {
            if (closed) return
            closed = true
            val value = bound
            bound = null
            if (value == null) { terminal = result; null } else Delivery(value, result, cursor(value.owner))
        }
        delivery?.let(::deliver)
    }

    private fun deliver(value: Delivery) {
        // Accounting/learning cannot replace an already known device result or repeat its input.
        runCatching { value.bound.plan.invocation?.closeOnce(value.result) }
        runCatching { record(value.bound.owner, value.bound.plan, value.result, value.bound.start, value.end) }
    }
}
