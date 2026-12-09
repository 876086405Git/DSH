package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.InputStream
import java.nio.file.AccessDeniedException
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Fixed paths and owner permissions; these tests do not model Android descriptor races. */
class SafCopyMovePermissionsTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy {
        File(temp.root, "rootfs").apply { File(this, "root/workspace").mkdirs() }
    }
    private val posix = NioSafPosix()
    private var now = 100L
    private val permissions = SafPermissionStore(clock = { now })
    private val resolver by lazy { SafPathResolver(root, posix) }
    private val ops by lazy { SafFileOps(resolver, permissions) }
    private fun workspace(path: String = "") = SafDocumentId.parse("workspace:/$path")
    private fun at(path: String) = File(root, "root/workspace/$path")
    private fun directory(path: String, mode: Int = 0x1ed): File = at(path).apply {
        mkdirs()
        posix.chmod(this, mode)
    }
    private fun file(path: String, text: String = "payload", mode: Int = 0x1a4): File = at(path).apply {
        parentFile.mkdirs()
        writeText(text)
        posix.chmod(this, mode)
    }
    private fun mode(path: String) = posix.lstat(at(path))!!.permissionBits

    private fun withFixture(action: () -> Unit) {
        var failure: Throwable? = null
        try { action() } catch (error: Throwable) {
            failure = error
            throw error
        } finally {
            try { restoreOwnerAccess(root) } catch (cleanup: Throwable) {
                if (failure == null) throw cleanup
                failure.addSuppressed(cleanup)
            }
        }
    }

    /** Unlock each parent before traversing it, including a failed operation's partial tree. */
    private fun restoreOwnerAccess(file: File) {
        val stat = posix.lstat(file) ?: return
        when (stat.kind) {
            SafNodeKind.DIRECTORY -> {
                posix.chmod(file, stat.permissionBits or 0x1c0)
                for (name in posix.list(file)) restoreOwnerAccess(File(file, name))
            }
            // This fixed fixture has no concurrent actors. The JDK NOFOLLOW chmod opens the
            // file read-only and cannot restore 0000; ordinary chmod can restore the owner bits.
            SafNodeKind.REGULAR -> Files.setAttribute(file.toPath(), "unix:mode", stat.permissionBits or 0x180)
            else -> Unit
        }
    }

    /** Privileged environments must not turn a real EACCES measurement into a false pass. */
    private fun requireOwnerPermissionEnforcement() {
        val probe = directory("permission-probe", 0x140) // 0500
        val denied = try {
            posix.createFile(File(probe, "must-be-denied"), 0x180)
            false
        } catch (_: AccessDeniedException) {
            true
        } finally {
            posix.chmod(probe, 0x1c0)
        }
        assumeTrue("Owner write permissions are bypassed; EACCES measurement is not applicable", denied)
    }

    @Test fun creatingDirectoryDoesNotInheritDeletedRegularFileMode() = withFixture {
        file("slot", mode = 0x180) // 0600 regular file
        ops.delete(workspace("slot"))
        ops.create(workspace(), "slot", directory = true)
        assertEquals(SafNodeKind.DIRECTORY, posix.lstat(at("slot"))!!.kind)
        assertEquals("A file mode must not remove a new directory's search permission", 0x1ed, mode("slot"))
    }

    @Test fun copyingDirectoryDoesNotInheritDeletedRegularFileMode() = withFixture {
        directory("source")
        file("slot", mode = 0x180)
        ops.delete(workspace("slot"))
        ops.copy(workspace("source"), workspace(), "slot")
        assertEquals("The cache entry belongs to a regular file, not this directory", 0x1ed, mode("slot"))
        assertTrue(at("source").isDirectory)
    }

    @Test fun movingDirectoryDoesNotInheritDeletedRegularFileMode() = withFixture {
        directory("source")
        file("slot", mode = 0x180)
        ops.delete(workspace("slot"))
        ops.move(workspace("source"), workspace(), "slot")
        assertEquals("The moved directory keeps its directory mode", 0x1ed, mode("slot"))
        assertFalse(at("source").exists())
    }

    @Test fun creatingFileDoesNotInheritDeletedDirectoryMode() = withFixture {
        directory("slot", 0x1ed)
        ops.delete(workspace("slot"))
        ops.create(workspace(), "slot", directory = false)
        assertEquals("Directory execute bits do not belong to a new ordinary file", 0x1a4, mode("slot"))
    }

    @Test fun copyingFileDoesNotInheritDeletedDirectoryMode() = withFixture {
        file("source", mode = 0x1a4)
        directory("slot", 0x1ed)
        ops.delete(workspace("slot"))
        ops.copy(workspace("source"), workspace(), "slot")
        assertEquals(0x1a4, mode("slot"))
        assertEquals("payload", at("slot").readText())
        assertEquals("payload", at("source").readText())
    }

    @Test fun movingFileDoesNotInheritDeletedDirectoryMode() = withFixture {
        file("source", mode = 0x1a4)
        directory("slot", 0x1ed)
        ops.delete(workspace("slot"))
        ops.move(workspace("source"), workspace(), "slot")
        assertEquals(0x1a4, mode("slot"))
        assertEquals("payload", at("slot").readText())
        assertFalse(at("source").exists())
    }

    @Test fun copyingReadOnlySourceDirectoriesPreservesModesAfterFillingChildren() = withFixture {
        file("source/deep/child", "complete")
        posix.chmod(at("source/deep"), 0x140)
        posix.chmod(at("source"), 0x140)
        ops.copy(workspace("source"), workspace(), "slot")
        assertEquals("complete", at("slot/deep/child").readText())
        assertEquals(0x140, mode("slot"))
        assertEquals(0x140, mode("slot/deep"))
        assertEquals(0x140, mode("source"))
        assertEquals(0x140, mode("source/deep"))
        assertEquals("complete", at("source/deep/child").readText())
    }

    @Test fun copyingIntoRememberedReadOnlyDirectoryFillsTreeBeforeRestoringFinalMode() = withFixture {
        requireOwnerPermissionEnforcement()
        file("source/deep/child", "complete")
        directory("slot", 0x140) // 0500 directory, so the type matches.
        ops.delete(workspace("slot"))
        ops.copy(workspace("source"), workspace(), "slot")
        assertEquals("complete", at("slot/deep/child").readText())
        assertEquals("Restore the remembered read-only directory after its children exist", 0x140, mode("slot"))
        assertEquals("complete", at("source/deep/child").readText())
    }

    @Test fun movingIntoSshRepairsDescendantsBeforeRestoringUnsearchableParent() = withFixture {
        requireOwnerPermissionEnforcement()
        verifyMoveIntoSsh(0x180) // The remembered directory is 0600.
    }

    @Test fun movingIntoSshRepairsDescendantsAndPreservesReadOnlyParent() = withFixture {
        requireOwnerPermissionEnforcement()
        verifyMoveIntoSsh(0x140) // The remembered directory is 0500.
    }

    private fun verifyMoveIntoSsh(finalMode: Int) {
        directory(".ssh", 0x1c0)
        directory(".ssh/slot", finalMode)
        ops.delete(workspace(".ssh/slot"))
        file("source/key", "first", 0x1b6)
        file("source/deep/key", "second", 0x1b6)
        ops.move(workspace("source"), workspace(".ssh"), "slot")
        assertEquals(finalMode, mode(".ssh/slot"))
        // Observation requires search access when the requested final mode is 0600.
        posix.chmod(at(".ssh/slot"), finalMode or 0x1c0)
        assertEquals(0x180, mode(".ssh/slot/key"))
        assertEquals(0x1c0, mode(".ssh/slot/deep"))
        assertEquals(0x180, mode(".ssh/slot/deep/key"))
        assertEquals("first", at(".ssh/slot/key").readText())
        assertEquals("second", at(".ssh/slot/deep/key").readText())
        assertFalse(at("source").exists())
        posix.chmod(at(".ssh/slot"), finalMode)
    }

    @Test fun wholeTreeMoveRemembersEachOldRegularFilePathWithinTtl() = withFixture {
        verifyOldDescendantModes(59_999, 0x1ed, 0x180)
    }

    @Test fun wholeTreeMoveOldRegularFileModesExpireAtTtlBoundary() = withFixture {
        verifyOldDescendantModes(60_000, 0x1a4, 0x1a4)
    }

    private fun verifyOldDescendantModes(elapsed: Long, toolMode: Int, secretMode: Int) {
        file("source/deep/tool", mode = 0x1ed)
        file("source/deep/secret", mode = 0x180)
        directory("archive")
        ops.move(workspace("source"), workspace("archive"))
        now += elapsed
        ops.create(workspace(), "source", directory = true)
        ops.create(workspace("source"), "deep", directory = true)
        ops.create(workspace("source/deep"), "tool", directory = false)
        ops.create(workspace("source/deep"), "secret", directory = false)
        assertEquals("The old canonical tool path has its own TTL entry", toolMode, mode("source/deep/tool"))
        assertEquals("The old canonical secret path has its own TTL entry", secretMode, mode("source/deep/secret"))
        assertEquals("payload", at("archive/source/deep/tool").readText())
        assertEquals("payload", at("archive/source/deep/secret").readText())
    }

    @Test fun wholeTreeMoveRestoresEachDestinationRegularFileModeWithinTtl() = withFixture {
        verifyDestinationDescendantModes(59_999, 0x1c0, 0x100)
    }

    @Test fun wholeTreeMoveIgnoresExpiredDestinationDescendantModes() = withFixture {
        verifyDestinationDescendantModes(60_000, 0x1a4, 0x1b6)
    }

    private fun verifyDestinationDescendantModes(elapsed: Long, toolMode: Int, secretMode: Int) {
        file("archive/source/deep/tool", "old tool", 0x1c0)
        file("archive/source/deep/secret", "old secret", 0x100)
        ops.delete(workspace("archive/source"))
        file("source/deep/tool", "new tool", 0x1a4)
        file("source/deep/secret", "new secret", 0x1b6)
        now += elapsed
        ops.move(workspace("source"), workspace("archive"))
        assertEquals("Apply the cache for each new canonical file path", toolMode, mode("archive/source/deep/tool"))
        assertEquals(secretMode, mode("archive/source/deep/secret"))
        assertEquals("new tool", at("archive/source/deep/tool").readText())
        assertEquals("new secret", at("archive/source/deep/secret").readText())
        assertFalse(at("source").exists())
    }

    @Test fun failedCopyCleansCompletedReadOnlySubtreeWithoutRecordingTemporaryModes() = withFixture {
        requireOwnerPermissionEnforcement()
        // Seed same-kind directory caches through public deletion, without relying on store internals.
        directory("slot/first", 0x140)
        ops.delete(workspace("slot/first"))
        posix.chmod(at("slot"), 0x140)
        ops.delete(workspace("slot"))
        file("source/first/ok", "complete", 0x180)
        file("source/z-denied", "unreadable", 0)
        var completedReadOnlySubtree = false
        val observedPosix = object : SafPosix by posix {
            override fun list(directory: File) = posix.list(directory).sorted()
            override fun input(file: File): InputStream {
                if (file == at("source/z-denied")) {
                    completedReadOnlySubtree = mode("slot/first") == 0x140 &&
                        at("slot/first/ok").readText() == "complete"
                }
                return posix.input(file)
            }
        }
        val observedOps = SafFileOps(SafPathResolver(root, observedPosix), permissions)
        try {
            observedOps.copy(workspace("source"), workspace(), "slot")
            fail("Reading the fixed 0000 source must fail")
        } catch (_: AccessDeniedException) {
            // Expected failure after the first child directory has been finalized.
        }
        assertTrue("The error must occur after the read-only subtree was fully copied", completedReadOnlySubtree)
        assertNull("Rollback removes the whole new tree", posix.lstat(at("slot")))
        assertEquals("complete", at("source/first/ok").readText())
        assertEquals(0, mode("source/z-denied"))

        ops.create(workspace(), "slot", directory = true)
        assertEquals("Rollback must not replace the old 0500 cache with construction mode", 0x140, mode("slot"))
        posix.chmod(at("slot"), 0x1c0)
        ops.create(workspace("slot"), "first", directory = true)
        assertEquals("The old child directory cache also survives rollback", 0x140, mode("slot/first"))
        posix.chmod(at("slot/first"), 0x1c0)
        ops.create(workspace("slot/first"), "ok", directory = false)
        assertEquals("An unpublished copied file must not leave a new cache entry", 0x1a4, mode("slot/first/ok"))
    }
}
