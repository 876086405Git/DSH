package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillPageKnowledge
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillPostconditions
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillSelectorProjection
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources

/** Sequential execution only; physical actions and their authorization stay in the host. */
internal class PhoneInterpreter(
    private val host: RuntimeHost,
    private val progress: (RuntimeProgress) -> Unit = {},
    /** The host retains source provenance when receipt text is combined. */
    private val joinReceipts: (List<String>) -> String = { it.joinToString("\n") },
) {
    fun run(plan: PhonePlan, remainingMs: () -> Long, legacy: Boolean = false, verificationOnly: Boolean = false): PhonePlanResult {
        var frame: RuntimeFrame? = null
        var frameCurrent = false
        var recoveryPackage: String? = null
        var currentStep = 1
        val results = mutableListOf<PlanStepResult>()
        var message: String? = null
        var lastWriteReceipt: String? = null
        fun checkpoint() = progress(RuntimeProgress(currentStep, frame?.snapshot?.text, results.toList()))
        fun finish(outcome: PlanOutcome, at: Int?, candidates: List<PlanCandidate> = emptyList(),
                   reason: String? = message, dispatchExpect: Boolean? = null): PhonePlanResult {
            checkpoint()
            val recovery = dispatchExpect?.takeIf {
                val expectation = plan.steps.singleOrNull()?.expect
                (expectation is PlanCondition.Exists || expectation is PlanCondition.Gone) &&
                outcome in setOf(PlanOutcome.TIMEOUT, PlanOutcome.AMBIGUOUS, PlanOutcome.NOT_FOUND, PlanOutcome.EXPECT_FAILED) }
            return PhonePlanResult(outcome, at, candidates, frame?.snapshot?.text, results.toList(), reason, warnings = plan.warnings,
                recoveryExpectMetAtDispatch = recovery, recoveryDispatchPackage = recoveryPackage.takeIf { recovery == false })
        }
        fun check() = host.check() ?: if (remainingMs() <= 0) RuntimeStop(PlanOutcome.TIMEOUT) else null

        val nativeEvidence = NativeGoneConditions.Evidence()
        fun rememberReference(selector: PlanSelector.Literal, reference: RuntimeFrame) =
            nativeEvidence.remember(selector, reference, replaceComplete = false)
        checkpoint()
        // Bind before dispatch changes the latest screen. Failed bindings stop only at their own step.
        val prepared = try {
            plan.steps.map { step ->
                val start = host.nowMs()
                var native: NativeBinding? = null
                val requested = selector(step.action) as? PlanSelector.Id
                val bound = if (legacy) Bound.Value(step) else if (requested != null) {
                    val reference = host.reference(requested.screen)
                    val target = reference?.formatted?.element(requested.id)
                    if (reference == null) Bound.Failed(PlanOutcome.NOT_FOUND)
                    else if (target == null) Bound.Failed(PlanOutcome.NOT_FOUND,
                        target = requested.id > reference.lastReturnedElementId && reference.complete &&
                            reference.targetComplete && reference.formatted.hidden == 0)
                    else if (target.coordinate != null) bindStep(step, ::rememberReference) // Existing latest OCR path; no retained native grant.
                    else {
                        val issued = host.nativeReference(requested.screen)
                        if (issued == null) Bound.Failed(PlanOutcome.DENIED,
                            message = "原屏幕的编号授权已不可用，没有执行这一步；请重新 screen 后再选择。") // l10n:keep
                        else {
                            native = NativeBinding(reference, target, issued)
                            val expected = step.expect?.let { bindCondition(it, ::rememberReference) } ?: Bound.Value(null)
                            expected.map { step.copy(expect = it) }
                        }
                    }
                } else bindStep(step, ::rememberReference)
                Prepared(bound, host.nowMs() - start, native)
            }
        } catch (error: InterruptedException) {
            if (legacy) throw error
            Thread.currentThread().interrupt()
            return finish(if (remainingMs() <= 0) PlanOutcome.TIMEOUT else PlanOutcome.STOPPED, 1, reason = null)
        } catch (error: Exception) {
            if (legacy) throw error
            return finish(PlanOutcome.STOPPED, 1, reason = failureMessage(error))
        }
        val observedSelectors = prepared.flatMap { item ->
            when (val bound = item.bound) {
                is Bound.Value -> listOfNotNull(bound.value.expect, (bound.value.action as? PlanAction.Wait)?.until)
                    .flatMap { it.absenceSelectors(includeOpposites = bound.value.action is PlanAction.Tap) } +
                    listOfNotNull((bound.value.expect as? PlanCondition.Exists)?.selector)
                is Bound.Failed -> emptyList()
            }
        }.distinct()
        val optionalScopes = prepared.mapNotNull { item ->
            val step = (item.bound as? Bound.Value<PlanStep>)?.value ?: return@mapNotNull null
            (selector(step.action) as? PlanSelector.Literal)?.takeIf { step.optional && it.within != null }
        }.distinct()
        val optionalEvidence = NativeGoneConditions.Evidence()
        for (scope in optionalScopes) nativeEvidence.origins[scope]?.let { optionalEvidence.origins[scope] = it }
        nativeEvidence.origins.keys.retainAll(observedSelectors.toSet())
        // Keep origin facts only for this invocation's conditions and declared optional scopes.
        // Native-only samples cannot prove absence after an earlier OCR observation.
        val knownOcrSelectors = mutableSetOf<PlanSelector>()
        fun rememberConditions(current: RuntimeFrame?) {
            if (current == null) return
            for (selector in observedSelectors) {
                if (selector !in knownOcrSelectors && RuntimeConditions.usesOcr(selector, current)) knownOcrSelectors += selector
                nativeEvidence.remember(selector, current)
            }
            for (scope in optionalScopes) {
                if (scope !in knownOcrSelectors && RuntimeConditions.usesOcr(scope, current)) knownOcrSelectors += scope
                optionalEvidence.remember(scope, current, replaceComplete = current.targetComplete)
            }
        }
        for ((index, item) in prepared.withIndex()) {
            val number = index + 1
            currentStep = number
            checkpoint()
            val original = plan.steps[index]
            try {
                check()?.let { return finish(it.outcome, number, reason = it.message) }
                val started = host.nowMs()
                var resolved: PlanSelector.Literal? = null
                var targetRecordable = true
                var resolvedReadPackages: Set<String>? = null
                var resolveNodes: Long? = 0
                var resolveEvents: Long? = 0
                fun record(resolveMs: Long, dispatch: RuntimeDispatch? = null, elapsed: Long = 0,
                           skipped: Boolean = false) {
                    val waitMs = dispatch?.waitMs ?: 0
                    if (results.lastOrNull()?.let { it.step == number && !it.completed } == true) results.removeAt(results.lastIndex)
                    results += PlanStepResult(number, original.action.name, resolved,
                        if (original.action is PlanAction.Type) "text_$number" else null,
                        resolveMs, if ((original.action is PlanAction.Wait || original.action is PlanAction.Read) &&
                            dispatch?.localActions.isNullOrEmpty()) 0 else (elapsed - waitMs).coerceAtLeast(0),
                        waitMs, dispatch?.waitedFor ?: WaitedFor.NONE, skipped, dispatch?.output,
                        waitEventCount = if (dispatch == null) resolveEvents else addCounts(resolveEvents, dispatch.waitEventCount),
                        treeNodeVisits = if (dispatch == null) resolveNodes else addCounts(resolveNodes, dispatch.treeNodeVisits),
                        targetSensitive = dispatch?.targetSensitive, inputLabel = dispatch?.inputLabel,
                        localActions = dispatch?.localActions.orEmpty(), targetRecordable = targetRecordable,
                        resolvedReadPackages = resolvedReadPackages, stoppedBeforeDispatch = dispatch == null)
                    checkpoint()
                }
                val step = when (val bound = item.bound) {
                    is Bound.Value -> bound.value
                    is Bound.Failed -> {
                        val skip = original.optional && bound.target && bound.outcome == PlanOutcome.NOT_FOUND
                        if (!skip && frame == null) {
                            val read = host.observe()
                            resolveNodes = addCounts(resolveNodes, read.treeNodeVisits)
                            resolveEvents = addCounts(resolveEvents, read.waitEventCount)
                            frame = read.frame ?: frame
                            frameCurrent = read.frame != null
                            rememberConditions(read.frame)
                            if (read.outcome != PlanOutcome.DONE) {
                                record(item.bindMs + host.nowMs() - started)
                                return finish(read.outcome, number, read.candidates, read.message)
                            }
                        }
                        record(item.bindMs + host.nowMs() - started, skipped = skip)
                        if (skip) continue
                        return finish(bound.outcome, number, bound.candidates, bound.message ?: message)
                    }
                }
                var action = step.action
                val condition = when (action) {
                    is PlanAction.Wait -> if (step.expect == null) action.until else PlanCondition.AllOf(listOf(action.until, step.expect))
                    else -> step.expect
                }
                val selector = selector(action)
                // Binding an id also produces a Literal. Eligibility comes only from the request.
                val dispatchSelector = (selector as? PlanSelector.Literal)?.takeIf {
                    !legacy && selector(original.action) is PlanSelector.Literal &&
                        (action is PlanAction.Tap || action is PlanAction.Type || action is PlanAction.Scroll)
                }
                val previousFrame = frame
                val needsFrame = selector != null || action is PlanAction.Type || action is PlanAction.Scroll ||
                    action is PlanAction.Wait || action is PlanAction.Read || condition?.needsBaseline() == true
                if (!legacy && (action is PlanAction.Wait || action is PlanAction.Read || !frameCurrent && needsFrame)) {
                    val read = host.observe()
                    resolveNodes = addCounts(resolveNodes, read.treeNodeVisits)
                    resolveEvents = addCounts(resolveEvents, read.waitEventCount)
                    frame = read.frame ?: frame
                    frameCurrent = read.frame != null
                    rememberConditions(read.frame)
                    if (read.outcome != PlanOutcome.DONE) {
                        record(item.bindMs + host.nowMs() - started)
                        return finish(read.outcome, number, read.candidates, read.message)
                    }
                    if (!frameCurrent) {
                        record(item.bindMs + host.nowMs() - started)
                        return finish(PlanOutcome.STOPPED, number)
                    }
                }
                val targetFrame = frame
                val targetCoverage = targetFrame != null && targetFrame.complete && targetFrame.targetComplete && targetFrame.formatted.hidden == 0
                fun missingTarget(): PhonePlanResult? {
                    if (step.optional && !targetCoverage) {
                        // A previously observed native scope can prove local absence despite unrelated unread rows.
                        val scopedGone = selector is PlanSelector.Literal && selector.within != null && targetFrame != null &&
                            RuntimeConditions.check(PlanCondition.Gone(selector),
                                if (targetFrame.targetComplete) targetFrame else targetFrame.copy(complete = false), previousFrame,
                                knownOcrSelectors = knownOcrSelectors, nativeOrigins = optionalEvidence.origins) == ConditionCheck.Met
                        if (!scopedGone) {
                            record(item.bindMs + host.nowMs() - started)
                            return finish(PlanOutcome.AMBIGUOUS, number,
                                reason = "页面观测不完整，无法确认可选目标缺席，已停止后续步骤。") // l10n:keep
                        }
                    }
                    record(item.bindMs + host.nowMs() - started, skipped = step.optional)
                    return if (step.optional) null else finish(PlanOutcome.NOT_FOUND, number)
                }
                var target: ScreenElement? = item.native?.target
                if (item.native != null) targetRecordable = false
                if (!legacy && selector != null && item.native == null) {
                    when (val found = PhoneSelector.resolve(selector, frame!!.formatted,
                        complete = targetCoverage)) {
                        is SelectorResolution.Found -> {
                            target = found.element
                            resolved = found.resolved.takeIf { found.recordable }
                            targetRecordable = found.recordable
                        }
                        SelectorResolution.NotFound -> {
                            missingTarget()?.let { return it }
                            continue
                        }
                        is SelectorResolution.Ambiguous -> {
                            record(item.bindMs + host.nowMs() - started)
                            return finish(PlanOutcome.AMBIGUOUS, number, found.candidates,
                                if (!targetCoverage)
                                    "页面观测不完整，不能按序号或多个匹配定位；没有执行这一步。" else null) // l10n:keep
                        }
                    }
                }
                if (!legacy && action is PlanAction.Type && selector == null) {
                    val current = frame!!
                    val focused = current.formatted.elements.filter { it.kind == ElementKind.INPUT && it.focused }
                    val focusComplete = current.complete && current.targetComplete && current.formatted.hidden == 0
                    when {
                        focused.isEmpty() -> {
                            missingTarget()?.let { return it }
                            continue
                        }
                        focused.size == 1 && focusComplete -> {
                            val focus = focused.single()
                            val found = PhoneSelector.resolve(PlanSelector.Id(current.snapshot.id, focus.id),
                                current.formatted, current.snapshot.id) as SelectorResolution.Found
                            target = focus
                            resolved = found.resolved.takeIf { found.recordable }
                            targetRecordable = found.recordable
                            action = action.copy(on = found.resolved)
                        }
                        else -> {
                            record(item.bindMs + host.nowMs() - started)
                            return finish(PlanOutcome.AMBIGUOUS, number,
                                focused.map { PlanCandidate(it.id, it.label, "input", "window=w${it.windowId}") },
                                if (focused.size == 1) "页面观测不完整，无法确定唯一的焦点输入框；没有输入。" else null) // l10n:keep
                        }
                    }
                }
                val needsDispatchBaseline = condition?.needsBaseline() == true && action !is PlanAction.Read && action !is PlanAction.Wait
                val dispatchFrame = frame.takeIf { frameCurrent }
                val selectorFrames = listOfNotNull(previousFrame, dispatchFrame)
                var before = dispatchFrame.takeUnless { needsDispatchBaseline }
                val dispatchExpectation = step.expect?.takeIf {
                    action is PlanAction.Tap || it is PlanCondition.Exists &&
                        (action is PlanAction.Scroll || action is PlanAction.Type && !action.submit)
                }
                var expectMetAtDispatch: Boolean? = null
                var observedBefore: RuntimeFrame? = null
                fun projectedTarget() = resolved?.takeIf {
                    (action is PlanAction.Tap || action is PlanAction.Type) && PhoneSkillSelectorProjection.mayBeClipped(it)
                }
                var projectionConflicts = emptyList<Int>()
                var clippedSources = emptyList<PhoneSkillClippedSources.Fact>()
                var dispatchRecordable: Boolean? = null
                var inputLabelFrame: RuntimeFrame? = null
                val originalTarget = if (dispatchSelector == null || dispatchFrame == null) null else target?.let {
                    (PhoneSelector.resolve(PlanSelector.Id(dispatchFrame.snapshot.id, it.id),
                        dispatchFrame.formatted, dispatchFrame.snapshot.id) as? SelectorResolution.Found)?.resolved
                }
                fun rememberDispatchSelection(fresh: RuntimeFrame?) {
                    if (dispatchSelector != null && fresh != null) {
                        val actual = PhoneSelector.resolve(dispatchSelector, fresh.formatted,
                            complete = fresh.complete && fresh.targetComplete && fresh.formatted.hidden == 0) as? SelectorResolution.Found
                        if (actual != null) {
                            val previous = target
                            val changedTarget = previous == null || previous.windowId != actual.element.windowId ||
                                previous.kind != actual.element.kind || previous.role != actual.element.role ||
                                previous.viewId != actual.element.viewId || previous.description != actual.element.description ||
                                (previous.selectorName ?: previous.label) != (actual.element.selectorName ?: actual.element.label) ||
                                previous.parentId != actual.element.parentId || previous.listId != actual.element.listId
                            target = actual.element
                            if (changedTarget) {
                                val bound = PhoneSelector.resolve(PlanSelector.Id(fresh.snapshot.id, actual.element.id),
                                    fresh.formatted, fresh.snapshot.id) as SelectorResolution.Found
                                resolved = bound.resolved.takeIf { bound.recordable }
                                targetRecordable = bound.recordable
                                resolvedReadPackages = fresh.snapshot.readPackages + listOfNotNull(fresh.snapshot.packageName)
                            } else if (!actual.recordable) {
                                resolved = null
                                targetRecordable = false
                            }
                        }
                    }
                    if (dispatchRecordable == false) {
                        resolved = null
                        targetRecordable = false
                    }
                }
                var nativeTargetMissing = false
                val wait = RuntimeWait(remainingMs, step.timeoutMs,
                    condition?.let { expected -> { current: RuntimeFrame ->
                        rememberConditions(current)
                        RuntimeConditions.check(expected, current, before, selectorFrames, knownOcrSelectors, nativeEvidence.origins)
                    } },
                    onBeforeDispatch = if (needsDispatchBaseline) { fresh ->
                        before = fresh; rememberConditions(fresh)
                        observedBefore = fresh
                    } else null,
                    onDispatchObservation = if (!legacy || dispatchExpectation != null || projectedTarget() != null) { fresh ->
                        if (fresh != null) observedBefore = fresh
                        if (action is PlanAction.Type) inputLabelFrame = fresh
                        rememberDispatchSelection(fresh)
                        val projected = projectedTarget()
                        rememberConditions(fresh)
                        if (projected != null && target != null)
                            projectionConflicts = PhoneSkillSelectorProjection.observe(projected, target!!, fresh)
                        if (projected != null && target != null)
                            clippedSources = PhoneSkillClippedSources.observe(projected, target!!, fresh)
                        expectMetAtDispatch = dispatchExpectation?.let { expected -> fresh?.let { current ->
                            RuntimeConditions.atDispatch(expected, current) { probe ->
                                RuntimeConditions.check(probe, current, current, selectorFrames, knownOcrSelectors, nativeEvidence.origins)
                            }
                        } }
                        recoveryPackage = if (fresh != null && dispatchExpectation != null && expectMetAtDispatch == false)
                            RuntimeConditions.recoveryPackage(dispatchExpectation, fresh, met = false, nativeEvidence.origins) else null
                    } else null,
                    onExistingDispatchCapture = if (!legacy) { fresh ->
                        rememberConditions(fresh)
                        observedBefore = fresh
                        if (action is PlanAction.Type) inputLabelFrame = fresh
                        rememberDispatchSelection(fresh)
                    } else null,
                    dispatchSelector = dispatchSelector,
                    nativeReference = item.native?.reference,
                    onNativeTargetMissing = if (item.native != null && step.optional)
                        ({ nativeTargetMissing = true }) else null,
                    onDispatchTargetObserved = if (item.native != null) { actual ->
                        // Only the actual native selection may produce a new public canonical target.
                        dispatchRecordable = actual.selectorResolvedRecordable == true
                        targetRecordable = dispatchRecordable == true && actual.selectorResolved != null
                        resolved = actual.selectorResolved.takeIf { targetRecordable }
                        resolvedReadPackages = actual.selectorReadPackages.takeIf { targetRecordable }
                    } else if (dispatchSelector != null) { actual ->
                        actual.selectorRecordable?.let { recordable ->
                            dispatchRecordable = recordable
                            if (!recordable) {
                                resolved = null
                                targetRecordable = false
                            } else actual.selectorResolved?.let { selected ->
                                if (selected != originalTarget) {
                                    targetRecordable = actual.selectorResolvedRecordable == true
                                    resolved = selected.takeIf { targetRecordable }
                                    resolvedReadPackages = actual.selectorReadPackages
                                }
                            }
                        }
                    } else null)
                val resolveMs = item.bindMs + host.nowMs() - started
                check()?.let {
                    record(resolveMs)
                    return finish(it.outcome, number, reason = it.message)
                }
                val dispatchedAt = host.nowMs()
                results += PlanStepResult(number, original.action.name, resolved,
                    if (original.action is PlanAction.Type) "text_$number" else null,
                    resolveMs, actMs = null, waitMs = null, completed = false, targetRecordable = targetRecordable,
                    resolvedReadPackages = resolvedReadPackages)
                checkpoint()
                // Preserve the OCR precheck and accept a newly proven local condition on this
                // fresh read. Other native conditions retain their existing await path.
                val publicCheck = if ((action is PlanAction.Read || action is PlanAction.Wait) && dispatchFrame != null) {
                    val ocr = dispatchFrame.formatted.elements.any { it.coordinate != null }
                    val partial = dispatchFrame.formatted.nativeRead != null &&
                        (!dispatchFrame.complete || dispatchFrame.formatted.hidden > 0 || before?.complete == false)
                    if (ocr || partial) wait.condition?.invoke(dispatchFrame)?.takeIf { checked ->
                        ocr || checked == ConditionCheck.Met && condition != null &&
                            RuntimeConditions.check(condition, dispatchFrame, before, selectorFrames,
                                knownOcrSelectors, nativeEvidence.origins, allowPartial = false) != ConditionCheck.Met
                    } else null
                } else null
                val dispatch = when (publicCheck) {
                    ConditionCheck.Met -> RuntimeDispatch(frame = dispatchFrame, waitedFor = WaitedFor.EXPECT,
                        waitEventCount = 0, treeNodeVisits = 0)
                    is ConditionCheck.Ambiguous -> RuntimeDispatch(outcome = PlanOutcome.AMBIGUOUS,
                        frame = dispatchFrame, waitedFor = WaitedFor.EXPECT, candidates = publicCheck.candidates,
                        waitEventCount = 0, treeNodeVisits = 0)
                    else -> when (action) {
                        PlanAction.Read -> if (condition == null) RuntimeDispatch(frame = frame, waitEventCount = 0, treeNodeVisits = 0) else host.await(frame!!, wait)
                        is PlanAction.Wait -> host.await(frame!!, wait)
                        else -> host.dispatch(action, item.native?.frame ?: dispatchFrame, target, wait)
                    }
                }
                frame = dispatch.frame ?: frame
                frameCurrent = dispatch.frame != null
                rememberConditions(dispatch.frame)
                val skipped = item.native != null && step.optional && nativeTargetMissing &&
                    dispatch.outcome == PlanOutcome.NOT_FOUND
                if (!skipped) {
                    message = dispatch.message
                    if (action !is PlanAction.Read && action !is PlanAction.Wait && action !is PlanAction.Collect)
                        lastWriteReceipt = message
                }
                if (!dispatch.targetRecordable) {
                    resolved = null
                    targetRecordable = false
                    projectionConflicts = emptyList()
                    clippedSources = emptyList()
                }
                record(resolveMs, dispatch, host.nowMs() - dispatchedAt, skipped = skipped)
                if (!skipped && dispatch.outcome != PlanOutcome.DONE) return finish(dispatch.outcome, number, dispatch.candidates, dispatchExpect = expectMetAtDispatch)
                check()?.let { return finish(it.outcome, number, reason = it.message, dispatchExpect = expectMetAtDispatch) }
                if (skipped) continue
                if (dispatch.waitedFor == WaitedFor.TIMEOUT && condition != null) {
                    return finish(PlanOutcome.EXPECT_FAILED, number, dispatchExpect = expectMetAtDispatch)
                }
                if (condition != null) {
                    when (val verified = frame.takeIf { frameCurrent }?.let {
                        RuntimeConditions.check(condition, it, before, selectorFrames, knownOcrSelectors, nativeEvidence.origins)
                    } ?: ConditionCheck.Pending) {
                        ConditionCheck.Met -> Unit
                        ConditionCheck.Pending -> return finish(PlanOutcome.EXPECT_FAILED, number, dispatchExpect = expectMetAtDispatch)
                        is ConditionCheck.Ambiguous -> return finish(PlanOutcome.AMBIGUOUS, number, verified.candidates, dispatchExpect = expectMetAtDispatch)
                    }
                }
                // Publish postconditions together only after the returned frame has passed
                // every required check. Failed, skipped and unacknowledged steps keep none.
                fun publishedCondition(value: PlanCondition?): PlanCondition? {
                    val public = value?.publicCondition() ?: return null
                    if (public == value) return public
                    val publicOcr = knownOcrSelectors.map {
                        (it as? PlanSelector.Literal)?.publicLiteral() ?: it
                    }.toSet()
                    // The wire predicate can hold after its public ordinal no longer does.
                    return public.takeIf {
                        RuntimeConditions.check(it, frame!!, before, selectorFrames, publicOcr, nativeEvidence.origins) == ConditionCheck.Met
                    }
                }
                val inputLabelSources = if (!legacy && action is PlanAction.Type && clippedSources.isEmpty() &&
                    resolved != null && target != null) PhoneSkillClippedSources.observeInputLabel(resolved!!, target!!,
                        inputLabelFrame, dispatch.inputLabel) else emptyList()
                val afterFrame = frame.takeIf { frameCurrent }
                val observed = if (legacy || !targetRecordable) PhoneSkillPostconditions.none else PhoneSkillPostconditions.observe(action, resolved,
                    (prepared.getOrNull(index + 1)?.bound as? Bound.Value<PlanStep>)?.value?.action?.let(::selector),
                    observedBefore, afterFrame, dispatch.repairRegionAtDispatch)
                val postconditions = observed.facts
                val satisfiedExpect = publishedCondition(step.expect)
                results[results.lastIndex] = results.last().copy(
                    packageAfter = afterFrame?.snapshot?.packageName,
                    pageCandidateOwners = PhoneSkillPageKnowledge.candidateOwners(afterFrame, satisfiedExpect, postconditions),
                    verifiedRecoveryRows = verificationOnly && afterFrame != null &&
                        listOfNotNull(step.expect, (action as? PlanAction.Wait)?.until)
                            .filter { it is PlanCondition.Exists || it is PlanCondition.Gone }
                            .let { eligible -> eligible.isNotEmpty() && eligible.all {
                                RuntimeConditions.recoveryPackage(it, afterFrame, met = true, nativeEvidence.origins) != null
                            } },
                    satisfiedExpect = satisfiedExpect,
                    satisfiedUntil = publishedCondition((action as? PlanAction.Wait)?.until),
                    expectMetAtDispatch = expectMetAtDispatch, repairRegionAtDispatch = dispatch.repairRegionAtDispatch,
                    projectionConflicts = projectionConflicts, clippedSources = clippedSources,
                    inputLabelSources = inputLabelSources,
                    observedPostconditions = postconditions,
                    repairRegionFacts = observed.repairRegionFacts,
                    postconditionClippedSources = PhoneSkillClippedSources.observePostconditions(postconditions, afterFrame))
                checkpoint()
            } catch (error: InterruptedException) {
                if (legacy) throw error
                Thread.currentThread().interrupt()
                return finish(if (remainingMs() <= 0) PlanOutcome.TIMEOUT else PlanOutcome.STOPPED, number, reason = null)
            } catch (error: Exception) {
                if (legacy) throw error
                return finish(PlanOutcome.STOPPED, number, reason = failureMessage(error))
            }
        }
        if (!legacy && frame?.let { !it.complete || it.formatted.hidden != 0 } == true) {
            val reason = "返回页面仍不完整，尚不能确认计划完成；请根据当前屏幕继续观察。" // l10n:keep
            val last = results.lastOrNull { !it.skipped }
            val earlierWrite = lastWriteReceipt.takeIf { last?.action == "read" || last?.action == "wait" }
            return finish(PlanOutcome.STOPPED, currentStep,
                reason = joinReceipts(listOfNotNull(earlierWrite, message?.takeUnless { it == last?.output }, reason)
                    .filter { it.isNotEmpty() }.distinct()))
        }
        return finish(PlanOutcome.DONE, null)
    }

    // l10n:keep agent tool result
    private fun failureMessage(error: Exception) =
        "手机操作出错：${error.javaClass.simpleName}${error.message?.let { "：$it" } ?: ""}"

    private fun addCounts(first: Long?, second: Long?): Long? =
        if (first == null || second == null) null else first + second

    private fun bindStep(step: PlanStep, onReference: (PlanSelector.Literal, RuntimeFrame) -> Unit): Bound<PlanStep> =
        bindAction(step.action, onReference).flatMap { action ->
        val expected = step.expect?.let { bindCondition(it, onReference) } ?: Bound.Value(null)
        expected.map { step.copy(action = action, expect = it) }
    }

    private fun bindAction(action: PlanAction, onReference: (PlanSelector.Literal, RuntimeFrame) -> Unit): Bound<PlanAction> = when (action) {
        is PlanAction.Tap -> bindSelector(action.on, onReference, actionScope = true).map { action.copy(on = it) }
        is PlanAction.Type -> if (action.on == null) Bound.Value(action) else bindSelector(action.on, onReference, actionScope = true).map { action.copy(on = it) }
        is PlanAction.Scroll -> if (action.on == null) Bound.Value(action) else bindSelector(action.on, onReference, actionScope = true).map { action.copy(on = it) }
        is PlanAction.Collect -> bindSelector(action.on, onReference, actionScope = true).map { action.copy(on = it) }
        is PlanAction.Wait -> bindCondition(action.until, onReference).map { action.copy(until = it) }
        else -> Bound.Value(action)
    }

    private fun bindSelector(selector: PlanSelector, onReference: (PlanSelector.Literal, RuntimeFrame) -> Unit,
                             actionScope: Boolean = false): Bound<PlanSelector.Literal> {
        fun referenceId(value: PlanSelector): PlanSelector.Id? = when (value) {
            is PlanSelector.Id -> value
            is PlanSelector.Literal -> value.within?.let(::referenceId)
        }
        val id = referenceId(selector) ?: return Bound.Value(selector as PlanSelector.Literal)
        val reference = (if (actionScope && selector is PlanSelector.Literal) host.latestReference(id.screen)
            else host.reference(id.screen)) ?: return Bound.Failed(PlanOutcome.NOT_FOUND)
        val complete = reference.complete && reference.targetComplete && reference.formatted.hidden == 0
        if (!complete) {
            // Only the source id must be eligible; an outer literal may appear in a later frame.
            if (PhoneSelector.resolve(id, reference.formatted, reference.snapshot.id,
                    complete = false) is SelectorResolution.Ambiguous)
                return Bound.Failed(PlanOutcome.AMBIGUOUS)
        }
        val literal = PhoneSelector.bind(selector, reference.snapshot.id, reference.formatted)
            ?: return Bound.Failed(PlanOutcome.NOT_FOUND, target = actionScope && complete && id.id > reference.lastReturnedElementId && reference.formatted.element(id.id) == null)
        onReference(literal, reference)
        return Bound.Value(literal)
    }

    private fun bindCondition(condition: PlanCondition, onReference: (PlanSelector.Literal, RuntimeFrame) -> Unit): Bound<PlanCondition> = when (condition) {
        is PlanCondition.Exists -> bindSelector(condition.selector, onReference).map { condition.copy(selector = it) }
        is PlanCondition.Gone -> bindSelector(condition.selector, onReference).map { condition.copy(selector = it) }
        is PlanCondition.TextEquals -> bindSelector(condition.selector, onReference).map { condition.copy(selector = it) }
        is PlanCondition.AnyOf -> bindConditions(condition.conditions, onReference).map { condition.copy(conditions = it) }
        is PlanCondition.AllOf -> bindConditions(condition.conditions, onReference).map { condition.copy(conditions = it) }
        else -> Bound.Value(condition)
    }

    private fun bindConditions(conditions: List<PlanCondition>, onReference: (PlanSelector.Literal, RuntimeFrame) -> Unit): Bound<List<PlanCondition>> {
        val result = mutableListOf<PlanCondition>()
        for (condition in conditions) when (val bound = bindCondition(condition, onReference)) {
            is Bound.Value -> result += bound.value
            is Bound.Failed -> return bound
        }
        return Bound.Value(result)
    }

    private fun selector(action: PlanAction): PlanSelector? = when (action) {
        is PlanAction.Tap -> action.on
        is PlanAction.Type -> action.on
        is PlanAction.Scroll -> action.on
        is PlanAction.Collect -> action.on
        else -> null
    }

    private fun PlanCondition.needsBaseline(): Boolean = when (this) {
        PlanCondition.Changed -> true
        is PlanCondition.AnyOf -> conditions.any { it.needsBaseline() }
        is PlanCondition.AllOf -> conditions.any { it.needsBaseline() }
        else -> false
    }

    private fun PlanCondition.absenceSelectors(includeOpposites: Boolean): List<PlanSelector> = when (this) {
        is PlanCondition.Gone -> listOf(selector)
        is PlanCondition.Exists -> if (includeOpposites) listOf(selector) else emptyList()
        is PlanCondition.TextEquals -> if (includeOpposites) listOf(selector) else emptyList()
        is PlanCondition.AnyOf -> conditions.flatMap { it.absenceSelectors(includeOpposites) }
        is PlanCondition.AllOf -> conditions.flatMap { it.absenceSelectors(includeOpposites) }
        else -> emptyList()
    }

    private data class NativeBinding(val frame: RuntimeFrame, val target: ScreenElement,
                                     val reference: io.github.ccch1mneyyy.dsh_app.phone.NativeReference)
    private data class Prepared(val bound: Bound<PlanStep>, val bindMs: Long, val native: NativeBinding? = null)
    private sealed interface Bound<out T> {
        data class Value<T>(val value: T) : Bound<T>
        data class Failed(val outcome: PlanOutcome, val candidates: List<PlanCandidate> = emptyList(),
                          val target: Boolean = false, val message: String? = null) : Bound<Nothing>
    }
    private inline fun <T, R> Bound<T>.map(transform: (T) -> R): Bound<R> = when (this) {
        is Bound.Value -> Bound.Value(transform(value))
        is Bound.Failed -> this
    }
    private inline fun <T, R> Bound<T>.flatMap(transform: (T) -> Bound<R>): Bound<R> = when (this) {
        is Bound.Value -> transform(value)
        is Bound.Failed -> this
    }
}
