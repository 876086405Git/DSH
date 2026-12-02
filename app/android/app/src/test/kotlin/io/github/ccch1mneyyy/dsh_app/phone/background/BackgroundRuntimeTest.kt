package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class BackgroundRuntimeTest {
    private fun fact(id: Int, label: String = "item", indent: Int = 0, list: Boolean = false,
                     input: Boolean = false, focused: Boolean = false, password: Boolean = false,
                     secret: Boolean = false, marked: Boolean = false) = BackgroundRuntime.Fact(
        Element(id, if (list) "列表" else if (input) "输入框" else "按钮", label, Region.MIDDLE,
            indent = indent, isScrollable = list, isEditable = input, isPassword = password,
            isSecretField = secret, isNew = marked), clickable = !list && !input, longClickable = false, focused = focused)

    private fun frame(facts: List<BackgroundRuntime.Fact>, complete: Boolean = true, hidden: Int = 0,
                      id: String = "b1", keyboard: Boolean? = false, secure: Boolean = false) =
        BackgroundRuntime.frame(ScreenSnapshot(id, "screen $id", "Example", "example.app", secure = secure),
            facts, complete, hidden, true, keyboard)

    @Test fun theSameFreshSensitiveCaptureRefusesBeforeDispatchAndPublishesARealId() {
        for (secure in listOf(false, true)) {
            val fresh = frame(listOf(fact(1, input = true, password = !secure)), id = "b0", secure = secure)
            var reads = 0; var publications = 0; var dispatches = 0
            var accepted: RuntimeFrame? = null
            val wait = RuntimeWait({ 1_000 }, onBeforeDispatch = { accepted = it }, stopOnSensitive = true)
            val refused = BackgroundRuntime.beforeDispatch(wait, read = { reads++; fresh }, frame = { it }, publish = {
                publications++
                assertSame(fresh, it)
                it.snapshot.copy(id = "b7")
            })
            val result = refused ?: run { dispatches++; ActionResult(true, "dispatched") }
            assertFalse(result.ok)
            assertEquals("b7", result.screen?.id)
            assertSame(fresh, accepted)
            assertEquals(1, reads)
            assertEquals(1, publications)
            assertEquals(0, dispatches)
        }
    }

    @Test fun normalFreshBaselineKeepsOneReadAndOneDispatchWithoutPublishingAnIntermediateId() {
        val fresh = frame(listOf(fact(1)), id = "b0")
        var reads = 0; var dispatches = 0; var accepted = 0
        val wait = RuntimeWait({ 1_000 }, onBeforeDispatch = { assertSame(fresh, it); accepted++ }, stopOnSensitive = true)
        val refused = BackgroundRuntime.beforeDispatch(wait, read = { reads++; fresh }, frame = { it },
            publish = { error("normal baseline is private") })
        val result = refused ?: run { dispatches++; ActionResult(true, "dispatched") }
        assertTrue(result.ok)
        assertEquals(1, reads)
        assertEquals(1, accepted)
        assertEquals(1, dispatches)
    }

    @Test fun theRunSensitiveFlagAloneDoesNotAddAFreshReadWithoutChanged() {
        assertNull(BackgroundRuntime.beforeDispatch<RuntimeFrame>(RuntimeWait({ 1_000 }, stopOnSensitive = true),
            read = { error("unrequested pre-read") }, frame = { it }, publish = { error("unrequested publication") }))
        val fresh = frame(listOf(fact(1, password = true)), id = "b0")
        var accepted = 0
        assertNull(BackgroundRuntime.beforeDispatch(RuntimeWait({ 1_000 }, onBeforeDispatch = { accepted++ }),
            read = { fresh }, frame = { it }, publish = { error("legacy request must not add a refusal") }))
        assertEquals(1, accepted)
    }

    @Test fun anUnavailableFreshBaselineCannotBorrowOldSensitiveStateOrAddARefusal() {
        var reads = 0; var accepted = 0
        val wait = RuntimeWait({ 1_000 }, onBeforeDispatch = { assertNull(it); accepted++ }, stopOnSensitive = true)
        assertNull(BackgroundRuntime.beforeDispatch<RuntimeFrame>(wait, read = { reads++; null }, frame = { it },
            publish = { error("no captured observation") }))
        assertEquals(1, reads)
        assertEquals(1, accepted)
    }

    @Test fun onlyTransmittedListIndentationCreatesAncestorRelations() {
        val current = frame(listOf(fact(1, "outer", list = true), fact(2, "inner", 1, list = true),
            fact(3, "same", 2), fact(4, "same", 1), fact(5, "same")))
        assertEquals(listOf(null, 1, 2, 1, null), current.formatted.elements.map { it.listId })
        assertTrue(current.formatted.elements.all { it.parentId == null })
        val found = PhoneSelector.resolve(PlanSelector.Literal(text = "same",
            within = PlanSelector.Literal(text = "inner")), current.formatted) as SelectorResolution.Found
        assertEquals(3, found.element.id)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = "same"), current.formatted) is SelectorResolution.Ambiguous)
    }

    @Test fun anInputLabelNeverBecomesAnInventedValueOrDescription() {
        val current = frame(listOf(fact(1, "visible input text", input = true, focused = true)))
        val input = current.formatted.elements.single()
        assertTrue(input.focused)
        assertNull(input.value)
        assertNull(input.description)
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(
            PlanCondition.TextEquals(PlanSelector.Literal(role = "input"), "visible input text"), current, null))
        assertEquals(SelectorResolution.NotFound,
            PhoneSelector.resolve(PlanSelector.Literal(desc = "visible input text"), current.formatted))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(
            PlanCondition.TextEquals(PlanSelector.Literal(role = "input"), ""), frame(listOf(fact(1, "", input = true))), null))
    }

    @Test fun knownPasswordOrSecretFlagsSurviveTheAdaptation() {
        for (password in listOf(false, true)) {
            val current = frame(listOf(fact(1, input = true, password = password, secret = !password)))
            assertTrue(current.hasSecretFields)
            assertNull(current.formatted.elements.single().value)
        }
        assertFalse(frame(listOf(fact(1))).hasSecretFields)
        assertNull(frame(listOf(fact(1))).treeNodeVisits)
    }

    @Test fun absenceNeedsACompleteUntruncatedKnownApplicationRead() {
        val gone = PlanCondition.Gone(PlanSelector.Literal(text = "absent"))
        for (current in listOf(frame(emptyList(), complete = false), frame(emptyList(), hidden = 2),
            frame(emptyList(), secure = true), BackgroundRuntime.frame(
                ScreenSnapshot("b1", "no app", null, null), emptyList(), true, 0, null, null))) {
            assertFalse(current.complete)
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(gone, current, null))
        }
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(gone, frame(emptyList()), null))
    }

    @Test fun keysIgnorePublicationIdsAndNewMarkersButKeepKeyboardAndVisibleState() {
        val original = frame(listOf(fact(1)))
        val republished = frame(listOf(fact(1, marked = true)), id = "b9")
        assertEquals(original.observationKeys, republished.observationKeys)
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Changed, republished, original))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Changed,
            frame(listOf(fact(1)), keyboard = true), original))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Changed,
            frame(listOf(fact(1, "different"))), original))
    }

    @Test fun anAlreadyMetPostreadDoesNotSleepOrRequestAnotherRead() {
        val result = BackgroundRuntime.poll("ready", 3_000, { 10_000 }, { 0 },
            sleep = { error("extra sleep") }, cancelled = { false }, read = { error("extra read") },
            condition = { ConditionCheck.Met })
        assertEquals("ready", result.value)
        assertEquals(0L, result.waitMs)
        assertEquals(WaitedFor.EXPECT, result.waitedFor)
    }

    @Test fun ambiguousConditionsReturnTheirCandidatesWithoutAnotherSample() {
        val candidates = listOf(PlanCandidate(1, "same", "button"), PlanCandidate(2, "same", "button"))
        val result = BackgroundRuntime.poll("ambiguous", 3_000, { 10_000 }, { 0 },
            sleep = { error("extra sleep") }, cancelled = { false }, read = { error("extra read") },
            condition = { ConditionCheck.Ambiguous(candidates) })
        assertEquals(candidates, result.candidates)
        assertEquals(WaitedFor.EXPECT, result.waitedFor)
    }

    @Test fun pendingConditionsUseBoundedQuarterSecondSampling() {
        var time = 0L
        var reads = 0
        val sleeps = mutableListOf<Long>()
        val result = BackgroundRuntime.poll(0, 3_000, { 10_000 - time }, { time },
            sleep = { sleeps += it; time += it }, cancelled = { false }, read = { ++reads },
            condition = { if (it == 2) ConditionCheck.Met else ConditionCheck.Pending })
        assertEquals(listOf(250L, 250L), sleeps)
        assertEquals(2, reads)
        assertEquals(2, result.value)
        assertEquals(500L, result.waitMs)
        assertEquals(WaitedFor.EXPECT, result.waitedFor)
    }

    @Test fun aMissingPostreadStartsWithAReadAndDoesNotAddAFixedDelay() {
        var reads = 0
        val result = BackgroundRuntime.poll<String>(null, 3_000, { 10_000 }, { 0 },
            sleep = { error("extra sleep") }, cancelled = { false }, read = { reads++; "ready" },
            condition = { ConditionCheck.Met })
        assertEquals(1, reads)
        assertEquals("ready", result.value)
        assertEquals(0L, result.waitMs)
    }

    @Test fun anIncompleteDefaultPostreadCannotEstablishGoneBeforeTheDetailSample() {
        var time = 0L
        var reads = 0
        val gone = PlanCondition.Gone(PlanSelector.Literal(text = "absent"))
        val result = BackgroundRuntime.poll(frame(emptyList(), complete = false), 3_000, { 10_000 - time }, { time },
            sleep = { time += it }, cancelled = { false }, read = { reads++; frame(emptyList(), complete = true) },
            condition = { RuntimeConditions.check(gone, it, null) })
        assertEquals(1, reads)
        assertEquals(250L, result.waitMs)
        assertTrue(checkNotNull(result.value).complete)
    }

    @Test fun theStepDeadlineStopsSamplingWithoutInventingStability() {
        var time = 0L
        var reads = 0
        var checks = 0
        val sleeps = mutableListOf<Long>()
        val result = BackgroundRuntime.poll(0, 600, { 10_000 - time }, { time },
            sleep = { sleeps += it; time += it }, cancelled = { false }, read = { ++reads },
            condition = { checks++; ConditionCheck.Pending })
        assertEquals(listOf(250L, 250L, 100L), sleeps)
        assertEquals(2, reads)
        assertEquals(3, checks) // Initial reply plus the two actual reads; none at the expired deadline.
        assertEquals(600L, result.waitMs)
        assertEquals(WaitedFor.TIMEOUT, result.waitedFor)
    }

    @Test fun cancellationOrTotalBudgetExpiryPreventsTheNextRead() {
        for (cancel in listOf(false, true)) {
            var time = 0L
            var cancelled = false
            assertThrows(InterruptedException::class.java) {
                BackgroundRuntime.poll(0, 3_000, { if (cancel) 10_000 else 100 - time }, { time },
                    sleep = { time += it; cancelled = cancel }, cancelled = { cancelled },
                    read = { error("read after cancellation") }, condition = { ConditionCheck.Pending })
            }
            assertEquals(if (cancel) 250L else 100L, time)
        }
    }

    @Test fun aChangedBackgroundPageNeedsTwoMatchingSamplesBeforeTheOldDelay() {
        var time = 0L; var reads = 0
        val before = frame(listOf(fact(1, "before dispatch")))
        val after = frame(listOf(fact(1, "new page")))
        val result = BackgroundRuntime.poll(after, 3_000, { 10_000 - time }, { time },
            sleep = { time += it }, cancelled = { false }, read = { reads++; after },
            same = BackgroundRuntime::same, changed = { BackgroundRuntime.changed(before, it) })
        assertEquals(100L, time)
        assertEquals(1, reads)
        assertSame(after, result.value)
        assertEquals(WaitedFor.STABLE, result.waitedFor)
    }

    @Test fun incompleteOrCanvasEvidenceKeepsTheOriginalAllowanceWithoutAddingARefusal() {
        val before = frame(listOf(fact(1, "before")))
        val after = frame(listOf(fact(1, "after")))
        val partialBefore = before.copy(complete = false)
        val partialAfter = after.copy(complete = false)
        val canvas = after.copy(snapshot = after.snapshot.copy(poorTree = true))
        for ((baseline, current) in listOf(null to after, partialBefore to after, before to partialAfter, before to canvas)) {
            assertFalse(BackgroundRuntime.changed(baseline, current))
            var time = 0L; var reads = 0
            val result = BackgroundRuntime.poll(current, 3_000, { 10_000 - time }, { time },
                sleep = { time += it }, cancelled = { false }, read = { reads++; current },
                same = BackgroundRuntime::same, changed = { BackgroundRuntime.changed(baseline, it) })
            assertEquals(250L, time)
            assertEquals(1, reads)
            assertSame(current, result.value)
            assertEquals(WaitedFor.STABLE, result.waitedFor)
        }
        assertFalse(BackgroundRuntime.same(partialAfter, partialAfter))
        assertFalse(BackgroundRuntime.same(canvas, canvas))
    }

    @Test fun aPreviouslyPublishedPageCannotReplaceTheFreshDispatchBaseline() {
        var time = 0L; var reads = 0
        val published = "old published page"
        val before = "page already changed before dispatch"
        assertNotEquals(published, before)
        val result = BackgroundRuntime.poll(before, 3_000, { 10_000 - time }, { time },
            sleep = { time += it }, cancelled = { false }, read = {
                reads++
                if (time < 200) before else "response"
            }, changed = { it != before })
        assertEquals("response", result.value)
        assertEquals(350L, time)
        assertEquals(2, reads)
        assertEquals(WaitedFor.STABLE, result.waitedFor)
    }

    @Test fun noResponseAndUnknownBaselinesKeepEachOriginalAllowance() {
        for (first in listOf(200L, 250L, 300L)) {
            for (before in listOf<String?>("same page", null)) {
                var time = 0L; var reads = 0
                val result = BackgroundRuntime.poll("same page", 3_000, { 10_000 - time }, { time },
                    sleep = { time += it }, cancelled = { false }, read = { reads++; "same page" },
                    firstMs = first, changed = { before != null && before != it })
                assertEquals(first, time)
                assertEquals(if (first > 250) 2 else 1, reads)
                assertEquals(WaitedFor.STABLE, result.waitedFor)
            }
        }
    }

    @Test fun aChangingResponseMustSettleAndDoesNotReuseAnEarlierEqualPair() {
        var time = 0L; var reads = 0
        val result = BackgroundRuntime.poll("loading", 3_000, { 10_000 - time }, { time },
            sleep = { time += it }, cancelled = { false }, read = {
                reads++
                if (time < 200) "loading $time" else "ready"
            }, changed = { it != "before" })
        assertEquals("ready", result.value)
        assertEquals(300L, time)
        assertEquals(3, reads)
        assertEquals(WaitedFor.STABLE, result.waitedFor)
    }

    @Test fun anUnavailableFrameDoesNotBecomeStableAndStoppingPreventsAnotherRead() {
        var time = 0L
        val unavailable = BackgroundRuntime.poll("empty", 3_000, { 10_000 - time }, { time },
            sleep = { time += it }, cancelled = { false }, read = { "empty" },
            ready = { false }, changed = { true })
        assertEquals(WaitedFor.TIMEOUT, unavailable.waitedFor)
        assertEquals(250L, time)
        time = 0
        assertThrows(InterruptedException::class.java) {
            BackgroundRuntime.poll("new page", 3_000, { 10_000 - time }, { time },
                sleep = { time += it }, cancelled = { time >= 100 }, read = { error("read after stop") },
                changed = { true })
        }
        assertEquals(100L, time)
    }

    @Test fun onlyTheAdvertisedVersionCanDeferTheOriginalNativeWait() {
        assertTrue(BackgroundRuntime.supported(1))
        for (bad in listOf<Any?>(null, true, 1L, "1", 0, 2)) {
            assertFalse(BackgroundRuntime.supported(bad))
            assertFalse(BackgroundRuntime.validRequest(Proto.OP_TAP, true, bad))
        }
        for (op in listOf(Proto.OP_TAP, Proto.OP_SCROLL, Proto.OP_KEY, Proto.OP_TEXT)) {
            assertTrue(BackgroundRuntime.validRequest(op, true, 1))
            assertTrue(BackgroundRuntime.validRequest(op, false, null))
        }
        // An explicit condition can return immediately, so this capability cannot preserve
        // the coordinate operation's mandatory original 250 ms post-injection allowance.
        for (op in listOf(null, Proto.OP_COORDINATE, Proto.OP_CREATE, Proto.OP_LAUNCH, Proto.OP_OBSERVE, Proto.OP_PROBE,
            Proto.OP_RELEASE, Proto.OP_PREVIEW)) {
            assertFalse(BackgroundRuntime.validRequest(op, true, 1))
            assertTrue(BackgroundRuntime.validRequest(op, false, null))
        }
        assertEquals(300L, BackgroundRuntime.firstMs(Proto.OP_LAUNCH))
        assertEquals(250L, BackgroundRuntime.firstMs(Proto.OP_TAP))
        assertEquals(200L, BackgroundRuntime.firstMs(Proto.OP_TEXT))
    }
}
