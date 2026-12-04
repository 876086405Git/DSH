package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class OwnWriteScopeTest {
    private val installed = SafetyRules.OWN_PACKAGE + ".test"
    private val other = "example.reader"
    private fun target(pkg: String?) = TargetInfo("s1", 1, "view", "", pkg, null, false, false, false)

    private fun gate(mode: ConfirmMode) = SafetyGate(
        { PhonePolicies(confirmMode = mode, unlocks = PhoneUnlocks(ownApp = true)) },
        PhoneTasks().apply { begin() }, { null }, installedPackage = installed,
    )

    @Test fun ownActionsRefuseBeforeConsentWhileGlobalNavigationStillWorks() {
        for (mode in ConfirmMode.entries) {
            val gate = gate(mode)
            for (pkg in listOf(installed, SafetyRules.OWN_PACKAGE)) {
                for (kind in WriteKind.entries.filter { it != WriteKind.KEY }) {
                    val result = gate.checkWrite(kind, target(pkg), pkg, null)
                    assertEquals("own-app", (result as? SafetyGate.Verdict.Refuse)?.rule)
                }
                assertSame(SafetyGate.Verdict.Allow, gate.checkWrite(WriteKind.KEY, null, pkg, null))
            }
        }
    }

    @Test fun selectionAndBackgroundWindowCanIdentifyTheReceiver() {
        val gate = gate(ConfirmMode.ALWAYS)
        val byNode = gate.checkWrite(WriteKind.TYPE, target(installed), other, null)
        assertEquals("own-app", (byNode as? SafetyGate.Verdict.Refuse)?.rule)

        val scope = VisualScope.Background("task", PhoneAppIdentity(installed, 1234), Any())
        val visual = VisualTarget(scope, target(null))
        val byWindow = gate.checkWrite(WriteKind.TAP_XY, visual.target, null, null, visual = visual)
        assertEquals("own-app", (byWindow as? SafetyGate.Verdict.Refuse)?.rule)
        assertSame(SafetyGate.Verdict.Allow, gate.checkWrite(WriteKind.TAP, target(other), other, null))
    }

    @Test fun planCardDoesNotOfferAnOwnAppGrant() {
        val gate = gate(ConfirmMode.ASK)
        val ownApps = mapOf(installed to null, SafetyRules.OWN_PACKAGE to null)
        assertSame(SafetyGate.Verdict.Allow, gate.checkPlanApps(ownApps))
        val mixed = gate.checkPlanApps(ownApps + (other to null)) as SafetyGate.Verdict.Confirm
        assertEquals(setOf(other), mixed.request.appPackages)
    }
}
