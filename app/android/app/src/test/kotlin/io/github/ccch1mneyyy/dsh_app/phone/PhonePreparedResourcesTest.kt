package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class PhonePreparedResourcesTest {
    private val owner = (PhoneTasks().begin() as PhoneTasks.Begin.Go).owner
    private val first = PhoneAppIdentity("sample.first", 10123)
    private val second = PhoneAppIdentity("sample.second", 10124)

    @Test fun backgroundPlanCarriesAllNativeIdentitiesWithoutAnUnknownAppLease() {
        val sameUid = PhoneAppIdentity("sample.alias", first.uid)
        val launch = TestSystemLaunch(SystemTarget.Known(AppEntry("First", first)))
        val call = PhoneCore.PreparedCall("run", Args(emptyMap()), owner,
            listOf(PhoneScreen.MAIN, PhoneScreen.BACKGROUND), launch = launch,
            plannedApps = linkedSetOf(first, second, sameUid), backgroundPlanOpen = true)

        assertEquals(first, call.knownApp)
        assertEquals(setOf(first, second, sameUid), call.knownApps)
        assertTrue(call.borrowsMainForBackgroundOpen)
        assertFalse(call.unknownApp)
        // Resource admission and native confirmation are still separate facts.
        assertFalse(call.borrowedMainForBackgroundOpen)
        assertFalse(call.backgroundOpenConfirmed)
    }

    @Test fun mainPlanRetainsUnknownAppExclusionAlongsideItsKnownTargets() {
        val call = PhoneCore.PreparedCall("run", Args(emptyMap()), owner,
            listOf(PhoneScreen.MAIN), plannedApps = setOf(first, second))
        assertEquals(setOf(first, second), call.knownApps)
        assertTrue(call.unknownApp)
        assertFalse(call.borrowsMainForBackgroundOpen)
    }

    @Test fun ordinaryOpenAndReplayKeepTheirOriginalSingleAppRoutes() {
        val launch = TestSystemLaunch(SystemTarget.Known(AppEntry("First", first)))
        val main = PhoneCore.PreparedCall(PhoneToolCatalog.OPEN, Args(emptyMap()), owner,
            listOf(PhoneScreen.MAIN), launch = launch)
        val background = PhoneCore.PreparedCall(PhoneToolCatalog.OPEN, Args(mapOf("background" to true)), owner,
            listOf(PhoneScreen.MAIN, PhoneScreen.BACKGROUND), launch = launch)
        val replay = PhoneCore.PreparedCall("replay", Args(emptyMap()), owner,
            listOf(PhoneScreen.BACKGROUND), replayApp = second)

        assertEquals(setOf(first), main.knownApps)
        assertTrue(main.unknownApp)
        assertFalse(main.borrowsMainForBackgroundOpen)
        assertEquals(setOf(first), background.knownApps)
        assertFalse(background.unknownApp)
        assertTrue(background.borrowsMainForBackgroundOpen)
        assertEquals(setOf(second), replay.knownApps)
        assertFalse(replay.unknownApp)
        assertFalse(replay.borrowsMainForBackgroundOpen)
    }
}
