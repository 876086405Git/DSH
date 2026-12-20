package io.github.ccch1mneyyy.dsh_app.root

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class RootAccessGateTest {
    private fun withRootfs(block: (File) -> Unit) {
        val dir = Files.createTempDirectory("root-gate-test-").toFile()
        try {
            block(dir)
        } finally {
            dir.deleteRecursively()
        }
    }

    private fun writeProfile(rootfs: File, bundles: List<String>, deps: Map<String, String>) {
        val web = File(rootfs, "root/.dsh/profiles/web").apply { mkdirs() }
        val bundlesJson = bundles.joinToString(",") { "\"$it\"" }
        val depsJson = deps.entries.joinToString(",") { "\"${it.key}\":\"${it.value}\"" }
        File(web, "package.json").writeText(
            """{"name":"web","dsh":{"profile":{"bundles":[$bundlesJson]}},"dependencies":{$depsJson}}""",
        )
    }

    private fun writePluginManifest(rootfs: File, pkg: String, body: String) {
        val dir = File(rootfs, "root/.dsh/profiles/web/node_modules/$pkg").apply { mkdirs() }
        File(dir, "package.json").writeText(body)
    }

    @Test fun lockedWhenProfileMissingOrOnlyCoreBundles() = withRootfs { rootfs ->
        val gate = RootAccessGate({ rootfs })
        try {
            val missing = gate.refresh()
            assertFalse(missing.unlocked)
            assertEquals(RootAccessGate.REASON_PLUGIN_REQUIRED, missing.reasonCode)

            writeProfile(rootfs, listOf("@deepseek-ai/dsh-base"), emptyMap())
            val coreOnly = gate.refresh()
            assertFalse(coreOnly.unlocked)
            assertTrue(coreOnly.providers.isEmpty())
        } finally {
            gate.close()
        }
    }

    @Test fun unlocksForAnyEnabledThirdPartyPluginDeclaringHostRoot() = withRootfs { rootfs ->
        val pkg = "@alt-publisher/custom-host-root"
        writeProfile(rootfs, listOf("@deepseek-ai/dsh-base", pkg), mapOf(pkg to "0.1.0"))
        writePluginManifest(
            rootfs,
            pkg,
            """{"name":"$pkg","version":"0.1.0","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"p"}]}}}""",
        )
        val gate = RootAccessGate({ rootfs })
        try {
            val state = gate.refresh()
            assertTrue(state.unlocked)
            assertEquals(setOf(pkg), state.providers)
            assertNull(state.reasonCode)
            assertFalse(state.safeModeBlocked)
        } finally {
            gate.close()
        }
    }

    @Test fun rejectsNonCompliantOrDisabledOrOldCapabilityManifests() = withRootfs { rootfs ->
        val cases = listOf(
            // Old non-neutral capability name must not unlock.
            "pkg-old-cap" to """{"name":"pkg-old-cap","dshGo":{"v":1,"capabilities":["android-root"],"contributes":{"panels":[{"id":"a"}]}}}""",
            // Wrong version.
            "pkg-v2" to """{"name":"pkg-v2","dshGo":{"v":2,"capabilities":["host-root"],"contributes":{"panels":[{"id":"a"}]}}}""",
            // Empty contributes.
            "pkg-empty" to """{"name":"pkg-empty","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{}}}""",
            // Mismatched name.
            "pkg-spoof" to """{"name":"other-pkg","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"a"}]}}}""",
            // Oversized dshGo (> 16 KiB).
            "pkg-huge" to """{"name":"pkg-huge","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"${"x".repeat(17_000)}"}]}}}""",
        )
        writeProfile(
            rootfs,
            bundles = cases.map { it.first },
            deps = cases.associate { it.first to "1.0.0" } + ("pkg-disabled" to "1.0.0"),
        )
        for ((name, manifest) in cases) writePluginManifest(rootfs, name, manifest)
        // Compliant manifest that is installed in dependencies but NOT enabled in bundles.
        writePluginManifest(
            rootfs,
            "pkg-disabled",
            """{"name":"pkg-disabled","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"a"}]}}}""",
        )

        val gate = RootAccessGate({ rootfs })
        try {
            val state = gate.refresh()
            assertFalse(state.unlocked)
            assertTrue(state.providers.isEmpty())
            assertFalse(RootAccessGate.isValidPackageName("../escape"))
            assertFalse(RootAccessGate.isValidPackageName("pkg\u0000bad"))
            assertFalse(RootAccessGate.isValidPackageName("UpperCase"))
        } finally {
            gate.close()
        }
    }

    @Test fun safeModeAndMaintenanceForceLockAndTriggerCascadeRevocation() = withRootfs { rootfs ->
        val pkg = "sample-root-ext"
        writeProfile(rootfs, listOf(pkg), mapOf(pkg to "0.1.0"))
        writePluginManifest(
            rootfs,
            pkg,
            """{"name":"$pkg","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"root"}]}}}""",
        )
        val blocker = AtomicReference<String?>(null)
        val revokedLatch = CountDownLatch(1)
        val revokedReason = AtomicReference<String>()
        val gate = RootAccessGate({ rootfs }, runtimeBlockerProvider = { blocker.get() })
        gate.addRevocationListener { reason, _ ->
            revokedReason.set(reason)
            revokedLatch.countDown()
        }
        try {
            assertTrue(gate.refresh().unlocked)
            val rev1 = gate.current().revision
            assertEquals(rev1, gate.current().revision)

            // Entering safe mode immediately locks and fires revocation cascade.
            blocker.set(RootAccessGate.REASON_SAFE_MODE)
            val locked = gate.current()
            assertFalse(locked.unlocked)
            assertTrue(locked.safeModeBlocked)
            assertEquals(RootAccessGate.REASON_SAFE_MODE, locked.reasonCode)
            assertTrue(locked.revision > rev1)
            assertTrue(revokedLatch.await(3, TimeUnit.SECONDS))
            assertEquals(RootAccessGate.REASON_SAFE_MODE, revokedReason.get())

            // Maintenance mode also blocks.
            blocker.set(RootAccessGate.REASON_RUNTIME_MAINTENANCE)
            val maint = gate.refresh()
            assertFalse(maint.unlocked)
            assertFalse(maint.safeModeBlocked)
            assertEquals(RootAccessGate.REASON_RUNTIME_MAINTENANCE, maint.reasonCode)

            // Clearing blocker restores disk-backed unlocked state (even when engine is stopped).
            blocker.set(null)
            assertTrue(gate.refresh().unlocked)
        } finally {
            gate.close()
        }
    }

    @Test fun fingerprintCacheAvoidsRescanUntilDiskChangesAndRevokesOnUninstall() = withRootfs { rootfs ->
        val pkg = "sample-root-ext"
        writeProfile(rootfs, listOf(pkg), mapOf(pkg to "0.1.0"))
        writePluginManifest(
            rootfs,
            pkg,
            """{"name":"$pkg","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"root"}]}}}""",
        )
        val statCalls = AtomicInteger(0)
        val fakeEpoch = AtomicInteger(1)
        val revoked = CountDownLatch(1)
        val gate = RootAccessGate(
            rootfsProvider = { rootfs },
            statProvider = { f ->
                statCalls.incrementAndGet()
                if (!f.exists()) null
                else RootAccessGate.FileFingerprint(1L, f.path.hashCode().toLong(), fakeEpoch.get().toLong(), 0L, f.length())
            },
        )
        gate.addRevocationListener { _, _ -> revoked.countDown() }
        try {
            val first = gate.refresh()
            assertTrue(first.unlocked)
            val cached = gate.current()
            assertEquals(first.revision, cached.revision)

            // Uninstall plugin by removing it from bundles + bumping fingerprint.
            writeProfile(rootfs, listOf("@deepseek-ai/dsh-base"), emptyMap())
            fakeEpoch.incrementAndGet()
            val after = gate.current()
            assertFalse(after.unlocked)
            assertTrue(after.revision > first.revision)
            assertTrue(revoked.await(3, TimeUnit.SECONDS))
        } finally {
            gate.close()
        }
    }

    @Test fun rejectsManifestResolvedOutsidePrivateRootOrSharedStorage() {
        val container = Files.createTempDirectory("root-gate-private-").toFile()
        val rootfs = File(container, "rootfs").apply { mkdirs() }
        val externalDir = Files.createTempDirectory("root-gate-external-").toFile()
        try {
            val pkg = "sample-root-ext"
            writeProfile(rootfs, listOf(pkg), mapOf(pkg to "0.1.0"))
            val externalManifest = File(externalDir, "package.json").apply {
                writeText("""{"name":"$pkg","version":"0.1.0","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"p"}]}}}""")
            }
            val privateFile = File(rootfs, "root/.dsh/profiles/web/package.json")
            val tawcLinkObj = File(container, "tawcroot/link/42").apply {
                parentFile?.mkdirs()
                writeText("{}")
            }

            assertTrue(RootAccessGate.isInsidePrivateRoot(privateFile, rootfs))
            assertTrue(RootAccessGate.isInsidePrivateRoot(tawcLinkObj, rootfs))
            assertFalse(RootAccessGate.isInsidePrivateRoot(externalManifest, rootfs))
            assertFalse(RootAccessGate.isInsidePrivateRoot(File("/sdcard/evil/package.json"), rootfs))
            assertFalse(RootAccessGate.isInsidePrivateRoot(File("/storage/emulated/0/evil/package.json"), rootfs))

            // Even if a guest symlink resolved outside rootfs (e.g. shared storage), gate stays locked.
            val gate = RootAccessGate(
                rootfsProvider = { rootfs },
                guestFileResolver = { r, guestPath ->
                    if (guestPath.contains("node_modules")) externalManifest
                    else File(r, guestPath.removePrefix("/"))
                },
            )
            try {
                val state = gate.refresh()
                assertFalse(state.unlocked)
                assertTrue(state.providers.isEmpty())
            } finally {
                gate.close()
            }
        } finally {
            externalDir.deleteRecursively()
            container.deleteRecursively()
        }
    }

    @Test fun concurrentRefreshUsesMonotonicGenerationToPreventStaleOverwrite() = withRootfs { rootfs ->
        val pkg = "sample-root-ext"
        writeProfile(rootfs, listOf(pkg), mapOf(pkg to "0.1.0"))
        writePluginManifest(
            rootfs,
            pkg,
            """{"name":"$pkg","version":"0.1.0","dshGo":{"v":1,"capabilities":["host-root"],"contributes":{"panels":[{"id":"p"}]}}}""",
        )
        val slowScanEntered = CountDownLatch(1)
        val allowSlowScanFinish = CountDownLatch(1)
        val blocker = AtomicReference<String?>(null)
        val observedStates = CopyOnWriteArrayList<RootAccessGate.GateState>()
        val lockedObserved = CountDownLatch(1)

        val gate = RootAccessGate(
            rootfsProvider = { rootfs },
            runtimeBlockerProvider = { blocker.get() },
            guestFileResolver = { r, guestPath ->
                if (guestPath.contains("node_modules")) {
                    slowScanEntered.countDown()
                    allowSlowScanFinish.await(3, TimeUnit.SECONDS)
                }
                File(r, guestPath.removePrefix("/"))
            },
        )
        gate.addStateListener { state ->
            observedStates += state
            if (!state.unlocked && state.safeModeBlocked) lockedObserved.countDown()
        }

        try {
            val slowThread = Thread { gate.refresh() }.apply { isDaemon = true; start() }
            assertTrue("Slow scan should enter resolver", slowScanEntered.await(3, TimeUnit.SECONDS))

            // Newer refresh enters safe mode while older disk scan is still in flight.
            blocker.set(RootAccessGate.REASON_SAFE_MODE)
            val safeState = gate.refresh()
            assertFalse(safeState.unlocked)
            assertTrue(safeState.safeModeBlocked)

            // Release the older unlocked scan and ensure it cannot overwrite the newer safe-mode state.
            allowSlowScanFinish.countDown()
            slowThread.join(3_000)

            assertTrue(lockedObserved.await(3, TimeUnit.SECONDS))
            val current = gate.current()
            assertFalse(current.unlocked)
            assertTrue(current.safeModeBlocked)
            assertEquals(RootAccessGate.REASON_SAFE_MODE, current.reasonCode)
            // Listeners must never observe an unlocked event emitted after safe mode locked.
            assertFalse(observedStates.last().unlocked)
        } finally {
            gate.close()
        }
    }
}
