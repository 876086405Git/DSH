package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import org.junit.Assert.*
import org.junit.Test

class PartialGoneConditionsTest {
    private val screen = Box(0, 0, 400, 800)
    private val area = Box(0, 0, 400, 160)
    private val target = Box(20, 20, 380, 70)
    private val loading = PlanSelector.Literal(text = "Loading")
    private val scopedLoading = loading.copy(within = PlanSelector.Literal(viewId = "status"))

    private sealed interface Slot {
        data class Read(val node: UiNode) : Slot
        data object Invisible : Slot
        data object Missing : Slot
        data object Unread : Slot
    }

    /** Uses the production slot tracker; empty children alone never creates a completion fact. */
    private fun captured(bounds: Box, text: String? = null, id: String? = null,
                         scrollable: Boolean = false, slots: List<Slot> = emptyList()): UiNode {
        val read = SubtreeRead(slots.size)
        for (slot in slots) when (slot) {
            is Slot.Read -> read.child(slot.node.subtreeReadComplete)
            Slot.Invisible -> read.child(true)
            Slot.Missing -> read.child(false)
            Slot.Unread -> Unit
        }
        return UiNode(className = if (text == null) "Layout" else "Text", text = text,
            desc = id.takeIf { scrollable }, viewId = id, bounds = bounds, scrollable = scrollable,
            children = slots.filterIsInstance<Slot.Read>().map { it.node }, rawChildCount = slots.size,
            subtreeReadComplete = read.complete)
    }

    private fun region(vararg slots: Slot, bounds: Box = area, id: String = "status", scrollable: Boolean = false) =
        captured(bounds, id = id, scrollable = scrollable, slots = slots.toList())

    private fun item(text: String = "Loading", bounds: Box = target) = Slot.Read(captured(bounds, text))
    private fun unreadTail() = region(item("prefix", Box(20, 200, 380, 250)), Slot.Missing,
        bounds = Box(0, 160, 400, 800), id = "tail")

    private fun frame(vararg nodes: UiNode, window: Int = 7, budget: Int = 3000,
                      id: String = "s1", complete: Boolean = false): RuntimeFrame {
        val root = captured(screen, id = "root", slots = nodes.map { Slot.Read(it) })
        val windows = listOf(UiWindow(window, WindowKind.APP, "sample.app", null, screen, root))
        return frame(windows, budget, id, complete)
    }

    private fun frame(windows: List<UiWindow>, budget: Int = 3000, id: String = "s1",
                      complete: Boolean = true): RuntimeFrame {
        val formatted = ScreenFormat.format(ScreenInput(id, "Sample", "sample.app", 400, 800,
            false, windows, charBudget = budget))
        return RuntimeFrame(ScreenSnapshot(id, formatted.text, "Sample", "sample.app"), formatted,
            ScreenFormat.observationKeys(windows), complete)
    }

    private fun gone(before: RuntimeFrame, current: RuntimeFrame, selector: PlanSelector = loading) =
        RuntimeConditions.check(PlanCondition.Gone(selector), current, before)

    @Test fun aMissingContentWindowCanContainAnotherScopeWithTheSameName() {
        fun window(id: Int, name: String, bounds: Box, text: String, child: Box): UiWindow {
            val root = region(item(text, child), bounds = bounds, id = name, scrollable = true)
            return UiWindow(id, WindowKind.APP, "sample.app", null, bounds, root)
        }
        val front = Box(0, 0, 400, 680)
        val tail = Box(0, 680, 400, 800)
        val before = frame(listOf(window(7, "status", front, "Loading", target)))
        val ready = window(7, "status", front, "Ready", target)
        val lowTarget = Box(20, 690, 380, 750)
        val named = (PhoneSelector.resolve(scopedLoading.within!!, before.formatted) as SelectorResolution.Found).element
        val numbered = checkNotNull(PhoneSelector.bind(loading.copy(within = PlanSelector.Id("s1", named.id)),
            "s1", before.formatted))
        for (selector in listOf(scopedLoading, numbered)) {
            val missing = frame(listOf(ready)).copy(targetComplete = false, mayOmitTargetWindows = true)
            for (complete in listOf(true, false)) {
                assertEquals(ConditionCheck.Pending, gone(before, missing.copy(complete = complete), selector))
            }
            val duplicate = window(8, "status", tail, "Loading", lowTarget)
            assertTrue(gone(before, frame(listOf(ready, duplicate)), selector) is ConditionCheck.Ambiguous)
            val other = window(8, "other", tail, "Loading", lowTarget)
            assertEquals(ConditionCheck.Met, gone(before, frame(listOf(ready, other)), selector))
            assertEquals(ConditionCheck.Met, gone(before, frame(listOf(ready), complete = false), selector))
        }
    }

    @Test fun missingWindowNeitherEstablishesNorClearsTheOriginalScope() {
        val known = frame(region(item(), scrollable = true), complete = true)
        val unread = known.copy(targetComplete = false, mayOmitTargetWindows = true)
        val current = frame(region(item("Ready"), scrollable = true), unreadTail())
        val evidence = NativeGoneConditions.Evidence()
        fun checked() = RuntimeConditions.check(PlanCondition.Gone(scopedLoading), current, before = null,
            nativeOrigins = evidence.origins)

        assertNull(NativeGoneConditions.capture(scopedLoading, unread))
        evidence.remember(scopedLoading, unread)
        assertEquals(ConditionCheck.Pending, checked())
        evidence.remember(scopedLoading, known)
        val intervening = frame(complete = true).copy(targetComplete = false, mayOmitTargetWindows = true)
        evidence.remember(scopedLoading, intervening)
        assertEquals(ConditionCheck.Met, checked())
        evidence.remember(scopedLoading, frame(complete = true))
        assertEquals(ConditionCheck.Pending, checked())
    }

    @Test fun anEnumeratedOriginalRegionCannotProveUnscopedGoneBesideAnIncompleteSibling() {
        val before = frame(region(item()), unreadTail())
        val current = frame(region(), unreadTail())
        assertFalse(current.complete)
        assertEquals(SelectorResolution.NotFound, PhoneSelector.resolve(loading, current.formatted))
        assertEquals(ConditionCheck.Pending, gone(before, current))
    }

    @Test fun globalGoneRequiresAllTargetWindowsWithOrWithoutAnOrigin() {
        val before = frame(region(item(), scrollable = true), complete = true)
        val visible = frame(region(item("Ready"), scrollable = true), complete = true)
        val covered = visible.copy(targetComplete = false)
        assertEquals(0, covered.formatted.hidden)
        for (origin in listOf(before, null)) {
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Gone(loading), visible, origin))
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(loading), covered, origin))
        }
        assertEquals(ConditionCheck.Met, gone(before, covered, scopedLoading))
        assertEquals(ConditionCheck.Pending, gone(before, frame(complete = true).copy(targetComplete = false), scopedLoading))
    }

    @Test fun aWindowMissingFromTheCaptureCannotEraseAnObservedNativeScope() {
        val before = frame(region(item(), scrollable = true), complete = true)
        val empty = frame(complete = true)
        val stayed = frame(region(item("Ready"), scrollable = true))
        val evidence = NativeGoneConditions.Evidence()
        evidence.remember(scopedLoading, before)
        fun checked() = RuntimeConditions.check(PlanCondition.Gone(scopedLoading), stayed, before = null,
            nativeOrigins = evidence.origins)
        evidence.remember(scopedLoading, empty.copy(targetComplete = false))
        assertEquals(ConditionCheck.Met, checked())
        evidence.remember(scopedLoading, empty)
        assertEquals(ConditionCheck.Pending, checked())
    }

    @Test fun aReadReplacementAtTheOriginalRegionCannotProveUnscopedGone() {
        assertEquals(ConditionCheck.Pending, gone(frame(region(item()), unreadTail()),
            frame(region(item("Ready")), unreadTail())))
    }

    @Test fun anEntireReadScopeCanProveGoneBesideAnIncompleteSibling() {
        val before = frame(region(item(), scrollable = true), unreadTail())
        for (remaining in listOf(emptyArray(), arrayOf(item("Ready")))) {
            val current = frame(region(*remaining, scrollable = true), unreadTail())
            assertFalse(current.complete)
            assertEquals(ConditionCheck.Met, gone(before, current, scopedLoading))
        }
    }

    @Test fun aKnownInvisibleChildDiffersFromAMissingOrUnvisitedChildSlot() {
        val before = frame(region(item(), scrollable = true), unreadTail())
        assertEquals(ConditionCheck.Met, gone(before,
            frame(region(Slot.Invisible, scrollable = true), unreadTail()), scopedLoading))
        for (slot in listOf(Slot.Missing, Slot.Unread))
            assertEquals(ConditionCheck.Pending, gone(before,
                frame(region(slot, scrollable = true), unreadTail()), scopedLoading))
    }

    @Test fun anEmptyShellOrRawChildCountDoesNotAssertThatItsRegionWasRead() {
        val before = frame(region(item()), unreadTail())
        for (raw in listOf(0, 1)) {
            val shell = UiNode(className = "Layout", viewId = "status", bounds = area, rawChildCount = raw)
            assertEquals(ConditionCheck.Pending, gone(before, frame(shell, unreadTail())))
        }
    }

    @Test fun aCapturedButOmittedTargetIsNotGone() {
        val before = frame(region(item()), unreadTail())
        val current = frame(region(item()), unreadTail(), budget = 80)
        assertTrue(current.formatted.hidden > 0)
        assertEquals(SelectorResolution.NotFound, PhoneSelector.resolve(loading, current.formatted))
        assertEquals(ConditionCheck.Pending, gone(before, current))
    }

    @Test fun recoveryKeepsOnlyCompleteGlobalOrAnOwnedClosedLocalScope() {
        val before = frame(region(item(), scrollable = true), unreadTail())
        val partial = frame(region(scrollable = true), unreadTail())
        val missedWindow = partial.copy(complete = true, targetComplete = false)
        fun app(target: PlanSelector.Literal, current: RuntimeFrame, origin: RuntimeFrame = before): String? {
            val witness = NativeGoneConditions.capture(target, origin)
            val origins = mapOf<PlanSelector, List<NativeGoneConditions.Origin>>(target to listOfNotNull(witness))
            return RuntimeConditions.recoveryPackage(PlanCondition.Gone(target), current, true, origins)
        }
        assertNull(app(loading, missedWindow))
        assertNull(app(loading, partial))
        assertEquals("sample.app", app(scopedLoading, missedWindow))
        assertEquals("sample.app", app(scopedLoading, partial))
        assertNull(app(scopedLoading, frame(unreadTail()).copy(complete = true, targetComplete = false)))
        assertNull(app(scopedLoading, frame(region(scrollable = true), unreadTail(), window = 8)))
        assertEquals("sample.app", app(loading, partial.copy(complete = true, targetComplete = true)))
    }

    @Test fun outputOmissionOutsideTheEntireReadScopeDoesNotBlockGone() {
        val before = frame(region(item(), scrollable = true), unreadTail())
        val other = captured(Box(0, 200, 400, 800), id = "other", slots = listOf(
            item("unrelated long text ".repeat(30), Box(20, 200, 380, 250)),
            item("another long text ".repeat(30), Box(20, 260, 380, 310)),
            item("third long text ".repeat(30), Box(20, 320, 380, 370)),
            item("fourth long text ".repeat(30), Box(20, 380, 380, 430))))
        val current = frame(region(scrollable = true), other, budget = 240)
        assertTrue(current.formatted.hidden > 0)
        assertTrue(PhoneSelector.resolve(scopedLoading.within!!, current.formatted) is SelectorResolution.Found)
        assertEquals(ConditionCheck.Met, gone(before, current, scopedLoading))
    }

    @Test fun readingAllPreviouslyMatchedRegionsStillCannotProveUnscopedAbsence() {
        val second = Box(0, 160, 400, 300)
        val secondTarget = Box(20, 180, 380, 230)
        val before = frame(region(item()), region(item(bounds = secondTarget), bounds = second, id = "second"), unreadTail())
        val incomplete = frame(region(), region(Slot.Missing, bounds = second, id = "second"), unreadTail())
        assertEquals(ConditionCheck.Pending, gone(before, incomplete))
        val read = frame(region(), region(bounds = second, id = "second"), unreadTail())
        assertEquals(ConditionCheck.Pending, gone(before, read))
        val complete = frame(region(), region(bounds = second, id = "second"), complete = true)
        assertEquals(ConditionCheck.Met, gone(before, complete))
    }

    @Test fun unknownOriginWindowOrDuplicateContainerCannotEstablishAbsence() {
        val before = frame(region(item(), scrollable = true), unreadTail())
        assertEquals(ConditionCheck.Pending, gone(before,
            frame(region(item("Ready"), scrollable = true), unreadTail(), window = 8), scopedLoading))
        assertTrue(gone(before, frame(region(item("Ready"), scrollable = true),
            region(item("Ready"), scrollable = true), unreadTail()), scopedLoading) is ConditionCheck.Ambiguous)
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(scopedLoading),
            frame(region(item("Ready"), scrollable = true), unreadTail()), null))
    }

    @Test fun aCompletelyReadScopeCannotResolveAnOrdinalOnAPartialFrame() {
        val first = item(bounds = Box(20, 20, 380, 70))
        val second = item(bounds = Box(20, 80, 380, 130))
        val before = frame(region(first, second, scrollable = true), unreadTail())
        val current = frame(region(first, scrollable = true), unreadTail())
        val selector = loading.copy(index = 1, within = PlanSelector.Literal(viewId = "status"))
        assertTrue(PhoneSelector.resolve(selector, before.formatted) is SelectorResolution.Found)
        assertTrue(gone(before, current, selector) is ConditionCheck.Ambiguous)
        assertTrue(gone(before, current, loading.copy(index = 1)) is ConditionCheck.Ambiguous)
    }

    @Test fun anIncompleteScopeCannotProveAnOrdinalIsGoneByRenumberingItsPrefix() {
        val before = frame(region(item(), item(bounds = Box(20, 80, 380, 130)), scrollable = true), unreadTail())
        val current = frame(region(item(bounds = Box(20, 80, 380, 130)), Slot.Unread, scrollable = true), unreadTail())
        assertTrue(gone(before, current,
            loading.copy(index = 1, within = PlanSelector.Literal(viewId = "status"))) is ConditionCheck.Ambiguous)
    }

    @Test fun completeLocalRegionsDoNotReplaceOrdinalTargetCoverage() {
        val before = frame(region(item(), item(bounds = Box(20, 80, 380, 130)), scrollable = true), complete = true)
        val current = frame(region(item(), scrollable = true), complete = true)
        val selector = loading.copy(index = 1, within = PlanSelector.Literal(viewId = "status"))
        val origin = checkNotNull(NativeGoneConditions.capture(selector, before))
        assertNull(NativeGoneConditions.capture(selector, before.copy(targetComplete = false)))
        assertTrue(NativeGoneConditions.gone(origin, current))
        assertFalse(NativeGoneConditions.gone(origin, current.copy(targetComplete = false)))
        assertTrue(gone(before, current.copy(targetComplete = false), selector) is ConditionCheck.Ambiguous)

        val scoped = loading.copy(within = PlanSelector.Literal(viewId = "status", index = 0))
        assertNotNull(NativeGoneConditions.capture(scoped, before))
        assertNull(NativeGoneConditions.capture(scoped, before.copy(targetComplete = false)))
        assertNotNull(NativeGoneConditions.capture(loading, before.copy(targetComplete = false)))
    }

    @Test fun aGoneScopeCannotBeProvenFromItsOldLocationOnAPartialFrame() {
        val before = frame(region(item(), scrollable = true), unreadTail())
        val selector = loading.copy(within = PlanSelector.Literal(viewId = "status", role = "list"))
        assertEquals(ConditionCheck.Pending, gone(before, frame(region(), unreadTail()), selector))
        assertEquals(ConditionCheck.Pending, gone(before, frame(region(Slot.Missing), unreadTail()), selector))
        assertEquals(ConditionCheck.Met, gone(before, frame(region(), complete = true), selector))
    }

    private fun movedLoadingFrame(id: String = "s9", budget: Int = 240): RuntimeFrame = frame(
        region(item("Ready"),
            item("first filler ".repeat(10), Box(20, 80, 380, 130)),
            item("second filler ".repeat(10), Box(20, 140, 380, 190)),
            item("third filler ".repeat(10), Box(20, 200, 380, 250)),
            item(bounds = Box(20, 260, 380, 310)),
            bounds = Box(0, 0, 400, 400), scrollable = true),
        unreadTail(), id = id, budget = budget)

    @Test fun aMatchingRowMovedIntoTheOmittedPartOfTheSameListIsNotGone() {
        val before = frame(region(item(), bounds = Box(0, 0, 400, 400), scrollable = true), unreadTail())
        val current = movedLoadingFrame()
        assertTrue(current.formatted.hidden > 0)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = "Ready"), current.formatted) is SelectorResolution.Found)
        assertTrue(PhoneSelector.resolve(scopedLoading.within!!, current.formatted) is SelectorResolution.Found)
        assertEquals(SelectorResolution.NotFound, PhoneSelector.resolve(scopedLoading, current.formatted))
        assertTrue(PhoneSelector.resolve(scopedLoading, movedLoadingFrame(budget = 3000).formatted) is SelectorResolution.Found)
        assertEquals(ConditionCheck.Pending, gone(before, current, scopedLoading))
        assertEquals(ConditionCheck.Pending, gone(before, current))
    }

    @Test fun anUnreadListTailCannotBeExcludedByACompleteReplacementCell() {
        val before = frame(region(item(), scrollable = true), unreadTail())
        for (tail in listOf(Slot.Missing, Slot.Unread)) {
            val current = frame(region(item("Ready"), tail, scrollable = true), unreadTail())
            assertEquals(0, current.formatted.hidden)
            assertEquals(SelectorResolution.NotFound, PhoneSelector.resolve(scopedLoading, current.formatted))
            assertEquals(ConditionCheck.Pending, gone(before, current, scopedLoading))
        }
    }

    @Test fun aGoneNestedScopeNeedsItsWholeSurvivingOuterScope() {
        val outerBounds = Box(0, 0, 400, 400)
        fun outer(vararg children: Slot) = region(*children, bounds = outerBounds, id = "outer", scrollable = true)
        val inner = region(item(), scrollable = true)
        val before = frame(outer(Slot.Read(inner)), unreadTail())
        val selector = loading.copy(within = PlanSelector.Literal(viewId = "status", role = "list",
            within = PlanSelector.Literal(viewId = "outer")))
        assertEquals(ConditionCheck.Met, gone(before, frame(outer(), unreadTail()), selector))
        assertEquals(ConditionCheck.Pending, gone(before, frame(outer(Slot.Unread), unreadTail()), selector))
    }

    @Test fun aMovedMatchWaitsUntilTimeoutWithoutDispatchingTheNextStep() {
        val reference = frame(region(item(), bounds = Box(0, 0, 400, 400), scrollable = true), unreadTail(), id = "s8")
        val current = movedLoadingFrame()
        var reads = 0; var waits = 0; var actions = 0; var time = 0L
        val host = object : RuntimeHost {
            override fun nowMs() = time
            override fun check(): RuntimeStop? = null
            override fun reference(screenId: String) = reference.takeIf { screenId == "s8" }
            override fun observe(): RuntimeDispatch { reads++; time++; return RuntimeDispatch(frame = current) }
            override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch {
                actions++
                return RuntimeDispatch(frame = current)
            }
            override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
                waits++; time += 10
                return RuntimeDispatch(frame = current, waitMs = 10,
                    waitedFor = if (wait.condition!!(current) == ConditionCheck.Met) WaitedFor.EXPECT else WaitedFor.TIMEOUT)
            }
        }
        val result = PhoneInterpreter(host).run(PhonePlan(listOf(
            PlanStep(PlanAction.Wait(PlanCondition.Gone(loading.copy(within = PlanSelector.Id("s8", 1)))), timeoutMs = 10),
            PlanStep(PlanAction.Key(PhoneAction.GlobalKey.BACK)))), { 1000 - time })
        println("PARTIAL_GONE " + Json.write(mapOf("case" to "moved_into_omitted_scope", "outcome" to result.outcome.name,
            "fixture_reads" to reads, "fixture_waits" to waits, "fixture_actions" to actions,
            "fake_wait_ms" to waits * 10, "fake_elapsed_ms" to time, "screen_chars" to current.snapshot.text.length,
            "model_requests" to null, "device_elapsed_ms" to null)))
        assertEquals(PlanOutcome.EXPECT_FAILED, result.outcome)
        assertEquals(1, reads)
        assertEquals(1, waits)
        assertEquals(0, actions)
        assertEquals(11L, time)
        assertEquals(WaitedFor.TIMEOUT, result.steps.single().waitedFor)
        assertEquals(current.snapshot.text, result.screen)
    }

    @Test fun aNumberedScopeKeepsItsCompleteScopeProofWhilePartialCompletionStops() {
        for (readCompleteFrame in listOf(false, true)) {
            val reference = frame(region(item(), scrollable = true), unreadTail(), id = "s8")
            val current = frame(region(item("Ready"), scrollable = true), unreadTail(), id = "s9")
            val complete = frame(region(), id = "s10", complete = true)
            var reads = 0; var waits = 0; var time = 0L
            val host = object : RuntimeHost {
                override fun nowMs() = time
                override fun check(): RuntimeStop? = null
                override fun reference(screenId: String) = reference.takeIf { screenId == "s8" }
                override fun observe(): RuntimeDispatch { reads++; time++; return RuntimeDispatch(frame = if (reads == 1) current else complete) }
                override fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch =
                    error("no input requested")
                override fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch {
                    waits++; time += 10
                    return RuntimeDispatch(frame = current, waitMs = 10,
                        waitedFor = if (wait.condition!!(current) == ConditionCheck.Met) WaitedFor.EXPECT else WaitedFor.TIMEOUT)
                }
            }
            val steps = mutableListOf(PlanStep(
                PlanAction.Wait(PlanCondition.Gone(loading.copy(within = PlanSelector.Id("s8", 1)))), timeoutMs = 10))
            if (readCompleteFrame) steps += PlanStep(PlanAction.Read)
            val result = PhoneInterpreter(host).run(PhonePlan(steps), { 1000 - time })
            println("PARTIAL_GONE " + Json.write(mapOf("case" to "complete_scope", "final_read" to readCompleteFrame,
                "outcome" to result.outcome.name, "fixture_reads" to reads, "fixture_waits" to waits, "fixture_actions" to 0,
                "fake_wait_ms" to waits * 10, "fake_elapsed_ms" to time,
                "screen_chars" to result.screen.orEmpty().length, "model_requests" to null, "device_elapsed_ms" to null)))
            assertEquals(if (readCompleteFrame) PlanOutcome.DONE else PlanOutcome.STOPPED, result.outcome)
            assertEquals(if (readCompleteFrame) 2 else 1, reads)
            assertEquals(0, waits)
            assertEquals(if (readCompleteFrame) 2L else 1L, time)
            assertTrue(result.steps.first().completed)
            assertEquals(WaitedFor.EXPECT, result.steps.first().waitedFor)
            assertEquals((if (readCompleteFrame) complete else current).snapshot.text, result.screen)
            if (!readCompleteFrame) assertTrue(result.message.orEmpty().contains("尚不能确认计划完成"))
        }
    }
}
