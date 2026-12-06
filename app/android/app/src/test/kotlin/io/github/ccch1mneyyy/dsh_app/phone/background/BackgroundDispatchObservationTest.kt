package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class BackgroundDispatchObservationTest {
    private val target = PhoneAppIdentity("sample.app", 10123)
    private fun payload() = mapOf<String, Any?>(
        Proto.DISPATCH_OBSERVATION_VERSION to 1, Proto.TARGET_IDENTITY_VERSION to 1,
        Proto.PKG to target.packageName, Proto.TARGET_UID to target.uid,
        Proto.TREE_COMPLETE to true, Proto.POOR to false, Proto.ELEMENT_OVERFLOW to 0, Proto.COUNT to 1,
        Proto.DISPATCH_HAS_SECRETS to false, Proto.DISPATCH_READ_PACKAGES to arrayOf("sample.app"),
        Proto.A_ROLE to arrayOf("按钮"), Proto.A_LABEL to arrayOf("Next"),
        Proto.A_STATES to arrayOf(""), Proto.A_VIEW_ID to arrayOfNulls<String>(1),
        Proto.A_INPUT_LABEL to arrayOfNulls<String>(1), Proto.A_FLAGS to intArrayOf(Proto.FLAG_CLICKABLE),
        Proto.A_REGION to intArrayOf(1), Proto.A_INDENT to intArrayOf(0),
        Proto.A_BOUNDS to intArrayOf(1, 2, 20, 30))
    private fun valid(value: Map<String, Any?>) = BackgroundDispatchObservation.valid(target, value::get)
    private fun frame(hasSecrets: Boolean = false) = BackgroundRuntime.frame(
        ScreenSnapshot("b0", "", null, target.packageName, readPackages = setOf(target.packageName)),
        listOf(BackgroundRuntime.Fact(Element(1, "按钮", "Next", Region.MIDDLE,
            packageName = target.packageName, bounds = ElementBounds(1, 2, 20, 30)), true, false, false)),
        true, 0, null, null).copy(hasSecretFields = hasSecrets)
    private fun decode(value: Map<String, Any?>, captured: RuntimeFrame = frame()): RuntimeFrame? {
        var accepted: RuntimeFrame? = null
        val wait = RuntimeWait({ 1000 }, onDispatchObservation = { accepted = it })
        BackgroundDispatchObservation.accept(wait, target, true, { value },
            { before, key -> before[key] }, { captured })
        return accepted
    }

    @Test fun onlyOptedInActionsWithAnExistingTreeRequestAnObservation() {
        for (enabled in listOf(null, false, 1, "true"))
            assertFalse(BackgroundDispatchObservation.requested(Proto.OP_TAP, enabled, true, false))
        assertTrue(BackgroundDispatchObservation.requested(Proto.OP_TAP, true, true, false))
        assertTrue(BackgroundDispatchObservation.requested(Proto.OP_SCROLL, true, true, false))
        assertTrue(BackgroundDispatchObservation.requested(Proto.OP_TEXT, true, true, false))
        assertFalse(BackgroundDispatchObservation.requested(Proto.OP_SCROLL, true, false, false))
        assertFalse(BackgroundDispatchObservation.requested(Proto.OP_TEXT, true, true, true))
        for (op in listOf(Proto.OP_KEY, Proto.OP_CREATE, Proto.OP_LAUNCH, Proto.OP_COORDINATE, Proto.OP_OBSERVE))
            assertFalse(op, BackgroundDispatchObservation.requested(op, true, true, false))
    }

    @Test fun identityCoverageAndSourcesRequireExactTypedFacts() {
        val value = payload()
        assertTrue(valid(value))
        assertFalse(value.containsKey(Proto.SECURE))
        assertFalse(value.containsKey(Proto.FRAME_NOT_READY))
        for ((key, bad) in listOf(Proto.DISPATCH_OBSERVATION_VERSION to 1L,
            Proto.DISPATCH_OBSERVATION_VERSION to 2, Proto.TARGET_IDENTITY_VERSION to "1",
            Proto.TARGET_UID to target.uid.toLong(), Proto.TARGET_UID to 123, Proto.PKG to "other.app",
            Proto.TREE_COMPLETE to 1, Proto.POOR to 0, Proto.DISPATCH_HAS_SECRETS to "false", Proto.ELEMENT_OVERFLOW to -1,
            Proto.ELEMENT_OVERFLOW to 600, Proto.ELEMENT_OVERFLOW to 0L, Proto.COUNT to -1,
            Proto.COUNT to 601, Proto.COUNT to 1L, Proto.SECURE to true, Proto.FRAME_NOT_READY to true,
            Proto.PORTRAIT to "true", Proto.KEYBOARD_UP to 0,
            Proto.DISPATCH_READ_PACKAGES to emptyArray<String>(),
            Proto.DISPATCH_READ_PACKAGES to arrayOf("other.app"),
            Proto.DISPATCH_READ_PACKAGES to arrayOf("sample.app", ""),
            Proto.DISPATCH_READ_PACKAGES to arrayOf<Any>("sample.app", 1)))
            assertFalse("$key=$bad", valid(value + (key to bad)))
        for (key in listOf(Proto.DISPATCH_OBSERVATION_VERSION, Proto.TARGET_IDENTITY_VERSION,
            Proto.PKG, Proto.TARGET_UID, Proto.TREE_COMPLETE, Proto.POOR, Proto.ELEMENT_OVERFLOW,
            Proto.DISPATCH_HAS_SECRETS, Proto.DISPATCH_READ_PACKAGES, Proto.COUNT))
            assertFalse(key, valid(value - key))
    }

    @Test fun everyArrayMustDescribeTheSameCopiedPrefix() {
        val value = payload()
        for (key in listOf(Proto.A_ROLE, Proto.A_LABEL, Proto.A_STATES, Proto.A_VIEW_ID, Proto.A_INPUT_LABEL,
            Proto.A_FLAGS, Proto.A_REGION, Proto.A_INDENT, Proto.A_BOUNDS)) {
            assertFalse(key, valid(value - key))
            assertFalse(key, valid(value + (key to emptyArray<String>())))
            assertFalse(key, valid(value + (key to listOf("Next"))))
        }
        for (key in listOf(Proto.A_ROLE, Proto.A_LABEL, Proto.A_STATES))
            assertFalse(valid(value + (key to arrayOfNulls<String>(1))))
        assertFalse(valid(value + (Proto.A_VIEW_ID to arrayOf<Any>(1))))
        assertFalse(valid(value + (Proto.A_BOUNDS to intArrayOf(1, 2, 20))))
    }

    @Test fun optionalSourcePacketsDoNotInvalidateExistingDispatchFacts() {
        for (raw in listOf(null, 1, "old peer", byteArrayOf(1, 2, 3))) {
            val value = payload() + (Proto.DISPATCH_CLIPPED_SOURCES to raw)
            assertTrue(valid(value))
            assertTrue(BackgroundDispatchObservation.clippedSources(raw).isEmpty())
            assertNotNull(decode(value))
        }
    }

    @Test fun sourceFactsFollowTheActualListChainAndKeepFormatterMismatchesUnknown() {
        val value = "Saved " + "x".repeat(350)
        val label = BackgroundTree.label(value, "", false, false, false)
        val rows = listOf(
            BackgroundDispatchObservation.LabelSource(label, value, 0, true),
            BackgroundDispatchObservation.LabelSource(label, value, 1, true),
            BackgroundDispatchObservation.LabelSource(label, value, 0, false))
        assertEquals(1, BackgroundDispatchObservation.clippedSources(rows, 3).size)
        assertEquals(2, BackgroundDispatchObservation.clippedSources(rows, 2).size)
        assertTrue(BackgroundDispatchObservation.clippedSources(rows, 0).isEmpty())
        assertTrue(BackgroundDispatchObservation.clippedSources(rows, 4).isEmpty())
        val card = "p".repeat(55) + " 4111111111111111" + "tail".repeat(30)
        val displayed = BackgroundTree.label(card, "", false, false, false)
        assertTrue(BackgroundDispatchObservation.clippedSources(listOf(
            BackgroundDispatchObservation.LabelSource(displayed, card, 0, false)), 1).isEmpty())
    }

    @Test fun partialPositiveMatchesDoNotBecomeCompleteNegativeEvidence() {
        for (value in listOf(payload() + (Proto.TREE_COMPLETE to false),
            payload() + (Proto.ELEMENT_OVERFLOW to 1))) {
            val observed = checkNotNull(decode(value))
            assertFalse(observed.complete)
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(
                PlanCondition.Exists(PlanSelector.Literal(text = "Next")), observed, null))
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(
                PlanCondition.Gone(PlanSelector.Literal(text = "Missing")), observed, null))
        }
        val complete = checkNotNull(decode(payload()))
        assertTrue(complete.complete)
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(
            PlanCondition.Gone(PlanSelector.Literal(text = "Missing")), complete, null))
    }

    @Test fun wholeTreeSecretsAndSourcesSurviveAClippedSerializedPrefix() {
        val value = payload() + mapOf(Proto.ELEMENT_OVERFLOW to 1, Proto.DISPATCH_HAS_SECRETS to true,
            Proto.DISPATCH_READ_PACKAGES to arrayOf("sample.app", "earlier.overlay"))
        val observed = checkNotNull(decode(value))
        assertTrue(observed.hasSecretFields)
        assertFalse(observed.complete)
        assertEquals(setOf("sample.app", "earlier.overlay"), observed.snapshot.readPackages)
        assertTrue(checkNotNull(decode(payload(), frame(hasSecrets = true))).hasSecretFields)
    }

    @Test fun missingOldPeerFactsAndUntrustedAcknowledgementsRemainUnknown() {
        var callbacks = 0
        val wait = RuntimeWait({ 1000 }, onDispatchObservation = { assertNull(it); callbacks++ })
        for (ack in listOf(null, false, 1, "true"))
            BackgroundDispatchObservation.accept<Map<String, Any?>>(wait, target, ack,
                { error("untrusted action must not decode facts") },
                { before, key -> before[key] }, { error("no frame") })
        BackgroundDispatchObservation.accept<Map<String, Any?>>(wait, target, true, { null },
            { before, key -> before[key] }, { error("an old peer has no frame") })
        assertEquals(5, callbacks)
    }

    @Test fun noPassiveConsumerDoesNotReadTheAttachmentOrInvokeTheActiveGate() {
        val wait = RuntimeWait({ 1000 }, onBeforeDispatch = { error("passive evidence cannot activate the gate") })
        BackgroundDispatchObservation.accept<Map<String, Any?>>(wait, target, true,
            { error("no requested diagnostic") }, { before, key -> before[key] }, { error("no decoding") })
    }

    @Test fun malformedOrThrowingAttachmentsOnlyClearTheDiagnostic() {
        var callbacks = 0
        val wait = RuntimeWait({ 1000 }, onDispatchObservation = { assertNull(it); callbacks++ })
        BackgroundDispatchObservation.accept(wait, target, true, { payload() - Proto.A_FLAGS },
            { before, key -> before[key] }, { error("malformed facts must not decode") })
        BackgroundDispatchObservation.accept(wait, target, true, { payload() },
            { before, key -> before[key] }, { throw IllegalArgumentException("bad attachment") })
        assertEquals(2, callbacks)
    }

    @Test fun attachmentEncodingFailureCannotRewriteTheOriginalActionReceipt() {
        val response = mutableMapOf<String, Any?>(Proto.OK to true, Proto.ACCEPTED to true, Proto.READBACK to "entered")
        val original = response.toMap()
        BackgroundDispatchObservation.attach<Map<String, Any?>>(encode = { throw IllegalArgumentException("bad encoding") },
            publish = { response[Proto.DISPATCH_OBSERVATION] = it })
        assertEquals(original, response)
        BackgroundDispatchObservation.attach<Map<String, Any?>>(encode = { null },
            publish = { error("no valid facts") })
        assertEquals(original, response)
    }

    @Test fun theOptInDoesNotExtendTheStrictCoordinateRequestGrammar() {
        val request = mapOf<String, Any?>(Proto.OP to Proto.OP_COORDINATE, Proto.OWNER to "owner",
            Proto.PKG to target.packageName, Proto.TARGET_IDENTITY_VERSION to 1, Proto.TARGET_UID to target.uid,
            Proto.BACKGROUND_COORDINATES to 1, Proto.COORDINATE_OBSERVATION to "nonce",
            Proto.GESTURE to "tap", Proto.X to 5, Proto.Y to 5)
        assertNotNull(BackgroundCoordinateRequest.parse(request.keys, request::get))
        val extended = request + (Proto.CAPTURE_DISPATCH_OBSERVATION to true)
        assertNull(BackgroundCoordinateRequest.parse(extended.keys, extended::get))
    }
}
