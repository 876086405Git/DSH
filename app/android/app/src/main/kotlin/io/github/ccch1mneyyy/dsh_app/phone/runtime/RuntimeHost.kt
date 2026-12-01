package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement

/** Snapshot and selector data from the same capture; keys include window and keyboard context. */
data class RuntimeFrame(
    val snapshot: ScreenSnapshot,
    val formatted: FormattedScreen,
    val observationKeys: List<String>,
    val complete: Boolean,
)

sealed interface ConditionCheck {
    data object Met : ConditionCheck
    data object Pending : ConditionCheck
    data class Ambiguous(val candidates: List<PlanCandidate>) : ConditionCheck
}

/** A duration crosses clock domains; each driver derives its own monotonic deadline. */
data class RuntimeWait(
    val remainingMs: () -> Long,
    val timeoutMs: Long? = null,
    /** Stop waiting for Met or Ambiguous; only Pending needs another observation. */
    val condition: ((RuntimeFrame) -> ConditionCheck)? = null,
)

/** An immutable copy retained by the invocation even if its worker is subsequently retired. */
data class RuntimeProgress(val currentStep: Int, val screen: String?, val steps: List<PlanStepResult>)

data class RuntimeStop(val outcome: PlanOutcome, val message: String? = null)

data class RuntimeDispatch(
    val outcome: PlanOutcome = PlanOutcome.DONE,
    /** Null means no new frame; the last privacy-filtered frame remains the last observation. */
    val frame: RuntimeFrame? = null,
    val message: String? = null,
    /** Included in the dispatch's elapsed time, so it is not counted again as act_ms. */
    val waitMs: Long = 0,
    val waitedFor: WaitedFor = WaitedFor.NONE,
    val output: String? = null,
    val candidates: List<PlanCandidate> = emptyList(),
)

/** Platform failures return an explicit dispatch; interruption may throw and stops the plan. */
internal interface RuntimeHost {
    fun nowMs(): Long
    /** Existing ownership, pause/stop, availability and task-budget checks. */
    fun check(): RuntimeStop?
    /** DONE must carry a frame; a refused or unavailable read carries its existing failure. */
    fun observe(): RuntimeDispatch
    /** Memory only. All numbered selectors are bound before the first action. */
    fun reference(screenId: String): RuntimeFrame?
    /** Must use the normal action policy and confirmation path, including the physical dispatch gate. */
    fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch
    fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch
}
