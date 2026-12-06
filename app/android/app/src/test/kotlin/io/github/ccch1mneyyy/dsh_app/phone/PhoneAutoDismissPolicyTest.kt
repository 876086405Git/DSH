package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class PhoneAutoDismissPolicyTest {
    private val configured = PhonePolicies(
        denyPackages = listOf("denied.app"),
        confirmEveryWritePackages = listOf("confirmed.app"),
        confirmMode = ConfirmMode.TASK,
        unlocks = PhoneUnlocks(ownApp = true),
        alwaysAllowEnabled = true,
        alwaysAllowPackages = listOf("allowed.app"),
        autoDismissEnabled = false,
    )

    @Test fun newAndOlderStoredPoliciesEnableDismissalByDefault() {
        assertTrue(PhonePolicies().autoDismissEnabled)
        assertTrue(PhonePolicies.fromMap(null).autoDismissEnabled)
        assertTrue(PhonePolicies.fromMap(emptyMap<String, Any?>()).autoDismissEnabled)
        val older = configured.toMap() - "autoDismissEnabled"
        assertEquals(configured.copy(autoDismissEnabled = true), PhonePolicies.fromMap(older))
    }

    @Test fun absentAndMalformedFlagsKeepTheCurrentChoice() {
        for (enabled in listOf(false, true)) {
            val base = configured.copy(autoDismissEnabled = enabled)
            assertEquals(base, PhonePolicies.fromMap(null, base))
            assertEquals(base, PhonePolicies.fromMap(emptyMap<String, Any?>(), base))
            for (value in listOf(null, "true", "false", 0, 1, emptyList<Any>(), emptyMap<String, Any>())) {
                assertEquals(base, PhonePolicies.fromMap(mapOf("autoDismissEnabled" to value), base))
            }
        }
    }

    @Test fun explicitBooleanUpdatesOnlyTheDismissalFlag() {
        for (enabled in listOf(false, true)) {
            val updated = PhonePolicies.fromMap(mapOf("autoDismissEnabled" to enabled), configured)
            assertEquals(configured.copy(autoDismissEnabled = enabled), updated)
            assertEquals(enabled, updated.toMap()["autoDismissEnabled"])
            val stored = Json.parse(Json.write(updated.toMap())) as Map<*, *>
            assertEquals(updated, PhonePolicies.fromMap(stored))
        }
    }

    @Test fun unrelatedUpdatesKeepTheDismissalChoice() {
        val updated = PhonePolicies.fromMap(mapOf("confirmMode" to "always"), configured)
        assertEquals(configured.copy(confirmMode = ConfirmMode.ALWAYS), updated)
        assertFalse(updated.autoDismissEnabled)
    }

    @Test fun changingDismissalWhileBusyDoesNotLiftAHardRule() {
        for (enabled in listOf(false, true)) {
            val updated = PhonePolicies.update(mapOf("autoDismissEnabled" to enabled), configured) {
                error("No hard rule was lifted")
            }
            assertEquals(configured.copy(autoDismissEnabled = enabled), updated)
        }
        assertNull(PhonePolicies.update(mapOf("unlocks" to mapOf("secretFields" to true)), configured) { true })
    }
}
