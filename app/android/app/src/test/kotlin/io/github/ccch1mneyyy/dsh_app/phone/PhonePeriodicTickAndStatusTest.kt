package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.background.AdbStatus
import io.github.ccch1mneyyy.dsh_app.phone.background.BackgroundPolicy
import io.github.ccch1mneyyy.dsh_app.phone.background.RootStatus
import io.github.ccch1mneyyy.dsh_app.phone.background.ShizukuStatus
import io.github.ccch1mneyyy.dsh_app.phone.background.buildBackgroundStatusSnapshot
import org.junit.Assert.*
import org.junit.Test

class PhonePeriodicTickAndStatusTest {
    @Test fun foregroundSinkAloneDoesNotArmPeriodicTickWithoutSettingsLease() {
        assertFalse(
            phoneNeedsPeriodicTick(
                hasActiveOwner = false,
                backgroundHeldSlots = 0,
                hasParkedDisplays = false,
                enabled = true,
                a11yConnected = true,
                a11yKeeperGranted = true,
                appVisible = true,
                hasSinks = true,
                settingsObserving = false,
            ),
        )
    }

    @Test fun settingsObservingLeaseArmsTickOnlyInForegroundWhileEnabled() {
        assertTrue(
            phoneNeedsPeriodicTick(
                hasActiveOwner = false,
                backgroundHeldSlots = 0,
                hasParkedDisplays = false,
                enabled = true,
                a11yConnected = true,
                a11yKeeperGranted = false,
                appVisible = true,
                hasSinks = true,
                settingsObserving = true,
            ),
        )
        assertFalse(
            phoneNeedsPeriodicTick(
                hasActiveOwner = false,
                backgroundHeldSlots = 0,
                hasParkedDisplays = false,
                enabled = true,
                a11yConnected = true,
                a11yKeeperGranted = false,
                appVisible = false,
                hasSinks = true,
                settingsObserving = true,
            ),
        )
        assertFalse(
            phoneNeedsPeriodicTick(
                hasActiveOwner = false,
                backgroundHeldSlots = 0,
                hasParkedDisplays = false,
                enabled = false,
                a11yConnected = true,
                a11yKeeperGranted = false,
                appVisible = true,
                hasSinks = true,
                settingsObserving = true,
            ),
        )
    }

    @Test fun activeOwnerHeldSlotsParkedDisplaysAndA11yKeeperAlwaysKeepTickAlive() {
        assertTrue(
            phoneNeedsPeriodicTick(
                hasActiveOwner = true,
                backgroundHeldSlots = 0,
                hasParkedDisplays = false,
                enabled = true,
                a11yConnected = true,
                a11yKeeperGranted = false,
                appVisible = false,
                hasSinks = false,
                settingsObserving = false,
            ),
        )
        assertTrue(
            phoneNeedsPeriodicTick(
                hasActiveOwner = false,
                backgroundHeldSlots = 1,
                hasParkedDisplays = false,
                enabled = true,
                a11yConnected = true,
                a11yKeeperGranted = false,
                appVisible = false,
                hasSinks = false,
                settingsObserving = false,
            ),
        )
        assertTrue(
            phoneNeedsPeriodicTick(
                hasActiveOwner = false,
                backgroundHeldSlots = 0,
                hasParkedDisplays = true,
                enabled = true,
                a11yConnected = true,
                a11yKeeperGranted = false,
                appVisible = false,
                hasSinks = false,
                settingsObserving = false,
            ),
        )
        assertTrue(
            phoneNeedsPeriodicTick(
                hasActiveOwner = false,
                backgroundHeldSlots = 0,
                hasParkedDisplays = false,
                enabled = true,
                a11yConnected = false,
                a11yKeeperGranted = true,
                appVisible = false,
                hasSinks = false,
                settingsObserving = false,
            ),
        )
    }

    @Test fun backgroundStatusReadsEachStarterExactlyOnceAcrossAllModes() {
        val shizukuFacts = ShizukuStatus.fromFacts(appInstalled = true, suiInitialized = false, binderAlive = true, permissionGranted = true)
        val suiFacts = ShizukuStatus.fromFacts(appInstalled = false, suiInitialized = true, binderAlive = true, permissionGranted = true)
        val adbFacts = AdbStatus(wirelessDebugging = true, paired = true, connected = true)
        val rootFacts = RootStatus(checked = true, available = true, connected = true, starting = false, reasonCode = null)

        for ((mode, shizuku) in listOf(
            "off" to shizukuFacts,
            "shizuku" to shizukuFacts,
            "shizuku" to suiFacts, // mismatch path previously called shizuku.status() 3x
            "sui" to suiFacts,
            "sui" to shizukuFacts,
            "adb" to shizukuFacts,
            "root" to shizukuFacts,
        )) {
            var shizukuReads = 0
            var adbReads = 0
            var rootReads = 0

            val snap = buildBackgroundStatusSnapshot(
                mode = mode,
                androidOk = true,
                selectingResource = false,
                rootSelected = mode == "root",
                secureSettingsGranted = false,
                viewportPreset = "portrait",
                keepMap = mapOf("enabled" to false),
                readShizuku = { shizukuReads++; shizuku },
                readAdb = { adbReads++; adbFacts },
                readRoot = { rootReads++; rootFacts },
                shizukuReason = { if (it.installed && it.running && it.granted) null else "shizuku_not_ready" },
                adbReason = { if (it.connected) null else "adb_not_ready" },
                rootReason = { if (it.connected) null else "root_not_ready" },
                connectionReason = { null },
                providerMismatch = { expected, actual -> "mismatch:$expected:$actual" },
                notReady = { "not_ready" },
                unreadyText = { unready -> "unready:${unready.name}" },
                rootLegacyClient = { "legacy_root" },
            )

            assertEquals("mode=$mode shizukuReads", 1, shizukuReads)
            assertEquals("mode=$mode adbReads", 1, adbReads)
            assertEquals("mode=$mode rootReads", 1, rootReads)
            assertSame(shizuku, snap.shizuku)
            assertSame(adbFacts, snap.adb)

            val privileged = snap.map["privileged"] as Map<*, *>
            if (mode == "shizuku" && shizuku.provider == ShizukuStatus.SUI) {
                assertEquals(false, privileged["ready"])
                assertEquals("mismatch:Shizuku:Sui", privileged["reason"])
            } else if (mode == "sui" && shizuku.provider == ShizukuStatus.SHIZUKU) {
                assertEquals(false, privileged["ready"])
                assertEquals("mismatch:Sui:Shizuku", privileged["reason"])
            } else if (mode != "off") {
                assertEquals(true, privileged["ready"])
                assertNull(privileged["reason"])
            }
        }
    }
}
