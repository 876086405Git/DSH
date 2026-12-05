package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.NativeReference
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneScreen
import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.TargetInfo
import io.github.ccch1mneyyy.dsh_app.phone.a11y.DispatchTargetMatch
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenInput
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiNode
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiWindow
import io.github.ccch1mneyyy.dsh_app.phone.a11y.WindowKind
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundRuntime
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundDispatchObservation
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundDispatchTarget
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundTargetMatch
import io.github.ccch1mneyyy.dsh_app.phone.background.Proto
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundTree
import io.github.ccch1mneyyy.dsh_app.phone.background.Element
import io.github.ccch1mneyyy.dsh_app.phone.background.ElementBounds
import io.github.ccch1mneyyy.dsh_app.phone.background.Region
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillPostconditions
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillScriptCompiler
import io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneTaskTrace
import org.junit.Assert.*
import org.junit.Test

class PhoneInterpreterTest {
    private val bounds = Box(0, 0, 400, 800)
    private fun button(text: String, y: Int = 20) = UiNode(text = text, clickable = true,
        bounds = Box(20, y, 380, y + 50))
    private fun frame(id: String = "s1", pkg: String = "example.app", complete: Boolean = true,
                      nodes: List<UiNode> = listOf(button("next"))): RuntimeFrame {
        val windows = listOf(UiWindow(1, WindowKind.APP, pkg, null, bounds,
            UiNode(bounds = bounds, children = nodes)))
        val formatted = ScreenFormat.format(ScreenInput(id, "Example", pkg, 400, 800, false, windows))
        return RuntimeFrame(ScreenSnapshot(id, formatted.text, "Example", pkg), formatted,
            ScreenFormat.observationKeys(windows), complete)
    }
    private fun tap(text: String = "next", expect: PlanCondition? = null, optional: Boolean = false) =
        PlanStep(PlanAction.Tap(PlanSelector.Literal(text = text)), expect, optional)

    private class Host(var current: RuntimeFrame) : RuntimeHost {
        var now = 0L
        var interruptCheckAt: Int? = null
        var dispatchFrameNullAt: Int? = null
        var interruptObserveAt: Int? = null
        var interruptDispatchAt: Int? = null
        var interruptAwaitAt: Int? = null
        var interruptReference = false
        var nativeReferenceAvailable = true
        var platformFailureAt: Int? = null
        var interruptDelay = 0L
        var awaits = 0
        var observes = 0
        var checks = 0
        var haltAtCheck: Int? = null
        var observeFailure: RuntimeStop? = null
        var dispatchFailure: RuntimeStop? = null
        var dispatchMessage: String? = null
        var collectionMessage: String? = null
        var dispatchObservation: (() -> RuntimeFrame?)? = null
        var collection: String? = null
        var observeTreeNodes: Long? = null
        var observeWaitEvents: Long? = 0
        var dispatchTreeNodes: Long? = null
        var waitEvents: Long? = null
        var unsettledActions = emptySet<Int>()
        val actions = mutableListOf<PlanAction>()
        val targets = mutableListOf<Int?>()
        val dispatchSelectors = mutableListOf<PlanSelector.Literal?>()
        val references = mutableMapOf(current.snapshot.id to current)
        val nextFrames = ArrayDeque<RuntimeFrame>()
        val referenceActionCounts = mutableListOf<Int>()
        override fun nowMs() = now
        override fun check(): RuntimeStop? {
            checks++
            if (checks == interruptCheckAt) interrupt()
            return if (checks == haltAtCheck) RuntimeStop(PlanOutcome.STOPPED, "paused") else null
        }
        override fun observe(): RuntimeDispatch {
            observes++
            now += 2
            if (observes == interruptObserveAt) interrupt()
            return observeFailure?.let { RuntimeDispatch(it.outcome, message = it.message) }
                ?: RuntimeDispatch(frame = current, waitEventCount = observeWaitEvents, treeNodeVisits = observeTreeNodes)
        }
        override fun reference(screenId: String): RuntimeFrame? {
            if (interruptReference) interrupt()
            referenceActionCounts += actions.size
            return references[screenId]
        }
        private class Native(val frame: RuntimeFrame) : NativeReference {
            override val screenId get() = frame.snapshot.id
        }
        override fun nativeReference(screenId: String): NativeReference? =
            references[screenId]?.takeIf { nativeReferenceAvailable }?.let(::Native)
        private fun identity(element: ScreenElement) = element.dispatchIdentity ?: DispatchTargetMatch.Identity(
            element.windowId, element.kind, element.role, element.viewId, element.selectorName ?: element.label, null)
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
            var actual = target
            val reference = wait.nativeReference as? Native
            if (reference != null && target != null) {
                // These fixtures supply their whole native candidate list. The driver owns G1 selection.
                val expected = identity(target)
                val matched = DispatchTargetMatch.resolve(expected, target.bounds, current.formatted.elements,
                    reference.frame.formatted.elements.count { identity(it) == expected },
                    reference.frame.complete && reference.frame.targetComplete,
                    current.complete && current.targetComplete, ::identity, { it.bounds },
                    { it.fingerprint == target.fingerprint })
                actual = when (matched) {
                    is DispatchTargetMatch.Result.Found -> matched.target
                    is DispatchTargetMatch.Result.Ambiguous -> return RuntimeDispatch(PlanOutcome.AMBIGUOUS, current)
                    DispatchTargetMatch.Result.Missing -> {
                        wait.onNativeTargetMissing?.invoke()
                        return RuntimeDispatch(PlanOutcome.NOT_FOUND, current)
                    }
                    else -> return RuntimeDispatch(PlanOutcome.NOT_FOUND, current)
                }
                val canonical = if (current.complete && current.targetComplete && current.formatted.hidden == 0)
                    PhoneSelector.resolve(PlanSelector.Id(current.snapshot.id, actual.id),
                        current.formatted, current.snapshot.id) as? SelectorResolution.Found else null
                wait.onDispatchTargetObserved?.invoke(TargetInfo(frame!!.snapshot.id, actual.id, actual.role,
                    actual.label, actual.packageName, null, actual.password, actual.secret, actual.editable,
                    selectorResolved = canonical?.resolved, selectorResolvedRecordable = canonical?.recordable,
                    selectorReadPackages = setOfNotNull(current.snapshot.packageName)))
            }
            actions += action
            targets += actual?.id
            dispatchSelectors += wait.dispatchSelector
            now += 3
            if (actions.size == interruptDispatchAt) interrupt()
            if (actions.size == platformFailureAt) throw IllegalStateException("disconnected")
            dispatchObservation?.let { wait.onDispatchObservation?.invoke(it()) }
            dispatchFailure?.let { return RuntimeDispatch(it.outcome, current, it.message) }
            wait.onBeforeDispatch?.invoke(current)
            if (nextFrames.isNotEmpty()) current = nextFrames.removeFirst()
            // Driver snapshots may replace the reference cache; plans already bound their ids.
            references.clear()
            references[current.snapshot.id] = current
            return await(current, wait).copy(message = if (action is PlanAction.Collect) collectionMessage ?: dispatchMessage else dispatchMessage,
                output = collection.takeIf { action is PlanAction.Collect },
                frame = current.takeUnless { actions.size == dispatchFrameNullAt })
        }
        private fun interrupt(): Nothing {
            now += interruptDelay
            throw InterruptedException()
        }
        override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
            awaits++
            if (awaits == interruptAwaitAt) interrupt()
            val check = wait.condition?.invoke(current)
            val unsettled = check == null && actions.size in unsettledActions
            val delay = if (check == ConditionCheck.Pending || unsettled) wait.timeoutMs ?: 20 else 5L
            val waited = minOf(delay, wait.remainingMs())
            now += waited
            return RuntimeDispatch(frame = current, waitMs = waited,
                waitedFor = if (check == ConditionCheck.Pending || unsettled) WaitedFor.TIMEOUT
                    else if (check != null) WaitedFor.EXPECT else WaitedFor.STABLE,
                waitEventCount = waitEvents, treeNodeVisits = dispatchTreeNodes)
        }
    }
    private fun execute(host: Host, vararg steps: PlanStep, budget: Long = 1_000, legacy: Boolean = false) =
        PhoneInterpreter(host).run(PhonePlan(steps.toList()), { budget - host.now }, legacy)
    @Test fun parserWarningsSurviveSuccessfulAndEarlyTerminalResultsWithoutChangingExecution() {
        val plan = PhonePlanParser.parse("""{"steps":[{"do":"tap","on":{"text":"next"},"extra":true}]}""")
        for (outcome in listOf(PlanOutcome.DONE, PlanOutcome.STOPPED, PlanOutcome.TIMEOUT)) {
            val host = Host(frame()).apply { if (outcome == PlanOutcome.STOPPED) haltAtCheck = 1 }
            val result = PhoneInterpreter(host).run(plan, { if (outcome == PlanOutcome.TIMEOUT) 0 else 1_000 - host.now })
            assertEquals(outcome, result.outcome)
            assertEquals(plan.warnings, result.warnings)
            assertEquals(plan.warnings, result.toJson()["warnings"])
            assertEquals(if (outcome == PlanOutcome.DONE) 1 else 0, host.actions.size)
            assertEquals(if (outcome == PlanOutcome.DONE) 1 else 0, host.observes)
            if (outcome == PlanOutcome.STOPPED) assertEquals("paused", result.message)
            assertTrue(result.steps.all { it.completed })
        }
        assertFalse(PhonePlanResult(PlanOutcome.DONE).toJson().containsKey("warnings"))
    }

    @Test fun aMissingPostreadRetainsTheEarlierFramesCompletionLimit() {
        for (coverage in listOf("complete", "partial", "hidden")) {
            val before = frame(complete = coverage != "partial").let { base ->
                if (coverage != "hidden") base else base.copy(formatted = base.formatted.let {
                    FormattedScreen(it.text, it.elements, it.textNodes, it.poorTree, it.keys, hidden = 1)
                })
            }
            val host = Host(before).apply {
                dispatchFrameNullAt = 1
                dispatchMessage = "key accepted without a postread"
            }
            val result = execute(host, PlanStep(PlanAction.Read), PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)))
            val complete = coverage == "complete"
            assertEquals(coverage, if (complete) PlanOutcome.DONE else PlanOutcome.STOPPED, result.outcome)
            assertEquals(if (complete) null else 2, result.stoppedAt)
            assertEquals(before.snapshot.text, result.screen)
            assertTrue(result.steps.all { it.completed })
            assertEquals(1, host.actions.size)
            assertEquals(1, host.observes)
            assertEquals(1, host.awaits)
            assertTrue(checkNotNull(result.message).contains("key accepted without a postread"))
            assertEquals(10L, host.now)
            if (!complete) assertTrue(checkNotNull(result.message).contains("尚不能确认计划完成"))
        }
    }

    @Test fun aMissingPostreadWithoutAnEarlierFrameKeepsItsActionReceipt() {
        val host = Host(frame(complete = false)).apply { dispatchFrameNullAt = 1 }
        val result = execute(host, PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertTrue(result.steps.single().completed)
        assertNull(result.screen)
        assertEquals(1, host.actions.size)
        assertEquals(0, host.observes)
    }

    @Test fun numberedBackgroundRowsKeepTheirWireIdentityAfterReordering() =
        reorderedBackgroundNumber(shortWireEqualsDisplay = false)

    @Test fun aBackgroundWireNameEqualToAnotherDisplayNameStillBindsByIdentity() =
        reorderedBackgroundNumber(shortWireEqualsDisplay = true)

    private fun reorderedBackgroundNumber(shortWireEqualsDisplay: Boolean) {
        val raw = "x".repeat(47) + "1234567890123"
        val first = if (shortWireEqualsDisplay) BackgroundTree.cap(
            BackgroundTree.label(raw, "", filled = false, password = false, secret = false)) else raw
        val second = if (shortWireEqualsDisplay) raw else "x".repeat(47) + "1234567890124"
        val before = backgroundFrame("b1", listOf(first, second))
        val after = backgroundFrame("b2", listOf(second, first), rowOffset = 240)
        val wanted = before.formatted.element(2)!!.fullText
        assertNotEquals(wanted, before.formatted.element(3)!!.fullText)
        assertEquals(before.formatted.element(2)!!.label, before.formatted.element(3)!!.label)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = before.formatted.element(2)!!.label),
            before.formatted) is SelectorResolution.Ambiguous)
        val host = Host(before).apply { nextFrames += after }
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "Sort"))),
            PlanStep(PlanAction.Tap(PlanSelector.Id("b1", 2)))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        val selected = after.formatted.element(checkNotNull(host.targets.last()))!!
        val diagnostic = "outcome=${result.outcome}, targets=${host.targets}, wanted=$wanted, selected=${selected.fullText}, " +
            "resolved=${result.steps.last().resolved}"
        assertEquals(diagnostic, PlanOutcome.DONE, result.outcome)
        assertEquals(diagnostic, 2, host.actions.size)
        assertEquals(diagnostic, 1, host.observes)
        assertEquals(diagnostic, listOf(0), host.referenceActionCounts)
        assertEquals(diagnostic, wanted, selected.fullText)
        assertEquals(diagnostic, 3, selected.id)
        result.steps.last().resolved?.let { recorded ->
            val serialized = recorded.toJson()
            assertEquals(wanted, serialized["text"])
            assertTrue(serialized.keys.all { it in setOf("text", "desc", "view_id", "role", "in", "index") })
            val roundTrip = PhoneSelector.resolve(parsedLiteral(recorded), before.formatted)
            assertEquals(2, (roundTrip as SelectorResolution.Found).element.id)
        }
        assertBackgroundReplay(plan, result, before, after, wanted, allowMissingResolution = shortWireEqualsDisplay)
    }


    @Test fun equalWireAndPublicOrdinalsCannotHideAnAliasInARecordedTarget() {
        val raw = "x".repeat(47) + "1234567890123"
        val short = BackgroundTree.cap(BackgroundTree.label(raw, "", filled = false, password = false, secret = false))
        val before = backgroundFrame("b1", listOf(short, raw, short))
        val after = backgroundFrame("b2", listOf(raw, short, short))
        val host = Host(before)
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(PlanSelector.Id("b1", 2)))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(2), host.targets)
        assertEquals(1, host.observes)
        assertEquals(short, before.formatted.element(2)!!.fullText)
        assertEquals(before.formatted.element(2)!!.label, before.formatted.element(3)!!.label)
        assertBackgroundReplay(plan, result, after, null, short, allowMissingResolution = true)
    }

    @Test fun ordinaryBackgroundOrdinalsRemainAvailableToTheRealCompiler() {
        val before = backgroundFrame("b1", listOf("Same", "Other", "Same"))
        val after = backgroundFrame("b2", listOf("Other", "Same", "Same"))
        val host = Host(before)
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(PlanSelector.Id("b1", 4)))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(4), host.targets)
        assertEquals(1, host.observes)
        assertBackgroundReplay(plan, result, after, null, "Same", allowMissingResolution = false)
    }

    @Test fun anAliasOutsideTheBoundScopeDoesNotDiscardARecordedTarget() {
        val raw = "x".repeat(47) + "1234567890123"
        val wire = BackgroundTree.label(raw, "", filled = false, password = false, secret = false)
        val short = BackgroundTree.cap(wire)
        fun page(id: String, reversed: Boolean): RuntimeFrame {
            val rows = listOf("Left" to short, "Right" to wire).let { if (reversed) it.reversed() else it }
            val elements = rows.flatMapIndexed { index, row ->
                val top = 80 + index * 240
                listOf(Element(index * 2 + 1, "列表", row.first, Region.MIDDLE, isScrollable = true,
                    bounds = ElementBounds(0, top, 400, top + 200), packageName = "example.app"),
                    Element(index * 2 + 2, "按钮", row.second, Region.MIDDLE, indent = 1,
                        viewId = "example.app:id/row", bounds = ElementBounds(0, top + 20, 400, top + 70),
                        packageName = "example.app"))
            } + listOf(Element(5, "文本", "Other 5", Region.MIDDLE,
                bounds = ElementBounds(0, 600, 400, 650), packageName = "example.app"),
                Element(6, "文本", "Other 6", Region.MIDDLE,
                    bounds = ElementBounds(0, 700, 400, 750), packageName = "example.app"))
            val text = BackgroundTree.render(id, "Example", true, false, elements,
                background = true, poorTree = false, overflow = 0, detailed = true, treeComplete = true)
            return BackgroundRuntime.frame(ScreenSnapshot(id, text, "Example", "example.app"), elements.map {
                BackgroundRuntime.Fact(it, clickable = it.role == "按钮", longClickable = false, focused = false)
            }, complete = true, hidden = 0, portrait = true, keyboardUp = false)
        }
        val before = page("b1", reversed = false)
        val after = page("b2", reversed = true)
        val host = Host(before)
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(PlanSelector.Id("b1", 2)))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(2), host.targets)
        assertEquals(1, host.observes)
        assertEquals(before.formatted.element(2)!!.label, before.formatted.element(4)!!.label)
        assertBackgroundReplay(plan, result, after, null, short, allowMissingResolution = false)
    }

    private fun assertBackgroundReplay(plan: PhonePlan, recorded: PhonePlanResult,
                                       initial: RuntimeFrame, afterFirstAction: RuntimeFrame?,
                                       wantedWire: String, allowMissingResolution: Boolean) {
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, recorded).record
        val script = prepared.script
        if (script == null) {
            assertTrue("unexpected missing script: " + prepared.rejection, allowMissingResolution)
            assertEquals(PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION, prepared.rejection)
            assertNull(recorded.steps.last().resolved)
            return
        }
        assertNull(prepared.rejection)
        val host = Host(initial).apply { afterFirstAction?.let { nextFrames += it } }
        val replay = PhoneInterpreter(host).run(script.bind(emptyMap()), { 1_000L - host.now })
        val diagnostic = "recorded=" + recorded.steps.last().resolved + ", replay=" + replay.outcome +
            ", targets=" + host.targets + ", wanted=" + wantedWire
        assertEquals(diagnostic, PlanOutcome.DONE, replay.outcome)
        assertEquals(diagnostic, plan.steps.size, host.actions.size)
        assertEquals(diagnostic, 1, host.observes)
        val selected = host.current.formatted.element(checkNotNull(host.targets.last()))!!
        assertEquals(diagnostic, wantedWire, selected.fullText)
    }

    @Test fun anOldBackgroundWireLiteralStillFindsTheVisibleRowAndCannotProveGone() {
        val current = backgroundFrame("b1", listOf("x".repeat(47) + "1234567890123", "Other row"))
        val wire = current.formatted.element(2)!!.fullText
        val document = Json.write(mapOf("screen" to "background", "steps" to listOf(mapOf(
            "do" to "tap", "on" to mapOf("text" to wire, "view_id" to "example.app:id/row", "role" to "button")))))
        val selector = (PhonePlanParser.parse(document).steps.single().action as PlanAction.Tap).on as PlanSelector.Literal
        val resolved = PhoneSelector.resolve(selector, current.formatted)
        val gone = RuntimeConditions.check(PlanCondition.Gone(selector), current, null)
        val diagnostic = "wire=$wire, displayed=${current.formatted.element(2)!!.label}, resolution=$resolved, gone=$gone"
        assertTrue(current.complete)
        assertEquals(wire, selector.text)
        assertNotEquals(wire, current.formatted.element(2)!!.label)
        assertTrue(diagnostic, resolved is SelectorResolution.Found)
        assertEquals(2, (resolved as SelectorResolution.Found).element.id)
        assertEquals(diagnostic, ConditionCheck.Pending, gone)
    }

    @Test fun collidingBackgroundDisplayNamesKeepAmbiguityAndAllLiteralFilters() {
        val current = backgroundFrame("b1", listOf("x".repeat(47) + "1234567890123", "x".repeat(47) + "1234567890124"))
        val selector = PlanSelector.Literal(text = current.formatted.element(2)!!.label,
            role = "button", viewId = "example.app:id/row", within = PlanSelector.Literal(text = "Rows"))
        val result = PhoneSelector.resolve(selector, current.formatted) as SelectorResolution.Ambiguous
        assertEquals(listOf(2, 3), result.candidates.map { it.id })
        for (wrong in listOf(selector.copy(role = "heading"), selector.copy(desc = "unknown"),
            selector.copy(viewId = "example.app:id/other"), selector.copy(within = PlanSelector.Literal(text = "Missing")))) {
            assertSame(SelectorResolution.NotFound, PhoneSelector.resolve(wrong, current.formatted))
        }
    }

    @Test fun mainScreenFullTextDoesNotBecomeAnAlternativeName() {
        val current = frame(nodes = listOf(UiNode(className = "android.widget.EditText", hint = "Search",
            text = "kept value", editable = true, bounds = Box(0, 100, 300, 150))))
        val element = current.formatted.elements.single()
        assertNotEquals(element.label, element.fullText)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = element.label), current.formatted) is SelectorResolution.Found)
        assertSame(SelectorResolution.NotFound, PhoneSelector.resolve(PlanSelector.Literal(text = element.fullText), current.formatted))
    }

    @Test fun backgroundWireOrdinalsAndSerializedDisplayOrdinalsKeepTheirOwnPredicates() {
        val raw = "x".repeat(47) + "1234567890123"
        val short = BackgroundTree.cap(BackgroundTree.label(raw, "", filled = false, password = false, secret = false))
        val before = backgroundFrame("b1", listOf(short, raw, short))
        val after = backgroundFrame("b2", listOf(short, short, raw))
        val bound = checkNotNull(PhoneSelector.bind(PlanSelector.Id("b1", 4), "b1", before.formatted))
        val roundTrip = PhoneSelector.resolve(parsedLiteral(bound), before.formatted) as SelectorResolution.Found
        assertEquals(4, roundTrip.element.id)
        val selected = PhoneSelector.resolve(bound, after.formatted) as SelectorResolution.Found
        assertEquals("bound=$bound, selected=${selected.element.fullText}", short, selected.element.fullText)
        assertEquals(3, selected.element.id)
    }

    @Test fun numberedBackgroundScopesAndSatisfiedConditionsKeepPublicLiteralEquality() {
        val current = backgroundFrame("b1", listOf("One", "Two"))
        val scoped = PhoneSelector.resolve(PlanSelector.Literal(text = "One", within = PlanSelector.Id("b1", 1)),
            current.formatted, "b1") as SelectorResolution.Found
        assertEquals(parsedLiteral(scoped.resolved), scoped.resolved)
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Wait(PlanCondition.Exists(PlanSelector.Id("b1", 2))),
            expect = PlanCondition.Exists(PlanSelector.Id("b1", 3)))), PhoneScreen.BACKGROUND)
        val host = Host(current)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(0, host.actions.size)
        assertEquals(1, host.observes)
        for (condition in listOf(result.steps.single().satisfiedExpect, result.steps.single().satisfiedUntil)) {
            val literal = (condition as PlanCondition.Exists).selector as PlanSelector.Literal
            assertEquals(parsedLiteral(literal), literal)
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(condition, current, null))
        }
    }

    @Test fun aPublishedGoneConditionMustStillHoldAfterBackgroundNameProjection() {
        val raw = "x".repeat(47) + "1234567890123"
        val short = BackgroundTree.cap(BackgroundTree.label(raw, "", filled = false, password = false, secret = false))
        val before = backgroundFrame("b1", listOf(short, raw))
        val after = backgroundFrame("b2", listOf(raw))
        val host = Host(before).apply { nextFrames += after }
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "Sort")),
            expect = PlanCondition.Gone(PlanSelector.Id("b1", 2)))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(1, host.actions.size)
        assertEquals(1, host.observes)
        val published = result.steps.single().satisfiedExpect
        val actual = published?.let { RuntimeConditions.check(it, after, before) }
        assertTrue("published=$published, actual=$actual", published == null || actual == ConditionCheck.Met)
    }

    @Test fun aPublishedUntilConditionMustStillHoldAfterBackgroundNameProjection() {
        val raw = "x".repeat(47) + "1234567890123"
        val short = BackgroundTree.cap(BackgroundTree.label(raw, "", filled = false, password = false, secret = false))
        val before = backgroundFrame("b1", listOf(raw, short))
        val after = backgroundFrame("b2", listOf(short))
        val host = Host(before).apply { nextFrames += after }
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "Sort"))),
            PlanStep(PlanAction.Wait(PlanCondition.Exists(PlanSelector.Id("b1", 3))))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(1, host.actions.size)
        assertEquals(2, host.observes)
        val published = result.steps.last().satisfiedUntil
        val actual = published?.let { RuntimeConditions.check(it, after, before) }
        assertTrue("published=$published, actual=$actual", published == null || actual == ConditionCheck.Met)
    }

    @Test fun learnedBackgroundResultsCannotFinishReplayAtAnUnchangedDisplayAlias() {
        val raw = "x".repeat(47) + "1234567890123"
        val short = BackgroundTree.cap(BackgroundTree.label(raw, "", filled = false, password = false, secret = false))
        val before = backgroundFrame("b1", listOf(raw))
        val after = backgroundFrame("b2", listOf(short))
        assertEquals(before.formatted.element(2)!!.label, after.formatted.element(2)!!.label)
        assertNotEquals(before.formatted.element(2)!!.fullText, after.formatted.element(2)!!.fullText)
        val plans = compiledBackgroundTap(before, after)
        val outcomes = plans.flatMap { plan -> listOf(before, after).map { observed ->
            val host = Host(before).apply { dispatchObservation = { before }; nextFrames += observed }
            val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
            assertEquals(1, host.actions.size)
            assertEquals(1, host.observes)
            assertEquals(1, host.awaits)
            result.outcome
        } }
        assertEquals(listOf(PlanOutcome.EXPECT_FAILED, PlanOutcome.DONE,
            PlanOutcome.EXPECT_FAILED, PlanOutcome.DONE), outcomes)
        for (plan in plans) {
            val condition = checkNotNull(plan.steps.single().expect)
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(condition, before, before))
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(condition, after, before))
        }
    }

    @Test fun aBackgroundNextTargetUsesItsPublishedAppearancePredicate() {
        val raw = "x".repeat(47) + "1234567890123"
        val short = BackgroundTree.cap(BackgroundTree.label(raw, "", filled = false, password = false, secret = false))
        val before = backgroundFrame("b1", listOf(raw))
        val after = backgroundFrame("b2", listOf(short))
        val target = PlanSelector.Literal(text = "Sort")
        val next = PlanSelector.Literal(text = short, viewId = "example.app:id/row", role = "button")
        val facts = PhoneSkillPostconditions.observe(PlanAction.Tap(target), target, next, before, after)
        val published = facts.map { if (it is PlanCondition.Exists)
            PlanCondition.Exists(parsedLiteral(it.selector as PlanSelector.Literal)) else it }
        assertTrue(published.toString(), published.all {
            RuntimeConditions.check(it, before, before) == ConditionCheck.Pending &&
                RuntimeConditions.check(it, after, before) == ConditionCheck.Met
        })
        assertTrue(PlanCondition.Changed in published)
        for (action in listOf(PlanAction.Read, PlanAction.Open(OpenTarget.App("example.app")))) {
            val current = PhoneSkillPostconditions.observe(action, null, next, before, after).first() as PlanCondition.Exists
            val publicCurrent = PlanCondition.Exists(parsedLiteral(current.selector as PlanSelector.Literal))
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(publicCurrent, before, null))
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(publicCurrent, after, before))
        }
    }

    @Test fun anOrdinaryNewBackgroundResultRemainsAConcreteReplayCondition() {
        val before = backgroundFrame("b1", listOf("Loading"))
        val after = backgroundFrame("b2", listOf("Ready"))
        for (plan in compiledBackgroundTap(before, after)) {
            val condition = checkNotNull(plan.steps.single().expect)
            assertTrue(condition.toString(), condition is PlanCondition.Exists)
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(condition, before, before))
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(condition, after, before))
        }
    }

    private fun compiledBackgroundTap(before: RuntimeFrame, after: RuntimeFrame): List<PhonePlan> {
        val host = Host(before).apply { dispatchObservation = { before }; nextFrames += after }
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "Sort")))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(1, host.actions.size)
        assertEquals(1, host.observes)
        assertEquals(1, host.awaits)
        val actual = result.steps.single()
        assertTrue(actual.targetRecordable)
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result).record
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), listOf(
            PhoneTaskTrace.Step(PhoneTaskTrace.Action.TAP, plan.screen, PhoneTaskTrace.Role.BUTTON, null,
                PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = actual.packageAfter != null)),
            ended = true, eligible = true, gap = null)
        val direct = PhoneSkillScriptCompiler.compile(trace, listOf(PhoneSkillScriptCompiler.Run(plan, result,
            mapOf(1 to PhoneSkillScriptCompiler.Observation(actual.packageAfter, actual.satisfiedExpect)))))
        assertNull(prepared.rejection)
        assertTrue(direct.toString(), direct is PhoneSkillScriptCompiler.Result.Ready)
        return listOf(checkNotNull(prepared.script), (direct as PhoneSkillScriptCompiler.Result.Ready).script)
            .map { it.bind(emptyMap()) }
    }

    private fun parsedLiteral(selector: PlanSelector.Literal): PlanSelector.Literal =
        (PhonePlanParser.parse(Json.write(mapOf("screen" to "background", "steps" to listOf(mapOf(
            "do" to "tap", "on" to selector.toJson()))))).steps.single().action as PlanAction.Tap).on as PlanSelector.Literal

    private fun backgroundFrame(id: String, rawRows: List<String>, rowOffset: Int = 0): RuntimeFrame {
        val elements = listOf(Element(1, "列表", "Rows", Region.MIDDLE, isScrollable = true,
            bounds = ElementBounds(0, 80, 400, 300), packageName = "example.app")) +
            rawRows.mapIndexed { index, raw -> Element(index + 2, "按钮",
                BackgroundTree.label(raw, "", filled = false, password = false, secret = false), Region.MIDDLE, indent = 1,
                viewId = "example.app:id/row", bounds = ElementBounds(0, 100 + rowOffset + index * 60, 400, 150 + rowOffset + index * 60),
                packageName = "example.app") } + listOf(
                Element(rawRows.size + 2, "按钮", "Sort", Region.MIDDLE, bounds = ElementBounds(0, 400, 400, 450), packageName = "example.app"),
                Element(rawRows.size + 3, "文本", "Other 5", Region.MIDDLE, bounds = ElementBounds(0, 500, 400, 550), packageName = "example.app"),
                Element(rawRows.size + 4, "文本", "Other 6", Region.MIDDLE, bounds = ElementBounds(0, 600, 400, 650), packageName = "example.app"))
        val text = BackgroundTree.render(id, "Example", true, false, elements,
            background = true, poorTree = false, overflow = 0, detailed = true, treeComplete = true)
        return BackgroundRuntime.frame(ScreenSnapshot(id, text, "Example", "example.app"), elements.map {
            BackgroundRuntime.Fact(it, clickable = it.role == "按钮", longClickable = false, focused = false)
        }, complete = true, hidden = 0, portrait = true, keyboardUp = false)
    }

    @Test fun dispatchExpectationUsesTheActionCaptureWithoutAnotherReadOrWait() {
        val expected = PlanCondition.Exists(PlanSelector.Literal(text = "marker"))
        var publicResult: Map<String, Any?>? = null
        for (alreadyThere in listOf(true, false)) {
            val actual = frame("actual", nodes = if (alreadyThere)
                listOf(button("next"), button("marker", 100)) else listOf(button("next")))
            val host = Host(frame()).apply {
                dispatchObservation = { actual }
                nextFrames += frame("after", nodes = listOf(button("next"), button("marker", 100)))
            }
            val result = execute(host, tap(expect = expected))
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(alreadyThere, result.steps.single().expectMetAtDispatch)
            assertEquals(expected, result.steps.single().satisfiedExpect)
            assertEquals(1, host.observes)
            assertEquals(1, host.actions.size)
            assertEquals(1, host.awaits)
            assertEquals(3L, result.steps.single().actMs)
            assertEquals(5L, result.steps.single().waitMs)
            publicResult?.let { assertEquals(it, result.toJson()) }
            publicResult = result.toJson()
        }
    }

    @Test fun incompleteOrMissingDispatchEvidenceIsUnknownButCapturedPresenceIsUsable() {
        val expected = PlanCondition.Exists(PlanSelector.Literal(text = "marker"))
        val old = frame(nodes = listOf(button("next"), button("marker", 100)))
        val limited = frame().let { it.copy(formatted = FormattedScreen(it.formatted.text,
            it.formatted.elements, it.formatted.textNodes, it.formatted.poorTree,
            it.formatted.keys, hidden = 1)) }
        val presentPartial = frame(complete = false, nodes = listOf(button("next"), button("marker", 100)))
        for ((observed, fact) in listOf(null to null, frame(complete = false) to null,
            limited to null, presentPartial to true)) {
            val host = Host(old).apply { dispatchObservation = { observed } }
            val result = execute(host, tap(expect = expected))
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(fact, result.steps.single().expectMetAtDispatch)
            assertEquals(1, host.observes)
            assertEquals(1, host.actions.size)
            assertEquals(1, host.awaits)
        }
    }

    @Test fun failedDispatchOrPostconditionDoesNotPublishAnEarlierPositiveCandidate() {
        val expected = PlanCondition.Exists(PlanSelector.Literal(text = "marker"))
        val actual = frame(nodes = listOf(button("next"), button("marker", 100)))
        val refused = Host(actual).apply { dispatchFailure = RuntimeStop(PlanOutcome.DENIED) }
        val missing = Host(frame())
        val noReceipt = Host(actual).apply { dispatchFrameNullAt = 1 }
        for ((host, outcome) in listOf(refused to PlanOutcome.DENIED,
            missing to PlanOutcome.EXPECT_FAILED, noReceipt to PlanOutcome.EXPECT_FAILED)) {
            host.dispatchObservation = { actual }
            val result = execute(host, tap(expect = expected))
            assertEquals(outcome, result.outcome)
            assertNull(result.steps.single().expectMetAtDispatch)
            assertNull(result.steps.single().satisfiedExpect)
        }
    }

    @Test fun failedSingletonWritesKeepOnlyAnObservedDispatchBaselineForPrivateRecovery() {
        val expected = PlanCondition.Exists(PlanSelector.Literal(text = "marker"))
        val absent = frame()
        val present = frame(nodes = listOf(button("next"), button("marker", 100)))
        for (action in listOf(tap(expect = expected), PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK), expected))) {
            for ((capture, fact) in listOf(null to null, absent to false, present to true)) {
                for (outcome in listOf(PlanOutcome.EXPECT_FAILED, PlanOutcome.TIMEOUT, PlanOutcome.DENIED)) {
                    val host = Host(absent).apply {
                        dispatchObservation = { capture }
                        if (outcome != PlanOutcome.EXPECT_FAILED) dispatchFailure = RuntimeStop(outcome)
                    }
                    val result = execute(host, action)
                    assertEquals(outcome, result.outcome)
                    assertEquals(fact.takeIf { action.action is PlanAction.Tap && outcome != PlanOutcome.DENIED },
                        result.recoveryExpectMetAtDispatch)
                    assertNull(result.steps.single().expectMetAtDispatch)
                    assertNull(result.steps.single().satisfiedExpect)
                    assertFalse(Json.write(result.toJson()).contains("recoveryExpectMetAtDispatch"))
                    assertEquals(1, host.actions.size)
                    assertEquals(if (outcome == PlanOutcome.EXPECT_FAILED) 1 else 0, host.awaits)
                }
            }
        }
    }

    @Test fun directGoneDispatchEvidenceRequiresProvenPresenceOrAbsence() {
        val expected = PlanCondition.Gone(PlanSelector.Literal(text = "Draft", index = 0))
        val present = frame(nodes = listOf(button("next"), button("Draft", 100)))
        val absent = frame()
        val hidden = absent.copy(formatted = FormattedScreen(absent.formatted.text,
            absent.formatted.elements, absent.formatted.textNodes, absent.formatted.poorTree,
            absent.formatted.keys, hidden = 1))
        var publicResult: Map<String, Any?>? = null
        for ((observed, fact) in listOf(absent to true, present to false, null to null,
            absent.copy(complete = false) to null, hidden to null, present.copy(complete = false) to null)) {
            var dispatchCaptures = 0
            val host = Host(present).apply {
                dispatchObservation = { dispatchCaptures++; observed }
                nextFrames += frame("after")
            }
            val result = execute(host, tap(expect = expected))
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(fact, result.steps.single().expectMetAtDispatch)
            assertEquals(expected, result.steps.single().satisfiedExpect)
            assertEquals(1, dispatchCaptures)
            assertEquals(1, host.observes)
            assertEquals(1, host.actions.size)
            assertEquals(1, host.awaits)
            publicResult?.let { assertEquals(it, result.toJson()) }
            publicResult = result.toJson()
        }
    }

    @Test fun dispatchExpectationStaysUnknownForActionsWithoutAnAttestedBaseline() {
        val expected = PlanCondition.Exists(PlanSelector.Literal(text = "next"))
        val gone = PlanCondition.Gone(PlanSelector.Literal(text = "absent"))
        val current = frame()
        for (step in listOf(PlanStep(PlanAction.Read, expected),
            PlanStep(PlanAction.Wait(expected), expected),
            PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK), expected),
            PlanStep(PlanAction.Open(OpenTarget.App("example.app")), expected),
            PlanStep(PlanAction.Collect(PlanSelector.Literal(text = "next")), expected),
            PlanStep(PlanAction.Type("value", PlanSelector.Literal(text = "next"), submit = true), expected),
            PlanStep(PlanAction.Scroll(PhoneAction.Direction.DOWN), gone),
            PlanStep(PlanAction.Type("value", PlanSelector.Literal(text = "next")), gone))) {
            val host = Host(current).apply { dispatchObservation = { current } }
            val result = execute(host, step)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertNull(result.steps.single().expectMetAtDispatch)
        }
    }

    @Test fun tapConditionsUseOnlyTheActualDispatchCaptureAndKeepUnknownDistinctFromFalse() {
        val marker = PlanSelector.Literal(text = "marker")
        val present = frame(nodes = listOf(button("next"), button("marker", 100)))
        val absent = frame()
        val partial = frame(complete = false)
        val statusSelector = PlanSelector.Literal(viewId = "example.app:id/status")
        val statusEquals = PlanCondition.TextEquals(statusSelector, "marker")
        fun status(text: String) = frame(nodes = listOf(button("next"), UiNode(text = text, clickable = true,
            viewId = statusSelector.viewId, bounds = Box(20, 100, 380, 150))))
        val exists = PlanCondition.Exists(marker)
        val equal = PlanCondition.TextEquals(marker, "marker")
        val app = PlanCondition.App("example.app")
        for ((condition, dispatch, fact) in listOf(
            Triple(PlanCondition.AllOf(listOf(exists, app)), present, true),
            Triple(PlanCondition.AllOf(listOf(exists, app)), absent, false),
            Triple(PlanCondition.AllOf(listOf(exists, app)), partial, null),
            Triple(PlanCondition.AnyOf(listOf(exists, app)), partial, true),
            Triple(PlanCondition.AnyOf(listOf(exists, equal)), partial, null),
            Triple(PlanCondition.AnyOf(listOf(exists, equal)), absent, false),
            Triple(equal, present, true), Triple(equal, absent, false), Triple(equal, null, null),
            Triple(statusEquals, status("old"), false), Triple(statusEquals, status("marker"), true),
            Triple(statusEquals, status("old").copy(complete = false), null),
            Triple(app, frame(pkg = "other.app"), false),
        )) {
            val host = Host(present).apply { dispatchObservation = { dispatch }; nextFrames += status("marker") }
            val result = execute(host, tap(expect = condition))
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals("$condition / ${dispatch?.snapshot?.text}", fact, result.steps.single().expectMetAtDispatch)
            assertEquals(1, host.observes)
            assertEquals(1, host.actions.size)
            assertEquals(1, host.awaits)
        }
    }

    @Test fun aFailedCompositeTapDoesNotPublishARecoveryBaseline() {
        val expect = PlanCondition.AllOf(listOf(PlanCondition.Exists(PlanSelector.Literal(text = "missing"))))
        val host = Host(frame()).apply { dispatchObservation = { current } }
        val result = execute(host, tap(expect = expect))
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertNull(result.recoveryExpectMetAtDispatch)
    }

    @Test fun allStepsSucceedAndReuseThePreviousPostActionCapture() {
        val host = Host(frame())
        val result = execute(host, tap(), tap())
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertNull(result.stoppedAt)
        assertEquals(2, host.actions.size)
        assertEquals(1, host.observes)
        assertEquals(listOf(2L, 0L), result.steps.map { it.resolveMs })
        assertEquals(listOf(3L, 3L), result.steps.map { it.actMs })
        assertEquals(listOf(5L, 5L), result.steps.map { it.waitMs })
    }

    @Test fun nativeCountsIncludeResolutionAndDispatchButDoNotRecountAReusedFrame() {
        val host = Host(frame()).apply {
            observeTreeNodes = 7
            observeWaitEvents = 2
            dispatchTreeNodes = 11
            waitEvents = 3
        }
        val result = execute(host, tap(), tap())
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(1, host.observes)
        assertEquals(listOf(18L, 11L), result.steps.map { it.treeNodeVisits })
        assertEquals(listOf(5L, 3L), result.steps.map { it.waitEventCount })
    }

    @Test fun unknownNativeCountsStayUnknownInsteadOfBecomingZeroOrPartialTotals() {
        for ((observed, dispatched) in listOf(null to 11L, 7L to null, null to null)) {
            val host = Host(frame()).apply {
                observeTreeNodes = observed
                dispatchTreeNodes = dispatched
            }
            val step = execute(host, tap()).steps.single()
            assertNull(step.treeNodeVisits)
            assertNull(step.waitEventCount)
        }
    }

    @Test fun anUnknownEventCountInEitherPhaseKeepsTheStepTotalUnknown() {
        for ((observed, dispatched) in listOf(null to 3L, 2L to null, null to null)) {
            val host = Host(frame()).apply {
                observeWaitEvents = observed
                waitEvents = dispatched
            }
            assertNull(execute(host, tap()).steps.single().waitEventCount)
        }
    }

    @Test fun readOnlyCountsTheObservationWithoutDispatchOrASecondWait() {
        val host = Host(frame()).apply {
            observeTreeNodes = 7
            observeWaitEvents = 2
        }
        val result = execute(host, PlanStep(PlanAction.Read))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(7L, result.steps.single().treeNodeVisits)
        assertEquals(2L, result.steps.single().waitEventCount)
        assertEquals(0, host.awaits)
    }

    @Test fun packageAfterDescribesTheNewFrameAndDoesNotReuseAnOldOneWithoutAReceipt() {
        val host = Host(frame()).apply {
            nextFrames += frame("s2", pkg = "new.app")
            dispatchFrameNullAt = 2
        }
        val result = execute(host, tap(), tap())
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf("new.app", null), result.steps.map { it.packageAfter })
        assertEquals(host.current.snapshot.text, result.screen)
    }

    @Test fun onlyTheExplicitSatisfiedExpectationIsRetainedInternally() {
        val expected = PlanCondition.Exists(PlanSelector.Literal(text = "next"))
        val host = Host(frame())
        val result = execute(host,
            PlanStep(PlanAction.Wait(PlanCondition.App("example.app"))),
            PlanStep(PlanAction.Wait(PlanCondition.App("example.app")), expected),
            tap(),
            tap(expect = PlanCondition.Exists(PlanSelector.Literal(text = "missing"))))
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(listOf(null, expected, null, null), result.steps.map { it.satisfiedExpect })
        assertEquals(listOf("example.app", "example.app", "example.app", null),
            result.steps.map { it.packageAfter })
    }

    @Test fun verifiedWaitRetainsItsBoundUntilSeparatelyFromTheExpectation() {
        val old = frame(nodes = listOf(button("wanted"), button("other", 120)))
        val host = Host(frame("s2", nodes = listOf(button("other"), button("wanted", 120)))).apply {
            references[old.snapshot.id] = old
        }
        val until = PlanCondition.AnyOf(listOf(PlanCondition.Exists(PlanSelector.Id("s1", 1)),
            PlanCondition.App("another.app")))
        val expected = PlanCondition.Exists(PlanSelector.Id("s1", 2))
        val result = execute(host, PlanStep(PlanAction.Wait(until), expected))
        assertEquals(PlanOutcome.DONE, result.outcome)
        val receipt = result.steps.single()
        assertNotNull(receipt.satisfiedUntil)
        val retained = receipt.satisfiedUntil as PlanCondition.AnyOf
        val target = (retained.conditions.first() as PlanCondition.Exists).selector as PlanSelector.Literal
        assertEquals("wanted", target.text)
        assertEquals(PlanCondition.App("another.app"), retained.conditions.last())
        val expectedTarget = (receipt.satisfiedExpect as PlanCondition.Exists).selector as PlanSelector.Literal
        assertEquals("other", expectedTarget.text)
        assertTrue((until.conditions.first() as PlanCondition.Exists).selector is PlanSelector.Id)
        assertEquals(1, host.observes)
        assertEquals(1, host.awaits)
        assertTrue(host.actions.isEmpty())
        assertEquals(0L, receipt.actMs)
        assertEquals(5L, receipt.waitMs)
    }

    @Test fun aWaitWithAnyUnmetRequirementKeepsItsUntilReceiptUnknown() {
        val missing = PlanCondition.Exists(PlanSelector.Literal(text = "missing"))
        for ((until, expected) in listOf(PlanCondition.App("another.app") to null,
            PlanCondition.App("example.app") to missing)) {
            val host = Host(frame())
            val result = execute(host, PlanStep(PlanAction.Wait(until), expected, timeoutMs = 8))
            assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
            assertNull(result.steps.single().satisfiedUntil)
            assertNull(result.steps.single().satisfiedExpect)
            assertEquals(1, host.observes)
            assertEquals(1, host.awaits)
            assertTrue(host.actions.isEmpty())
        }
    }

    @Test fun rejectedDispatchCannotPublishPostconditionsFromItsReturnedFrame() {
        for (outcome in listOf(PlanOutcome.DENIED, PlanOutcome.SENSITIVE, PlanOutcome.STOPPED, PlanOutcome.TIMEOUT)) {
            val host = Host(frame()).apply { dispatchFailure = RuntimeStop(outcome) }
            val result = execute(host, tap(expect = PlanCondition.App("example.app")))
            assertEquals(outcome, result.outcome)
            assertNull(result.steps.single().packageAfter)
            assertNull(result.steps.single().satisfiedExpect)
        }
    }

    @Test fun skippedTargetsDoNotTurnTheResolvingFrameIntoPostconditions() {
        val result = execute(Host(frame()), tap("absent", optional = true))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertTrue(result.steps.single().skipped)
        assertNull(result.steps.single().packageAfter)
        assertNull(result.steps.single().satisfiedExpect)
    }

    @Test fun ambiguousReceiptsDistinguishFailuresBeforeAndAfterDispatch() {
        val duplicate = frame("s2", nodes = listOf(button("next"), button("next", 100)))
        val before = Host(duplicate)
        val after = Host(frame()).apply { nextFrames += duplicate }
        val condition = PlanCondition.TextEquals(PlanSelector.Literal(text = "next"), "next")
        for ((host, preDispatch) in listOf(before to true, after to false)) {
            val receipt = execute(host, tap(expect = condition))
            assertEquals(PlanOutcome.AMBIGUOUS, receipt.outcome)
            assertEquals(preDispatch, receipt.steps.single().stoppedBeforeDispatch)
            assertEquals(if (preDispatch) 0 else 1, host.actions.size)
            assertFalse(receipt.toJson().toString().contains("writeNotDispatched"))
        }
    }

    @Test fun ambiguousOrMissingReturnedFramesKeepPostconditionsUnknown() {
        val ambiguous = Host(frame()).apply {
            nextFrames += frame("s2", nodes = listOf(button("next"), button("next", 100)))
        }
        val missing = Host(frame()).apply { dispatchFrameNullAt = 1 }
        for ((host, outcome) in listOf(ambiguous to PlanOutcome.AMBIGUOUS, missing to PlanOutcome.EXPECT_FAILED)) {
            val result = execute(host, tap(expect = PlanCondition.TextEquals(PlanSelector.Literal(text = "next"), "next")))
            assertEquals(outcome, result.outcome)
            assertNull(result.steps.single().packageAfter)
            assertNull(result.steps.single().satisfiedExpect)
        }
    }

    @Test fun verifiedExpectationsRetainBoundLiteralsAndTheWholeSatisfiedAnyCondition() {
        val host = Host(frame())
        val expected = PlanCondition.AnyOf(listOf(PlanCondition.Exists(PlanSelector.Id("s1", 1)),
            PlanCondition.App("another.app")))
        val result = execute(host, tap(expect = expected))
        assertEquals(PlanOutcome.DONE, result.outcome)
        val retained = result.steps.single().satisfiedExpect as PlanCondition.AnyOf
        assertTrue((retained.conditions.first() as PlanCondition.Exists).selector is PlanSelector.Literal)
        assertEquals(PlanCondition.App("another.app"), retained.conditions.last())
        assertEquals("example.app", result.steps.single().packageAfter)
    }

    @Test fun anUnsettledCompleteFrameCanSupplyTheNextTarget() = continueAfterSettlingTimeout(complete = true)

    @Test fun anUnsettledPartialFrameCanStillSupplyOneUnnumberedTarget() = continueAfterSettlingTimeout(complete = false)

    private fun continueAfterSettlingTimeout(complete: Boolean) {
        val next = frame("s2", complete = complete, nodes = listOf(button("finish")))
        val done = frame("s3", nodes = listOf(button("done")))
        val host = Host(frame()).apply {
            unsettledActions = setOf(1)
            nextFrames += next
            nextFrames += done
        }
        val result = execute(host, tap(), tap("finish"))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(2, host.actions.size)
        assertEquals(1, host.observes)
        assertEquals(listOf(WaitedFor.TIMEOUT, WaitedFor.STABLE), result.steps.map { it.waitedFor })
        assertTrue(result.steps.all { it.completed })
        assertEquals("finish", result.steps.last().resolved!!.text)
        assertEquals(done.snapshot.text, result.screen)
    }

    @Test fun fixtureOnlyAttestsANativeSelectorFromACompleteVisibleFrame() {
        val source = frame()
        for (coverage in listOf("complete", "partial", "missing-window", "clipped")) {
            val fresh = frame("s2")
            val host = Host(source)
            host.current = when (coverage) {
                "partial" -> fresh.copy(complete = false)
                "missing-window" -> fresh.copy(targetComplete = false)
                "clipped" -> fresh.copy(formatted = fresh.formatted.let {
                    FormattedScreen(it.text, it.elements, it.textNodes, it.poorTree, it.keys, hidden = 1)
                })
                else -> fresh
            }
            val row = source.formatted.elements.single()
            val action = PlanAction.Tap(PlanSelector.Id(source.snapshot.id, row.id))
            var reported: TargetInfo? = null
            val wait = RuntimeWait({ 100L }, nativeReference = host.nativeReference(source.snapshot.id),
                onDispatchTargetObserved = { reported = it })
            host.dispatch(action, source, row, wait)
            assertEquals(coverage, 1, host.actions.size)
            val observed = checkNotNull(reported)
            assertEquals(coverage, coverage == "complete", observed.selectorResolved != null)
            if (coverage != "complete") assertNull(coverage, observed.selectorResolvedRecordable)
        }
    }

    @Test fun anIncompleteReturnedFrameCannotShiftAnIndexedTargetToAnotherRow() {
        for (hidden in listOf(false, true)) {
            val partial = frame("s2", complete = hidden,
                nodes = listOf(button("delete", 200), button("delete", 300))).let {
                if (hidden) it.copy(formatted = it.formatted.let { screen ->
                    FormattedScreen(screen.text, screen.elements, screen.textNodes, screen.poorTree, screen.keys, 1)
                }) else it
            }
            val host = Host(frame()).apply {
                unsettledActions = setOf(1)
                nextFrames += partial
            }
            val indexed = PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "delete", index = 1)), optional = true)
            val result = execute(host, tap(), indexed)
            assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
            assertEquals(2, result.stoppedAt)
            assertEquals(1, host.actions.size)
            assertEquals(2, result.candidates.size)
            assertFalse(result.steps.last().skipped)
            assertEquals(partial.snapshot.text, result.screen)
            assertTrue(result.message.orEmpty().contains("页面观测不完整"))
        }
    }

    @Test fun aPartialFinalFrameDoesNotClaimThePlanCompleted() {
        val partial = frame("s2", complete = false, nodes = listOf(button("done")))
        val host = Host(frame()).apply {
            unsettledActions = setOf(1)
            nextFrames += partial
        }
        val result = execute(host, tap())
        assertEquals(PlanOutcome.STOPPED, result.outcome)
        assertEquals(1, host.actions.size)
        assertEquals(partial.snapshot.text, result.screen)
        assertTrue(result.message.orEmpty().contains("尚不能确认计划完成"))
    }

    @Test fun recoveredPlansKeepThePartialFrameCompletionAndOrdinalGuards() {
        for (ordinal in listOf(false, true)) {
            val partial = frame(complete = false)
            val host = Host(partial).apply { dispatchFrameNullAt = 1 }
            val raw = if (ordinal) listOf(mapOf("do" to "tap",
                "on" to mapOf("text" to "next", "index" to 0), "extra" to true))
            else listOf(mapOf("do" to "read", "extra" to true), mapOf("do" to "key", "key" to "back"))
            val plan = PhonePlanParser.parse(mapOf("steps" to raw))
            val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
            assertEquals(if (ordinal) PlanOutcome.AMBIGUOUS else PlanOutcome.STOPPED, result.outcome)
            assertEquals(plan.warnings, result.warnings)
            assertTrue(result.warnings.isNotEmpty())
            assertEquals(if (ordinal) 0 else 1, host.actions.size)
            assertEquals(1, host.observes)
            assertEquals(if (ordinal) 2L else 10L, host.now)
            assertEquals(partial.snapshot.text, result.screen)
        }
    }

    /** Two application windows exist, but the native capture stopped after the front one. */
    private fun targetWindowFrame(capturedCount: Int): RuntimeFrame {
        val windows = (1..2).map { id -> UiWindow(id, WindowKind.APP, "example.app$id", null, bounds,
            UiNode(bounds = bounds, children = listOf(button("next")))) }
        val captured = windows.take(capturedCount)
        val formatted = ScreenFormat.format(ScreenInput("s1", "Example", "example.app1", 400, 800, false, captured))
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Example", "example.app1"), formatted,
            ScreenFormat.observationKeys(captured), complete = true, targetComplete = captured.size == windows.size)
    }

    @Test fun anOrdinalCannotSelectFromOnlyOneOfTwoApplicationWindows() {
        val current = targetWindowFrame(capturedCount = 1)
        for (selector in listOf(PlanSelector.Literal(text = "next", index = 0),
            PlanSelector.Literal(text = "next", index = 1), PlanSelector.Literal(text = "missing", index = 0))) {
            val host = Host(current)
            val result = execute(host, PlanStep(PlanAction.Tap(selector), optional = true))
            assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
            assertTrue(result.message.orEmpty().contains("页面观测不完整"))
            assertTrue(host.actions.isEmpty())
            assertEquals(1, host.observes)
            assertEquals(2L, host.now)
            assertFalse(result.steps.single().skipped)
            assertEquals(current.snapshot.text, result.screen)
        }
    }

    @Test fun targetCoverageDoesNotChangeUnindexedActionsOrFrameCompletion() {
        val partialTargets = targetWindowFrame(capturedCount = 1)
        val unique = Host(partialTargets)
        assertEquals(PlanOutcome.DONE, execute(unique, tap()).outcome)
        assertEquals(1, unique.actions.size)
        assertEquals(1, unique.observes)
        assertEquals(10L, unique.now)
        val read = Host(partialTargets)
        assertEquals(PlanOutcome.DONE, execute(read, PlanStep(PlanAction.Read)).outcome)
        assertTrue(read.actions.isEmpty())
        assertEquals(1, read.observes)
        val complete = Host(targetWindowFrame(capturedCount = 2))
        assertEquals(PlanOutcome.DONE, execute(complete,
            PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "next", index = 1)))).outcome)
        assertEquals(1, complete.actions.size)
        assertEquals(2, complete.targets.single())
    }

    @Test fun targetCoverageAppliesToConditionOrdinalsAndGlobalAbsence() {
        val current = targetWindowFrame(capturedCount = 1)
        for (selector in listOf(PlanSelector.Literal(text = "next", index = 0),
            PlanSelector.Literal(text = "missing", index = 0),
            PlanSelector.Literal(text = "next", within = PlanSelector.Literal(text = "next", index = 0)))) {
            for (condition in listOf(PlanCondition.Exists(selector), PlanCondition.Gone(selector),
                PlanCondition.TextEquals(selector, "next"))) {
                assertTrue(RuntimeConditions.check(condition, current, null) is ConditionCheck.Ambiguous)
            }
        }
        assertSame(ConditionCheck.Pending, RuntimeConditions.check(
            PlanCondition.Gone(PlanSelector.Literal(text = "missing")), current, null))
        val before = current.copy(observationKeys = listOf("earlier"))
        assertSame(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Changed, current, before))
    }

    @Test fun aPartialFrameCannotSatisfyAnIndexedExpectation() {
        val host = Host(frame()).apply {
            nextFrames += frame("s2", complete = false, nodes = listOf(button("marker")))
        }
        val result = execute(host, tap(expect = PlanCondition.Exists(PlanSelector.Literal(text = "marker", index = 0))))
        assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
        assertEquals(1, host.actions.size)
        assertNull(result.steps.single().satisfiedExpect)
    }

    @Test fun incompleteSourceIdsCannotProveConditionsOnACompleteNewFrame() {
        val original = frame("s1", nodes = listOf(button("next", 20), button("next", 100)))
        val visible = original.formatted
        val sources = listOf(original.copy(targetComplete = false),
            original.copy(complete = false, targetComplete = true),
            original.copy(formatted = FormattedScreen(visible.text, visible.elements, visible.textNodes,
                visible.poorTree, visible.keys, 1)))
        val current = frame("s2", nodes = listOf(button("next", 100)))
        val a = PlanSelector.Id("s1", 1)
        val b = PlanSelector.Id("s1", 2)
        val exists = PlanCondition.Exists(a)
        val gone = PlanCondition.Gone(b)
        val conditions = listOf(exists, gone, PlanCondition.TextEquals(a, "next"),
            PlanCondition.AnyOf(listOf(gone, PlanCondition.App("example.app"))),
            PlanCondition.AllOf(listOf(exists, PlanCondition.App("example.app"))))
        for (source in sources) for (condition in conditions) for (until in listOf(false, true)) {
            val host = Host(source).apply { this.current = current }
            val step = if (until) PlanStep(PlanAction.Wait(condition), optional = true)
                else tap(expect = condition, optional = true)
            val result = execute(host, step)
            assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
            assertTrue(result.candidates.isEmpty()) // Source labels are not current-screen candidates.
            assertEquals(current.snapshot.text, result.screen)
            assertEquals(0, host.actions.size)
            assertEquals(1, host.observes)
            assertEquals(2L, host.now)
            assertFalse(result.steps.single().skipped)
            assertNull(result.steps.single().satisfiedExpect)
            assertNull(result.steps.single().satisfiedUntil)
        }
    }

    @Test fun sourceEligibilityChecksGeneratedParentAndWireAliasOrdinals() {
        fun list(ref: Int, top: Int, child: UiNode) = UiNode(ref = ref, text = "same list",
            scrollable = true, bounds = Box(0, top, 400, top + 300), children = listOf(child))
        val parentSource = frame("s1", nodes = listOf(
            list(30, 0, UiNode(ref = 31, text = "next", clickable = true, bounds = Box(20, 40, 380, 90))),
            list(40, 350, UiNode(ref = 41, text = "next", clickable = true, bounds = Box(20, 390, 380, 440)))))
            .copy(targetComplete = false)
        val child = parentSource.formatted.elements.single { it.ref == 41 }
        val parentId = PlanSelector.Id("s1", child.id)
        val parentBound = PhoneSelector.bind(parentId, "s1", parentSource.formatted)!!
        assertEquals(1, (parentBound.within as PlanSelector.Literal).index)
        val raw = "x".repeat(47) + "1234567890123"
        val short = BackgroundTree.cap(BackgroundTree.label(raw, "", filled = false, password = false, secret = false))
        val aliasSource = backgroundFrame("b1", listOf(short, raw, short))
            .copy(targetComplete = false)
        val aliasId = PlanSelector.Id("b1", 4)
        val aliasBound = PhoneSelector.bind(aliasId, "b1", aliasSource.formatted)!!
        assertNotNull(aliasBound.bound)
        assertNotNull(aliasBound.index)
        for ((source, id) in listOf(parentSource to parentId, aliasSource to aliasId)) {
            val host = Host(source).apply { current = source.copy(complete = true, targetComplete = true) }
            val result = execute(host, PlanStep(PlanAction.Wait(PlanCondition.Exists(id)), optional = true))
            assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
            assertEquals(0, host.actions.size)
            assertEquals(1, host.observes)
            assertTrue(result.candidates.isEmpty())
            assertFalse(result.steps.single().skipped)
        }
    }

    @Test fun anEligibleSourceParentDoesNotRequireItsFutureOuterTargetToExist() {
        fun list(children: List<UiNode>) = UiNode(ref = 10, desc = "list", scrollable = true,
            bounds = bounds, children = children)
        val oldList = list(listOf(button("old")))
        val source = frame("s1", nodes = listOf(oldList)).copy(targetComplete = false)
        val parent = source.formatted.elements.single { it.ref == 10 }
        val future = PlanSelector.Literal(text = "future", index = 0,
            within = PlanSelector.Id("s1", parent.id))
        assertSame(SelectorResolution.NotFound, PhoneSelector.resolve(future, source.formatted, "s1"))
        val current = frame("s2", nodes = listOf(list(listOf(button("future")))))
        assertTrue(PhoneSelector.resolve(future, current.formatted, "s1", source.formatted) is SelectorResolution.Found)
        val host = Host(source).apply { this.current = current }
        val result = execute(host, PlanStep(PlanAction.Tap(future)))
        assertEquals("source=${source.snapshot.text}\ncurrent=${current.snapshot.text}\n${result.message}",
            PlanOutcome.DONE, result.outcome)
        assertEquals(1, host.actions.size)
        assertEquals(1, host.observes)
    }

    @Test fun aUniqueSourcePredicateRemainsUsableWithPartialTargetCoverage() {
        val source = frame("s1").copy(targetComplete = false)
        val current = frame("s2")
        val host = Host(source).apply { this.current = current }
        val result = execute(host, PlanStep(PlanAction.Wait(PlanCondition.Exists(PlanSelector.Id("s1", 1)))))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(0, host.actions.size)
        assertEquals(1, host.observes)
        assertNotNull(result.steps.single().satisfiedUntil)
    }

    @Test fun anUnmetSecondExpectationPreventsTheThirdDispatch() {
        val host = Host(frame())
        val result = execute(host, tap(), tap(expect = PlanCondition.Exists(PlanSelector.Literal(text = "done"))), tap())
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(2, result.stoppedAt)
        assertEquals(2, host.actions.size)
        assertEquals(2, result.steps.size)
        assertEquals(WaitedFor.TIMEOUT, result.steps.last().waitedFor)
        assertEquals(host.current.snapshot.text, result.screen)
    }

    @Test fun ambiguityNeverPicksAnIndexAndOptionalDoesNotSuppressIt() {
        val host = Host(frame(nodes = listOf(button("next"), button("next", 100))))
        val result = execute(host, tap(optional = true), tap())
        assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
        assertEquals(1, result.stoppedAt)
        assertEquals(2, result.candidates.size)
        assertTrue(host.actions.isEmpty())
        assertFalse(result.steps.single().skipped)
    }

    @Test fun aMissingOptionalTargetCannotAdvanceFromAnIncompleteObservation() {
        val next = PlanAction.Key(PhoneAction.GlobalKey.BACK)
        val selector = PlanSelector.Literal(text = "Destination")
        val cases = listOf(
            PlanAction.Tap(selector) to button("Destination", 330),
            PlanAction.Collect(selector) to UiNode(desc = "Destination", scrollable = true, bounds = Box(0, 330, 300, 379)),
            PlanAction.Type("sample") to UiNode(hint = "Destination", editable = true, focused = true, bounds = Box(0, 330, 300, 379)),
        )
        val prefix = (1..120).map { button("row $it " + "x".repeat(40), it * 2) }
        for ((action, wanted) in cases) {
            val absent = frame(nodes = listOf(button("Other")))
            val clipped = frame(nodes = prefix + wanted)
            assertTrue(clipped.formatted.hidden > 0)
            assertEquals(SelectorResolution.NotFound, PhoneSelector.resolve(selector, clipped.formatted))
            assertTrue(PhoneSelector.resolve(selector, frame(nodes = listOf(wanted)).formatted) is SelectorResolution.Found)
            for (seen in listOf(absent, absent.copy(complete = false), absent.copy(targetComplete = false), clipped)) {
                for (optional in listOf(false, true)) {
                    val host = Host(seen).apply { nextFrames.add(frame("s2")) }
                    val result = execute(host, PlanStep(action, optional = optional), PlanStep(next))
                    val skipped = optional && seen === absent
                    val outcome = when {
                        skipped -> PlanOutcome.DONE
                        optional -> PlanOutcome.AMBIGUOUS
                        else -> PlanOutcome.NOT_FOUND
                    }
                    assertEquals(outcome, result.outcome)
                    assertEquals(skipped, result.steps.first().skipped)
                    assertEquals(if (skipped) listOf(next) else emptyList(), host.actions)
                    assertEquals(1, host.observes)
                    if (!skipped) assertEquals(seen.snapshot.text, result.screen)
                }
            }
        }
    }

    @Test fun optionalAbsenceCanUseTheExistingProofForItsOriginalNativeScope() {
        val child = PlanSelector.Literal(text = "Loading", within = PlanSelector.Literal(viewId = "status"))
        fun region(label: String, closed: Boolean) = UiNode(viewId = "status", desc = "Status", scrollable = true,
            bounds = Box(0, 0, 400, 160), subtreeReadComplete = closed,
            children = listOf(UiNode(text = label, bounds = Box(20, 20, 380, 70), subtreeReadComplete = true)))
        val before = frame(nodes = listOf(region("Loading", true), button("Refresh", 200)))
        for (closed in listOf(false, true)) for (windows in listOf(false, true)) {
            val after = frame("s2", complete = false, nodes = listOf(region("Ready", closed))).copy(targetComplete = windows)
            assertEquals(closed, RuntimeConditions.check(PlanCondition.Gone(child), after, before) == ConditionCheck.Met)
            val back = PlanAction.Key(PhoneAction.GlobalKey.BACK)
            val host = Host(before).apply { nextFrames.add(after); nextFrames.add(frame("s3")) }
            val result = execute(host, tap("Refresh"), PlanStep(PlanAction.Tap(child), optional = true), PlanStep(back))
            assertEquals(if (closed) PlanOutcome.DONE else PlanOutcome.AMBIGUOUS, result.outcome)
            assertEquals(closed, result.steps[1].skipped)
            assertEquals(if (closed) 1 else 0, host.actions.count { it == back })
        }
    }

    @Test fun onlyAnAbsentOptionalTargetIsSkipped() {
        val host = Host(frame())
        val result = execute(host, tap("dismiss", PlanCondition.Exists(PlanSelector.Literal(text = "also absent")), true), tap())
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(true, false), result.steps.map { it.skipped })
        assertEquals(WaitedFor.NONE, result.steps.first().waitedFor)
        assertEquals(1, host.actions.size)
    }

    @Test fun aNativeMissingOptionalTargetSkipsItsExpectationAndContinuesWithoutInput() {
        for (optional in listOf(false, true)) {
            val source = frame("s1")
            val host = Host(source).apply { current = frame("s2", nodes = listOf(button("other", 200))) }
            val result = execute(host, PlanStep(PlanAction.Tap(PlanSelector.Id("s1", 1)),
                PlanCondition.Exists(PlanSelector.Literal(text = "also absent")), optional), PlanStep(PlanAction.Read))
            assertEquals(if (optional) PlanOutcome.DONE else PlanOutcome.NOT_FOUND, result.outcome)
            assertEquals(optional, result.steps.first().skipped)
            assertEquals(if (optional) 2 else 1, result.steps.size)
            assertNull(result.steps.first().satisfiedExpect)
            assertNull(result.steps.first().packageAfter)
            assertNull(result.steps.first().resolved)
            assertFalse(result.steps.first().targetRecordable)
            assertEquals(0, host.awaits)
            assertEquals(if (optional) 2 else 1, host.observes)
            assertTrue(host.actions.isEmpty())
        }
    }

    @Test fun onlyACompleteLiveSourceCanSkipAMissingNumberedTarget() {
        for (sourceKind in listOf("expired", "partial", "target_partial", "hidden", "complete"))
            for (scoped in listOf(false, true)) {
                val source = frame("s1", complete = sourceKind != "partial").let { f ->
                    when (sourceKind) {
                        "target_partial" -> f.copy(targetComplete = false)
                        "hidden" -> f.copy(formatted = f.formatted.let {
                            FormattedScreen(it.text, it.elements, it.textNodes, it.poorTree, it.keys, hidden = 1)
                        })
                        else -> f
                    }
                }
                val host = Host(if (sourceKind == "expired") frame("s2") else source)
                val id = PlanSelector.Id("s1", 99)
                val selector = if (scoped) PlanSelector.Literal(text = "next", within = id) else id
                val result = execute(host, PlanStep(PlanAction.Tap(selector), optional = true),
                    PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)))
                val skip = sourceKind == "complete"
                val case = "$sourceKind/scoped=$scoped"
                assertEquals(case, if (skip) PlanOutcome.DONE else PlanOutcome.NOT_FOUND, result.outcome)
                assertEquals(case, skip, result.steps.first().skipped)
                assertEquals(case, if (skip) 2 else 1, result.steps.size)
                assertEquals(case, if (skip) listOf(PlanAction.Key(PhoneAction.GlobalKey.BACK)) else emptyList(), host.actions)
            }
    }

    @Test fun aPresentNativeTargetWithoutItsGrantCannotBeSkipped() {
        for (optional in listOf(false, true)) {
            val host = Host(frame()).apply { nativeReferenceAvailable = false }
            assertNotNull(host.current.formatted.element(1))
            val result = execute(host, PlanStep(PlanAction.Tap(PlanSelector.Id("s1", 1)), optional = optional),
                PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)))
            assertEquals(PlanOutcome.DENIED, result.outcome)
            assertEquals(1, result.stoppedAt)
            assertFalse(result.steps.single().skipped)
            assertTrue(result.message.orEmpty().contains("编号授权已不可用"))
            assertEquals(1, host.observes)
            assertEquals(0, host.awaits)
            assertTrue(host.actions.isEmpty())
        }
    }

    @Test fun optionalNativeTargetsDoNotSkipReplacementAmbiguityOrAPartialAbsence() {
        for (scenario in listOf("replaced", "ambiguous", "partial")) {
            val source = frame("s1")
            val host = Host(source).apply {
                current = when (scenario) {
                    "replaced" -> frame("s2", nodes = listOf(button("different")))
                    "ambiguous" -> frame("s2", nodes = listOf(button("next", 200), button("next", 300)))
                    else -> frame("s2", complete = false, nodes = listOf(button("other", 200)))
                }
            }
            val result = execute(host, PlanStep(PlanAction.Tap(PlanSelector.Id("s1", 1)), optional = true),
                PlanStep(PlanAction.Read))
            assertEquals(scenario, if (scenario == "replaced") PlanOutcome.NOT_FOUND else PlanOutcome.AMBIGUOUS,
                result.outcome)
            assertEquals(1, result.steps.size)
            assertFalse(result.steps.single().skipped)
            assertEquals(1, host.observes)
            assertTrue(host.actions.isEmpty())
        }
    }

    @Test fun aNotFoundOutcomeAfterInputCannotSkipAnOptionalNativeStep() {
        val host = Host(frame()).apply { dispatchFailure = RuntimeStop(PlanOutcome.NOT_FOUND, "later lookup failed") }
        val result = execute(host, PlanStep(PlanAction.Tap(PlanSelector.Id("s1", 1)), optional = true),
            PlanStep(PlanAction.Read))
        assertEquals(PlanOutcome.NOT_FOUND, result.outcome)
        assertEquals(1, result.steps.size)
        assertFalse(result.steps.single().skipped)
        assertEquals(1, host.actions.size)
        assertEquals(1, host.observes)
    }

    @Test fun anAbsentRequiredTargetStopsWithoutDispatch() {
        val host = Host(frame())
        val result = execute(host, tap("absent"), tap())
        assertEquals(PlanOutcome.NOT_FOUND, result.outcome)
        assertTrue(host.actions.isEmpty())
        assertEquals(1, result.steps.size)
    }

    @Test fun aStopBetweenStepsLeavesTheNextStepUnstarted() {
        val host = Host(frame()).apply { haltAtCheck = 4 }
        val result = execute(host, tap(), tap())
        assertEquals(PlanOutcome.STOPPED, result.outcome)
        assertEquals(2, result.stoppedAt)
        assertEquals(1, host.actions.size)
        assertEquals(1, result.steps.size)
    }

    @Test fun aDeniedConfirmationStopsAndIsNeverRetried() {
        val host = Host(frame(nodes = listOf(button("send")))).apply {
            dispatchFailure = RuntimeStop(PlanOutcome.DENIED, "declined")
        }
        val result = execute(host, tap("send", optional = true), tap())
        assertEquals(PlanOutcome.DENIED, result.outcome)
        assertEquals("declined", result.message)
        assertEquals(1, host.actions.size)
        assertEquals(WaitedFor.NONE, result.steps.single().waitedFor)
    }

    @Test fun aSensitivePageIsReturnedWithoutContinuing() {
        val host = Host(frame()).apply { dispatchFailure = RuntimeStop(PlanOutcome.SENSITIVE, "handoff") }
        val result = execute(host, tap(), tap())
        assertEquals(PlanOutcome.SENSITIVE, result.outcome)
        assertEquals(host.current.snapshot.text, result.screen)
        assertEquals(1, host.actions.size)
    }

    @Test fun thePlanBudgetCannotBeExtendedByPerStepTimeouts() {
        val host = Host(frame())
        val result = execute(host, tap().copy(timeoutMs = 60_000), tap(), budget = 10)
        assertEquals(PlanOutcome.TIMEOUT, result.outcome)
        assertEquals(1, host.actions.size)
        assertEquals(10L, host.now)
    }

    @Test fun anUnavailableReadHasAnExplicitOutcome() {
        val host = Host(frame()).apply { observeFailure = RuntimeStop(PlanOutcome.STOPPED, "disconnected") }
        val result = execute(host, PlanStep(PlanAction.Read), tap())
        assertEquals(PlanOutcome.STOPPED, result.outcome)
        assertEquals("disconnected", result.message)
        assertNull(result.screen)
        assertTrue(host.actions.isEmpty())
        assertEquals(1, result.steps.size)
    }

    @Test fun invalidNumberedGoneIsNotTreatedAsAnAbsentElement() {
        val host = Host(frame())
        val result = execute(host, PlanStep(PlanAction.Wait(PlanCondition.Gone(PlanSelector.Id("s99", 1)))))
        assertEquals(PlanOutcome.NOT_FOUND, result.outcome)
        assertTrue(host.actions.isEmpty())
        assertEquals(WaitedFor.NONE, result.steps.single().waitedFor)
        assertEquals(host.current.snapshot.text, result.screen)
    }

    @Test fun numberedTargetsAndConditionsBindBeforeTheFirstDispatch() {
        val original = frame(nodes = listOf(button("first"), button("second", 100)))
        val first = original.formatted.elements.single { it.label == "first" }
        val second = original.formatted.elements.single { it.label == "second" }
        val host = Host(original).apply {
            nextFrames += frame("s2", nodes = listOf(button("second", 200)))
        }
        val result = execute(host,
            PlanStep(PlanAction.Tap(PlanSelector.Id("s1", first.id))),
            PlanStep(PlanAction.Tap(PlanSelector.Id("s1", second.id)), PlanCondition.Exists(PlanSelector.Id("s1", second.id))))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertTrue(host.referenceActionCounts.all { it == 0 })
        assertEquals(listOf("first", "second"), result.steps.map { it.resolved?.text })
        assertTrue(host.actions.all { (it as PlanAction.Tap).on is PlanSelector.Id })
        assertEquals(listOf(null, null), host.dispatchSelectors)
    }

    @Test fun interruptedCallsPreserveCompletedStepsAndTheLastSafeFrame() {
        for (phase in listOf("dispatch", "observe", "await")) {
            val host = Host(frame()).apply {
                when (phase) {
                    "dispatch" -> interruptDispatchAt = 2
                    "observe" -> interruptObserveAt = 2
                    else -> interruptAwaitAt = 2
                }
            }
            val second = when (phase) {
                "observe" -> PlanStep(PlanAction.Read)
                "await" -> PlanStep(PlanAction.Wait(PlanCondition.App("example.app")))
                else -> tap()
            }
            try {
                val result = execute(host, tap(), second, tap())
                assertEquals(PlanOutcome.STOPPED, result.outcome)
                assertEquals(2, result.stoppedAt)
                assertEquals(if (phase == "observe") 1 else 2, result.steps.size)
                assertTrue(result.steps.first().completed)
                if (phase != "observe") {
                    assertFalse(result.steps.last().completed)
                    assertNull(result.steps.last().actMs)
                    assertNull(result.steps.last().waitMs)
                    assertEquals(false, result.steps.last().toJson()["completed"])
                }
                assertEquals(host.current.snapshot.text, result.screen)
                assertTrue(Thread.currentThread().isInterrupted)
                assertEquals(if (phase == "dispatch") 2 else 1, host.actions.size)
            } finally {
                Thread.interrupted()
            }
        }
    }

    @Test fun anInterruptedExpiredBudgetReportsTimeoutWithoutRetry() {
        val host = Host(frame()).apply { interruptDispatchAt = 2; interruptDelay = 100 }
        try {
            val result = execute(host, tap(), tap(), tap(), budget = 50)
            assertEquals(PlanOutcome.TIMEOUT, result.outcome)
            assertEquals(2, result.stoppedAt)
            assertEquals(2, result.steps.size)
            assertFalse(result.steps.last().completed)
            assertEquals(2, host.actions.size)
            assertTrue(Thread.currentThread().isInterrupted)
        } finally {
            Thread.interrupted()
        }
    }

    @Test fun interruptionWhileBindingDoesNotDispatchAnything() {
        val host = Host(frame()).apply { interruptReference = true }
        try {
            val result = execute(host, PlanStep(PlanAction.Tap(PlanSelector.Id("s1", 1))))
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(1, result.stoppedAt)
            assertTrue(result.steps.isEmpty())
            assertTrue(host.actions.isEmpty())
            assertTrue(Thread.currentThread().isInterrupted)
        } finally {
            Thread.interrupted()
        }
    }

    @Test fun aFailedReadRetainsThePreviousSafeObservation() {
        val host = Host(frame())
        // The first action needs no pre-read; its returned screen is already safe.
        host.observeFailure = RuntimeStop(PlanOutcome.STOPPED, "disconnected")
        val result = execute(host, PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)), PlanStep(PlanAction.Read))
        assertEquals(PlanOutcome.STOPPED, result.outcome)
        assertEquals(2, result.steps.size)
        assertEquals(host.current.snapshot.text, result.screen)
        assertEquals(1, host.actions.size)
    }

    @Test fun platformFailuresKeepPriorStepsAndLegacyExceptionsKeepTheirOriginalPath() {
        val host = Host(frame()).apply { platformFailureAt = 2 }
        val result = execute(host, tap(), tap(), tap())
        assertEquals(PlanOutcome.STOPPED, result.outcome)
        assertEquals(2, result.stoppedAt)
        assertEquals(2, result.steps.size)
        assertFalse(result.steps.last().completed)
        assertNull(result.steps.last().actMs)
        assertNull(result.steps.last().waitMs)
        assertEquals(2, host.actions.size)
        assertEquals("手机操作出错：IllegalStateException：disconnected", result.message)
        assertEquals(host.current.snapshot.text, result.screen)
        val legacy = Host(frame()).apply { platformFailureAt = 1 }
        assertThrows(IllegalStateException::class.java) { execute(legacy, tap(), legacy = true) }
        val interrupted = Host(frame()).apply { interruptDispatchAt = 1 }
        assertThrows(InterruptedException::class.java) { execute(interrupted, tap(), legacy = true) }
    }

    @Test fun progressContainsTheInFlightStepAndEarlierCopiesDoNotChange() {
        val host = Host(frame()).apply { interruptDispatchAt = 2 }
        val checkpoints = mutableListOf<RuntimeProgress>()
        try {
            val result = PhoneInterpreter(host, checkpoints::add).run(PhonePlan(listOf(tap(), tap(), tap())), { 100L - host.now })
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            val firstDone = checkpoints.first { it.steps.size == 1 && it.steps.single().completed }
            val secondStarted = checkpoints.first { it.currentStep == 2 && it.steps.size == 2 }
            assertEquals(1, firstDone.steps.size)
            assertTrue(firstDone.steps.single().completed)
            assertFalse(secondStarted.steps.last().completed)
            assertNull(secondStarted.steps.last().actMs)
            assertNull(secondStarted.steps.last().waitMs)
            assertEquals(2, checkpoints.last().currentStep)
            assertEquals(result.steps, checkpoints.last().steps)
            assertFalse(result.steps.first().toJson().containsKey("completed"))
        } finally {
            Thread.interrupted()
        }
    }

    @Test fun anInterruptedPostDispatchCheckDoesNotDuplicateTheCompletedStep() {
        val host = Host(frame()).apply { interruptCheckAt = 3 }
        try {
            val result = execute(host, tap(), tap())
            assertEquals(PlanOutcome.STOPPED, result.outcome)
            assertEquals(1, result.steps.size)
            assertTrue(result.steps.single().completed)
            assertEquals(3L, result.steps.single().actMs)
        } finally {
            Thread.interrupted()
        }
    }

    @Test fun aDoneReplyWithoutANewFrameKeepsTheLastScreenButForcesAFreshTargetRead() {
        val original = frame()
        val host = Host(original).apply {
            dispatchFrameNullAt = 1
            nextFrames += frame("s2", nodes = listOf(button("different")))
        }
        val result = execute(host, tap(), tap())
        assertEquals(PlanOutcome.NOT_FOUND, result.outcome)
        assertEquals(2, host.observes)
        assertEquals(1, host.actions.size)
        assertEquals(host.current.snapshot.text, result.screen)
        val only = Host(original).apply { dispatchFrameNullAt = 1 }
        assertEquals(original.snapshot.text, execute(only, tap()).screen)
    }

    @Test fun aDoneReplyWithoutANewFrameCannotValidateExpectAgainstTheOldScreen() {
        val host = Host(frame()).apply { dispatchFrameNullAt = 1 }
        val result = execute(host, tap(expect = PlanCondition.Exists(PlanSelector.Literal(text = "next"))), tap())
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(1, host.actions.size)
        assertEquals(host.current.snapshot.text, result.screen)
    }

    @Test fun bindingAnIdScopeDoesNotRequireItsFutureTargetToExistYet() {
        fun list(text: String) = UiNode(scrollable = true, className = "android.widget.ListView",
            bounds = Box(0, 100, 400, 700), children = listOf(button(text, 200)))
        val original = frame(nodes = listOf(button("next"), list("old")))
        val listId = original.formatted.elements.single { it.kind == io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind.LIST }.id
        val host = Host(original).apply { nextFrames += frame("s2", nodes = listOf(button("next"), list("future"))) }
        val result = execute(host, tap(), PlanStep(PlanAction.Tap(
            PlanSelector.Literal(text = "future", within = PlanSelector.Id("s1", listId)))))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(2, host.actions.size)
        assertTrue(host.referenceActionCounts.all { it == 0 })
        assertTrue(result.steps.last().resolved?.within is PlanSelector.Literal)
        assertEquals("future", host.dispatchSelectors.last()!!.text)
        assertTrue(host.dispatchSelectors.last()!!.within is PlanSelector.Literal)
    }

    @Test fun waitRequiresBothUntilAndExpect() {
        val host = Host(frame())
        val result = execute(host, PlanStep(PlanAction.Wait(PlanCondition.App("example.app")),
            PlanCondition.Exists(PlanSelector.Literal(text = "missing")), timeoutMs = 8))
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(8L, result.steps.single().waitMs)
        assertEquals(0L, result.steps.single().actMs)
        assertTrue(host.actions.isEmpty())
    }

    @Test fun readDoesNotDispatchAnActionOrWaitWithoutAnExpectation() {
        val host = Host(frame())
        val result = execute(host, PlanStep(PlanAction.Read))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(host.current.snapshot.text, result.screen)
        assertTrue(host.actions.isEmpty())
        assertEquals(WaitedFor.NONE, result.steps.single().waitedFor)
    }

    @Test fun collectionOutputSurvivesFollowingSteps() {
        val list = UiNode(scrollable = true, className = "android.widget.ListView", bounds = bounds,
            children = listOf(button("item")))
        val host = Host(frame(nodes = listOf(list))).apply { collection = "item one\nitem two" }
        val result = execute(host, PlanStep(PlanAction.Collect(PlanSelector.Literal(role = "list"), 3)),
            PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals("item one\nitem two", result.steps.first().output)
        assertEquals(listOf(null, null), host.dispatchSelectors)
        assertNull(result.steps.last().output)
        assertTrue(result.steps.all { it.satisfiedUntil == null })
    }

    @Test fun partialFinalActionKeepsItsReceiptWhenAnEarlierCollectionHadTheSameText() {
        fun listItem(label: String) = UiNode(className = "android.widget.ListView", viewId = "entries", scrollable = true,
            bounds = bounds, rawChildCount = 1, subtreeReadComplete = true, children = listOf(UiNode(className = "android.widget.Button", text = label, clickable = true,
                    bounds = Box(20, 20, 300, 65), subtreeReadComplete = true)))
        val receipt = "same visible text"
        val host = Host(frame(complete = false, nodes = listOf(listItem("absent")))).apply {
            nextFrames.add(frame("s2", complete = false, nodes = listOf(listItem("item"))))
            nextFrames.add(frame("s3", complete = false, nodes = listOf(listItem("item"))))
            collection = receipt
            collectionMessage = "collection returned"
            dispatchMessage = receipt
        }
        val result = execute(host, PlanStep(PlanAction.Collect(PlanSelector.Literal(role = "list"), 3)),
            PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)), PlanStep(PlanAction.Tap(PlanSelector.Literal(text = "absent",
                within = PlanSelector.Literal(viewId = "entries"))), optional = true))
        assertEquals(PlanOutcome.STOPPED, result.outcome)
        assertEquals(receipt, result.steps.first().output)
        assertTrue(result.steps.last().skipped)
        assertEquals(receipt, result.message?.lineSequence()?.first())
        assertEquals(2, host.actions.size)
        assertEquals(1, host.observes)
    }

    @Test fun inputRecordsContainTheParameterNameInsteadOfInputText() {
        val input = UiNode(editable = true, hint = "Search", focused = true, text = "old",
            bounds = Box(20, 20, 380, 80))
        val host = Host(frame(nodes = listOf(input)))
        val text = "private draft for this request"
        val result = execute(host, PlanStep(PlanAction.Type(text, PlanSelector.Literal(role = "input"))))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals("text_1", result.steps.single().textParameter)
        assertFalse(result.steps.single().toJson().toString().contains(text))
    }

    @Test fun focusedInputResolvesToTheSameTypedActionAsAnExplicitTarget() {
        val input = UiNode(editable = true, hint = "Search", focused = true, text = "old",
            bounds = Box(20, 20, 380, 80))
        val host = Host(frame(nodes = listOf(input)))
        val result = execute(host, PlanStep(PlanAction.Type("new")))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals("Search", result.steps.single().resolved?.text)
        assertNotNull(host.targets.single())
        assertEquals(result.steps.single().resolved, (host.actions.single() as PlanAction.Type).on)
        assertEquals(listOf<PlanSelector.Literal?>(null), host.dispatchSelectors)
    }

    @Test fun aFocusedInputWithAnUnrecordableParentDoesNotBecomeATargetlessScript() {
        val current = focusedBackgroundInputs("b1", aliasParents = true, focusedInput = 2)
        assertEquals(current.formatted.element(1)!!.label, current.formatted.element(3)!!.label)
        assertNotEquals(current.formatted.element(1)!!.fullText, current.formatted.element(3)!!.fullText)
        val inputs = current.formatted.elements.filter { it.editable }
        assertEquals(listOf("Query", "Query"), inputs.map { it.label })
        assertEquals(listOf("Query", "Query"), inputs.map { it.fullText })
        assertEquals(listOf(1, 3), inputs.map { it.listId })
        val host = Host(current)
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Type("typed value"))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(2), host.targets)
        assertEquals(1, host.actions.size)
        assertEquals(1, host.observes)
        assertNotNull((host.actions.single() as PlanAction.Type).on)
        assertNull(result.steps.single().resolved)
        // Evaluate both real compiler entries before asserting either result.
        val (prepared, direct) = compileTypedRun(plan, result)
        val diagnostic = "prepared=" + prepared.script?.steps + ", rejection=" + prepared.rejection +
            ", direct=" + (direct as? PhoneSkillScriptCompiler.Result.Ready)?.script?.steps
        assertEquals(diagnostic, listOf(PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION,
            PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION), listOf(prepared.rejection,
            (direct as? PhoneSkillScriptCompiler.Result.Rejected)?.reason))
        assertNull(prepared.script)
    }

    @Test fun aRecordableFocusedInputKeepsItsTargetWhenFocusMoves() {
        val host = Host(focusedBackgroundInputs("b1", aliasParents = false, focusedInput = 2))
        val plan = PhonePlan(listOf(PlanStep(PlanAction.Type("typed value"))), PhoneScreen.BACKGROUND)
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now })
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(2), host.targets)
        assertNotNull(result.steps.single().resolved)
        val (prepared, direct) = compileTypedRun(plan, result)
        assertNull(prepared.rejection)
        assertTrue(direct.toString(), direct is PhoneSkillScriptCompiler.Result.Ready)
        val scripts = listOf(checkNotNull(prepared.script), (direct as PhoneSkillScriptCompiler.Result.Ready).script)
        for (script in scripts) {
            val replayPlan = script.bind(script.parameters.associate { it.name to "replacement" })
            assertNotNull((replayPlan.steps.single().action as PlanAction.Type).on)
            val replayHost = Host(focusedBackgroundInputs("b2", aliasParents = false, focusedInput = 4))
            val replay = PhoneInterpreter(replayHost).run(replayPlan, { 1_000L - replayHost.now })
            assertEquals(PlanOutcome.DONE, replay.outcome)
            assertEquals(listOf(2), replayHost.targets)
            assertEquals("replacement", (replayHost.actions.single() as PlanAction.Type).text)
        }
    }

    @Test fun legacyTargetlessInputKeepsTheExistingCompilerContract() {
        val host = Host(frame(nodes = listOf(UiNode(editable = true, hint = "Query", focused = true,
            bounds = Box(20, 20, 380, 80)))))
        val action = PlanAction.Type("typed value")
        val plan = PhonePlan(listOf(PlanStep(action)))
        val result = PhoneInterpreter(host).run(plan, { 1_000L - host.now }, legacy = true)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(action), host.actions)
        assertEquals(listOf<Int?>(null), host.targets)
        assertEquals(0, host.observes)
        assertNull(result.steps.single().resolved)
        val (prepared, direct) = compileTypedRun(plan, result)
        assertNull(prepared.rejection)
        assertTrue(direct.toString(), direct is PhoneSkillScriptCompiler.Result.Ready)
        for (script in listOf(checkNotNull(prepared.script), (direct as PhoneSkillScriptCompiler.Result.Ready).script)) {
            assertFalse(script.steps.single().containsKey("on"))
            val replay = script.bind(script.parameters.associate { it.name to "replacement" })
            val typed = replay.steps.single().action as PlanAction.Type
            assertNull(typed.on)
            assertEquals("replacement", typed.text)
        }
    }

    @Test fun aSubmittedInputKeepsTheActualUnrecordableScopeWithoutADispatchObservation() {
        data class Page(val frame: RuntimeFrame, val facts: List<BackgroundRuntime.Fact>)
        fun page(id: String, duplicate: Boolean): Page {
            val raw = "甲".repeat(47) + "1234567890123"
            val longWire = BackgroundTree.label(raw, "", false, false, false)
            val short = BackgroundTree.cap(longWire)
            val parents = if (duplicate) listOf(short, raw) else listOf(short)
            val elements = parents.flatMapIndexed { index, parent -> listOf(
                Element(index * 2 + 1, "列表", BackgroundTree.label(parent, "", false, false, false), Region.MIDDLE,
                    isScrollable = true, packageName = "example.app"),
                Element(index * 2 + 2, "输入框", BackgroundTree.label("Query", "Query", false, false, false), Region.MIDDLE,
                    indent = 1, isEditable = true, viewId = "example.app:id/query", inputLabel = "Query",
                    packageName = "example.app"))
            } + (1..3).map { Element(parents.size * 2 + it, "文本", "Other $it", Region.BOTTOM, packageName = "example.app") }
            val text = BackgroundTree.render(id, "Example", true, false, elements, true, false)
            val facts = elements.map { BackgroundRuntime.Fact(it, it.isEditable, false, it.isEditable) }
            return Page(BackgroundRuntime.frame(ScreenSnapshot(id, text, "Example", "example.app"), facts,
                true, 0, true, false), facts)
        }
        val before = page("b1", duplicate = false)
        val fresh = page("b2", duplicate = true)
        var reads = 0
        var actions = 0
        var selected: SelectorResolution.Found? = null
        var acknowledged: TargetInfo? = null
        val plan = PhonePlanParser.parse(mapOf("screen" to "background", "steps" to listOf(mapOf(
            "do" to "type", "text" to "typed value", "submit" to true,
            "on" to mapOf("view_id" to "example.app:id/query", "in" to mapOf("screen" to "b1", "id" to 1))))))
        val host = object : RuntimeHost {
            override fun nowMs() = 0L
            override fun check(): RuntimeStop? = null
            override fun reference(screenId: String) = before.frame.takeIf { it.snapshot.id == screenId }
            override fun observe(): RuntimeDispatch { reads++; return RuntimeDispatch(frame = before.frame) }
            override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
                assertTrue(action is PlanAction.Type && action.submit)
                val selector = checkNotNull(BackgroundDispatchTarget.selector(
                    BackgroundDispatchTarget.selector(checkNotNull(wait.dispatchSelector))))
                selected = PhoneSelector.resolve(selector, fresh.frame.formatted) as SelectorResolution.Found
                val native = (BackgroundTargetMatch.literal(selector, fresh.facts, "example.app", true, 0)
                    as DispatchTargetMatch.Result.Found).target
                assertEquals(2, native.id)
                assertFalse(BackgroundDispatchObservation.requested(Proto.OP_TEXT, true, true, submit = true))
                val actual = TargetInfo("b1", native.id, native.role, native.label, native.packageName, "Example",
                    native.isPassword, native.isSecretField, native.isEditable, native.viewId, native.inputLabel,
                    selectorRecordable = native.selectorRecordable, selectorResolved = native.selectorResolved,
                    selectorResolvedRecordable = native.selectorResolvedRecordable)
                acknowledged = checkNotNull(BackgroundDispatchTarget.target(BackgroundDispatchTarget.target(actual)))
                actions++
                wait.onDispatchTargetObserved?.invoke(checkNotNull(acknowledged))
                return RuntimeDispatch(frame = fresh.frame, inputLabel = "Query", targetSensitive = false, message = "Type done")
            }
            override fun await(frame: RuntimeFrame, wait: RuntimeWait) = RuntimeDispatch(frame = frame)
        }
        val result = PhoneInterpreter(host).run(plan, { 1_000L })
        val (prepared, direct) = compileTypedRun(plan, result)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(1, reads)
        assertEquals(1, actions)
        assertFalse(checkNotNull(selected).recordable)
        assertEquals(false, checkNotNull(acknowledged).selectorRecordable)
        val diagnostic = "receipt=" + result.steps.single().resolved + ", prepared=" + prepared.rejection + ", direct=" + direct
        assertEquals(diagnostic, listOf(PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION,
            PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION), listOf(prepared.rejection,
            (direct as? PhoneSkillScriptCompiler.Result.Rejected)?.reason))
        assertFalse(result.steps.single().targetRecordable)
        assertNull(result.steps.single().resolved)
        assertNull(prepared.script)
    }

    @Test fun aSubmittedInputRecordsItsFreshTargetWithoutADispatchObservation() {
        data class Page(val frame: RuntimeFrame, val facts: List<BackgroundRuntime.Fact>)
        fun page(id: String, changed: Boolean, scoped: Boolean): Page {
            val name = if (changed) "Filter" else "Search"
            fun input(id: Int, name: String, viewId: String?, indent: Int = 0) = Element(id, "输入框",
                BackgroundTree.label(name, name, false, false, false), Region.MIDDLE, indent = indent,
                isEditable = true, packageName = "example.app", viewId = viewId, inputLabel = name)
            val elements = (if (scoped) listOf(
                Element(1, "列表", "Active", Region.MIDDLE, isScrollable = true, packageName = "example.app"),
                input(2, name, "example.app:id/shared", 1),
                Element(3, "列表", "Other", Region.BOTTOM, isScrollable = true, packageName = "example.app"),
                input(4, "Filter", "example.app:id/shared", 1),
            ) else listOf(input(1, name, "example.app:id/${name.lowercase()}"))) +
                (1..3).map { Element((if (scoped) 4 else 1) + it, "文本", "Row $it", Region.BOTTOM,
                    packageName = "example.app") }
            val facts = elements.map { BackgroundRuntime.Fact(it, it.isEditable, false, it.isEditable) }
            val text = BackgroundTree.render(id, "Example", true, false, elements, true, false)
            return Page(BackgroundRuntime.frame(ScreenSnapshot(id, text, "Example", "example.app"),
                facts, true, 0, true, false), facts)
        }
        data class Replay(val outcome: PlanOutcome, val actions: Int, val targets: List<Int?>)
        val oldReplays = mutableListOf<Replay>()
        val actualReplays = mutableListOf<Replay>()
        val expectedTargets = mutableListOf<List<Int?>>()
        for (scoped in listOf(false, true)) {
            val before = page("b1", false, scoped)
            val fresh = page("b2", true, scoped)
            var reads = 0
            var actions = 0
            val selector = if (scoped) mapOf("role" to "input", "in" to mapOf("text" to "Active", "role" to "list"))
                else mapOf("role" to "input")
            val plan = PhonePlanParser.parse(mapOf("screen" to "background", "steps" to listOf(mapOf(
                "do" to "type", "text" to "typed value", "submit" to true, "on" to selector))))
            val host = object : RuntimeHost {
                override fun nowMs() = 0L
                override fun check(): RuntimeStop? = null
                override fun reference(screenId: String) = before.frame.takeIf { it.snapshot.id == screenId }
                override fun observe(): RuntimeDispatch { reads++; return RuntimeDispatch(frame = before.frame) }
                override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
                    assertTrue(action is PlanAction.Type && action.submit)
                    val literal = checkNotNull(BackgroundDispatchTarget.selector(
                        BackgroundDispatchTarget.selector(checkNotNull(wait.dispatchSelector))))
                    val native = (BackgroundTargetMatch.literal(literal, fresh.facts, "example.app", true, 0)
                        as DispatchTargetMatch.Result.Found).target
                    assertEquals(if (scoped) 2 else 1, native.id)
                    assertEquals(true, native.selectorRecordable)
                    assertFalse(BackgroundDispatchObservation.requested(Proto.OP_TEXT, true, true, submit = true))
                    val actual = TargetInfo("b1", native.id, native.role, native.label, native.packageName, "Example",
                        native.isPassword, native.isSecretField, native.isEditable, native.viewId, native.inputLabel,
                        selectorRecordable = native.selectorRecordable, selectorResolved = native.selectorResolved,
                        selectorResolvedRecordable = native.selectorResolvedRecordable)
                    val receipt = checkNotNull(BackgroundDispatchTarget.target(BackgroundDispatchTarget.target(actual)))
                    val canonical = checkNotNull(native.selectorResolved)
                    assertEquals(true, native.selectorResolvedRecordable)
                    assertEquals(canonical.publicLiteral(), canonical)
                    assertEquals(canonical, receipt.selectorResolved)
                    assertEquals(true, receipt.selectorResolvedRecordable)
                    assertEquals(native.id, (PhoneSelector.resolve(canonical, fresh.frame.formatted)
                        as SelectorResolution.Found).element.id)
                    if (scoped) assertNotNull(canonical.within)
                    actions++
                    wait.onDispatchTargetObserved?.invoke(receipt)
                    return RuntimeDispatch(frame = fresh.frame, inputLabel = native.inputLabel, targetSensitive = false)
                }
                override fun await(frame: RuntimeFrame, wait: RuntimeWait) = RuntimeDispatch(frame = frame)
            }
            val result = PhoneInterpreter(host).run(plan, { 1_000L })
            val (prepared, direct) = compileTypedRun(plan, result)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(1, reads)
            assertEquals(1, actions)
            assertNull(prepared.rejection)
            assertTrue(direct.toString(), direct is PhoneSkillScriptCompiler.Result.Ready)
            for (script in listOf(checkNotNull(prepared.script), (direct as PhoneSkillScriptCompiler.Result.Ready).script)) {
                val replayPlan = script.bind(script.parameters.associate { it.name to "replacement" })
                assertTrue((replayPlan.steps.single().action as PlanAction.Type).submit)
                fun replay(page: Page): Replay {
                    val replayHost = Host(page.frame)
                    val replayed = PhoneInterpreter(replayHost).run(replayPlan, { 1_000L - replayHost.now })
                    return Replay(replayed.outcome, replayHost.actions.size, replayHost.targets.toList())
                }
                oldReplays += replay(before)
                actualReplays += replay(fresh)
                expectedTargets += listOf(if (scoped) 2 else 1)
            }
        }
        // Both compilers and both scope shapes ran before either playback assertion.
        assertEquals(List(4) { PlanOutcome.NOT_FOUND }, oldReplays.map { it.outcome })
        assertEquals(List(4) { 0 }, oldReplays.map { it.actions })
        assertEquals(List(4) { PlanOutcome.DONE }, actualReplays.map { it.outcome })
        assertEquals(List(4) { 1 }, actualReplays.map { it.actions })
        assertEquals(expectedTargets, actualReplays.map { it.targets })
    }

    private fun focusedBackgroundInputs(id: String, aliasParents: Boolean, focusedInput: Int): RuntimeFrame {
        val raw = "x".repeat(47) + "1234567890123"
        val wire = BackgroundTree.label(raw, "", filled = false, password = false, secret = false)
        val parents = if (aliasParents) listOf(BackgroundTree.cap(wire), raw) else listOf("Left", "Right")
        val inputId = "example.app:id/query"
        val inputName = checkNotNull(BackgroundTree.inputLabel("Query", null, null, false, inputId))
        val elements = parents.flatMapIndexed { index, parent ->
            val parentId = index * 2 + 1
            val top = 80 + index * 240
            val region = if (index == 0) Region.TOP else Region.MIDDLE
            listOf(Element(parentId, "列表", BackgroundTree.label(parent, "", filled = false,
                password = false, secret = false), region, states = listOf("可滚动"), isScrollable = true,
                viewId = "example.app:id/group", bounds = ElementBounds(0, top, 400, top + 200), packageName = "example.app"),
                Element(parentId + 1, "输入框", BackgroundTree.label(inputName, inputName, filled = false,
                    password = false, secret = false), region, indent = 1,
                    states = if (parentId + 1 == focusedInput) listOf("已聚焦") else emptyList(),
                    isEditable = true, viewId = inputId, inputLabel = inputName,
                    bounds = ElementBounds(20, top + 20, 380, top + 70), packageName = "example.app"))
        }
        val text = BackgroundTree.render(id, "Example", true, false, elements,
            background = true, poorTree = false, overflow = 0, detailed = true, treeComplete = true)
        return BackgroundRuntime.frame(ScreenSnapshot(id, text, "Example", "example.app"), elements.map {
            BackgroundRuntime.Fact(it, clickable = it.isEditable, longClickable = false, focused = it.id == focusedInput)
        }, complete = true, hidden = 0, portrait = true, keyboardUp = false)
    }

    private fun compileTypedRun(plan: PhonePlan, result: PhonePlanResult):
        Pair<PhoneSkillScriptCompiler.RunRecord, PhoneSkillScriptCompiler.Result> {
        val prepared = PhoneSkillScriptCompiler.prepareRun(plan, result).record
        val actual = result.steps.single()
        val trace = PhoneTaskTrace.Snapshot(PhoneTaskTrace.OwnerKey(1, 1), listOf(
            PhoneTaskTrace.Step(PhoneTaskTrace.Action.TYPE, plan.screen, PhoneTaskTrace.Role.INPUT, null,
                PhoneTaskTrace.Receipt.RETURNED_OK, postObservationAvailable = actual.packageAfter != null)),
            ended = true, eligible = true, gap = null)
        val observations = mapOf(1 to PhoneSkillScriptCompiler.Observation(actual.packageAfter,
            actual.satisfiedExpect, inputLabel = actual.inputLabel))
        val direct = PhoneSkillScriptCompiler.compile(trace,
            listOf(PhoneSkillScriptCompiler.Run(plan, result, observations)))
        return prepared to direct
    }

    @Test fun missingFocusIsOnlySkippedForAnOptionalType() {
        for (optional in listOf(false, true)) {
            val host = Host(frame())
            val result = execute(host, PlanStep(PlanAction.Type("new"), optional = optional), tap())
            assertEquals(if (optional) PlanOutcome.DONE else PlanOutcome.NOT_FOUND, result.outcome)
            assertEquals(optional, result.steps.first().skipped)
            assertEquals(if (optional) 1 else 0, host.actions.size)
            assertTrue(host.actions.none { it is PlanAction.Type })
        }
    }

    @Test fun implicitTypingRequiresACompleteViewOfTheFocusedInput() {
        val input = UiNode(editable = true, focused = true, hint = "Search", bounds = Box(0, 10, 200, 60))
        val complete = frame(nodes = listOf(input))
        val after = frame(id = "s2", nodes = listOf(input))
        val clipped = frame(nodes = listOf(input) + (1..100).map { button("row $it " + "x".repeat(40), 200 + it) })
        assertTrue(clipped.formatted.hidden > 0)
        for (seen in listOf(complete, complete.copy(complete = false), complete.copy(targetComplete = false), clipped)) {
            assertEquals(1, seen.formatted.elements.count { it.focused })
            for (on in listOf(null, PlanSelector.Literal(role = "input", text = "Search"))) {
                val host = Host(seen).apply { nextFrames.add(after) }
                val result = execute(host, PlanStep(PlanAction.Type("new", on), optional = true))
                val writes = seen === complete || on != null
                assertEquals(if (writes) PlanOutcome.DONE else PlanOutcome.AMBIGUOUS, result.outcome)
                assertEquals(if (writes) listOf(1) else emptyList<Int>(), host.targets)
                assertEquals(if (writes) after.snapshot.text else seen.snapshot.text, result.screen)
                assertEquals(1, host.observes)
            }
        }
    }

    @Test fun multipleFocusedInputsAreAmbiguousEvenForAnOptionalType() {
        val inputs = listOf(20, 120).map { y -> UiNode(editable = true, hint = "Input $y", focused = true,
            text = "old", bounds = Box(20, y, 380, y + 50)) }
        val host = Host(frame(nodes = inputs))
        val result = execute(host, PlanStep(PlanAction.Type("new"), optional = true))
        assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
        assertEquals(2, result.candidates.size)
        assertTrue(host.actions.isEmpty())
    }

    @Test fun legacySingleStepDelegatesItsOriginalTargetWithoutExtraReads() {
        val host = Host(frame())
        val action = PlanAction.Tap(PlanSelector.Id("s99", 77))
        val result = execute(host, PlanStep(action), legacy = true)
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(action), host.actions)
        assertEquals(0, host.observes)
        assertTrue(host.referenceActionCounts.isEmpty())
    }

    @Test fun conditionsUseSetExistenceAndUniqueTextValues() {
        val duplicate = frame(nodes = listOf(button("same"), button("same", 100)))
        val selector = PlanSelector.Literal(text = "same")
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Exists(selector), duplicate, null))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(selector), duplicate, null))
        assertTrue(RuntimeConditions.check(PlanCondition.TextEquals(selector, "same"), duplicate, null) is ConditionCheck.Ambiguous)
        val input = frame(nodes = listOf(UiNode(editable = true, hint = "Search", text = "value",
            bounds = Box(20, 20, 380, 80))))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.TextEquals(PlanSelector.Literal(role = "input"), "value"), input, null))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.TextEquals(PlanSelector.Literal(role = "input"), "Search"), input, null))
    }

    @Test fun goneNeedsACompleteObservationAndChangedIgnoresScreenNumbers() {
        val before = frame()
        val same = frame("s2")
        val missing = PlanCondition.Gone(PlanSelector.Literal(text = "absent"))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(missing, same, before))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(missing, same.copy(complete = false), before))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Changed, same, before))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Changed, frame("s3", nodes = listOf(button("changed"))), before))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Changed, before, null))
    }

    @Test fun ambiguousContainersDoNotEstablishExistenceOrAbsence() {
        fun row(y: Int) = UiNode(text = "same row", clickable = true, bounds = Box(0, y, 400, y + 100),
            children = listOf(button("next", y + 20)))
        val list = UiNode(scrollable = true, className = "android.widget.ListView", bounds = bounds,
            children = listOf(row(100), row(300)))
        val current = frame(nodes = listOf(list))
        val selector = PlanSelector.Literal(text = "next", within = PlanSelector.Literal(text = "same row"))
        assertTrue(RuntimeConditions.check(PlanCondition.Exists(selector), current, null) is ConditionCheck.Ambiguous)
        assertTrue(RuntimeConditions.check(PlanCondition.Gone(selector), current, null) is ConditionCheck.Ambiguous)
    }

    @Test fun secretOrUnknownInputValuesDoNotEqualAnEmptyString() {
        for (input in listOf(
            UiNode(editable = true, hint = "Search", password = true, text = "secret", bounds = bounds),
            UiNode(editable = true, hint = "Search", text = null, showingHint = false, bounds = bounds),
        )) {
            val current = frame(nodes = listOf(input))
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(
                PlanCondition.TextEquals(PlanSelector.Literal(role = "input"), ""), current, null))
        }
    }

    @Test fun anyAndAllKeepTheirLiteralLogicalMeaning() {
        val current = frame()
        val exists = PlanCondition.Exists(PlanSelector.Literal(text = "next"))
        val missing = PlanCondition.Exists(PlanSelector.Literal(text = "missing"))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.AnyOf(listOf(exists, missing)), current, null))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.AllOf(listOf(exists, missing)), current, null))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.AllOf(listOf(exists, PlanCondition.App("example.app"))), current, null))
    }
}
