package io.github.ccch1mneyyy.dsh_app.phone.runtime

enum class PlanOutcome(val wire: String) {
    DONE("done"), EXPECT_FAILED("expect_failed"), NOT_FOUND("not_found"), AMBIGUOUS("ambiguous"),
    DENIED("denied"), SENSITIVE("sensitive"), STOPPED("stopped"), TIMEOUT("timeout"),
}

enum class WaitedFor(val wire: String) { EXPECT("expect"), STABLE("stable"), TIMEOUT("timeout"), NONE("none") }

data class PlanCandidate(val id: Int, val text: String, val role: String, val region: String? = null) {
    fun toJson(): Map<String, Any?> = linkedMapOf("id" to id, "text" to text, "role" to role, "region" to region)
}

/** A local close control attempt; a missing receipt cannot prove dispatch or disappearance. */
data class LocalActionResult(
    val label: String,
    val outcome: PlanOutcome? = null,
    val closed: Boolean? = null,
    /** Present only for a verified close during the parent step's wait. */
    val resolved: PlanSelector.Literal? = null,
    val packageName: String? = null,
    /** Zero-based position of the actual auxiliary dispatch in the task trace. */
    val traceIndex: Int? = null,
)

data class PlanStepResult(
    /** One-based plan position; skipped optional steps also have an entry. */
    val step: Int,
    val action: String,
    val resolved: PlanSelector.Literal? = null,
    /** The input parameter name, never the input text. */
    val textParameter: String? = null,
    val resolveMs: Long = 0,
    val actMs: Long? = 0,
    val waitMs: Long? = 0,
    val waitedFor: WaitedFor = WaitedFor.NONE,
    val skipped: Boolean = false,
    /** Collection output only; ordinary action messages must not copy input text here. */
    val output: String? = null,
    /** False only for a dispatched call whose completion receipt was interrupted or lost. */
    val completed: Boolean = true,
    /** Native measurements only; null means that the driver cannot report this count. */
    internal val waitEventCount: Long? = null,
    internal val treeNodeVisits: Long? = null,
    internal val packageAfter: String? = null,
    /** True only on the operator's passive observation after its eligible conditions had native attribution. */
    internal val verifiedRecoveryRows: Boolean = false,
    internal val satisfiedExpect: PlanCondition? = null,
    /** Existing secret/sensitive-word classification of the acknowledged dispatch target. */
    internal val targetSensitive: Boolean? = null,
    /** Name supplied by the actual input target; never the requested or entered text. */
    internal val inputLabel: String? = null,
    /** Bound wait condition, published only after every check for that step succeeds. */
    internal val satisfiedUntil: PlanCondition? = null,
    /** Expectation truth on the acknowledged dispatch capture; null means unknown. */
    internal val expectMetAtDispatch: Boolean? = null,
    /** Original repair region proved unique and equal on the acknowledged dispatch capture only. */
    internal val repairRegionAtDispatch: PlanSelector.Literal? = null,
    /** Per selector level, bit m records an observed ambiguous text/desc/view-id projection m. */
    internal val projectionConflicts: List<Int> = emptyList(),
    internal val clippedSources: List<io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources.Fact> = emptyList(),
    /** Auxiliary actions do not add user-plan steps or change their indices. */
    internal val localActions: List<LocalActionResult> = emptyList(),
    /** Alternatives verified in this step's final frame; discarded after script projection. */
    internal val observedPostconditions: List<PlanCondition> = emptyList(),
    /** Call-local masked sources from those after candidates; never retained in prepared records. */
    internal val postconditionClippedSources: List<io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources.Source> = emptyList(),
    /** Indices of optional facts observed inside the replacement tap's region. */
    internal val repairRegionFacts: Set<Int> = emptySet(),
    /** False only when the resolved target cannot keep its identity as a public selector. */
    internal val targetRecordable: Boolean = true,
    /** Dispatch facts used only for parameter labels, never action or condition literals. */
    internal val inputLabelSources: List<io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources.Fact> = emptyList(),
    /** Only a selector replaced from a dispatch capture; null keeps the original request binding. */
    internal val resolvedReadPackages: Set<String>? = null,
    /** Resolution finished without entering the action's native dispatch. Timing is not a dispatch witness. */
    internal val stoppedBeforeDispatch: Boolean = false,
    /** Call-local attribution for observedPostconditions; null when the required page facts lack a witness. */
    internal val pageCandidateOwners: List<Boolean>? = null,
    /** Prepared receipt bound on positive exists leaves from this package, including any later rollback. */
    internal val witnessedPageLeaves: Int = 0,
) {
    fun toJson(): Map<String, Any?> = linkedMapOf(
        "step" to step, "do" to action, "resolved" to resolved?.toJson(),
        "resolve_ms" to resolveMs, "act_ms" to actMs, "wait_ms" to waitMs, "waited_for" to waitedFor.wire,
        "skipped" to skipped,
    ).apply {
        if (!completed) put("completed", false)
        if (textParameter != null) put("text_parameter", textParameter)
        if (output != null) put("output", output)
    }
}

data class PhonePlanResult(
    val outcome: PlanOutcome,
    val stoppedAt: Int? = null,
    val candidates: List<PlanCandidate> = emptyList(),
    /** Same privacy-filtered screen text as the single-step tools. */
    val screen: String? = null,
    val steps: List<PlanStepResult> = emptyList(),
    /** Existing action/refusal explanation; does not imply the action was retried. */
    val message: String? = null,
    /** Final collected-source check denied disclosure; false is not a disclosure grant. */
    internal val sourceReadDenied: Boolean = false,
    /** Parser adjustments, separate from execution evidence and action messages. */
    val warnings: List<String> = emptyList(),
    /** Private singleton recovery receipt. Unknown without an observed dispatch baseline. */
    internal val recoveryExpectMetAtDispatch: Boolean? = null,
    internal val recoveryDispatchPackage: String? = null,
) {
    fun toJson(): Map<String, Any?> = linkedMapOf(
        "outcome" to outcome.wire, "stopped_at" to stoppedAt, "candidates" to candidates.map { it.toJson() },
        "screen" to screen, "steps" to steps.map { it.toJson() },
    ).apply {
        if (message != null) put("message", message)
        if (warnings.isNotEmpty()) put("warnings", warnings)
    }
}

// l10n:keep agent tool result
internal fun planWarningText(warnings: List<String>): String =
    if (warnings.isEmpty()) "" else "计划参数已调整：${warnings.joinToString("；")}"

fun PlanSelector.toJson(): Map<String, Any?> = when (this) {
    is PlanSelector.Id -> linkedMapOf("screen" to screen, "id" to id)
    is PlanSelector.Literal -> linkedMapOf<String, Any?>().also { json ->
        if (text != null) json["text"] = text
        if (desc != null) json["desc"] = desc
        if (viewId != null) json["view_id"] = viewId
        if (role != null) json["role"] = role
        if (within != null) json["in"] = within.toJson()
        if (index != null) json["index"] = index
    }
}
