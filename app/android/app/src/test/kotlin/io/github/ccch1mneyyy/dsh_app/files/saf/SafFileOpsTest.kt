package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SafFileOpsTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy { File(temp.root, "rootfs").apply { mkdirs(); File(this, "root/workspace").mkdirs() } }
    private val posix = NioSafPosix()
    private var now = 100L
    private val permissions = SafPermissionStore(clock = { now })
    private val resolver by lazy { SafPathResolver(root, posix) }
    private val ops by lazy { SafFileOps(resolver, permissions) }
    private fun id(path: String) = SafDocumentId.parse("rootfs:/$path")
    private fun workspace(path: String = "") = SafDocumentId.parse("workspace:/$path")
    private fun file(path: String, text: String = "original", mode: Int = 0x1a4): File =
        File(root, path).apply { parentFile.mkdirs(); writeText(text); posix.chmod(this, mode) }
    private fun link(path: String, target: String): File = File(root, path).apply {
        parentFile.mkdirs(); Files.createSymbolicLink(toPath(), Paths.get(target))
    }
    private fun tawc(token: String, text: String = "shared", mode: Int = 0x1ed): File =
        File(root.parentFile, "tawcroot/link/$token").apply { parentFile.mkdirs(); writeText(text); posix.chmod(this, mode) }
    private fun mode(path: String) = posix.lstat(File(root, path))!!.permissionBits

    @Test fun deletingLibSymlinkNeverWalksItsTarget() {
        val library = file("usr/lib/pkg/libc.so.6")
        val alias = link("lib", "usr/lib")
        ops.delete(id("lib"))
        assertNull(posix.lstat(alias))
        assertEquals("original", library.readText())
    }

    @Test fun recursiveDeleteUnlinksNestedAndDanglingLinksOnly() {
        val saved = file("kept/keep.txt")
        file("root/workspace/tree/deep/a")
        link("root/workspace/tree/alias", "/kept")
        link("root/workspace/tree/broken", "absent")
        ops.delete(workspace("tree"))
        assertNull(posix.lstat(File(root, "root/workspace/tree")))
        assertEquals("original", saved.readText())
    }

    @Test fun deleteThenCreateRestoresExecutableAndPrivateModesUntilExpiry() {
        for ((name, wanted) in listOf("tool" to 0x1ed, "secret" to 0x180)) {
            file("root/workspace/$name", mode = wanted)
            ops.delete(workspace(name))
            now += 59_999
            ops.create(workspace(), name, directory = false)
            assertEquals(wanted, mode("root/workspace/$name"))
            ops.delete(workspace(name))
            now += 60_000
            ops.create(workspace(), name, directory = false)
            assertEquals(0x1a4, mode("root/workspace/$name"))
        }
    }

    @Test fun renameIntoDeletedPathRestoresItsModeAndRecordsSourceMode() {
        file("root/workspace/tool", mode = 0x1ed)
        file("root/workspace/new", "replacement", mode = 0x180)
        ops.delete(workspace("tool"))
        assertEquals(workspace("tool"), ops.rename(workspace("new"), "tool"))
        assertEquals("replacement", File(root, "root/workspace/tool").readText())
        assertEquals(0x1ed, mode("root/workspace/tool"))
        ops.create(workspace(), "new", directory = false)
        assertEquals(0x180, mode("root/workspace/new"))
    }

    @Test fun explicitReplacementRemembersDestinationBeforeAtomicRename() {
        file("root/workspace/secret", "old", 0x180)
        file("root/workspace/temp", "new", 0x1a4)
        ops.move(workspace("temp"), workspace(), "secret", replace = true)
        assertEquals("new", File(root, "root/workspace/secret").readText())
        assertEquals(0x180, mode("root/workspace/secret"))
    }

    @Test fun movingIntoSshTightensOrdinaryDescendantsWithoutFollowingAliases() {
        file("root/workspace/key", mode = 0x1b6)
        ops.create(workspace(), ".ssh", directory = true)
        ops.move(workspace("key"), workspace(".ssh"))
        assertEquals(0x1c0, mode("root/workspace/.ssh"))
        assertEquals(0x180, mode("root/workspace/.ssh/key"))
        file("root/workspace/tree/child", mode = 0x1b6)
        val saved = file("root/workspace/saved", mode = 0x1a4)
        link("root/workspace/tree/link", "../saved")
        ops.move(workspace("tree"), workspace(".ssh"))
        assertEquals(0x180, mode("root/workspace/.ssh/tree/child"))
        assertEquals(0x1a4, posix.lstat(saved)!!.permissionBits)
    }

    @Test fun movedLibraryAndWrittenElfGetExecutionButOrdinaryTextDoesNot() {
        file("usr/lib/.keep")
        file("root/workspace/libc.so.6", mode = 0x180)
        ops.move(id("root/workspace/libc.so.6"), id("usr/lib"))
        assertEquals(0x1ed, mode("usr/lib/libc.so.6"))
        val elf = file("usr/bin/new-tool")
        elf.writeBytes(byteArrayOf(0x7f, 0x45, 0x4c, 0x46))
        ops.applyMode(id("usr/bin/new-tool"))
        assertEquals(0x1ed, mode("usr/bin/new-tool"))
        file("usr/bin/script", "#!/bin/sh")
        ops.applyMode(id("usr/bin/script"))
        assertEquals(0x1ed, mode("usr/bin/script"))
        file("root/workspace/readme.txt", "#!/not-a-system-tool")
        ops.applyMode(workspace("readme.txt"))
        assertEquals(0x1a4, mode("root/workspace/readme.txt"))
    }

    @Test fun everyWriteModeDetachesTawcNamesAndLeavesOtherNamesUnchanged() {
        for ((index, openMode) in SafOpenMode.entries.filter { it.writable }.withIndex()) {
            val token = (100 + index).toString()
            val stored = tawc(token)
            link("root/workspace/name-$token", "tawcroot:link:$token")
            link("root/workspace/other-$token", "tawcroot:link:$token")
            val node = ops.prepareWrite(workspace("name-$token"), openMode)
            assertEquals(SafNodeKind.REGULAR, posix.lstat(node.file)!!.kind)
            assertNull(node.poolLink)
            assertEquals(if (openMode.preserve) "shared" else "", node.file.readText())
            assertEquals(0x1ed, node.stat.permissionBits)
            posix.output(node.file, openMode.append).use { it.write("changed".toByteArray()) }
            assertEquals("shared", stored.readText())
            assertEquals("shared", resolver.resolve(workspace("other-$token")).file.readText())
        }
    }

    @Test fun prootIntermediateNamesAndAliasWritesDoNotModifyPool() {
        val stored = file("root/.l2s/.l2s.lib0001.0002", "shared", 0x180)
        link("root/.l2s/.l2s.lib0001", stored.absolutePath)
        link("root/workspace/a", File(root, "root/.l2s/.l2s.lib0001").absolutePath)
        link("root/workspace/alias", "a")
        val written = ops.prepareWrite(workspace("alias"), SafOpenMode.READ_WRITE)
        assertEquals(File(root, "root/workspace/a"), written.file)
        assertEquals(0x180, written.stat.permissionBits)
        written.file.writeText("changed")
        assertEquals("shared", stored.readText())
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(File(root, "root/workspace/alias"))!!.kind)
    }

    @Test fun hardLinkedDirectorySymlinkDoesNotBecomeAFileWhenWritingAChild() {
        file("root/workspace/dir/child")
        val stored = File(root.parentFile, "tawcroot/link/500").apply { parentFile.mkdirs() }
        Files.createSymbolicLink(stored.toPath(), Paths.get("dir"))
        val alias = link("root/workspace/alias", "tawcroot:link:500")
        val node = ops.prepareWrite(workspace("alias/child"), SafOpenMode.READ_WRITE)
        assertEquals(File(root, "root/workspace/dir/child"), node.file)
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(alias)!!.kind)
    }

    @Test fun deletionRecordsObjectPermissionsRatherThanSymlinkPermissions() {
        val stored = tawc("901", mode = 0x180)
        link("root/workspace/name", "tawcroot:link:901")
        ops.delete(workspace("name"))
        ops.create(workspace(), "name", directory = false)
        assertEquals(0x180, mode("root/workspace/name"))
        assertEquals("shared", stored.readText())
        link("root/workspace/broken", "missing")
        ops.delete(workspace("broken"))
        ops.create(workspace(), "broken", directory = false)
        assertEquals(0x1a4, mode("root/workspace/broken"))
    }

    @Test fun danglingLinkCanBeReplacedWithoutCreatingItsMissingTarget() {
        link("root/workspace/broken", "missing")
        ops.create(workspace(), "broken", directory = false)
        assertEquals(SafNodeKind.REGULAR, posix.lstat(File(root, "root/workspace/broken"))!!.kind)
        assertNull(posix.lstat(File(root, "root/workspace/missing")))
    }

    @Test fun partialCopyFailureKeepsTheOriginalNameAndCleansStaging() {
        val stored = tawc("77")
        val alias = link("root/workspace/name", "tawcroot:link:77")
        val failing = object : SafPosix by posix {
            override fun input(file: File) = if (file == stored) throw IOException("ENOSPC fixture") else posix.input(file)
        }
        val failingOps = SafFileOps(SafPathResolver(root, failing))
        try { failingOps.prepareWrite(workspace("name"), SafOpenMode.READ_WRITE); fail() } catch (_: IOException) { }
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(alias)!!.kind)
        assertEquals("shared", stored.readText())
        assertEquals(listOf("name"), posix.list(alias.parentFile))
    }

    @Test fun copyDirectoryIntoItsAliasAndCrossScopeMovesAreRejected() {
        file("root/workspace/tree/child")
        link("root/workspace/alias", "tree")
        try { ops.copy(workspace("tree"), workspace("alias")); fail() } catch (_: IllegalArgumentException) { }
        try { ops.move(workspace("tree"), id("root/workspace")); fail() } catch (_: IllegalArgumentException) { }
        assertEquals("original", File(root, "root/workspace/tree/child").readText())
    }

    @Test fun copyingARealTreeCreatesIndependentRegularFiles() {
        file("root/workspace/from/deep/file", "copy me", 0x180)
        File(root, "root/workspace/to").mkdir()
        val copied = ops.copy(workspace("from"), workspace("to"))
        assertEquals(workspace("to/from"), copied)
        assertEquals("copy me", File(root, "root/workspace/to/from/deep/file").readText())
        assertEquals(0x180, mode("root/workspace/to/from/deep/file"))
    }

    @Test fun movingDirectoryIntoSystemLibraryAppliesRulesToItsFiles() {
        file("root/workspace/package/tool", "#!/bin/sh", 0x180)
        file("root/workspace/package/lib.so.1", "library", 0x1a4)
        File(root, "usr/lib").mkdirs()
        ops.move(id("root/workspace/package"), id("usr/lib"))
        assertEquals(0x1ed, mode("usr/lib/package/tool"))
        assertEquals(0x1ed, mode("usr/lib/package/lib.so.1"))
    }

    @Test fun resolvedContentRequiresPermissionBeforeCopyOrMaterialization() {
        val stored = tawc("800", "other tree data")
        link("root/workspace/secret", "tawcroot:link:800")
        val indirect = File(root.parentFile, "tawcroot/link/801")
        Files.createSymbolicLink(indirect.toPath(), Paths.get("../secret"))
        val alias = link("root/workspace/allowed/link", "tawcroot:link:801")
        val scoped = SafFileOps(resolver, permissions) { document, _ ->
            if (document != workspace("allowed") && !document.isDescendantOf(workspace("allowed"))) {
                throw SecurityException("Not granted")
            }
        }
        try { scoped.prepareWrite(workspace("allowed/link"), SafOpenMode.READ_WRITE); fail() }
        catch (_: SecurityException) { }
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(alias)!!.kind)
        assertEquals("other tree data", stored.readText())
        try { scoped.copy(workspace("allowed/link"), workspace("allowed"), "copy"); fail() }
        catch (_: SecurityException) { }
        assertNull(posix.lstat(File(root, "root/workspace/allowed/copy")))
        assertEquals(listOf("link"), posix.list(alias.parentFile))
    }

    @Test fun deletingAnAliasDoesNotInspectAnUngrantedTargetsMode() {
        file("root/workspace/secret", mode = 0x180)
        link("root/workspace/allowed/link", "../secret")
        val scoped = SafFileOps(resolver, permissions) { document, _ ->
            if (!document.isDescendantOf(workspace("allowed"))) throw SecurityException("Not granted")
        }
        scoped.delete(workspace("allowed/link"))
        assertNull(permissions.mode("/root/workspace/allowed/link"))
        assertEquals("original", File(root, "root/workspace/secret").readText())
    }

    @Test fun deniedDestinationParentHasNoMoveSideEffect() {
        val source = file("root/workspace/from/item")
        File(root, "root/workspace/to").mkdir()
        val scoped = SafFileOps(resolver, permissions) { document, write ->
            if (write && document == workspace("to")) throw SecurityException("Read only target")
        }
        try { scoped.move(workspace("from/item"), workspace("to")); fail() } catch (_: SecurityException) { }
        assertEquals("original", source.readText())
        assertNull(posix.lstat(File(root, "root/workspace/to/item")))
    }

    @Test fun anExactFileWriteGrantCanRenameWithoutANewNameOrParentGrant() {
        file("usr/lib/upload", "library", 0x180)
        val seen = mutableListOf<Pair<SafDocumentId, Boolean>>()
        val scoped = SafFileOps(resolver, permissions) { document, write ->
            seen += document to write
            if (document != id("usr/lib/upload") || !write) throw SecurityException("Only the old file was granted")
        }
        assertEquals(id("usr/lib/libc.so.6"), scoped.rename(id("usr/lib/upload"), "libc.so.6"))
        assertEquals(listOf(id("usr/lib/upload") to true), seen)
        assertEquals(0x1ed, mode("usr/lib/libc.so.6"))
    }

    @Test fun anExactParentWriteGrantCreatesAChildButCannotFollowAChangedParent() {
        File(root, "root/workspace/allowed").mkdir()
        File(root, "root/workspace/other").mkdir()
        val scoped = SafFileOps(resolver, permissions) { document, write ->
            if (document != workspace("allowed") || !write) throw SecurityException("Only the parent was granted")
        }
        assertEquals(workspace("allowed/new"), scoped.create(workspace("allowed"), "new", false))
        val alias = link("root/workspace/alias", "allowed")
        val swapping = SafFileOps(resolver, permissions) { document, write ->
            if (document != workspace("allowed") || !write) throw SecurityException("Only the parent was granted")
            Files.delete(alias.toPath())
            Files.createSymbolicLink(alias.toPath(), Paths.get("other"))
        }
        assertThrows(SecurityException::class.java) { swapping.create(workspace("alias"), "escape", false) }
        assertNull(posix.lstat(File(root, "root/workspace/other/escape")))
    }

    @Test fun exactSourceAndParentGrantsCopyTreesAndCleanFailedNewChildren() {
        file("root/workspace/from/deep/item", "copied", 0x180)
        File(root, "root/workspace/to").mkdir()
        val authorize: (SafDocumentId, Boolean) -> Unit = { document, write ->
            if (!(document == workspace("from") && !write || document == workspace("to") && write)) {
                throw SecurityException("New children have no URI grants yet")
            }
        }
        val scoped = SafFileOps(resolver, permissions, authorize = authorize)
        scoped.copy(workspace("from"), workspace("to"))
        assertEquals("copied", File(root, "root/workspace/to/from/deep/item").readText())
        val failing = object : SafPosix by posix {
            override fun input(file: File) = if (file.name == "item") throw IOException("copy failed") else posix.input(file)
        }
        val failed = SafFileOps(SafPathResolver(root, failing), permissions, authorize = authorize)
        assertThrows(IOException::class.java) { failed.copy(workspace("from"), workspace("to"), "failed") }
        assertNull(posix.lstat(File(root, "root/workspace/to/failed")))
        assertEquals("copied", File(root, "root/workspace/from/deep/item").readText())
    }

    @Test fun anExactDirectoryWriteGrantDeletesItsRealDescendantsOnly() {
        file("root/workspace/tree/deep/item")
        val kept = file("root/workspace/kept/item", "keep")
        link("root/workspace/tree/alias", "../kept")
        val scoped = SafFileOps(resolver, permissions) { document, write ->
            if (document != workspace("tree") || !write) throw SecurityException("Only the directory was granted")
        }
        scoped.delete(workspace("tree"))
        assertNull(posix.lstat(File(root, "root/workspace/tree")))
        assertEquals("keep", kept.readText())
    }

    @Test fun recursiveDeletionRejectsAParentAliasMovedOutsideItsAuthorizedDirectory() {
        val real = file("root/workspace/real/tree/item")
        val kept = file("root/workspace/other/tree/item", "keep")
        val alias = link("root/workspace/alias", "real")
        val swapping = object : SafPosix by posix {
            override fun list(directory: File): List<String> {
                val result = posix.list(directory)
                if (directory == real.parentFile) {
                    Files.delete(alias.toPath())
                    Files.createSymbolicLink(alias.toPath(), Paths.get("other"))
                }
                return result
            }
        }
        val scoped = SafFileOps(SafPathResolver(root, swapping), permissions) { document, write ->
            if (document != workspace("real/tree") || !write) throw SecurityException("Only the directory was granted")
        }
        assertThrows(SecurityException::class.java) { scoped.delete(workspace("alias/tree")) }
        assertEquals("keep", kept.readText())
        assertEquals("original", real.readText())
    }

    @Test fun bothPooledAndDanglingReplacementsRecheckTheFinalAuthorizedTarget() {
        val kept = file("root/workspace/secret", "keep")
        val stored = tawc("999", "shared")
        for ((name, target) in listOf("pooled" to "tawcroot:link:999", "broken" to "missing")) {
            val entry = link("root/workspace/allowed/$name", target)
            val swapping = object : SafPosix by posix {
                override fun rename(source: File, target: File, replace: Boolean) {
                    posix.rename(source, target, replace)
                    if (target == entry) {
                        Files.delete(target.toPath())
                        Files.createSymbolicLink(target.toPath(), Paths.get("../secret"))
                    }
                }
            }
            val scoped = SafFileOps(SafPathResolver(root, swapping), permissions) { document, _ ->
                if (!document.isDescendantOf(workspace("allowed"))) throw SecurityException("Outside granted tree")
            }
            assertThrows(SecurityException::class.java) {
                scoped.prepareWrite(workspace("allowed/$name"), SafOpenMode.READ_WRITE)
            }
        }
        assertEquals("keep", kept.readText())
        assertEquals("shared", stored.readText())
    }

    @Test fun preservingAPooledNameNeedsSourceReadAccessButPlainAppendDoesNot() {
        val stored = tawc("5001", "preserved data")
        val name = link("root/workspace/name", "tawcroot:link:5001")
        val plain = file("root/workspace/plain")
        val writeOnly = SafFileOps(resolver, permissions) { _, write ->
            if (!write) throw SecurityException("No read grant")
        }
        for (mode in listOf(SafOpenMode.APPEND, SafOpenMode.READ_WRITE)) {
            assertThrows(SecurityException::class.java) { writeOnly.prepareWrite(workspace("name"), mode) }
            assertEquals(SafNodeKind.SYMLINK, posix.lstat(name)!!.kind)
            assertEquals("preserved data", stored.readText())
        }
        assertEquals(plain, writeOnly.prepareWrite(workspace("plain"), SafOpenMode.APPEND).file)
        val replaced = writeOnly.prepareWrite(workspace("name"), SafOpenMode.WRITE)
        assertEquals("", replaced.file.readText())
        assertEquals("preserved data", stored.readText())
        assertEquals(setOf("name", "plain"), posix.list(name.parentFile).toSet())
    }

    @Test fun replacementModeMemoryAcceptsEitherTargetGrantWithoutReadingContents() {
        val source = file("root/workspace/source", "keep", 0x180)
        val stored = File(root.parentFile, "tawcroot/link/5002").apply { parentFile.mkdirs() }
        Files.createSymbolicLink(stored.toPath(), Paths.get("../source"))
        val metadataOnly = object : SafPosix by posix {
            override fun input(file: File) = throw AssertionError("Mode memory must not read file contents")
        }
        for (targetGrant in listOf("read", "write", "neither")) {
            val name = "replacement-$targetGrant"
            val entry = workspace("allowed/$name")
            link("root/workspace/allowed/$name", "tawcroot:link:5002")
            val scoped = SafFileOps(SafPathResolver(root, metadataOnly), permissions) { document, write ->
                val allowed = when (document) {
                    entry, workspace("allowed") -> write
                    workspace("source") -> targetGrant == if (write) "write" else "read"
                    else -> false
                }
                if (!allowed) throw SecurityException("No matching grant")
            }
            scoped.delete(entry)
            assertEquals(if (targetGrant == "neither") null else 0x180,
                permissions.mode("/root/workspace/allowed/$name"))
            scoped.create(workspace("allowed"), name, directory = false)
            assertEquals(if (targetGrant == "neither") 0x1a4 else 0x180, mode("root/workspace/allowed/$name"))
        }
        assertEquals("keep", source.readText())
        assertEquals("../source", posix.readlink(stored))
    }
}
