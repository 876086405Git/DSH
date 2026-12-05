package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.a11y.DispatchTargetMatch
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import org.junit.Assert.*
import org.junit.Test

class BackgroundTargetMatchTest {
    private val left = ElementBounds(10, 20, 90, 60)
    private val right = ElementBounds(30, 100, 110, 140)
    private val third = ElementBounds(30, 180, 110, 220)
    private fun element(id: Int = 1, label: String = "目标", bounds: ElementBounds = left,
                        window: Int = 41, checked: Boolean? = null, viewId: String? = "example:id/target") =
        Element(id, "按钮", BackgroundTree.label(label, "", false, false, false), Region.MIDDLE, viewId = viewId,
            nativeWindowId = window, nativeBounds = bounds, nativeChecked = checked,
            nativeLabelHash = BackgroundTree.labelHash(label, "", false, false, false), nativeCaptureComplete = true)
    private fun match(old: Element, current: List<Element>, original: List<Element> = listOf(old), complete: Boolean = true) =
        BackgroundTargetMatch.resolve(BackgroundTargetMatch.request(old, original)::get, current, complete)

    @Test fun anIncompletePublishedFrameCannotFollowAMovedTarget() {
        val old = element().copy(nativeCaptureComplete = false)
        assertEquals(0, BackgroundTargetMatch.request(old, listOf(old))[Proto.EXPECT_CAPTURE_COMPLETE])
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true), match(old, listOf(element(bounds = right))))
    }

    @Test fun anIncompleteDispatchFrameCannotFollowAMovedTarget() {
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true),
            match(element(), listOf(element(bounds = right)), complete = false))
    }

    @Test fun incompleteFramesStillPermitAnExactTargetButMissingCompletenessDoesNotPermitFallback() {
        val old = element().copy(nativeCaptureComplete = false)
        val exact = element()
        assertSame(exact, (match(old, listOf(exact), complete = false) as DispatchTargetMatch.Result.Found<Element>).target)
        val request = BackgroundTargetMatch.request(element(), listOf(element())) - Proto.EXPECT_CAPTURE_COMPLETE
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true),
            BackgroundTargetMatch.resolve(request::get, listOf(element(bounds = right)), true))
    }

    @Test fun aMovedUniqueNativeTargetUsesItsNewIndexAndBounds() {
        val old = element()
        val fresh = listOf(element(label = "别的", bounds = third, viewId = "example:id/other"),
            element(2, bounds = right))
        val found = match(old, fresh) as DispatchTargetMatch.Result.Found<Element>
        assertSame(fresh[1], found.target)
        assertEquals(right, found.target.nativeBounds)
    }

    @Test fun anExactTargetWinsOverAnotherIdenticalMovedTarget() {
        val old = element()
        val fresh = listOf(element(bounds = right), element(2))
        assertSame(fresh[1], (match(old, fresh, listOf(old, element(2, bounds = third))) as DispatchTargetMatch.Result.Found<Element>).target)
    }

    @Test fun aRemainingMovedDuplicateCannotStandInForTheMissingOriginal() {
        val old = element()
        val result = match(old, listOf(element(bounds = right)), listOf(old, element(2, bounds = third)))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, previousCount = 2), result)
    }

    @Test fun aNativeDuplicateBeyondThePublishedPrefixPreventsFallback() {
        val old = element()
        val original = listOf(old) + (2..499).map {
            element(it, "Filler row $it " + "x".repeat(60), third, viewId = "example:id/filler_$it")
        } + element(500, bounds = third)
        val counts = BackgroundTargetMatch.identityCounts(original)
        val published = original.take(BackgroundTree.detailPrefixCount(original)).mapIndexed { index, element ->
            element.copy(nativeIdentityCount = counts[index])
        }
        assertTrue(published.size < original.size)
        assertEquals(1, published.count { it.label == old.label })
        val result = match(published.first(), listOf(element(bounds = right)), published)
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, previousCount = 2), result)
    }

    @Test fun aDifferentLabelAtTheOldPositionRefusesTheMovedTarget() {
        val result = match(element(), listOf(element(bounds = right), element(2, label = "另一个人")))
        assertEquals(DispatchTargetMatch.Result.Replaced("另一个人"), result)
    }

    @Test fun identicalTargetsThatAllMovedRemainAmbiguous() {
        val result = match(element(), listOf(element(bounds = right), element(2, bounds = third)))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(2), result)
    }

    @Test fun nativeWindowCheckedStateAndNullViewIdStayPartOfIdentity() {
        val old = element(viewId = null)
        for (changed in listOf(element(window = 42, viewId = null), element(checked = false, viewId = null),
            element(viewId = "null"))) {
            assertEquals(changed.toString(), DispatchTargetMatch.Result.Missing, match(old, listOf(changed)))
        }
    }

    @Test fun aMissingTargetHasTheMissingReason() {
        val result = match(element(), listOf(element(label = "别的", bounds = right)))
        assertEquals(DispatchTargetMatch.Result.Missing, result)
        assertTrue(DispatchTargetMatch.refusal(result, "目标").contains("已不在当前屏幕"))
    }

    @Test fun aClippedLabelCannotAliasAnotherNativeTarget() {
        val prefix = "shared-prefix-".repeat(8)
        val old = element(label = prefix + "original")
        val replacement = element(label = prefix + "replacement", bounds = right)
        assertEquals(old.label, replacement.label)
        assertEquals(DispatchTargetMatch.Result.Missing, match(old, listOf(replacement)))
    }

    @Test fun aClippedReplacementAtTheSameBoundsIsNotAnExactMatch() {
        val prefix = "shared-prefix-".repeat(8)
        val old = element(label = prefix + "original")
        val replacement = element(label = prefix + "replacement")
        assertEquals(old.label, replacement.label)
        assertEquals(DispatchTargetMatch.Result.Replaced(replacement.label), match(old, listOf(replacement)))
    }

    @Test fun theSameFullLabelCanStillMoveAfterDisplayClipping() {
        val name = "shared-prefix-".repeat(8) + "original"
        val old = element(label = name)
        val moved = element(label = name, bounds = right)
        assertSame(moved, (match(old, listOf(moved)) as DispatchTargetMatch.Result.Found<Element>).target)
    }

    @Test fun differentFullLabelsWithTheSameClippedPrefixAreNotDuplicateIdentities() {
        val prefix = "shared-prefix-".repeat(8)
        val old = element(label = prefix + "original")
        val other = element(2, label = prefix + "other", bounds = third)
        val moved = element(label = prefix + "original", bounds = right)
        assertEquals(old.label, other.label)
        assertSame(moved, (match(old, listOf(moved), listOf(old, other)) as DispatchTargetMatch.Result.Found<Element>).target)
    }

    @Test fun secretAndPasswordContentsNeverEnterTheLabelHash() {
        assertEquals(BackgroundTree.labelHash("first-secret", "验证码", true, false, true),
            BackgroundTree.labelHash("second-secret", "验证码", true, false, true))
        assertEquals(BackgroundTree.labelHash("first-password", "one", true, true, true),
            BackgroundTree.labelHash("second-password", "two", true, true, true))
        assertNotEquals(BackgroundTree.labelHash("\uD800", "", false, false, false),
            BackgroundTree.labelHash("\uD801", "", false, false, false))
    }

    @Test fun nativeIdentitySurvivesTheActualRequestCodecWithoutChangingPublicText() {
        val native = mapOf<String, Any?>(Proto.ELEMENT_MATCH_VERSION to BackgroundTargetMatch.VERSION, Proto.TREE_COMPLETE to true,
            Proto.A_WINDOW_ID to intArrayOf(73), Proto.A_NATIVE_BOUNDS to intArrayOf(10, 20, 90, 60),
            Proto.A_CHECKED to intArrayOf(0), Proto.A_MATCH_COUNT to intArrayOf(2),
            Proto.A_CLASS_NAME to arrayOf("android.widget.CheckBox"),
            Proto.A_LABEL_HASH to arrayOf(BackgroundTree.labelHash("选项|c=false", "", false, false, false)))
        val decoded = checkNotNull(BackgroundTargetMatch.native(1, native::get)).single()
        val ordinary = Element(1, "勾选框", "选项|c=false", Region.MIDDLE, viewId = null,
            nativeWindowId = decoded.windowId, nativeBounds = decoded.bounds, nativeChecked = decoded.checked,
            nativeLabelHash = decoded.labelHash, nativeIdentityCount = decoded.identityCount, nativeCaptureComplete = decoded.complete,
            nativeClassName = decoded.className)
        val expected = checkNotNull(BackgroundTargetMatch.expected(BackgroundTargetMatch.request(ordinary, listOf(ordinary))::get))
        assertEquals(73, expected.identity.windowId)
        assertEquals(false, expected.identity.checked)
        assertNull(expected.identity.viewId)
        assertEquals("选项|c=false", expected.identity.label)
        assertEquals(ordinary.nativeLabelHash, expected.identity.labelHash)
        assertEquals(2, BackgroundTargetMatch.request(ordinary, listOf(ordinary))[Proto.EXPECT_MATCH_COUNT])
        assertEquals(1, BackgroundTargetMatch.request(ordinary, listOf(ordinary))[Proto.EXPECT_CAPTURE_COMPLETE])
        assertFalse(checkNotNull(BackgroundTargetMatch.native(1, (native - Proto.TREE_COMPLETE)::get)).single().complete)
        assertNull(ordinary.bounds)
        val plain = BackgroundTree.render("b1", "Example", true, false, listOf(ordinary), true, false)
        val before = BackgroundTree.render("b1", "Example", true, false, listOf(ordinary.copy(
            nativeWindowId = null, nativeBounds = null, nativeChecked = null)), true, false)
        assertEquals(before, plain)
        assertFalse(plain.contains("@["))
    }

    @Test fun olderPeersKeepTheirExistingIndexAndThreeFieldCheck() {
        val old = element().copy(nativeWindowId = null, nativeBounds = null)
        val request = BackgroundTargetMatch.request(old, listOf(old))
        assertNull(BackgroundTargetMatch.expected(request::get))
        assertFalse(request.containsKey(Proto.ELEMENT_MATCH_VERSION))
        val same = element(bounds = right)
        assertSame(same, (BackgroundTargetMatch.resolve(request::get, listOf(same), true) as DispatchTargetMatch.Result.Found<Element>).target)
        assertEquals(DispatchTargetMatch.Result.Missing,
            BackgroundTargetMatch.resolve(request::get, listOf(same.copy(label = "其他")), true))
    }

    @Test fun absentOrInconsistentNativeArraysDoNotInventAWindow() {
        assertNull(BackgroundTargetMatch.native(1) { null })
        val invalid = mapOf<String, Any?>(Proto.ELEMENT_MATCH_VERSION to 1,
            Proto.A_WINDOW_ID to intArrayOf(73), Proto.A_NATIVE_BOUNDS to intArrayOf(1, 2, 3, 4),
            Proto.A_CHECKED to intArrayOf(2))
        assertNull(BackgroundTargetMatch.native(1, invalid::get))
        assertNull(BackgroundTargetMatch.native(2, invalid::get))
    }

    private fun facts(elements: List<Element>) = elements.map { BackgroundRuntime.Fact(it, true, false, false) }

    @Test fun aMovedNativeMatchRecordsTheActualCurrentTarget() {
        val current = listOf(element(label = "别的", bounds = third), element(2, bounds = right))
        val selected = (match(element(), current) as DispatchTargetMatch.Result.Found<Element>).target
        val recorded = BackgroundTargetMatch.canonical(selected, facts(current), "example.app", true, 0)
        assertEquals(2, recorded.id)
        assertEquals("目标", recorded.selectorResolved?.text)
        assertEquals(true, recorded.selectorResolvedRecordable)
        assertEquals(selected.copy(selectorRecordable = true, selectorResolved = recorded.selectorResolved,
            selectorResolvedRecordable = true), recorded)
    }

    @Test fun canonicalMetadataCannotTurnAnOldIndexIntoACurrentTarget() {
        val previous = element()
        val current = listOf(element(label = "别的", bounds = third), element(2, bounds = right))
        assertSame(previous, BackgroundTargetMatch.canonical(previous, facts(current), "example.app", true, 0))
        assertNull(previous.selectorResolved)
    }

    @Test fun anExactPartialMatchStillExecutesWithoutARecordableCanonical() {
        val actual = element()
        assertSame(actual, (match(element(), listOf(actual), complete = false) as DispatchTargetMatch.Result.Found<Element>).target)
        assertSame(actual, BackgroundTargetMatch.canonical(actual, facts(listOf(actual)), "example.app", false, 0))
        assertNull(actual.selectorResolved)
    }

    @Test fun hiddenOrOmittedFactsDoNotBecomeCanonicalEvidence() {
        val actual = element(2, bounds = right)
        val current = listOf(element(label = "别的", bounds = third), actual)
        assertSame(actual, BackgroundTargetMatch.canonical(actual, facts(current), "example.app", true, 1))
        assertSame(actual, BackgroundTargetMatch.canonical(actual, facts(current.take(1)), "example.app", true, 1))
    }

    @Test fun canonicalMetadataUsesTheCurrentParentScope() {
        val leftList = element(label = "左栏").copy(role = "列表", isScrollable = true, viewId = null)
        val rightList = element(3, label = "右栏", bounds = third).copy(role = "列表", isScrollable = true, viewId = null)
        val leftButton = element(2, label = "进入").copy(indent = 1)
        val actual = element(4, label = "进入", bounds = right).copy(indent = 1)
        val current = listOf(leftList, leftButton, rightList, actual)
        val recorded = BackgroundTargetMatch.canonical(actual, facts(current), "example.app", true, 0)
        assertEquals("进入", recorded.selectorResolved?.text)
        assertEquals("右栏", (recorded.selectorResolved?.within as? PlanSelector.Literal)?.text)
        assertNull(recorded.selectorResolved?.index)
        assertEquals(true, recorded.selectorResolvedRecordable)
    }

    private fun list(className: String = "android.widget.ListView", id: Int = 1, bounds: ElementBounds = left) =
        element(id, "Results", bounds).copy(role = "列表", isScrollable = true, nativeClassName = className)

    @Test fun aDifferentNativeListClassCannotBorrowAnExactOrMovedListIdentity() {
        val old = list()
        for (bounds in listOf(left, right)) {
            val replacement = list("androidx.recyclerview.widget.RecyclerView", bounds = bounds)
            assertEquals(old.role, replacement.role)
            assertEquals(DispatchTargetMatch.Result.Missing, match(old, listOf(replacement)))
        }
    }

    @Test fun listClassCountsUseTheSameIdentityAsBothEndsOfDispatch() {
        val old = list()
        val otherClass = list("androidx.recyclerview.widget.RecyclerView", 2, third)
        val original = listOf(old, otherClass)
        assertArrayEquals(intArrayOf(1, 1), BackgroundTargetMatch.identityCounts(original))
        val moved = list(bounds = right)
        assertSame(moved, (match(old, listOf(moved, otherClass), original) as DispatchTargetMatch.Result.Found).target)
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, previousCount = 2),
            match(old, listOf(moved), listOf(old, list(id = 2, bounds = third))))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(2),
            match(old, listOf(moved, list(id = 2, bounds = third))))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true),
            match(old.copy(nativeCaptureComplete = false), listOf(moved)))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true),
            match(old, listOf(moved), complete = false))
        assertSame(old, (match(old, listOf(old), complete = false) as DispatchTargetMatch.Result.Found).target)
    }

    private fun nativeList(className: String = "android.widget.ListView") = mapOf<String, Any?>(
        Proto.ELEMENT_MATCH_VERSION to BackgroundTargetMatch.VERSION, Proto.TREE_COMPLETE to true,
        Proto.A_WINDOW_ID to intArrayOf(41), Proto.A_NATIVE_BOUNDS to intArrayOf(10, 20, 90, 60),
        Proto.A_CHECKED to intArrayOf(-1), Proto.A_MATCH_COUNT to intArrayOf(1),
        Proto.A_LABEL_HASH to arrayOf(list(className).nativeLabelHash), Proto.A_CLASS_NAME to arrayOf(className))

    @Test fun nativeListClassSurvivesTheArrayRequestAndExpectedCodecs() {
        for (className in listOf("android.widget.ListView", "androidx.recyclerview.widget.RecyclerView", "")) {
            val wire = nativeList(className)
            val decoded = checkNotNull(BackgroundTargetMatch.native(1, wire::get)).single()
            val old = list().copy(nativeClassName = decoded.className, nativeWindowId = decoded.windowId,
                nativeBounds = decoded.bounds, nativeChecked = decoded.checked, nativeLabelHash = decoded.labelHash,
                nativeIdentityCount = decoded.identityCount, nativeCaptureComplete = decoded.complete)
            val request = BackgroundTargetMatch.request(old, listOf(old))
            val expected = checkNotNull(BackgroundTargetMatch.expected(request::get))
            assertEquals(className, expected.identity.listClassName)
            val moved = list(className, bounds = right)
            assertSame(moved, (BackgroundTargetMatch.resolve(request::get, listOf(moved), true)
                as DispatchTargetMatch.Result.Found).target)
        }
    }

    @Test fun malformedClassArraysAndExplicitOlderSchemasDoNotBecomeNativeEvidence() {
        val valid = nativeList()
        for (bad in listOf(valid - Proto.A_CLASS_NAME,
            valid + (Proto.A_CLASS_NAME to emptyArray<String>()),
            valid + (Proto.A_CLASS_NAME to arrayOf<Any?>(null)),
            valid + (Proto.A_CLASS_NAME to arrayOf(7)),
            valid + (Proto.ELEMENT_MATCH_VERSION to 1),
            valid + (Proto.ELEMENT_MATCH_VERSION to 99)))
            assertNull(BackgroundTargetMatch.native(1, bad::get))
        val old = list()
        val request = BackgroundTargetMatch.request(old, listOf(old))
        for (bad in listOf(request - Proto.EXPECT_CLASS_NAME,
            request + (Proto.EXPECT_CLASS_NAME to 7), request + (Proto.ELEMENT_MATCH_VERSION to 1),
            request + (Proto.ELEMENT_MATCH_VERSION to 99))) {
            assertNull(BackgroundTargetMatch.expected(bad::get))
            assertEquals(DispatchTargetMatch.Result.Missing, BackgroundTargetMatch.resolve(bad::get, listOf(old), true))
        }
    }

    @Test fun rawClassDoesNotChangeTheIdentityOfOrdinaryButtonsOrInputs() {
        for (editable in listOf(false, true)) {
            val old = element().copy(isEditable = editable, nativeClassName = "example.OldClass")
            val moved = element(bounds = right).copy(isEditable = editable, nativeClassName = "example.NewClass")
            assertSame(moved, (match(old, listOf(moved)) as DispatchTargetMatch.Result.Found).target)
            assertFalse(BackgroundTargetMatch.request(old, listOf(old)).containsKey(Proto.EXPECT_CLASS_NAME))
        }
    }
}
