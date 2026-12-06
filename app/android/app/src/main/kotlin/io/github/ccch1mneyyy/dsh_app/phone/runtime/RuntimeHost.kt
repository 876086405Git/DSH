package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement

/** Snapshot and selector data from the same capture; keys include window and keyboard context. */
data class RuntimeFrame(
    val snapshot: ScreenSnapshot,
    val formatted: FormattedScreen,
    val observationKeys: List<String>,
    /** Native tree coverage; recognized visual text has no complete-coverage guarantee. */
    val complete: Boolean,
    /** Existing same-capture password/code classification, independent of rendered page limits. */
    val hasSecretFields: Boolean = false,
    /** Nodes actually visited for this capture, before formatting limits; null if unavailable. */
    val treeNodeVisits: Long? = null,
    /** Metadata fields actually present in observationKeys; learning cannot compare unlike layouts. */
    internal val observationMetadataKeys: Set<String> = emptySet(),
    /** All eligible target windows were captured; required only when resolving an ordinal. */
    val targetComplete: Boolean = complete,
    /** Withheld OCR only prevents a disappearance claim; it is not public presence evidence. */
    internal val unpublishedOcrTexts: Set<String> = emptySet(),
    /** Last displayed element number. A native-only copy can drop an issued OCR number. */
    internal val lastReturnedElementId: Int = 0,
    /** Main-display enumeration did not establish that every eligible window was visited. */
    internal val mayOmitTargetWindows: Boolean = false,
) {
    /** A missed window may contain a second parent for an otherwise closed native region. */
    internal fun mayOmitScope(selector: PlanSelector) = mayOmitTargetWindows && selector is PlanSelector.Literal &&
        (selector.within != null || selector.bound?.within != null)

    /** A visual refusal drops selectors; only the returned V lines remain public OCR evidence. */
    internal fun withoutOcrTargets(shown: ScreenSnapshot = snapshot): RuntimeFrame {
        val removed = formatted.elements.filter { it.coordinate != null }
        val ocrTexts = formatted.readOnlyOcrTexts + removed.mapNotNull { it.ocrText }
        fun retains(block: String): Boolean = shown.id == snapshot.id && shown.text.startsWith(block) &&
            (shown.text.length == block.length || shown.text.getOrNull(block.length) == '\n')
        val publication = snapshot.ocrPublication?.takeIf { it.sameText(snapshot) }
        val readOnly = when {
            publication != null && retains(publication.readOnlyText) -> publication.readOnlyOcrTexts
            snapshot.ocrPublication == null && shown.id == snapshot.id && shown.text == snapshot.text ->
                formatted.readOnlyOcrTexts
            else -> emptyList()
        }
        val nativeBlock = if (snapshot.ocrPublication == null) snapshot.text else publication?.nativeText
        val nativeRead = formatted.nativeRead?.takeIf { !nativeBlock.isNullOrEmpty() && retains(nativeBlock) }
        if (removed.isEmpty() && readOnly == formatted.readOnlyOcrTexts && nativeRead === formatted.nativeRead)
            return copy(snapshot = shown)
        return copy(snapshot = shown,
            unpublishedOcrTexts = unpublishedOcrTexts + (ocrTexts.toSet() - readOnly.toSet()),
            formatted = FormattedScreen(shown.text,
                formatted.elements.filter { it.coordinate == null }, formatted.textNodes, formatted.poorTree,
                formatted.keys - removed.map { it.key }.toSet(), formatted.hidden, readOnly, nativeRead))
    }
}

sealed interface ConditionCheck {
    data object Met : ConditionCheck
    data object Pending : ConditionCheck
    data class Ambiguous(val candidates: List<PlanCandidate>) : ConditionCheck
}

/** A new confirmation needs another native capture before any physical input. */
enum class DispatchTargetAdmission { ALLOW, RECHECK, REFUSE }

/** This invocation's existing confirmation only; not a new policy or a reusable grant. */
data class DispatchTargetConfirmation(val reason: String, val packageName: String?, val sentence: String,
                                      val targetProjection: String)
data class DispatchTargetAuthorization(val target: io.github.ccch1mneyyy.dsh_app.phone.TargetInfo,
                                       val confirmation: DispatchTargetConfirmation?)

/** Wait durations use driver clocks; write admission retains the original elapsed deadline. */
data class RuntimeWait(
    val remainingMs: () -> Long,
    val timeoutMs: Long? = null,
    /** Stop waiting for Met or Ambiguous; only Pending needs another observation. */
    val condition: ((RuntimeFrame) -> ConditionCheck)? = null,
    /** Present only for changed in an action condition; never substitute a previously published frame. */
    val onBeforeDispatch: ((RuntimeFrame?) -> Unit)? = null,
    /** Local plans stop when the app explicitly hides its accessibility content. */
    val stopOnSensitive: Boolean = false,
    /** Detection only: return the retained observation to the host before any local action. */
    val onLocalAction: ((RuntimeFrame) -> Boolean)? = null,
    /** Earlier captures may stay inside this call; render the returned capture without a screen delta. */
    val fullResultScreen: Boolean = false,
    /** Only host-selected targets from this invocation may use its current private capture. */
    internal val allowPrivateTargets: Boolean = false,
    /** Consume an existing action capture only; never request a read or change admission. */
    val onDispatchObservation: ((RuntimeFrame?) -> Unit)? = null,
    /** Only this auxiliary tap must revalidate the dismissal rules on its normal fresh capture. */
    val localDismissAction: Boolean = false,
    /** Same-device elapsedRealtime deadline, never restarted after confirmation or transport. */
    val deadlineElapsedMs: Long? = null,
    /** Reuse an existing native target capture; never request a read, focus action or wait. */
    internal val onExistingDispatchCapture: ((RuntimeFrame?) -> Unit)? = null,
    /** This plan's previously owned native identity; its driver still performs the normal fresh G1 check. */
    internal val nativeReference: io.github.ccch1mneyyy.dsh_app.phone.NativeReference? = null,
    /** A complete native match found no original target before any input; carries no page content. */
    internal val onNativeTargetMissing: (() -> Unit)? = null,
    /** Only an explicitly literal action may select again on its final native capture. */
    internal val dispatchSelector: PlanSelector.Literal? = null,
    /** Apply the existing host policy to the actual native target, before input. */
    internal val onDispatchTarget: ((io.github.ccch1mneyyy.dsh_app.phone.TargetInfo) -> DispatchTargetAdmission)? = null,
    /** Same-call projection used only to return a newly unapproved native target before input. */
    internal val dispatchTargetAuthorization: (() -> DispatchTargetAuthorization?)? = null,
    /** Actual native target metadata from this dispatch, not reconstructed from rendered labels. */
    internal val onDispatchTargetObserved: ((io.github.ccch1mneyyy.dsh_app.phone.TargetInfo) -> Unit)? = null,
    /** The preparing tap needs native bounds of its published rows to identify the following input. */
    internal val preparingInput: Boolean = false,
) {
    internal fun shouldStopForSensitive(hidden: Boolean): Boolean = stopOnSensitive && hidden
}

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
    val waitEventCount: Long? = null,
    val treeNodeVisits: Long? = null,
    /** Target facts from the action receipt, independent of a requested selector or postcondition. */
    val targetSensitive: Boolean? = null,
    val inputLabel: String? = null,
    val yieldedForLocalAction: Boolean = false,
    internal val localActions: List<LocalActionResult> = emptyList(),
    /** Original repair region proved unique and equal to the bound region on this dispatch capture. */
    internal val repairRegionAtDispatch: PlanSelector.Literal? = null,
    /** Audit decision of a refused auxiliary action; never serialized into a model selector. */
    internal val localDecision: String? = null,
    /** A preparatory click and input cannot be projected as one target-only script step. */
    internal val targetRecordable: Boolean = true,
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
    /** An action's nested scope id keeps its original latest-observation limit. */
    fun latestReference(screenId: String): RuntimeFrame? = reference(screenId)
    /** Freezes an owned native screen for this invocation before its first observation advances ids. */
    fun nativeReference(screenId: String): io.github.ccch1mneyyy.dsh_app.phone.NativeReference? = null
    /** Must use the normal action policy and confirmation path, including the physical dispatch gate. */
    fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch
    fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch
}
