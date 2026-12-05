package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.CollectRejection
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.NativeReference
import io.github.ccch1mneyyy.dsh_app.phone.runtime.ConditionCheck
import io.github.ccch1mneyyy.dsh_app.phone.runtime.DispatchTargetAdmission
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import org.junit.Assert.*
import org.junit.Test

/** Runs the production loop and the real native matcher/receipt codec; no Android Bundle shell. */
class BackgroundCollectTest {
    private val app = PhoneAppIdentity("example.app", 12345)
    private val oldBounds = ElementBounds(0, 0, 400, 300)
    private val movedBounds = ElementBounds(0, 350, 400, 700)
    private fun list(id: Int = 1, label: String = "list", bounds: ElementBounds = oldBounds,
                     complete: Boolean = true, indent: Int = 0) = Element(id, "列表", label, Region.MIDDLE,
        packageName = app.packageName, isScrollable = true, indent = indent, viewId = "example:id/list",
        nativeWindowId = 41, nativeBounds = bounds, nativeCaptureComplete = complete, nativeClassName = "android.widget.ListView",
        nativeLabelHash = BackgroundTree.labelHash(label, "", false, false, false))
    private fun row(id: Int, text: String, indent: Int = 1) = Element(id, "文本", text, Region.MIDDLE,
        packageName = app.packageName, indent = indent)
    private data class Capture(val native: List<Element>, val emitted: Int = native.size,
                               val published: Int = emitted, val complete: Boolean = true,
                               val packageName: String? = "example.app", val uid: Any? = 12345,
                               val hidden: Boolean = false, val extra: Set<String> = emptySet(),
                               val mutate: (MutableMap<String, Any?>) -> Unit = {})
    private inner class Harness(vararg captures: Capture) {
        val remaining = ArrayDeque(captures.toList())
        val requests = mutableListOf<Map<String, Any?>?>()
        val snapshots = mutableListOf<ScreenSnapshot>()
        val scrolls = mutableListOf<String>()
        val matched = mutableListOf<Int>()
        var allowed = true
        var beforeReads = 0
        var missing = 0
        var onBefore: () -> Unit = {}
        var onMatch: () -> Unit = {}
        var scrollResult = ActionResult(true, "scrolled")
        fun run(original: List<Element> = listOf(list()), id: Int = 1, pages: Int = 1, until: String? = null,
                canRead: (String?) -> Boolean = { true }) = BackgroundCollect.collect(app, original, id, pages, until,
            { allowed }, canRead,
            observe = { request ->
                requests += request
                val captured = remaining.removeFirst()
                val reply = linkedMapOf<String, Any?>(Proto.OK to true, Proto.TARGET_IDENTITY_VERSION to 1,
                    Proto.PKG to captured.packageName, Proto.TARGET_UID to captured.uid, Proto.COUNT to captured.emitted,
                    Proto.ELEMENT_OVERFLOW to captured.native.size - captured.emitted, Proto.TREE_COMPLETE to captured.complete)
                if (request != null) reply.putAll(BackgroundObserveTarget.encode(BackgroundObserveTarget.resolve(
                    request::get, captured.packageName, captured.uid as? Int, captured.native,
                    captured.complete, captured.emitted)))
                captured.mutate(reply)
                val id = "b${requests.size + 2}"
                val snapshot = ScreenSnapshot(id, "screen $id", "Example", captured.packageName,
                    hidden = captured.hidden, readPackages = captured.extra + listOfNotNull(captured.packageName))
                snapshots += snapshot
                BackgroundCollect.Page(snapshot, captured.native.take(captured.published), reply::get)
            },
            scroll = { snapshot -> scrolls += snapshot.id; scrollResult },
            beforeFirst = { page ->
                assertSame(snapshots.last(), page.snapshot)
                beforeReads++
                onBefore()
                null
            },
            targetObserved = { page, actual ->
                assertSame(snapshots.last(), page.snapshot)
                matched += actual.id
                onMatch()
            }, nativeTargetMissing = { missing++ })
    }

    @Test fun aSinglePageReadsOnceAndCollectsTheActuallyMovedContainer() {
        val h = Harness(Capture(listOf(row(1, "outside", 0), list(2, bounds = movedBounds), row(3, "inside"),
            list(4, label = "other", bounds = ElementBounds(0, 720, 400, 780)), row(5, "not collected"))))
        val result = h.run()
        assertNull(result.rejection)
        assertEquals(listOf("inside"), result.items)
        assertEquals(1, result.pages)
        assertEquals("pageLimit", result.stopReason)
        assertSame(h.snapshots.single(), result.screen)
        assertEquals(1, h.requests.size)
        assertEquals(1, h.beforeReads)
        assertEquals(listOf(2), h.matched)
        assertTrue(h.scrolls.isEmpty())
        assertEquals(app.packageName, h.requests.single()!![Proto.PKG])
        assertEquals(app.uid, h.requests.single()!![Proto.TARGET_UID])
        assertEquals(1, h.requests.single()!![Proto.ELEMENT])
    }

    @Test fun aListFromTheRealObservationDecoderUsesItsEnclosingCaptureIdentity() {
        val wire = mapOf<String, Any?>(
            Proto.COUNT to 2, Proto.A_ROLE to arrayOf("列表", "文本"),
            Proto.A_LABEL to arrayOf("list", "old row"),
            Proto.A_VIEW_ID to arrayOf("example:id/list", null),
            Proto.A_FLAGS to intArrayOf(Proto.FLAG_SCROLLABLE, 0),
            Proto.A_INDENT to intArrayOf(0, 1),
            Proto.A_BOUNDS to intArrayOf(0, 0, 400, 300, 0, 20, 400, 60),
            Proto.ELEMENT_MATCH_VERSION to BackgroundTargetMatch.VERSION, Proto.TREE_COMPLETE to true,
            Proto.A_CLASS_NAME to arrayOf("android.widget.ListView", "android.widget.TextView"),
            Proto.A_WINDOW_ID to intArrayOf(41, 41),
            Proto.A_NATIVE_BOUNDS to intArrayOf(0, 0, 400, 300, 0, 20, 400, 60),
            Proto.A_CHECKED to intArrayOf(-1, -1), Proto.A_MATCH_COUNT to intArrayOf(1, 1),
            Proto.A_LABEL_HASH to arrayOf(BackgroundTree.labelHash("list", "", false, false, false),
                BackgroundTree.labelHash("old row", "", false, false, false)),
        )
        val decoded = BackgroundElements.decode(wire::get, markNew = false, previousLabels = emptySet(),
            hasNativeMetadata = wire.containsKey(Proto.ELEMENT_MATCH_VERSION))
        assertEquals(2, decoded.size)
        assertTrue(decoded.all { it.packageName == null })
        assertTrue(decoded.first().isScrollable)
        assertNotNull(decoded.first().nativeBounds)
        val h = Harness(Capture(listOf(list(bounds = movedBounds), row(2, "fresh row"))))
        val result = h.run(decoded)
        assertNull(result.rejection)
        assertEquals(listOf("fresh row"), result.items)
        assertEquals(1, result.pages)
        assertEquals(1, h.requests.size)
        assertEquals(app.packageName, h.requests.single()!![Proto.PKG])
        assertEquals(app.uid, h.requests.single()!![Proto.TARGET_UID])
        assertTrue(h.scrolls.isEmpty())
        assertNull(BackgroundObserveTarget.request(app, decoded.first().copy(packageName = "other.app"), decoded))
    }

    @Test fun aRowReferencesItsOriginalNativeContainerAndEmptySinglePagesStillHavePageLimit() {
        val h = Harness(Capture(listOf(list(), row(2, "nested", 1), row(3, "outside", 0))))
        assertEquals(listOf("nested"), h.run(listOf(list(), row(2, "old")), id = 2).items)
        assertEquals(1, h.requests.single()!![Proto.ELEMENT])
        val empty = Harness(Capture(listOf(list()))).run()
        assertEquals(1, empty.pages)
        assertEquals("pageLimit", empty.stopReason)
        assertTrue(empty.items.isEmpty())
    }

    @Test fun aRefusedPageKeepsItsOwnSourcesSeparateFromEarlierCollectedItems() {
        val h = Harness(Capture(listOf(list(), row(2, "first")), extra = setOf("first.overlay")),
            Capture(listOf(row(1, "refused")), extra = setOf("second.overlay")))
        val result = h.run(pages = 2, canRead = { it != "second.overlay" })
        assertEquals(CollectRejection.READ_REFUSED, result.rejection)
        assertEquals(listOf("list", "first"), result.items)
        assertEquals(1, result.pages)
        assertEquals(setOf(app.packageName, "first.overlay"), result.readPackages)
        assertEquals(setOf(app.packageName, "second.overlay"), result.screen?.readPackages)
        assertEquals(2, h.requests.size)
        assertEquals(1, h.scrolls.size)
    }

    @Test fun aMissingNativeDescriptorStillReturnsOneFreshScreenWithoutCollecting() {
        for (original in listOf(listOf(list().copy(nativeBounds = null)), listOf(row(1, "not a list")), emptyList())) {
            val h = Harness(Capture(listOf(list(), row(2, "new"))))
            val result = h.run(original)
            assertEquals(CollectRejection.INVALID_TARGET, result.rejection)
            assertSame(h.snapshots.single(), result.screen)
            assertNull(h.requests.single())
            assertEquals(0, result.pages)
            assertTrue(result.items.isEmpty())
            assertTrue(h.scrolls.isEmpty())
            assertTrue(h.matched.isEmpty())
        }
    }

    @Test fun singlePageSubtreeSelectionUsesFreshItemsAndKeepsNestedAndEmptyLists() {
        val elements = listOf(row(1, "header", 0), list(2, label = ""), row(3, "left"),
            list(4, label = "left", bounds = ElementBounds(0, 60, 400, 180), indent = 1), row(5, "nested", 2),
            list(6, label = "", bounds = movedBounds), row(7, "right"), row(8, "not scrollable", 0),
            list(9, label = "", bounds = ElementBounds(0, 720, 400, 780)))
        for ((id, items) in listOf(2 to listOf("left", "nested"), 6 to listOf("right"), 9 to emptyList())) {
            val h = Harness(Capture(elements))
            val result = h.run(elements, id = id)
            assertEquals(items, result.items)
            assertEquals(1, result.pages)
            assertEquals("pageLimit", result.stopReason)
            assertEquals(1, h.requests.size) // Previously latest single-page collection used zero reads.
            assertSame(h.snapshots.single(), result.screen)
            assertTrue(h.scrolls.isEmpty())
        }
        assertEquals("untilMatched", Harness(Capture(elements)).run(elements, id = 2, until = "nested").stopReason)
        for (id in listOf(0, 99, 1, 8)) {
            val h = Harness(Capture(elements))
            assertEquals(CollectRejection.INVALID_TARGET, h.run(elements, id = id).rejection)
            assertEquals(1, h.requests.size)
            assertTrue(h.scrolls.isEmpty())
        }
    }

    @Test fun malformedOrMissingReadReceiptsCannotFallBackToTheOldIndex() {
        val mutations: List<(MutableMap<String, Any?>) -> Unit> = listOf(
            { it.remove(Proto.OBSERVE_TARGET_VERSION) }, { it[Proto.OBSERVE_TARGET_VERSION] = 1L },
            { it[Proto.COUNT] = 2L }, { it[Proto.OBSERVE_TARGET_INDEX] = 99 },
            { it[Proto.OBSERVE_TARGET_RESULT] = "unexpected" })
        for (mutate in mutations) {
            val h = Harness(Capture(listOf(list(), row(2, "visible")), mutate = mutate))
            val result = h.run()
            assertEquals(CollectRejection.INVALID_TARGET, result.rejection)
            assertSame(h.snapshots.single(), result.screen)
            assertEquals(0, result.pages)
            assertTrue(h.matched.isEmpty())
            assertTrue(h.scrolls.isEmpty())
        }
    }

    @Test fun knownDifferentIdentityRefusesBeforeInterpretingTheMissingPlaceholder() {
        for (capture in listOf(Capture(listOf(list()), uid = app.uid + 1),
            Capture(listOf(list()), packageName = "other.app"), Capture(listOf(list()), uid = "12345"),
            Capture(listOf(list()), uid = -1))) {
            val h = Harness(capture)
            val result = h.run()
            assertEquals(CollectRejection.INVALID_TARGET, result.rejection)
            assertFalse(result.stopReason.contains("已不在"))
            assertSame(h.snapshots.single(), result.screen)
            assertEquals(0, result.pages)
            assertTrue(h.matched.isEmpty())
        }
    }

    @Test fun unreadableUidKeepsOrdinarySameAppBehaviorWithoutGrantingCoordinateReceipt() {
        val h = Harness(Capture(listOf(list(), row(2, "visible")), uid = null))
        val result = h.run()
        assertNull(result.rejection)
        assertEquals(listOf("visible"), result.items)
        assertFalse(TargetIdentity.receipt(app, 1, app.packageName, null))
        assertEquals(1, h.requests.size)
        assertTrue(h.scrolls.isEmpty())
    }

    @Test fun exactNativeDuplicatesInTheOmittedTailRemainAmbiguous() {
        val h = Harness(Capture(listOf(list(), list(2)), emitted = 1, complete = false))
        val result = h.run()
        assertEquals(CollectRejection.TARGET_AMBIGUOUS, result.rejection)
        assertEquals(0, result.pages)
        assertSame(h.snapshots.single(), result.screen)
        assertTrue(h.scrolls.isEmpty())
        assertTrue(h.matched.isEmpty())
    }

    @Test fun aFoundTargetOutsideEitherWireOrHostOutputIsNotReplacedByAnotherList() {
        val current = listOf(list(label = "other", bounds = ElementBounds(0, 720, 400, 780)),
            list(2, bounds = movedBounds), row(3, "inside"))
        for (capture in listOf(Capture(current, emitted = 1), Capture(current, emitted = 3, published = 1))) {
            val h = Harness(capture)
            val result = h.run()
            assertEquals(CollectRejection.TARGET_NOT_FOUND, result.rejection)
            assertTrue(result.stopReason.contains("输出范围之外"))
            assertEquals(0, result.pages)
            assertSame(h.snapshots.single(), result.screen)
            assertTrue(h.matched.isEmpty())
            assertTrue(h.scrolls.isEmpty())
        }
    }

    @Test fun eitherPartialSideBlocksRelocationButAllowsAnExactNativeMatch() {
        for (oldComplete in listOf(false, true)) for (currentComplete in listOf(false, true)) {
            for (moved in listOf(false, true)) {
                val h = Harness(Capture(listOf(list(bounds = if (moved) movedBounds else oldBounds), row(2, "inside")),
                    complete = currentComplete))
                val result = h.run(listOf(list(complete = oldComplete)))
                assertEquals(if (moved && (!oldComplete || !currentComplete)) CollectRejection.TARGET_AMBIGUOUS else null,
                    result.rejection)
                assertEquals(1, h.requests.size)
                assertTrue(h.scrolls.isEmpty())
            }
        }
    }

    @Test fun hiddenOrDeniedSourcesCannotPublishTargetMetadataOrDisappearProof() {
        for (scenario in listOf("hidden", "shown", "extra")) {
            val h = Harness(Capture(listOf(list()), hidden = scenario == "hidden",
                extra = if (scenario == "extra") setOf("private.app") else emptySet()))
            h.onBefore = { if (scenario == "shown") h.allowed = true }
            var reads = 0
            val result = h.run(canRead = { pkg ->
                if (pkg == app.packageName) { reads++; scenario != "shown" || reads == 1 }
                else pkg != "private.app"
            })
            assertEquals(CollectRejection.READ_REFUSED, result.rejection)
            assertSame(h.snapshots.single(), result.screen)
            assertEquals(0, result.pages)
            assertTrue(result.readPackages.isEmpty())
            assertTrue(h.matched.isEmpty())
            assertTrue(h.scrolls.isEmpty())
        }
    }

    @Test fun singlePageReportsWhereTheBoundedOutputEnded() {
        val head = listOf(list()) + (2..131).map { row(it, "item-$it") }
        val closed = head + row(132, "outside", 0) + row(133, "unrelated", 0)
        for ((capture, partial) in listOf(Capture(head) to false, Capture(head, emitted = 120) to true,
            Capture(head, published = 120) to true, Capture(head, complete = false) to true,
            Capture(closed, emitted = 132) to false)) {
            val h = Harness(capture)
            val result = h.run()
            assertEquals(if (partial) "页面只读了一部分，无法确认列表是否到底" else "pageLimit", result.stopReason)
            assertEquals(head.drop(1).take(capture.published - 1).map { it.label }, result.items)
            assertEquals(1, result.pages)
            assertEquals(1, h.requests.size)
            assertTrue(h.scrolls.isEmpty())
        }
    }

    @Test fun multiPageCollectionMatchesOnlyItsFirstReadAndScrollsTheNewScreen() {
        val h = Harness(Capture(listOf(list(), row(2, "first"))), Capture(listOf(list(), row(2, "second"))))
        val result = h.run(pages = 2)
        assertEquals(listOf("list", "first", "second"), result.items)
        assertEquals(2, result.pages)
        assertEquals("pageLimit", result.stopReason)
        assertNotNull(h.requests.first())
        assertNull(h.requests.last())
        assertEquals(listOf("b3"), h.scrolls)
        assertEquals(1, h.beforeReads)
        assertEquals(listOf(1), h.matched)
        assertSame(h.snapshots.last(), result.screen)
    }

    @Test fun repeatedLastPageKeepsListEndPriorityOverThePageLimit() {
        val page = Capture(listOf(list(), row(2, "same")))
        val h = Harness(page, page)
        val result = h.run(pages = 2)
        assertEquals("listEnd", result.stopReason)
        assertEquals(2, result.pages)
        assertEquals(2, h.requests.size)
        assertEquals(1, h.scrolls.size)
    }

    @Test fun untilAndDeadlineStopsRetainTheirActualReadAndActionCounts() {
        val found = Harness(Capture(listOf(list(), row(2, "finish"))))
        assertEquals("untilMatched", found.run(pages = 3, until = "finish").stopReason)
        assertEquals(1, found.requests.size)
        assertTrue(found.scrolls.isEmpty())
        val timed = Harness(Capture(listOf(list(), row(2, "first"))))
        timed.scrollResult = ActionResult(false, "deadline", deadlineReached = true)
        val result = timed.run(pages = 3)
        assertTrue(result.deadlineReached)
        assertEquals(listOf("list", "first"), result.items)
        assertEquals(1, timed.requests.size)
        assertEquals(1, timed.scrolls.size)
    }

    @Test fun revocationAfterTheFreshMatchDoesNotStartAFollowingScroll() {
        val h = Harness(Capture(listOf(list(), row(2, "first"))))
        h.onMatch = { h.allowed = false }
        val result = h.run(pages = 3)
        assertEquals(0, result.pages)
        assertEquals(1, h.requests.size)
        assertTrue(h.scrolls.isEmpty())
        assertSame(h.snapshots.single(), result.screen)
    }

    @Test fun onlyProvenMissingFromTheReadableOriginalAppMarksTheNativeTargetAbsent() {
        val missing = Harness(Capture(emptyList()))
        assertEquals(CollectRejection.TARGET_NOT_FOUND, missing.run().rejection)
        assertEquals(1, missing.missing)
        assertEquals(1, missing.requests.size)
        val outside = listOf(list(label = "other", bounds = ElementBounds(0, 720, 400, 780)),
            list(2, bounds = movedBounds))
        val cases = listOf(Capture(listOf(list(label = "replaced"))), Capture(listOf(list(), list(2))),
            Capture(outside, emitted = 1), Capture(emptyList(), uid = app.uid + 1), Capture(emptyList(), hidden = true),
            Capture(emptyList(), mutate = { it.remove(Proto.OBSERVE_TARGET_VERSION) }))
        for (capture in cases) {
            val h = Harness(capture)
            assertNotNull(h.run().rejection)
            assertEquals(0, h.missing)
            assertEquals(1, h.requests.size)
            assertTrue(h.scrolls.isEmpty())
        }
        val invalid = Harness(Capture(emptyList()))
        assertEquals(CollectRejection.INVALID_TARGET, invalid.run(listOf(list().copy(nativeBounds = null))).rejection)
        assertEquals(0, invalid.missing)
    }

    @Test fun followingPageWaitDropsOnlyTheOriginalTargetBindings() {
        var remaining = 500L
        val original = RuntimeWait({ remaining }, timeoutMs = 100L, condition = { ConditionCheck.Pending },
            nativeReference = object : NativeReference { override val screenId = "b1" },
            dispatchSelector = PlanSelector.Literal(text = "old"), onBeforeDispatch = {}, onDispatchObservation = {},
            onExistingDispatchCapture = {}, onDispatchTarget = { DispatchTargetAdmission.ALLOW },
            dispatchTargetAuthorization = { null }, onDispatchTargetObserved = {}, onNativeTargetMissing = {},
            deadlineElapsedMs = 900L)
        val next = BackgroundCollect.followingWait(original)
        assertTrue(next.allowPrivateTargets)
        assertNull(next.nativeReference)
        assertNull(next.dispatchSelector)
        assertNull(next.onBeforeDispatch)
        assertNull(next.onDispatchObservation)
        assertNull(next.onExistingDispatchCapture)
        assertNull(next.onDispatchTarget)
        assertNull(next.dispatchTargetAuthorization)
        assertNull(next.onDispatchTargetObserved)
        assertNull(next.onNativeTargetMissing)
        assertSame(original.condition, next.condition)
        assertEquals(original.deadlineElapsedMs, next.deadlineElapsedMs)
        remaining = 0
        assertEquals(0L, next.remainingMs())
        assertEquals("b1", original.nativeReference!!.screenId)
    }
}
