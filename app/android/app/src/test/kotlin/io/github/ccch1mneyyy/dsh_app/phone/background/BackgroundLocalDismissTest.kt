package io.github.ccch1mneyyy.dsh_app.phone.background

import org.junit.Assert.*
import org.junit.Test

class BackgroundLocalDismissTest {
    @Test fun thePrivateRequestIsOnlyIntegerOneOnTap() {
        assertTrue(BackgroundLocalDismiss.validRequest(Proto.OP_TAP, false, null))
        assertTrue(BackgroundLocalDismiss.validRequest(Proto.OP_TAP, true, 1))
        for (value in listOf(null, false, true, 0, 2, 1L, "1"))
            assertFalse("$value", BackgroundLocalDismiss.validRequest(Proto.OP_TAP, true, value))
        for (op in listOf(null, Proto.OP_LAUNCH, Proto.OP_OBSERVE, Proto.OP_TEXT, Proto.OP_SCROLL,
            Proto.OP_KEY, Proto.OP_COORDINATE, Proto.OP_RELEASE))
            assertFalse("$op", BackgroundLocalDismiss.validRequest(op, true, 1))
    }

    @Test fun missingAndSensitiveDescriptionFactsCannotAdmitTheFreshTarget() {
        val clickable = Proto.FLAG_CLICKABLE
        val safe = clickable or Proto.FLAG_DISMISS_DESCRIPTION_SAFE
        assertTrue(BackgroundLocalDismiss.freshTargetSafe(true, safe, emptyList(), true, false))
        assertFalse(BackgroundLocalDismiss.freshTargetSafe(true, safe, emptyList(), false, false))
        assertFalse(BackgroundLocalDismiss.freshTargetSafe(true, safe, emptyList(), true, true))
        assertFalse(BackgroundLocalDismiss.freshTargetSafe(false, safe, emptyList(), true, false))
        assertFalse(BackgroundLocalDismiss.freshTargetSafe(true, clickable, emptyList(), true, false))
        assertFalse(BackgroundLocalDismiss.freshTargetSafe(true, Proto.FLAG_DISMISS_DESCRIPTION_SAFE, emptyList(), true, false))
        assertFalse(BackgroundLocalDismiss.freshTargetSafe(true, safe, listOf("不可用"), true, false))
        for (flag in listOf(Proto.FLAG_PASSWORD, Proto.FLAG_SECRET, Proto.FLAG_EDITABLE, Proto.FLAG_SENSITIVE))
            assertFalse(BackgroundLocalDismiss.freshTargetSafe(true, safe or flag, emptyList(), true, false))
    }

    @Test fun changingOnlyTheDescriptionClearsTheFreshPermissionWithoutChangingOrdinaryConfirmation() {
        fun nativeFlags(description: String?) = Proto.FLAG_CLICKABLE or
            (if (BackgroundLocalDismiss.descriptionSafe(description)) Proto.FLAG_DISMISS_DESCRIPTION_SAFE else 0)
        val before = nativeFlags(null)
        val after = nativeFlags("支付")
        assertTrue(BackgroundLocalDismiss.freshTargetSafe(true, before, emptyList(), true, false))
        assertFalse(BackgroundLocalDismiss.freshTargetSafe(true, after, emptyList(), true, false))
        assertEquals(BackgroundPolicy.needsConfirm(before, "Skip", false, false),
            BackgroundPolicy.needsConfirm(after, "Skip", false, false))
        for (safe in listOf(null, "", "ordinary hint")) assertTrue(BackgroundLocalDismiss.descriptionSafe(safe))
        for (unsafe in listOf("支付", "同意", "verification code", "x".repeat(1000) + " 支付"))
            assertFalse(unsafe, BackgroundLocalDismiss.descriptionSafe(unsafe))
    }
}
