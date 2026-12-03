package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillPostconditions
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillSelectorProjection
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources

/** Sequential execution only; physical actions and their authorization stay in the host. */
internal class PhoneInterpreter(
    private val host: RuntimeHost,
    private val progress: (RuntimeProgress) -> Unit = {},
) {
    fun run(plan: PhonePlan, remainingMs: () -> Long, legacy: Boolean = false): PhonePlanResult {
        var frame: RuntimeFrame? = null
        var frameCurrent = false
        var currentStep = 1
        val results = mutableListOf<PlanStepResult>()
        var message: String? = null
        fun checkpoint() = progress(RuntimeProgress(currentStep, frame?.snapshot?.text, results.toList()))
        fun finish(outcome: PlanOutcome, at: Int?, candidates: List<PlanCandidate> = emptyList(),
                   reason: String? = message): PhonePlanResult {
            checkpoint()
            return PhonePlanResult(outcome, at, candidates, frame?.snapshot?.text, results.toList(), reason)
        }
        fun check() = host.check() ?: if (remainingMs() <= 0) RuntimeStop(PlanOutcome.TIMEOUT) else null

        checkpoint()
        // Bind before dispatch changes the latest screen. Failed bindings stop only at their own step.
        val prepared = try {
            plan.steps.map { step ->
                val start = host.nowMs()
                Prepared(if (legacy) Bound.Value(step) else bindStep(step), host.nowMs() - start)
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
                    .flatMap { it.goneSelectors() } + listOfNotNull((bound.value.expect as? PlanCondition.Exists)?.selector)
                is Bound.Failed -> emptyList()
            }
        }.distinct()
        // Remember only selectors this invocation may test, not old screens or action targets.
        // Native-only samples cannot prove absence after an earlier OCR observation.
        val knownOcrSelectors = mutableSetOf<PlanSelector>()
        fun rememberOcr(current: RuntimeFrame?) {
            if (current != null) for (selector in observedSelectors) {
                if (selector !in knownOcrSelectors && RuntimeConditions.usesOcr(selector, current)) knownOcrSelectors += selector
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
                        localActions = dispatch?.localActions.orEmpty(), targetRecordable = targetRecordable)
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
                            rememberOcr(read.frame)
                            if (read.outcome != PlanOutcome.DONE) {
                                record(item.bindMs + host.nowMs() - started)
                                return finish(read.outcome, number, read.candidates, read.message)
                            }
                        }
                        record(item.bindMs + host.nowMs() - started, skipped = skip)
                        if (skip) continue
                        return finish(bound.outcome, number, bound.candidates)
                    }
                }
                var action = step.action
                val condition = when (action) {
                    is PlanAction.Wait -> if (step.expect == null) action.until else PlanCondition.AllOf(listOf(action.until, step.expect))
                    else -> step.expect
                }
                val selector = selector(action)
                val previousFrame = frame
                val needsFrame = selector != null || action is PlanAction.Type || action is PlanAction.Scroll ||
                    action is PlanAction.Wait || action is PlanAction.Read || condition?.needsBaseline() == true
                if (!legacy && (action is PlanAction.Wait || action is PlanAction.Read || !frameCurrent && needsFrame)) {
                    val read = host.observe()
                    resolveNodes = addCounts(resolveNodes, read.treeNodeVisits)
                    resolveEvents = addCounts(resolveEvents, read.waitEventCount)
                    frame = read.frame ?: frame
                    frameCurrent = read.frame != null
                    rememberOcr(read.frame)
                    if (read.outcome != PlanOutcome.DONE) {
                        record(item.bindMs + host.nowMs() - started)
                        return finish(read.outcome, number, read.candidates, read.message)
                    }
                    if (!frameCurrent) {
                        record(item.bindMs + host.nowMs() - started)
                        return finish(PlanOutcome.STOPPED, number)
                    }
                }
                var target: ScreenElement? = null
                if (!legacy && selector != null) {
                    when (val found = PhoneSelector.resolve(selector, frame!!.formatted,
                        complete = frame!!.complete && frame!!.formatted.hidden == 0)) {
                        is SelectorResolution.Found -> {
                            target = found.element
                            resolved = found.resolved.takeIf { found.recordable }
                            targetRecordable = found.recordable
                        }
                        SelectorResolution.NotFound -> {
                            record(item.bindMs + host.nowMs() - started, skipped = step.optional)
                            if (step.optional) continue
                            return finish(PlanOutcome.NOT_FOUND, number)
                        }
                        is SelectorResolution.Ambiguous -> {
                            record(item.bindMs + host.nowMs() - started)
                            return finish(PlanOutcome.AMBIGUOUS, number, found.candidates,
                                if (!frame!!.complete || frame!!.formatted.hidden != 0)
                                    "页面观测不完整，不能按序号或多个匹配定位；没有执行这一步。" else null) // l10n:keep
                        }
                    }
                }
                if (!legacy && action is PlanAction.Type && selector == null) {
                    val current = frame!!
                    val focused = current.formatted.elements.filter { it.kind == ElementKind.INPUT && it.focused }
                    when (focused.size) {
                        0 -> {
                            record(item.bindMs + host.nowMs() - started, skipped = step.optional)
                            if (step.optional) continue
                            return finish(PlanOutcome.NOT_FOUND, number)
                        }
                        1 -> {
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
                                focused.map { PlanCandidate(it.id, it.label, "input", "window=w${it.windowId}") })
                        }
                    }
                }
                val needsDispatchBaseline = condition?.needsBaseline() == true && action !is PlanAction.Read && action !is PlanAction.Wait
                val dispatchFrame = frame.takeIf { frameCurrent }
                val selectorFrames = listOfNotNull(previousFrame, dispatchFrame)
                var before = dispatchFrame.takeUnless { needsDispatchBaseline }
                val dispatchExpectation = when (val expected = step.expect) {
                    is PlanCondition.Exists -> expected.takeIf {
                        action is PlanAction.Tap || action is PlanAction.Scroll || action is PlanAction.Type && !action.submit
                    }
                    is PlanCondition.Gone -> expected.takeIf { action is PlanAction.Tap }
                    else -> null
                }
                var expectMetAtDispatch: Boolean? = null
                var observedBefore: RuntimeFrame? = null
                val projectedTarget = resolved?.takeIf {
                    (action is PlanAction.Tap || action is PlanAction.Type) && PhoneSkillSelectorProjection.mayBeClipped(it)
                }
                var projectionConflicts = emptyList<Int>()
                var clippedSources = emptyList<PhoneSkillClippedSources.Fact>()
                var inputLabelFrame: RuntimeFrame? = null
                val wait = RuntimeWait(remainingMs, step.timeoutMs,
                    condition?.let { expected -> { current: RuntimeFrame ->
                        rememberOcr(current)
                        RuntimeConditions.check(expected, current, before, selectorFrames, knownOcrSelectors)
                    } },
                    onBeforeDispatch = if (needsDispatchBaseline) { fresh ->
                        before = fresh; rememberOcr(fresh)
                        observedBefore = fresh
                    } else null,
                    onDispatchObservation = if (!legacy || dispatchExpectation != null || projectedTarget != null) { fresh ->
                        if (fresh != null) observedBefore = fresh
                        if (action is PlanAction.Type) inputLabelFrame = fresh
                        if (dispatchExpectation != null || projectedTarget != null) rememberOcr(fresh)
                        if (projectedTarget != null && target != null)
                            projectionConflicts = PhoneSkillSelectorProjection.observe(projectedTarget, target, fresh)
                        if (projectedTarget != null && target != null)
                            clippedSources = PhoneSkillClippedSources.observe(projectedTarget, target, fresh)
                        expectMetAtDispatch = dispatchExpectation?.let { expected -> fresh?.let { current ->
                            val opposite = when (expected) {
                                is PlanCondition.Exists -> PlanCondition.Gone(expected.selector)
                                is PlanCondition.Gone -> PlanCondition.Exists(expected.selector)
                                else -> null
                            }
                            when {
                                RuntimeConditions.check(expected, current, before, selectorFrames, knownOcrSelectors) == ConditionCheck.Met -> true
                                opposite != null && RuntimeConditions.check(opposite, current, before,
                                    selectorFrames, knownOcrSelectors) == ConditionCheck.Met -> false
                                else -> null
                            }
                        } }
                    } else null,
                    onExistingDispatchCapture = if (!legacy) { fresh ->
                        observedBefore = fresh
                        if (action is PlanAction.Type) inputLabelFrame = fresh
                    } else null)
                val resolveMs = item.bindMs + host.nowMs() - started
                check()?.let {
                    record(resolveMs)
                    return finish(it.outcome, number, reason = it.message)
                }
                val dispatchedAt = host.nowMs()
                results += PlanStepResult(number, original.action.name, resolved,
                    if (original.action is PlanAction.Type) "text_$number" else null,
                    resolveMs, actMs = null, waitMs = null, completed = false, targetRecordable = targetRecordable)
                checkpoint()
                // This step's fresh public capture may already contain the requested OCR fact.
                // Private native polling cannot reproduce those visual elements; do not discard
                // a positive or ambiguous observation before starting that narrower wait.
                val publicOcrCheck = if ((action is PlanAction.Read || action is PlanAction.Wait) &&
                    dispatchFrame?.formatted?.elements?.any { it.coordinate != null } == true)
                    wait.condition?.invoke(dispatchFrame) else null
                val dispatch = when (publicOcrCheck) {
                    ConditionCheck.Met -> RuntimeDispatch(frame = dispatchFrame, waitedFor = WaitedFor.EXPECT,
                        waitEventCount = 0, treeNodeVisits = 0)
                    is ConditionCheck.Ambiguous -> RuntimeDispatch(outcome = PlanOutcome.AMBIGUOUS,
                        frame = dispatchFrame, waitedFor = WaitedFor.EXPECT, candidates = publicOcrCheck.candidates,
                        waitEventCount = 0, treeNodeVisits = 0)
                    else -> when (action) {
                        PlanAction.Read -> if (condition == null) RuntimeDispatch(frame = frame, waitEventCount = 0, treeNodeVisits = 0) else host.await(frame!!, wait)
                        is PlanAction.Wait -> host.await(frame!!, wait)
                        else -> host.dispatch(action, dispatchFrame, target, wait)
                    }
                }
                frame = dispatch.frame ?: frame
                frameCurrent = dispatch.frame != null
                rememberOcr(dispatch.frame)
                message = dispatch.message
                record(resolveMs, dispatch, host.nowMs() - dispatchedAt)
                if (dispatch.outcome != PlanOutcome.DONE) return finish(dispatch.outcome, number, dispatch.candidates)
                check()?.let { return finish(it.outcome, number, reason = it.message) }
                if (dispatch.waitedFor == WaitedFor.TIMEOUT && condition != null) {
                    return finish(PlanOutcome.EXPECT_FAILED, number)
                }
                if (condition != null) {
                    when (val verified = frame.takeIf { frameCurrent }?.let {
                        RuntimeConditions.check(condition, it, before, selectorFrames, knownOcrSelectors)
                    } ?: ConditionCheck.Pending) {
                        ConditionCheck.Met -> Unit
                        ConditionCheck.Pending -> return finish(PlanOutcome.EXPECT_FAILED, number)
                        is ConditionCheck.Ambiguous -> return finish(PlanOutcome.AMBIGUOUS, number, verified.candidates)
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
                        RuntimeConditions.check(it, frame!!, before, selectorFrames, publicOcr) == ConditionCheck.Met
                    }
                }
                val inputLabelSources = if (!legacy && action is PlanAction.Type && clippedSources.isEmpty() &&
                    resolved != null && target != null) PhoneSkillClippedSources.observeInputLabel(resolved, target,
                        inputLabelFrame, dispatch.inputLabel) else emptyList()
                val afterFrame = frame.takeIf { frameCurrent }
                val postconditions = if (legacy) emptyList() else PhoneSkillPostconditions.observe(action, resolved,
                    (prepared.getOrNull(index + 1)?.bound as? Bound.Value<PlanStep>)?.value?.action?.let(::selector),
                    observedBefore, afterFrame)
                results[results.lastIndex] = results.last().copy(
                    packageAfter = afterFrame?.snapshot?.packageName,
                    satisfiedExpect = publishedCondition(step.expect),
                    satisfiedUntil = publishedCondition((action as? PlanAction.Wait)?.until),
                    expectMetAtDispatch = expectMetAtDispatch, repairRegionAtDispatch = dispatch.repairRegionAtDispatch,
                    projectionConflicts = projectionConflicts, clippedSources = clippedSources,
                    inputLabelSources = inputLabelSources,
                    observedPostconditions = postconditions,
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
            return finish(PlanOutcome.STOPPED, currentStep,
                reason = "返回页面仍不完整，尚不能确认计划完成；请根据当前屏幕继续观察。") // l10n:keep
        }
        return finish(PlanOutcome.DONE, null)
    }

    // l10n:keep agent tool result
    private fun failureMessage(error: Exception) =
        "手机操作出错：${error.javaClass.simpleName}${error.message?.let { "：$it" } ?: ""}"

    private fun addCounts(first: Long?, second: Long?): Long? =
        if (first == null || second == null) null else first + second

    private fun bindStep(step: PlanStep): Bound<PlanStep> = bindAction(step.action).flatMap { action ->
        val expected = step.expect?.let(::bindCondition) ?: Bound.Value(null)
        expected.map { step.copy(action = action, expect = it) }
    }

    private fun bindAction(action: PlanAction): Bound<PlanAction> = when (action) {
        is PlanAction.Tap -> bindSelector(action.on).target().map { action.copy(on = it) }
        is PlanAction.Type -> if (action.on == null) Bound.Value(action) else bindSelector(action.on).target().map { action.copy(on = it) }
        is PlanAction.Scroll -> if (action.on == null) Bound.Value(action) else bindSelector(action.on).target().map { action.copy(on = it) }
        is PlanAction.Collect -> bindSelector(action.on).target().map { action.copy(on = it) }
        is PlanAction.Wait -> bindCondition(action.until).map { action.copy(until = it) }
        else -> Bound.Value(action)
    }

    private fun bindSelector(selector: PlanSelector): Bound<PlanSelector.Literal> {
        fun referenceId(value: PlanSelector): String? = when (value) {
            is PlanSelector.Id -> value.screen
            is PlanSelector.Literal -> value.within?.let(::referenceId)
        }
        val id = referenceId(selector) ?: return Bound.Value(selector as PlanSelector.Literal)
        val reference = host.reference(id) ?: return Bound.Failed(PlanOutcome.NOT_FOUND)
        val literal = PhoneSelector.bind(selector, reference.snapshot.id, reference.formatted)
            ?: return Bound.Failed(PlanOutcome.NOT_FOUND)
        return Bound.Value(literal)
    }

    private fun bindCondition(condition: PlanCondition): Bound<PlanCondition> = when (condition) {
        is PlanCondition.Exists -> bindSelector(condition.selector).map { condition.copy(selector = it) }
        is PlanCondition.Gone -> bindSelector(condition.selector).map { condition.copy(selector = it) }
        is PlanCondition.TextEquals -> bindSelector(condition.selector).map { condition.copy(selector = it) }
        is PlanCondition.AnyOf -> bindConditions(condition.conditions).map { condition.copy(conditions = it) }
        is PlanCondition.AllOf -> bindConditions(condition.conditions).map { condition.copy(conditions = it) }
        else -> Bound.Value(condition)
    }

    private fun bindConditions(conditions: List<PlanCondition>): Bound<List<PlanCondition>> {
        val result = mutableListOf<PlanCondition>()
        for (condition in conditions) when (val bound = bindCondition(condition)) {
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

    private fun PlanCondition.goneSelectors(): List<PlanSelector> = when (this) {
        is PlanCondition.Gone -> listOf(selector)
        is PlanCondition.AnyOf -> conditions.flatMap { it.goneSelectors() }
        is PlanCondition.AllOf -> conditions.flatMap { it.goneSelectors() }
        else -> emptyList()
    }

    private data class Prepared(val bound: Bound<PlanStep>, val bindMs: Long)
    private sealed interface Bound<out T> {
        data class Value<T>(val value: T) : Bound<T>
        data class Failed(val outcome: PlanOutcome, val candidates: List<PlanCandidate> = emptyList(),
                          val target: Boolean = false) : Bound<Nothing>
    }
    private inline fun <T, R> Bound<T>.map(transform: (T) -> R): Bound<R> = when (this) {
        is Bound.Value -> Bound.Value(transform(value))
        is Bound.Failed -> this
    }
    private inline fun <T, R> Bound<T>.flatMap(transform: (T) -> Bound<R>): Bound<R> = when (this) {
        is Bound.Value -> transform(value)
        is Bound.Failed -> this
    }
    private fun <T> Bound<T>.target(): Bound<T> = when (this) {
        is Bound.Value -> this
        is Bound.Failed -> copy(target = true)
    }
}
