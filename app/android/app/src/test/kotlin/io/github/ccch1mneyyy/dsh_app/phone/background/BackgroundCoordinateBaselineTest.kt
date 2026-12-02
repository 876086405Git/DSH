package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class BackgroundCoordinateBaselineTest {
    private val target = PhoneAppIdentity("sample.app", 10123)
    private fun payload() = mapOf<String, Any?>(
        Proto.COORDINATE_BEFORE_VERSION to 1, Proto.TARGET_IDENTITY_VERSION to 1,
        Proto.PKG to target.packageName, Proto.TARGET_UID to target.uid,
        Proto.TREE_COMPLETE to true, Proto.ELEMENT_OVERFLOW to 0, Proto.COUNT to 1,
        Proto.SECURE to false, Proto.FRAME_NOT_READY to false, Proto.PORTRAIT to true,
        Proto.A_ROLE to arrayOf("按钮"), Proto.A_LABEL to arrayOf("Next"),
        Proto.A_STATES to arrayOf(""), Proto.A_VIEW_ID to arrayOfNulls<String>(1),
        Proto.A_INPUT_LABEL to arrayOfNulls<String>(1), Proto.A_FLAGS to intArrayOf(Proto.FLAG_CLICKABLE),
        Proto.A_REGION to intArrayOf(1), Proto.A_INDENT to intArrayOf(0),
        Proto.A_BOUNDS to intArrayOf(1, 2, 20, 30))
    private fun valid(values: Map<String, Any?>) = BackgroundCoordinateBaseline.valid(target, values::get)
    private fun frame(label: String, complete: Boolean = true, dismissDescriptionSafe: Boolean = false,
                      singleWindow: Boolean = false) = BackgroundRuntime.frame(
        ScreenSnapshot("b0", "", null, target.packageName, readPackages = setOf(target.packageName)),
        listOf(BackgroundRuntime.Fact(Element(1, "按钮", label, Region.MIDDLE, packageName = target.packageName,
            bounds = ElementBounds(1, 2, 20, 30)), true, false, false,
            dismissDescriptionSafe = dismissDescriptionSafe)), complete, 0, true, null, singleWindow)

    @Test fun completeVersionedBeforeFactsRequireTheOriginalTarget() {
        val values = payload()
        assertTrue(valid(values))
        for ((key, bad) in listOf(Proto.COORDINATE_BEFORE_VERSION to 1L, Proto.COORDINATE_BEFORE_VERSION to 2,
            Proto.TARGET_IDENTITY_VERSION to "1", Proto.TARGET_UID to target.uid.toLong(),
            Proto.TARGET_UID to 123, Proto.PKG to "other.app", Proto.TREE_COMPLETE to false,
            Proto.ELEMENT_OVERFLOW to 1, Proto.ELEMENT_OVERFLOW to 0L, Proto.COUNT to 601,
            Proto.COUNT to -1, Proto.COUNT to 1L, Proto.SECURE to true,
            Proto.FRAME_NOT_READY to true, Proto.PORTRAIT to "true", Proto.KEYBOARD_UP to 0))
            assertFalse("$key=$bad", valid(values + (key to bad)))
    }

    @Test fun everyObservationArrayMustDescribeTheSameSerializedPrefix() {
        val values = payload()
        for (key in listOf(Proto.A_ROLE, Proto.A_LABEL, Proto.A_STATES, Proto.A_VIEW_ID, Proto.A_INPUT_LABEL,
            Proto.A_FLAGS, Proto.A_REGION, Proto.A_INDENT, Proto.A_BOUNDS)) {
            assertFalse(key, valid(values - key))
            assertFalse(key, valid(values + (key to emptyArray<String>())))
            assertFalse(key, valid(values + (key to listOf("Next"))))
        }
        for (key in listOf(Proto.A_ROLE, Proto.A_LABEL, Proto.A_STATES))
            assertFalse(key, valid(values + (key to arrayOfNulls<String>(1))))
        assertFalse(valid(values + (Proto.A_VIEW_ID to arrayOf<Any>(1))))
        assertFalse(valid(values + (Proto.A_BOUNDS to intArrayOf(1, 2, 20))))
    }

    @Test fun missingOldPeerAttachmentLeavesTheBaselineUnknownWithoutDecoding() {
        var accepted = 0
        val wait = RuntimeWait({ 1000 }, onBeforeDispatch = { assertNull(it); accepted++ })
        BackgroundCoordinateBaseline.accept<Map<String, Any?>>(wait, target, { null },
            { values, key -> values[key] }, { error("no old-peer baseline to decode") })
        assertEquals(1, accepted)
        BackgroundCoordinateBaseline.accept<Map<String, Any?>>(RuntimeWait({ 1000 }), target,
            { error("no requested comparison: do not decode") }, { values, key -> values[key] },
            { error("no requested comparison") })
    }

    @Test fun malformedOrThrowingPrivateAttachmentDoesNotEraseTheVerifiedActionReceipt() {
        val receipt = BackgroundCoordinateImage.Receipt("nonce", 100, 100)
        val fields = mapOf<String, Any?>(Proto.BACKGROUND_COORDINATES to 1,
            Proto.COORDINATE_OBSERVATION to "nonce", Proto.COORDINATE_WIDTH to 100,
            Proto.COORDINATE_HEIGHT to 100, Proto.OK to true, Proto.ACTION_ATTEMPTED to true)
        val ack = checkNotNull(BackgroundCoordinateImage.Result.parse(receipt, fields::get))
        var callbacks = 0
        val wait = RuntimeWait({ 1000 }, onBeforeDispatch = { assertNull(it); callbacks++ })
        BackgroundCoordinateBaseline.accept(wait, target, { payload() - Proto.TREE_COMPLETE },
            { values, key -> values[key] }, { error("malformed attachment must not decode") })
        BackgroundCoordinateBaseline.accept(wait, target, { payload() },
            { values, key -> values[key] }, { throw IllegalArgumentException("bad attachment") })
        assertEquals(2, callbacks)
        assertTrue(ack.ok)
        assertTrue(ack.attempted)
    }

    @Test fun changedComparesTheCapturedBeforeTreeRatherThanThePublishedOrAfterTree() {
        val capturedBefore = frame("before injection")
        val after = frame("after injection")
        var baseline: RuntimeFrame? = null
        val wait = RuntimeWait({ 1000 }, condition = { current ->
            RuntimeConditions.check(PlanCondition.Changed, current, baseline)
        }, onBeforeDispatch = { baseline = it })
        assertEquals(ConditionCheck.Pending, wait.condition!!.invoke(after))
        BackgroundCoordinateBaseline.accept(wait, target, { payload() },
            { values, key -> values[key] }, { capturedBefore })
        assertSame(capturedBefore, baseline)
        assertEquals(ConditionCheck.Met, wait.condition.invoke(after))
        assertEquals(ConditionCheck.Pending, wait.condition.invoke(capturedBefore))
        assertEquals(ConditionCheck.Pending, wait.condition.invoke(after.copy(complete = false)))
        assertEquals("b0", baseline!!.snapshot.id)
        assertEquals("", baseline!!.snapshot.text)
    }

    @Test fun interruptionWhileReadingTheAttachmentStillStopsTheCaller() {
        val interrupted = InterruptedException("cancelled")
        val wait = RuntimeWait({ 1000 }, onBeforeDispatch = { error("cancelled facts must not be accepted") })
        try {
            BackgroundCoordinateBaseline.accept<Map<String, Any?>>(wait, target, { throw interrupted },
                { values, key -> values[key] }, { error("no decode") })
            fail("interruption must propagate")
        } catch (actual: InterruptedException) { assertSame(interrupted, actual) }
    }

    @Test fun unknownOrOverflowedAttachmentCannotSatisfyChanged() {
        var baseline: RuntimeFrame? = frame("stale")
        val wait = RuntimeWait({ 1000 }, onBeforeDispatch = { baseline = it })
        for (bad in listOf(emptyMap(), payload() + (Proto.COORDINATE_BEFORE_VERSION to 9),
            payload() + (Proto.ELEMENT_OVERFLOW to 1), payload() + (Proto.TREE_COMPLETE to false))) {
            BackgroundCoordinateBaseline.accept(wait, target, { bad }, { values, key -> values[key] },
                { error("unknown baseline must not decode") })
            assertNull(baseline)
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Changed, frame("after"), baseline))
        }
    }

    @Test fun responseOnlyBaselineDoesNotExtendTheCoordinateRequestGrammar() {
        val request = mapOf<String, Any?>(Proto.OP to Proto.OP_COORDINATE, Proto.OWNER to "owner",
            Proto.PKG to target.packageName, Proto.TARGET_IDENTITY_VERSION to 1, Proto.TARGET_UID to target.uid,
            Proto.BACKGROUND_COORDINATES to 1, Proto.COORDINATE_OBSERVATION to "nonce",
            Proto.GESTURE to "tap", Proto.X to 5, Proto.Y to 5)
        assertNotNull(BackgroundCoordinateRequest.parse(request.keys, request::get))
        val extended = request + (Proto.COORDINATE_BEFORE to payload())
        assertNull(BackgroundCoordinateRequest.parse(extended.keys, extended::get))
    }

    @Test fun dismissalPermissionDoesNotMakeAnUnchangedCoordinatePageLookChanged() {
        val capturedBefore = frame("Skip")
        val after = frame("Skip", dismissDescriptionSafe = true, singleWindow = true)
        var baseline: RuntimeFrame? = null
        val wait = RuntimeWait({ 1000 }, condition = { current ->
            RuntimeConditions.check(PlanCondition.Changed, current, baseline)
        }, onBeforeDispatch = { baseline = it })
        val fields = payload() + (Proto.A_LABEL to arrayOf("Skip"))
        BackgroundCoordinateBaseline.accept(wait, target, { fields },
            { values, key -> values[key] }, { capturedBefore })
        assertSame(capturedBefore, baseline)
        assertNull(LocalDismissCandidates.find(capturedBefore))
        assertNotNull(LocalDismissCandidates.find(after))
        assertNotEquals(capturedBefore.formatted.elements.single().key, after.formatted.elements.single().key)
        assertEquals(ConditionCheck.Pending, wait.condition!!.invoke(after))
        assertFalse(BackgroundRuntime.changed(capturedBefore, after))
        assertTrue(BackgroundRuntime.same(capturedBefore, after))
    }

    @Test fun actualContentChangesRemainVisibleWhenDismissalPermissionBecomesKnown() {
        val capturedBefore = frame("Skip")
        val after = frame("Got it", dismissDescriptionSafe = true, singleWindow = true)
        var baseline: RuntimeFrame? = null
        val wait = RuntimeWait({ 1000 }, condition = { current ->
            RuntimeConditions.check(PlanCondition.Changed, current, baseline)
        }, onBeforeDispatch = { baseline = it })
        val fields = payload() + (Proto.A_LABEL to arrayOf("Skip"))
        BackgroundCoordinateBaseline.accept(wait, target, { fields },
            { values, key -> values[key] }, { capturedBefore })
        assertNull(LocalDismissCandidates.find(capturedBefore))
        assertNotNull(LocalDismissCandidates.find(after))
        assertEquals(ConditionCheck.Met, wait.condition!!.invoke(after))
        assertTrue(BackgroundRuntime.changed(capturedBefore, after))
        assertFalse(BackgroundRuntime.same(capturedBefore, after))
    }
}
