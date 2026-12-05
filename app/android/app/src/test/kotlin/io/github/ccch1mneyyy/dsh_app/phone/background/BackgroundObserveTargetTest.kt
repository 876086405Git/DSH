package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import org.junit.Assert.*
import org.junit.Test

class BackgroundObserveTargetTest {
    private val app = PhoneAppIdentity("example.app", 12345)
    private val left = ElementBounds(10, 20, 90, 60)
    private val right = ElementBounds(30, 100, 110, 140)
    private val third = ElementBounds(30, 180, 110, 220)
    private fun element(id: Int = 1, label: String = "目标", bounds: ElementBounds = left) =
        Element(id, "列表", label, Region.MIDDLE, packageName = app.packageName,
            isScrollable = true, viewId = "example:id/list", nativeWindowId = 41, nativeBounds = bounds,
            nativeLabelHash = BackgroundTree.labelHash(label, "", false, false, false), nativeCaptureComplete = true)
    private fun request(old: Element = element(), original: List<Element> = listOf(old)) =
        checkNotNull(BackgroundObserveTarget.request(app, old, original))
    private fun match(current: List<Element>, old: Element = element(), original: List<Element> = listOf(old),
                      complete: Boolean = true, emitted: Int = current.size,
                      shownPackage: String? = app.packageName, shownUid: Int? = app.uid) =
        BackgroundObserveTarget.resolve(request(old, original)::get, shownPackage, shownUid, current, complete, emitted)
    private fun packet(result: BackgroundObserveTarget.Result, emitted: Int = 2): Map<String, Any> =
        BackgroundObserveTarget.encode(result) + (Proto.COUNT to emitted)
    private fun decode(fields: Map<String, Any?>) = BackgroundObserveTarget.decode(fields::get)

    @Test fun theMarkerIsLimitedToNativeObserveRequests() {
        val fields = request()
        assertTrue(BackgroundObserveTarget.validRequest(Proto.OP_OBSERVE, false) { null })
        assertTrue(BackgroundObserveTarget.validRequest(Proto.OP_OBSERVE, true, fields::get))
        for (op in listOf(Proto.OP_TAP, Proto.OP_SCROLL, Proto.OP_TEXT, Proto.OP_KEY, Proto.OP_COORDINATE, null))
            assertFalse(BackgroundObserveTarget.validRequest(op, true, fields::get))
        for (version in listOf(null, 0, 2, 1L, true, "1"))
            assertFalse(BackgroundObserveTarget.validRequest(Proto.OP_OBSERVE, true,
                (fields + (Proto.OBSERVE_TARGET_VERSION to version))::get))
    }

    @Test fun aRequestKeepsTheOriginalAppAndCannotInventNativeIdentity() {
        val fields = request()
        assertEquals(app.packageName, fields[Proto.PKG])
        assertEquals(app.uid, fields[Proto.TARGET_UID])
        assertNull(BackgroundObserveTarget.request(app.copy(packageName = "another.app"), element(), listOf(element())))
        assertNull(BackgroundObserveTarget.request(app, element().copy(nativeWindowId = null), listOf(element())))
    }

    @Test fun malformedNativeIdentityCannotUseTheLegacyIndexFallback() {
        val fields = request()
        val invalid = listOf(
            Proto.PKG to null, Proto.PKG to " ",
            Proto.ELEMENT to null, Proto.ELEMENT to 0, Proto.ELEMENT to 601, Proto.ELEMENT to 1L,
            Proto.ELEMENT_MATCH_VERSION to null, Proto.ELEMENT_MATCH_VERSION to 0,
            Proto.TARGET_UID to null, Proto.TARGET_UID to -1, Proto.TARGET_UID to 12345L,
            Proto.EXPECT_MATCH_COUNT to null, Proto.EXPECT_MATCH_COUNT to 0, Proto.EXPECT_MATCH_COUNT to 1L,
            Proto.EXPECT_CAPTURE_COMPLETE to null, Proto.EXPECT_CAPTURE_COMPLETE to true, Proto.EXPECT_CAPTURE_COMPLETE to 2,
            Proto.EXPECT_VIEW_ID to 3, Proto.EXPECT_ROLE to true, Proto.EXPECT_LABEL to 1,
            Proto.EXPECT_WINDOW_ID to "41", Proto.EXPECT_BOUNDS to intArrayOf(1, 2, 3),
            Proto.EXPECT_KIND to "unknown", Proto.EXPECT_CHECKED to 2, Proto.EXPECT_LABEL_HASH to null)
        for ((key, value) in invalid) {
            val malformed = fields + (key to value)
            assertFalse(key, BackgroundObserveTarget.validRequest(Proto.OP_OBSERVE, true, malformed::get))
            assertEquals(key, BackgroundObserveTarget.Result.Missing,
                BackgroundObserveTarget.resolve(malformed::get, app.packageName, app.uid, listOf(element()), true, 1))
        }
    }

    @Test fun completeUniqueIdentityCanMoveToItsActualCurrentIndex() {
        val current = listOf(element(label = "别的", bounds = third), element(2, bounds = right))
        assertEquals(BackgroundObserveTarget.Result.Found(2), match(current))
    }

    @Test fun exactIdentityStillWorksWhenBothCapturesArePartial() {
        assertEquals(BackgroundObserveTarget.Result.Found(1),
            match(listOf(element()), old = element().copy(nativeCaptureComplete = false), complete = false))
    }

    @Test fun eitherPartialCapturePreventsFollowingAMovedTarget() {
        val moved = listOf(element(bounds = right))
        assertEquals(BackgroundObserveTarget.Result.Ambiguous(1, incomplete = true),
            match(moved, old = element().copy(nativeCaptureComplete = false)))
        assertEquals(BackgroundObserveTarget.Result.Ambiguous(1, incomplete = true), match(moved, complete = false))
        assertEquals(BackgroundObserveTarget.Result.Ambiguous(0, incomplete = true), match(emptyList(), complete = false))
    }

    @Test fun anOldDuplicateCannotBecomeAUniqueMovedTarget() {
        val old = element()
        assertEquals(BackgroundObserveTarget.Result.Ambiguous(1, previousCount = 2),
            match(listOf(element(bounds = right)), old, listOf(old, element(2, bounds = third))))
    }

    @Test fun aDuplicateOutsideTheOutputPrefixStillPreventsUniqueMatching() {
        val current = listOf(element(bounds = right), element(2, bounds = third))
        assertEquals(BackgroundObserveTarget.Result.Ambiguous(2), match(current, emitted = 1))
        // Even exact matches must count the full native tail before applying the output cap.
        val exactDuplicates = listOf(element(), element(2))
        assertEquals(BackgroundObserveTarget.Result.Ambiguous(2),
            match(exactDuplicates, complete = false, emitted = 1))
    }

    @Test fun aMatchedTargetBeyondTheActualPrefixIsOmittedRatherThanMissing() {
        val current = listOf(element(label = "别的", bounds = third), element(2, bounds = right))
        val result = match(current, emitted = 1)
        assertEquals(BackgroundObserveTarget.Result.Omitted(2), result)
        assertEquals(result, decode(packet(result, 1)))
        assertTrue(BackgroundObserveTarget.refusal(result, "目标").contains("输出范围之外"))
    }

    @Test fun anExactPartialTargetOutsideThePrefixRemainsAnOmittedMatch() {
        val current = listOf(element(label = "别的", bounds = third), element(2))
        assertEquals(BackgroundObserveTarget.Result.Omitted(2),
            match(current, old = element().copy(nativeCaptureComplete = false), complete = false, emitted = 1))
    }

    @Test fun replacementAndMissingKeepTheExistingG1Distinction() {
        assertEquals(BackgroundObserveTarget.Result.Replaced("换名"), match(listOf(element(label = "换名"))))
        assertEquals(BackgroundObserveTarget.Result.Missing, match(emptyList()))
    }

    @Test fun anotherPackageOrKnownDifferentUidCannotMatchAnOldAppTarget() {
        assertEquals(BackgroundObserveTarget.Result.Missing, match(listOf(element()), shownPackage = null, shownUid = null))
        assertEquals(BackgroundObserveTarget.Result.Missing, match(listOf(element()), shownPackage = "another.app"))
        assertEquals(BackgroundObserveTarget.Result.Missing, match(listOf(element()), shownUid = app.uid + 1))
    }

    @Test fun anUnreadableObservedUidKeepsTheExistingNativeRuleWithoutInventingAReceipt() {
        val response = mapOf<String, Any?>(Proto.TARGET_IDENTITY_VERSION to 1, Proto.PKG to app.packageName)
        assertEquals(BackgroundObserveTarget.Result.Found(1), match(listOf(element()), shownUid = null))
        assertTrue(BackgroundObserveTarget.sourceMatches(app, response::get))
        assertFalse(TargetIdentity.receipt(app, response[Proto.TARGET_IDENTITY_VERSION], response[Proto.PKG],
            response[Proto.TARGET_UID]))
        assertFalse(response.containsKey(Proto.TARGET_UID))
        assertEquals(app.uid, request()[Proto.TARGET_UID])
    }

    @Test fun nativeSourceChecksStillRejectWrongVersionsPackagesAndMalformedUids() {
        val response = mapOf<String, Any?>(Proto.TARGET_IDENTITY_VERSION to 1,
            Proto.PKG to app.packageName, Proto.TARGET_UID to app.uid)
        assertTrue(BackgroundObserveTarget.sourceMatches(app, response::get))
        assertTrue(BackgroundObserveTarget.sourceMatches(app, (response + (Proto.TARGET_UID to null))::get))
        val invalid = listOf(Proto.TARGET_IDENTITY_VERSION to null, Proto.TARGET_IDENTITY_VERSION to 0,
            Proto.TARGET_IDENTITY_VERSION to 1L, Proto.PKG to null, Proto.PKG to " ", Proto.PKG to 1,
            Proto.PKG to "another.app", Proto.TARGET_UID to app.uid + 1, Proto.TARGET_UID to -1,
            Proto.TARGET_UID to app.uid.toLong(), Proto.TARGET_UID to "12345")
        for ((key, value) in invalid)
            assertFalse(key, BackgroundObserveTarget.sourceMatches(app, (response + (key to value))::get))
    }

    @Test fun everyReadOnlyResultHasATypedRoundTrip() {
        val results = listOf(BackgroundObserveTarget.Result.Found(2), BackgroundObserveTarget.Result.Missing,
            BackgroundObserveTarget.Result.Omitted(3), BackgroundObserveTarget.Result.Replaced("换名"),
            BackgroundObserveTarget.Result.Ambiguous(0, incomplete = true),
            BackgroundObserveTarget.Result.Ambiguous(1, previousCount = 2), BackgroundObserveTarget.Result.Ambiguous(2))
        for (result in results) assertEquals(result, decode(packet(result)))
    }

    @Test fun missingOrMalformedProtocolFieldsNeverGrantATarget() {
        val valid = packet(BackgroundObserveTarget.Result.Found(1))
        val invalid = listOf(Proto.OBSERVE_TARGET_VERSION to null, Proto.OBSERVE_TARGET_VERSION to 1L,
            Proto.OBSERVE_TARGET_RESULT to null, Proto.OBSERVE_TARGET_RESULT to "new-result",
            Proto.COUNT to null, Proto.COUNT to "2", Proto.COUNT to -1, Proto.COUNT to 601)
        for ((key, value) in invalid) assertNull(key, decode(valid + (key to value)))
        assertNull(decode(emptyMap()))
    }

    @Test fun foundAndOmittedMustAgreeWithTheActualOutputPrefix() {
        val found = packet(BackgroundObserveTarget.Result.Found(1), 2)
        for (index in listOf(null, 0, -1, 3, 601, 1L))
            assertNull(decode(found + (Proto.OBSERVE_TARGET_INDEX to index)))
        val omitted = packet(BackgroundObserveTarget.Result.Omitted(3), 2)
        for (index in listOf(null, 0, 1, 2, 601, 3L))
            assertNull(decode(omitted + (Proto.OBSERVE_TARGET_INDEX to index)))
        assertEquals(BackgroundObserveTarget.Result.Omitted(600),
            decode(packet(BackgroundObserveTarget.Result.Omitted(600), 0)))
    }

    @Test fun ambiguityFieldsAreStrictlyTypedWithoutRejectingRealZeroOrOneCounts() {
        val valid = packet(BackgroundObserveTarget.Result.Ambiguous(0, incomplete = true))
        val invalid = listOf(Proto.OBSERVE_TARGET_COUNT to null, Proto.OBSERVE_TARGET_COUNT to -1,
            Proto.OBSERVE_TARGET_COUNT to 601, Proto.OBSERVE_TARGET_COUNT to 1L,
            Proto.OBSERVE_TARGET_INCOMPLETE to null, Proto.OBSERVE_TARGET_INCOMPLETE to 1,
            Proto.OBSERVE_TARGET_PREVIOUS_COUNT to 1, Proto.OBSERVE_TARGET_PREVIOUS_COUNT to 601,
            Proto.OBSERVE_TARGET_PREVIOUS_COUNT to "2")
        for ((key, value) in invalid) assertNull(key, decode(valid + (key to value)))
        assertNull(decode(packet(BackgroundObserveTarget.Result.Replaced("换名")) +
            (Proto.OBSERVE_TARGET_REPLACED_LABEL to 1)))
    }

    @Test fun readOnlyMatchingDoesNotCarryDispatchAuthorizationOrAcknowledgements() {
        val forbidden = setOf(Proto.DISPATCH_TARGET_AUTHORIZATION, Proto.DISPATCH_TARGET_RECHECK,
            Proto.DISPATCH_TARGET_INDEX, Proto.DISPATCH_TARGET_FACTS, Proto.ACTION_ATTEMPTED, Proto.ACCEPTED)
        assertTrue(request().keys.intersect(forbidden).isEmpty())
        for (result in listOf(BackgroundObserveTarget.Result.Found(1), BackgroundObserveTarget.Result.Missing,
            BackgroundObserveTarget.Result.Omitted(3), BackgroundObserveTarget.Result.Replaced("换名"),
            BackgroundObserveTarget.Result.Ambiguous(0, incomplete = true)))
            assertTrue(BackgroundObserveTarget.encode(result).keys.intersect(forbidden).isEmpty())
    }
}
