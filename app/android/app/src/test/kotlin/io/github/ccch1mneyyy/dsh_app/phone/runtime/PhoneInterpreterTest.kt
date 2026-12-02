package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenInput
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiNode
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiWindow
import io.github.ccch1mneyyy.dsh_app.phone.a11y.WindowKind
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
        var platformFailureAt: Int? = null
        var interruptDelay = 0L
        var awaits = 0
        var observes = 0
        var checks = 0
        var haltAtCheck: Int? = null
        var observeFailure: RuntimeStop? = null
        var dispatchFailure: RuntimeStop? = null
        var dispatchObservation: (() -> RuntimeFrame?)? = null
        var collection: String? = null
        var observeTreeNodes: Long? = null
        var observeWaitEvents: Long? = 0
        var dispatchTreeNodes: Long? = null
        var waitEvents: Long? = null
        val actions = mutableListOf<PlanAction>()
        val targets = mutableListOf<Int?>()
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
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
            actions += action
            targets += target?.id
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
            return await(current, wait).copy(output = collection.takeIf { action is PlanAction.Collect },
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
            val delay = if (check == ConditionCheck.Pending) wait.timeoutMs ?: 20 else 5L
            val waited = minOf(delay, wait.remainingMs())
            now += waited
            return RuntimeDispatch(frame = current, waitMs = waited,
                waitedFor = if (check == ConditionCheck.Pending) WaitedFor.TIMEOUT
                    else if (check != null) WaitedFor.EXPECT else WaitedFor.STABLE,
                waitEventCount = waitEvents, treeNodeVisits = dispatchTreeNodes)
        }
    }
    private fun execute(host: Host, vararg steps: PlanStep, budget: Long = 1_000, legacy: Boolean = false) =
        PhoneInterpreter(host).run(PhonePlan(steps.toList()), { budget - host.now }, legacy)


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

    @Test fun directGoneDispatchEvidenceRequiresProvenPresenceOrAbsence() {
        val expected = PlanCondition.Gone(PlanSelector.Literal(text = "Draft", index = 0))
        val present = frame(nodes = listOf(button("next"), button("Draft", 100)))
        val absent = frame()
        val hidden = absent.copy(formatted = FormattedScreen(absent.formatted.text,
            absent.formatted.elements, absent.formatted.textNodes, absent.formatted.poorTree,
            absent.formatted.keys, hidden = 1))
        var publicResult: Map<String, Any?>? = null
        for ((observed, fact) in listOf(absent to true, present to false, null to null,
            absent.copy(complete = false) to null, hidden to null, present.copy(complete = false) to false)) {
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

    @Test fun dispatchExpectationStaysUnknownForNonActionAndCompositeExpectations() {
        val expected = PlanCondition.Exists(PlanSelector.Literal(text = "next"))
        val gone = PlanCondition.Gone(PlanSelector.Literal(text = "absent"))
        val current = frame()
        for (step in listOf(PlanStep(PlanAction.Read, expected),
            PlanStep(PlanAction.Wait(expected), expected),
            PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK), expected),
            PlanStep(PlanAction.Open(OpenTarget.App("example.app")), expected),
            PlanStep(PlanAction.Collect(PlanSelector.Literal(text = "next")), expected),
            PlanStep(PlanAction.Type("value", PlanSelector.Literal(text = "next"), submit = true), expected),
            tap(expect = PlanCondition.AnyOf(listOf(expected, PlanCondition.App("other.app")))),
            PlanStep(PlanAction.Scroll(PhoneAction.Direction.DOWN), gone),
            PlanStep(PlanAction.Type("value", PlanSelector.Literal(text = "next")), gone),
            tap(expect = PlanCondition.AnyOf(listOf(gone, PlanCondition.App("other.app")))),
            tap(expect = PlanCondition.AllOf(listOf(gone, expected))))) {
            val host = Host(current).apply { dispatchObservation = { current } }
            val result = execute(host, step)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertNull(result.steps.single().expectMetAtDispatch)
        }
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

    @Test fun onlyAnAbsentOptionalTargetIsSkipped() {
        val host = Host(frame())
        val result = execute(host, tap("dismiss", PlanCondition.Exists(PlanSelector.Literal(text = "also absent")), true), tap())
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(listOf(true, false), result.steps.map { it.skipped })
        assertEquals(WaitedFor.NONE, result.steps.first().waitedFor)
        assertEquals(1, host.actions.size)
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
        assertTrue(host.actions.all { (it as PlanAction.Tap).on is PlanSelector.Literal })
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
        assertNull(result.steps.last().output)
        assertTrue(result.steps.all { it.satisfiedUntil == null })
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
