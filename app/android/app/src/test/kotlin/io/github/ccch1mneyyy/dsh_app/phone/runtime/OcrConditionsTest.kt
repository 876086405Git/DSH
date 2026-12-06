package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import org.junit.Assert.*
import org.junit.Test

class OcrConditionsTest {
    /** The real formatter produces a V line when downscaling leaves no integer hit point. */
    private fun recognizedFrame(id: String, vararg lines: LocalOcrResult.Line): RuntimeFrame {
        val native = ScreenFormat.format(ScreenInput(id, "Sample", "sample.app", 2, 2, false,
            listOf(UiWindow(1, WindowKind.APP, "sample.app", null, Box(0, 0, 2, 2),
                UiNode(bounds = Box(0, 0, 2, 2))))))
        val ocr = LocalOcrVisual.format(LocalOcrResult.Recognized(lines.toList()), 2, 2,
            VisualBounds(0, 0, 2, 2), ImageGeometry(0, 0, .5f, .5f, 1, 1))
            .numbered(1, 1, "sample.app")
        val text = native.text + "\n" + ocr.text
        return RuntimeFrame(ScreenSnapshot(id, text, "Sample", "sample.app"),
            ocr.appendTo(native, text), emptyList(), complete = true)
    }

    private fun visual(text: String) = LocalOcrResult.Line(text, 0, 0, 1, 1)
    private fun readOnly(text: String) = LocalOcrResult.Line(text, 1, 1, 2, 2)

    private class HistoryHost(publicFrames: List<RuntimeFrame>) : RuntimeHost {
        val remainingFrames = java.util.ArrayDeque(publicFrames)
        var reads = 0
        var waits = 0
        var time = 0L
        val checks = mutableListOf<ConditionCheck>()
        override fun nowMs() = time
        override fun check(): RuntimeStop? = null
        override fun observe(): RuntimeDispatch {
            reads++
            time++
            return RuntimeDispatch(frame = remainingFrames.removeFirst(), waitEventCount = 0, treeNodeVisits = 1)
        }
        override fun reference(screenId: String): RuntimeFrame? = null
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch =
            error("read/wait must not dispatch input")
        override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
            waits++
            // This accepted private sample has complete native coverage, but performs no OCR.
            val native = RuntimeFrame(frame.snapshot.copy(id = "s0", text = "native sample"),
                FormattedScreen("native sample", emptyList(), 0, true, emptySet(), 0),
                emptyList(), complete = true)
            val check = checkNotNull(wait.condition).invoke(native)
            checks += check
            time += 10
            return RuntimeDispatch(frame = native, waitMs = 10,
                waitedFor = if (check == ConditionCheck.Pending) WaitedFor.TIMEOUT else WaitedFor.EXPECT,
                waitEventCount = 0, treeNodeVisits = 1)
        }
    }

    @Test fun currentReadOnlyOcrTextPreventsAnUnqualifiedGoneWithoutCreatingATarget() {
        val current = recognizedFrame("s1", readOnly("Footer"))
        assertTrue(current.snapshot.text.contains("V1 \"Footer\""))
        assertFalse(current.snapshot.text.contains("point="))
        assertTrue(current.formatted.elements.isEmpty())
        assertTrue(current.complete)
        assertEquals(0, current.formatted.hidden)
        val bare = PlanSelector.Literal(text = "Footer")
        assertEquals(SelectorResolution.NotFound, PhoneSelector.resolve(bare, current.formatted))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Exists(bare), current, null))
        assertEquals(listOf(ConditionCheck.Pending, ConditionCheck.Pending), listOf(null, 0).map { index ->
            RuntimeConditions.check(PlanCondition.Gone(bare.copy(index = index)), current, null)
        })
    }

    @Test fun unrelatedNumberedOcrCannotMakeAVisibleReadOnlyTextGoneInThePublicPrecheck() {
        val current = recognizedFrame("s1", visual("Unrelated"), readOnly("Footer"))
        assertEquals(listOf("Unrelated"), current.formatted.elements.map { it.label })
        assertTrue(current.snapshot.text.contains("V2 \"Footer\""))
        val host = HistoryHost(listOf(current))
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(PlanStep(
            PlanAction.Wait(PlanCondition.Gone(PlanSelector.Literal(text = "Footer"))), timeoutMs = 10))), { 1000 - host.time })
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(1, host.reads)
        assertEquals(1, host.waits)
        assertEquals(listOf(ConditionCheck.Pending), host.checks)
    }

    private fun historyResult(first: RuntimeFrame, last: RuntimeFrame,
                              selector: PlanSelector = PlanSelector.Literal(text = "Continue")): Pair<PhonePlanResult, HistoryHost> {
        val host = HistoryHost(listOf(first, recognizedFrame("s2"), last))
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(
            PlanStep(PlanAction.Read), PlanStep(PlanAction.Read),
            PlanStep(PlanAction.Wait(PlanCondition.Gone(selector)), timeoutMs = 10))), { 1000 - host.time })
        return result to host
    }

    @Test fun interveningReadsCannotEraseTheTargetOcrOriginBeforeNativePolling() {
        val (result, host) = historyResult(recognizedFrame("s1", visual("Continue")), recognizedFrame("s3"))
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(3, result.stoppedAt)
        assertEquals(3, host.reads)
        assertEquals(1, host.waits)
        assertEquals(listOf(ConditionCheck.Pending), host.checks)
    }

    @Test fun interveningReadsCannotEraseTheTargetOcrOriginBeforeThePublicPrecheck() {
        val (result, host) = historyResult(recognizedFrame("s1", visual("Continue")),
            recognizedFrame("s3", visual("Unrelated")))
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(3, result.stoppedAt)
        assertEquals(3, host.reads)
        assertEquals(1, host.waits)
        assertEquals(listOf(ConditionCheck.Pending), host.checks)
    }

    @Test fun readOnlyOcrOriginAlsoSurvivesInterveningReads() {
        val (result, host) = historyResult(recognizedFrame("s1", readOnly("Continue")), recognizedFrame("s3"))
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(3, host.reads)
        assertEquals(1, host.waits)
        assertEquals(listOf(ConditionCheck.Pending), host.checks)
    }

    @Test fun anUnrelatedOcrHistoryDoesNotRemoveNativeAbsenceEvidence() {
        val (result, host) = historyResult(recognizedFrame("s1", visual("Unrelated")),
            recognizedFrame("s3", visual("Other")))
        assertEquals(PlanOutcome.DONE, result.outcome)
        assertEquals(3, host.reads)
        assertEquals(0, host.waits)
    }

    @Test fun readOnlyTextDoesNotInventNativeAttributesOrAncestry() {
        val current = recognizedFrame("s1", readOnly("Footer"))
        val bare = PlanSelector.Literal(text = "Footer")
        for (qualified in listOf(bare.copy(viewId = "sample.app:id/footer"), bare.copy(desc = "Footer"),
            bare.copy(role = "button"), bare.copy(within = PlanSelector.Literal(text = "Container")))) {
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Gone(qualified), current, null))
        }
        val fake = frame().copy(snapshot = frame().snapshot.copy(text = "V1 \"Footer\" [只读文字，未提供点击点]"))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Gone(bare), fake, null))
    }

    @Test fun numberedOcrHistoryUsesTheActualMixedSelectorIndexAndAmbiguity() {
        val native = frame("Continue")
        val ocr = frame("Continue", ocr = true, elementId = 2).formatted.elements.single()
        val combined = native.copy(formatted = FormattedScreen("mixed", native.formatted.elements + ocr,
            2, false, native.formatted.keys + ocr.key, 0))
        for (index in listOf(null, 0, 1, 2)) {
            val (result, host) = historyResult(combined, recognizedFrame("s3", visual("Unrelated")),
                PlanSelector.Literal(text = "Continue", index = index))
            val selectedOcr = index == null || index == 1
            assertEquals("index=$index", if (selectedOcr) PlanOutcome.EXPECT_FAILED else PlanOutcome.DONE, result.outcome)
            assertEquals(3, host.reads)
            assertEquals(if (selectedOcr) 1 else 0, host.waits)
        }
    }

    @Test fun futureNestedGoneKeepsItsOriginWithoutReplacingTheChangedBaseline() {
        val host = HistoryHost(listOf(recognizedFrame("s1", visual("Continue")), recognizedFrame("s2"), frame("new native")))
        val until = PlanCondition.AllOf(listOf(PlanCondition.Changed, PlanCondition.AnyOf(listOf(
            PlanCondition.Gone(PlanSelector.Literal(text = "Continue")), PlanCondition.App("another.app")))))
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(PlanStep(PlanAction.Read), PlanStep(PlanAction.Read),
            PlanStep(PlanAction.Wait(until), timeoutMs = 10))), { 1000 - host.time })
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(3, host.reads)
        assertEquals(1, host.waits)
        assertEquals(listOf(ConditionCheck.Pending), host.checks)
    }

    @Test fun ocrHistoryEndsWithTheInvocationInsteadOfFollowingTheInterpreter() {
        val host = HistoryHost(listOf(recognizedFrame("s1", visual("Continue")), recognizedFrame("s2"),
            recognizedFrame("s3", visual("Unrelated"))))
        val interpreter = PhoneInterpreter(host)
        val wait = PlanStep(PlanAction.Wait(PlanCondition.Gone(PlanSelector.Literal(text = "Continue"))), timeoutMs = 10)
        assertEquals(PlanOutcome.EXPECT_FAILED, interpreter.run(PhonePlan(listOf(PlanStep(PlanAction.Read), wait)),
            { 1000 - host.time }).outcome)
        assertEquals(PlanOutcome.DONE, interpreter.run(PhonePlan(listOf(wait)), { 1000 - host.time }).outcome)
        assertEquals(3, host.reads)
        assertEquals(1, host.waits)
    }

    private fun frame(text: String? = null, ocr: Boolean = false, id: String = "s1", elementId: Int = 1): RuntimeFrame {
        val elements = text?.let { listOf(ScreenElement(
            id = elementId, windowId = 1, packageName = "sample.app", ref = if (ocr) -1 else 1,
            kind = ElementKind.ITEM, role = if (ocr) "文字区域" else "文本", label = it, fullText = it,
            bounds = Box(0, 0, 100, 20), clickable = false, longClickable = false, editable = false,
            password = false, secret = false, checkable = false, scroll = 0, horizontal = false,
            viewId = null, sensitiveWord = null, listId = null, parentId = null,
            fingerprint = "region|$it", key = it, coordinate = if (ocr) 0 to 0 else null,
            ocrText = it.takeIf { ocr },
        )) }.orEmpty()
        val formatted = FormattedScreen(text.orEmpty(), elements, elements.size, false,
            elements.map { it.key }.toSet(), 0)
        return RuntimeFrame(ScreenSnapshot(id, formatted.text, "Sample", "sample.app"),
            formatted, elements.map { it.observationKey }, true)
    }

    @Test fun missingBoundOcrRegionIsNotEvidenceThatTheTextDisappeared() {
        val before = frame("Continue", ocr = true)
        val bound = checkNotNull(PhoneSelector.bind(PlanSelector.Id("s1", 1), "s1", before.formatted))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(bound), frame(), null))
    }

    @Test fun nativeReadWithoutOcrCannotSatisfyGoneForPreviouslyRecognizedText() {
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(
            PlanCondition.Gone(PlanSelector.Literal(text = "Continue")), frame(), frame("Continue", ocr = true)))
    }

    @Test fun disappearanceOfAnOrdinaryNativeElementKeepsItsExistingMeaning() {
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(
            PlanCondition.Gone(PlanSelector.Literal(text = "Continue")), frame(), frame("Continue")))
    }

    @Test fun unrelatedVisualTextDoesNotRemoveNativeDisappearanceEvidence() {
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(
            PlanCondition.Gone(PlanSelector.Literal(text = "Native control")),
            frame("Visual text", ocr = true), frame("Native control")))
    }

    @Test fun nestedConditionsKeepOcrSourceSeparateFromTheFreshChangedBaseline() {
        val gone = PlanCondition.Gone(PlanSelector.Literal(text = "Continue"))
        val condition = PlanCondition.AllOf(listOf(PlanCondition.Changed,
            PlanCondition.AnyOf(listOf(gone, PlanCondition.App("another.app")))))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(condition,
            frame("after"), frame("before"), listOf(frame("Continue", ocr = true))))
    }

    @Test fun waitingFreshReadDoesNotLoseThePreviousOcrSource() {
        val observations = java.util.ArrayDeque(listOf(frame("Continue", ocr = true), frame(id = "s2")))
        var time = 0L
        var condition: ConditionCheck? = null
        val host = object : RuntimeHost {
            override fun nowMs() = time
            override fun check(): RuntimeStop? = null
            override fun observe() = RuntimeDispatch(frame = observations.removeFirst())
            override fun reference(screenId: String): RuntimeFrame? = null
            override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch =
                error("read/wait must not dispatch input")
            override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
                condition = wait.condition!!.invoke(frame)
                time += 10
                return RuntimeDispatch(frame = frame, waitMs = 10,
                    waitedFor = if (condition == ConditionCheck.Pending) WaitedFor.TIMEOUT else WaitedFor.EXPECT)
            }
        }
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(PlanStep(PlanAction.Read),
            PlanStep(PlanAction.Wait(PlanCondition.Gone(PlanSelector.Literal(text = "Continue"))), timeoutMs = 10))), { 1000 - time })
        assertEquals(ConditionCheck.Pending, condition)
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(2, result.stoppedAt)
        assertTrue(observations.isEmpty())
    }

    @Test fun recognizedTextStillSupportsPositiveConditionsWithoutCompleteCoverage() {
        val current = frame("Continue", ocr = true).copy(complete = false)
        val selector = PlanSelector.Literal(text = "Continue", role = "文字区域")
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Exists(selector), current, null))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.TextEquals(selector, "Continue"), current, null))
    }

    private class NativeWaitHost(val publicFrame: RuntimeFrame) : RuntimeHost {
        var reads = 0
        var waits = 0
        private var time = 0L
        override fun nowMs() = time
        override fun check(): RuntimeStop? = null
        override fun observe(): RuntimeDispatch {
            reads++
            return RuntimeDispatch(frame = publicFrame, waitEventCount = 0, treeNodeVisits = 1)
        }
        override fun reference(screenId: String): RuntimeFrame? = null
        override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch =
            error("read/wait must not dispatch input")
        override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
            waits++
            time += 10
            // Private native waits do not recognize text from screenshots.
            val native = frame.copy(formatted = FormattedScreen("", emptyList(), 0, true, emptySet(), 0))
            return RuntimeDispatch(frame = native, waitMs = 10, waitedFor = WaitedFor.TIMEOUT,
                waitEventCount = 0, treeNodeVisits = 1)
        }
    }

    @Test fun readChecksItsFreshPublicOcrBeforeStartingANativeOnlyWait() {
        val host = NativeWaitHost(frame("Continue", ocr = true).copy(complete = false))
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(PlanStep(PlanAction.Read,
            expect = PlanCondition.Exists(PlanSelector.Literal(text = "Continue")), timeoutMs = 10))), { 1000 })
        assertEquals(PlanOutcome.STOPPED, result.outcome)
        assertTrue(result.steps.single().completed)
        assertEquals(host.publicFrame.snapshot.text, result.screen)
        assertTrue(result.message.orEmpty().contains("尚不能确认计划完成"))
        assertEquals(1, host.reads)
        assertEquals(0, host.waits)
        assertEquals(0L, result.steps.single().waitMs)
        assertEquals(WaitedFor.EXPECT, result.steps.single().waitedFor)
        assertEquals(1L, result.steps.single().treeNodeVisits)
    }

    @Test fun waitChecksNestedPositiveConditionsOnItsFreshPublicOcr() {
        val selector = PlanSelector.Literal(text = "Continue", role = "文字区域")
        val condition = PlanCondition.AllOf(listOf(PlanCondition.App("sample.app"),
            PlanCondition.AnyOf(listOf(PlanCondition.TextEquals(selector, "Continue"),
                PlanCondition.App("absent.app")))))
        val host = NativeWaitHost(frame("Continue", ocr = true).copy(complete = false))
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(
            PlanStep(PlanAction.Wait(condition), timeoutMs = 10))), { 1000 })
        assertEquals(PlanOutcome.STOPPED, result.outcome)
        assertTrue(result.steps.single().completed)
        assertEquals(host.publicFrame.snapshot.text, result.screen)
        assertTrue(result.message.orEmpty().contains("尚不能确认计划完成"))
        assertEquals(1, host.reads)
        assertEquals(0, host.waits)
        assertEquals(WaitedFor.EXPECT, result.steps.single().waitedFor)
    }

    @Test fun freshPublicReadDoesNotSatisfyChangedAgainstItself() {
        val host = NativeWaitHost(frame("Continue", ocr = true))
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(
            PlanStep(PlanAction.Wait(PlanCondition.Changed), timeoutMs = 10))), { 1000 })
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(1, host.reads)
        assertEquals(1, host.waits)
    }

    @Test fun ambiguousFreshOcrStopsBeforeNativePollingCanEraseItsCandidates() {
        val first = frame("Continue", ocr = true)
        val second = frame("Continue", ocr = true, elementId = 2).formatted.elements.single()
        val ambiguous = first.copy(formatted = FormattedScreen(first.formatted.text,
            first.formatted.elements + second, 2, false, first.formatted.keys, 0))
        val host = NativeWaitHost(ambiguous)
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(PlanStep(PlanAction.Wait(
            PlanCondition.TextEquals(PlanSelector.Literal(text = "Continue"), "Continue")), timeoutMs = 10))), { 1000 })
        assertEquals(PlanOutcome.AMBIGUOUS, result.outcome)
        assertEquals(2, result.candidates.size)
        assertEquals(1, host.reads)
        assertEquals(0, host.waits)
    }
}
