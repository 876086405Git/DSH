package io.github.ccch1mneyyy.dsh_app.phone.trace

import io.github.ccch1mneyyy.dsh_app.phone.ConfirmRequest
import io.github.ccch1mneyyy.dsh_app.phone.Decision
import io.github.ccch1mneyyy.dsh_app.phone.HandoffCause
import io.github.ccch1mneyyy.dsh_app.phone.HandoffResult
import io.github.ccch1mneyyy.dsh_app.phone.HandoffTakeover
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.UserGate

/** Observes blocking native gates without changing any approval or handoff behavior. */
class PhoneTraceGate(private val trace: PhoneTrace, private val tasks: PhoneTasks, private val gate: UserGate) : UserGate by gate {
    override fun confirm(request: ConfirmRequest): Decision =
        trace.wait(tasks, "confirm", { it == Decision.DENY || it == Decision.TIMEOUT }) { gate.confirm(request) }

    override fun handoff(reason: String, timeoutMs: Long): HandoffResult =
        trace.wait(tasks, "handoff") { gate.handoff(reason, timeoutMs) }

    override fun handoff(reason: String, timeoutMs: Long, cause: HandoffCause?): HandoffResult =
        trace.wait(tasks, "handoff") { gate.handoff(reason, timeoutMs, cause) }

    override fun handoff(reason: String, timeoutMs: Long, cause: HandoffCause?, owner: PhoneTasks.Owner): HandoffResult =
        trace.wait(tasks, "handoff") { gate.handoff(reason, timeoutMs, cause, owner) }

    override fun handoff(reason: String, timeoutMs: Long, cause: HandoffCause?, owner: PhoneTasks.Owner, takeover: HandoffTakeover?): HandoffResult =
        trace.wait(tasks, "handoff") { gate.handoff(reason, timeoutMs, cause, owner, takeover) }
}
