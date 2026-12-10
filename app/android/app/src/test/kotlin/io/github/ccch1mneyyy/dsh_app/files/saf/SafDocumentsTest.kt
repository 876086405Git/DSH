package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.FileNotFoundException
import java.io.FilterInputStream
import java.io.Closeable
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SafDocumentsTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy { File(temp.root, "runtime/rootfs").apply { File(this, "root/workspace").mkdirs() } }
    private val posix = NioSafPosix()
    private val state = SafShareState(workspace = true)
    private var safe = true
    private val resolver by lazy { SafPathResolver(root, posix) }
    private val documents by lazy { SafDocuments(resolver, state, { safe }) { if (it == "txt") "text/plain" else null } }
    private val all = SafDocumentAccess({ _, _ -> true }, { _, _, _ -> false })
    private fun id(name: String = "") = "workspace:/$name"
    private fun file(path: String, text: String = "original", mode: Int = 0x1a4): File =
        File(root, path).apply { parentFile.mkdirs(); writeText(text); posix.chmod(this, mode) }
    private fun link(path: String, target: String): File = File(root, path).apply {
        parentFile.mkdirs(); Files.createSymbolicLink(toPath(), Paths.get(target))
    }
    private fun maintenance(enabled: Boolean) = state.setRootMaintenance(enabled, {}, { true }, {}, {})
    private fun workspace(enabled: Boolean) = state.setWorkspace(enabled, { true }, {}, {}, {})
    private fun grant(vararg grants: Pair<String, Int>) = SafDocumentAccess(
        { document, flags -> grants.any { it.first == document.toString() && it.second and flags == flags } },
        { _, _, _ -> false },
    )
    private fun tree(name: String): SafDocumentAccess {
        val root = SafDocumentId.parse(id(name))
        return SafDocumentAccess({ _, _ -> false }, { parent, child, _ ->
            parent == root && (child == root || child.isDescendantOf(root))
        })
    }

    private class Handle(
        private val identity: SafStat,
        var bytes: ByteArray,
        override val canReadPrefix: Boolean = true,
    ) : SafFileHandle {
        var mode = identity.permissionBits
        var truncations = 0
        var closed = 0
        override fun stat() = identity.copy(mode = 0x8000 or mode, size = bytes.size.toLong())
        override fun readAt(offset: Long, data: ByteArray, size: Int): Int {
            check(canReadPrefix) { "This handle has no prefix reader" }
            if (offset >= bytes.size) return 0
            val count = minOf(size, bytes.size - offset.toInt())
            bytes.copyInto(data, 0, offset.toInt(), offset.toInt() + count)
            return count
        }
        override fun writeAt(offset: Long, data: ByteArray, size: Int): Int {
            val end = offset.toInt() + size
            if (end > bytes.size) bytes = bytes.copyOf(end)
            data.copyInto(bytes, offset.toInt(), 0, size)
            return size
        }
        override fun append(data: ByteArray, size: Int) = writeAt(bytes.size.toLong(), data, size)
        override fun truncate(size: Long) { truncations++; bytes = bytes.copyOf(size.toInt()) }
        override fun flush() {}
        override fun chmod(mode: Int) { this.mode = mode }
        override fun close() { closed++ }
    }

    private fun handle(file: File, expected: SafStat, canReadPrefix: Boolean = true) = Handle(posix.lstat(file)!!.also {
        assertTrue(expected.sameNode(it))
    }, file.readBytes(), canReadPrefix)

    @Test fun rootsFollowIndependentGatesAndCreateWorkspaceAfterRootInstallation() {
        val absent = File(temp.root, "new/runtime/rootfs")
        val kernel = SafDocuments(SafPathResolver(absent), state, { safe })
        assertTrue(kernel.roots().isEmpty())
        absent.mkdirs()
        assertEquals(listOf(SafScope.WORKSPACE), kernel.roots())
        assertEquals(0x1ed, posix.lstat(File(absent, "root/workspace"))!!.permissionBits)
        maintenance(true)
        assertEquals(listOf(SafScope.WORKSPACE, SafScope.ROOTFS), kernel.roots())
        safe = false
        assertEquals(listOf(SafScope.WORKSPACE), kernel.roots())
        workspace(false)
        assertTrue(kernel.roots().isEmpty())
    }

    @Test fun workspaceRootCannotFollowAReplacedHomeAnchor() {
        val alternate = File(root, "alternate").apply { mkdir() }
        val home = File(root, "root")
        Files.move(home.toPath(), File(root, "old-home").toPath())
        Files.createSymbolicLink(home.toPath(), alternate.toPath())
        assertTrue(documents.roots().isEmpty())
        assertFalse(File(alternate, "workspace").exists())
    }

    @Test fun allPublicCallbacksRejectClosedScopesAndUnsafeMaintenance() {
        file("root/workspace/item")
        val workspaceCalls: List<() -> Any?> = listOf(
            { documents.query(id("item"), all) }, { documents.children(id(), all) },
            { documents.create(id(), "text/plain", "new", all) }, { documents.delete(id("item"), all) },
            { documents.rename(id("item"), "new", all) },
            { documents.move(id("item"), id(), id(), all) }, { documents.copy(id("item"), id(), all) },
            { documents.isChild(id(), id("item")) },
            { documents.open(id("item"), "r", all) { _, _, _ -> throw AssertionError("closed gate opened a handle") } },
        )
        workspace(false)
        workspaceCalls.forEach { action -> assertThrows(SecurityException::class.java) { action() } }
        maintenance(true)
        safe = false
        assertThrows(SecurityException::class.java) { documents.query("rootfs:/root/workspace/item", all) }
        assertThrows(SecurityException::class.java) { documents.children("rootfs:/", all) }
        assertThrows(SecurityException::class.java) { documents.isChild("rootfs:/", "rootfs:/root/workspace/item") }
        assertThrows(SecurityException::class.java) {
            documents.open("rootfs:/root/workspace/item", "w", all) { _, _, _ -> throw AssertionError("unsafe root opened") }
        }
    }

    @Test fun listingRetainsDanglingAndForbiddenLinksWithoutContentFlags() {
        file("root/workspace/文件 name.txt", "text")
        link("root/workspace/broken", "missing")
        link("root/workspace/outside", "/root/.ssh/id_rsa")
        file("root/workspace/name:odd")
        link("root/workspace/unrepresentable", "name:odd")
        file("root/.ssh/id_rsa", "private")
        val rows = documents.children(id(), all).associateBy { it.name }
        assertEquals(setOf("文件 name.txt", "broken", "outside", "unrepresentable"), rows.keys)
        assertEquals("text/plain", rows.getValue("文件 name.txt").mimeType)
        for (name in listOf("broken", "outside", "unrepresentable")) {
            val row = rows.getValue(name)
            assertFalse(row.readable)
            assertFalse(row.writable)
            assertTrue(row.canDelete)
            documents.delete(row.id, all)
        }
        assertEquals("private", File(root, "root/.ssh/id_rsa").readText())
    }

    @Test fun rootListingsHideReservedTreesAndKeepRootsProtected() {
        for (name in listOf("proc", "sys", "dev", "sdcard", "storage", "root/.l2s")) file("$name/hidden")
        file("usr/lib/libc.so.6")
        maintenance(true)
        val names = documents.children("rootfs:/", all).map { it.name }.toSet()
        assertEquals(setOf("root", "usr"), names)
        assertFalse(documents.query("rootfs:/", all).canDelete)
        assertFalse(documents.query("rootfs:/root", all).canRename)
        assertFalse(documents.query(id(), all).canMove)
        assertFalse(documents.children("rootfs:/root", all).any { it.name == ".l2s" })
    }

    @Test fun specialNodesAreListedWithoutOpeningAStream() {
        val pipe = file("root/workspace/pipe")
        val special = object : SafPosix by posix {
            override fun lstat(file: File): SafStat? = posix.lstat(file)?.let {
                if (file == pipe) it.copy(mode = 0x1000 or 0x180) else it
            }
        }
        val kernel = SafDocuments(SafPathResolver(root, special), state, { true })
        val row = kernel.query(id("pipe"), all)
        assertFalse(row.readable)
        assertFalse(row.writable)
        assertThrows(FileNotFoundException::class.java) {
            kernel.open(id("pipe"), "r", all) { _, _, _ -> throw AssertionError("FIFO reached the backend") }
        }
    }

    @Test fun actualGuestTargetRequiresItsOwnGrantThroughMultiplePools() {
        val objects = File(root.parentFile, "tawcroot/link").apply { mkdirs() }
        File(objects, "20").writeText("private content")
        Files.createSymbolicLink(File(objects, "10").toPath(), Paths.get("../secret"))
        link("root/workspace/secret", "tawcroot:link:20")
        val alias = link("root/workspace/allowed/link", "tawcroot:link:10")
        val access = tree("allowed")
        val row = documents.query(id("allowed/link"), access)
        assertFalse(row.readable)
        assertFalse(row.writable)
        assertTrue(row.canDelete)
        for (mode in listOf("r", "rw", "w")) assertThrows(SecurityException::class.java) {
            documents.open(id("allowed/link"), mode, access) { _, _, _ -> throw AssertionError("ungranted target opened") }
        }
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(alias)!!.kind)
        assertEquals("private content", File(objects, "20").readText())
    }

    @Test fun exactGrantsSupportRenameCreateMoveAndCopyBeforeNewUrisAreGranted() {
        file("root/workspace/old", "source", 0x180)
        File(root, "root/workspace/target").mkdir()
        assertEquals(id("renamed"), documents.rename(id("old"), "renamed", grant(id("old") to 2)))
        val parent = grant(id("target") to 2)
        assertEquals(id("target/new"), documents.create(id("target"), "text/plain", "new", parent))
        val copied = documents.copy(id("renamed"), id("target"), grant(id("renamed") to 1, id("target") to 2))
        assertEquals(id("target/renamed"), copied)
        assertEquals("source", File(root, "root/workspace/target/renamed").readText())
        File(root, "root/workspace/other").mkdir()
        val moved = documents.move(id("renamed"), id(), id("other"), grant(id("renamed") to 2, id("other") to 2))
        assertEquals(id("other/renamed"), moved)
    }

    @Test fun separateMutationCallsShareTheRecentPermissionCache() {
        file("root/workspace/tool", mode = 0x1ed)
        documents.delete(id("tool"), all)
        documents.create(id(), "application/octet-stream", "tool", all)
        assertEquals(0x1ed, posix.lstat(File(root, "root/workspace/tool"))!!.permissionBits)
    }

    @Test fun crossScopeAndForgedSourceParentMovesCannotModifyTheSource() {
        val source = file("root/workspace/item")
        assertThrows(IllegalArgumentException::class.java) { documents.move(id("item"), id("wrong"), id(), all) }
        assertThrows(IllegalArgumentException::class.java) { documents.move(id("item"), id(), "rootfs:/root/workspace", all) }
        assertThrows(IllegalArgumentException::class.java) { documents.copy(id("item"), "rootfs:/root/workspace", all) }
        assertEquals("original", source.readText())
    }

    @Test fun openModesTruncateOnlyAfterOpeningAndBothReadWritePermissionsAreRequired() {
        val source = file("root/workspace/item")
        for (mode in SafOpenMode.entries) {
            var opened: Handle? = null
            val stream = documents.open(id("item"), mode.wire, all) { target, actualMode, expected ->
                assertEquals(source, target)
                assertEquals(mode, actualMode)
                handle(target, expected).also { opened = it }
            }
            assertEquals(if (mode.writable && !mode.preserve) 1 else 0, opened!!.truncations)
            stream.close()
            assertEquals(1, opened!!.closed)
        }
        assertThrows(SecurityException::class.java) {
            documents.open(id("item"), "rw", grant(id("item") to 1)) { _, _, _ -> throw AssertionError("write permission absent") }
        }
        documents.open(id("item"), "w", grant(id("item") to 2)) { target, _, expected -> handle(target, expected) }.close()
    }

    @Test fun inodeMismatchOrRevocationDuringOpenClosesWithoutTruncation() {
        file("root/workspace/item")
        lateinit var wrong: Handle
        assertThrows(SecurityException::class.java) {
            documents.open(id("item"), "w", all) { _, _, expected ->
                Handle(expected.copy(inode = expected.inode + 1), "keep".toByteArray()).also { wrong = it }
            }
        }
        assertEquals(0, wrong.truncations)
        assertEquals(1, wrong.closed)
        var allowed = true
        val access = SafDocumentAccess({ _, _ -> allowed }, { _, _, _ -> false })
        lateinit var revoked: Handle
        assertThrows(SecurityException::class.java) {
            documents.open(id("item"), "w", access) { target, _, expected ->
                handle(target, expected).also { revoked = it; allowed = false }
            }
        }
        assertEquals(0, revoked.truncations)
        assertEquals(1, revoked.closed)
    }

    @Test fun writableExecutablePathsRequirePrefixCapabilityBeforeAnyTruncation() {
        val source = file("usr/bin/tool", "existing header")
        maintenance(true)
        for (mode in SafOpenMode.entries.filter { it.writable }) {
            lateinit var opened: Handle
            assertThrows(FileNotFoundException::class.java) {
                documents.open("rootfs:/usr/bin/tool", mode.wire, all) { target, actualMode, expected ->
                    assertEquals(source, target)
                    assertEquals(mode, actualMode)
                    handle(target, expected, canReadPrefix = false).also { opened = it }
                }
            }
            assertEquals("mode ${mode.wire}", 0, opened.truncations)
            assertEquals("mode ${mode.wire}", 1, opened.closed)
            assertEquals("existing header", String(opened.bytes))
        }
        assertEquals("existing header", source.readText())
    }

    @Test fun nameBasedLibrariesAndOrdinaryWorkspaceWritesNeedNoPrefixCapability() {
        maintenance(true)
        for ((document, path, expectedMode) in listOf(
            Triple("rootfs:/usr/lib/library.so", "usr/lib/library.so", 0x1ed),
            Triple("rootfs:/usr/lib/library.so.6", "usr/lib/library.so.6", 0x1ed),
            Triple(id("plain"), "root/workspace/plain", 0x1a4),
        )) {
            file(path)
            for (mode in listOf("w", "wa")) {
                lateinit var opened: Handle
                documents.open(document, mode, all) { target, _, expected ->
                    handle(target, expected, canReadPrefix = false).also { opened = it }
                }.use { stream ->
                    assertEquals(3, stream.write(0, 3, "new".toByteArray()))
                }
                assertEquals(if (mode == "w") "new" else "originalnew", String(opened.bytes))
                assertEquals(if (mode == "w") 1 else 0, opened.truncations)
                assertEquals(expectedMode, opened.mode)
                assertEquals(1, opened.closed)
            }
        }
    }

    @Test fun rootReplacementDuringOpenAndOnAnExistingStreamCannotWriteRetiredFiles() {
        file("root/workspace/item")
        lateinit var opened: Handle
        val stream = documents.open(id("item"), "rw", all) { target, _, expected -> handle(target, expected).also { opened = it } }
        Files.move(root.toPath(), File(root.parentFile, "retired").toPath())
        file("root/workspace/item", "new root")
        assertThrows(SecurityException::class.java) { stream.write(0, 1, byteArrayOf(1)) }
        assertEquals("original", String(opened.bytes))
        stream.close()
        lateinit var duringOpen: Handle
        assertThrows(SecurityException::class.java) {
            documents.open(id("item"), "w", all) { target, _, expected ->
                handle(target, expected).also {
                    duringOpen = it
                    Files.move(root.toPath(), File(root.parentFile, "retired-again").toPath())
                    file("root/workspace/item", "another root")
                }
            }
        }
        assertEquals(0, duringOpen.truncations)
        assertEquals(1, duringOpen.closed)
    }

    @Test fun aPoolBackendOpenFailureKeepsTheOriginalGuestLink() {
        val stored = File(root.parentFile, "tawcroot/link/7").apply { parentFile.mkdirs(); writeText("shared") }
        val name = link("root/workspace/item", "tawcroot:link:7")
        val other = link("root/workspace/other", "tawcroot:link:7")
        val original = posix.lstat(name)!!
        val otherOriginal = posix.lstat(other)!!
        val poolOriginal = posix.lstat(stored)!!
        val entries = posix.list(name.parentFile).toSet()
        var opened = 0

        assertThrows(IOException::class.java) {
            documents.open(id("item"), "w", all) { target, mode, expected ->
                opened++
                assertEquals(SafOpenMode.WRITE, mode)
                assertEquals(SafNodeKind.REGULAR, expected.kind)
                assertTrue(expected.sameNode(posix.lstat(target)!!))
                assertFalse("The backend must never receive the shared inode", poolOriginal.sameNode(expected))
                throw IOException("backend open failed")
            }
        }

        assertEquals(1, opened)
        assertTrue(poolOriginal.sameNode(posix.lstat(stored)!!))
        assertEquals("shared", stored.readText())
        assertTrue(otherOriginal.sameNode(posix.lstat(other)!!))
        assertEquals("tawcroot:link:7", posix.readlink(other))
        assertEquals(entries, posix.list(name.parentFile).toSet())
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(name)!!.kind)
        assertTrue(original.sameNode(posix.lstat(name)!!))
        assertEquals("tawcroot:link:7", posix.readlink(name))
    }

    @Test fun aPoolHeaderCapabilityFailureClosesBeforePublishingTheGuestFile() {
        val stored = File(root.parentFile, "tawcroot/link/7").apply { parentFile.mkdirs(); writeText("shared header") }
        val name = link("usr/bin/tool", "tawcroot:link:7")
        val other = link("usr/bin/other", "tawcroot:link:7")
        val original = posix.lstat(name)!!
        val otherOriginal = posix.lstat(other)!!
        val poolOriginal = posix.lstat(stored)!!
        val entries = posix.list(name.parentFile).toSet()
        maintenance(true)
        lateinit var opened: Handle

        assertThrows(FileNotFoundException::class.java) {
            documents.open("rootfs:/usr/bin/tool", "w", all) { target, _, expected ->
                handle(target, expected, canReadPrefix = false).also { opened = it }
            }
        }

        assertEquals(0, opened.truncations)
        assertEquals(1, opened.closed)
        assertTrue(poolOriginal.sameNode(posix.lstat(stored)!!))
        assertEquals("shared header", stored.readText())
        assertTrue(otherOriginal.sameNode(posix.lstat(other)!!))
        assertEquals("tawcroot:link:7", posix.readlink(other))
        assertEquals(entries, posix.list(name.parentFile).toSet())
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(name)!!.kind)
        assertTrue(original.sameNode(posix.lstat(name)!!))
        assertEquals("tawcroot:link:7", posix.readlink(name))
    }

    @Test fun aPoolTruncateFailureClosesBeforePublishingTheGuestFile() {
        val stored = File(root.parentFile, "tawcroot/link/7").apply { parentFile.mkdirs(); writeText("shared") }
        val name = link("root/workspace/item", "tawcroot:link:7")
        val other = link("root/workspace/other", "tawcroot:link:7")
        val original = posix.lstat(name)!!
        val otherOriginal = posix.lstat(other)!!
        val poolOriginal = posix.lstat(stored)!!
        val entries = posix.list(name.parentFile).toSet()
        lateinit var opened: Handle
        var truncations = 0

        assertThrows(IOException::class.java) {
            documents.open(id("item"), "w", all) { target, _, expected ->
                opened = handle(target, expected)
                object : SafFileHandle by opened {
                    override fun truncate(size: Long) {
                        assertEquals(0L, size)
                        truncations++
                        throw IOException("truncate failed")
                    }
                }
            }
        }

        assertEquals(1, truncations)
        assertEquals(1, opened.closed)
        assertTrue(poolOriginal.sameNode(posix.lstat(stored)!!))
        assertEquals("shared", stored.readText())
        assertTrue(otherOriginal.sameNode(posix.lstat(other)!!))
        assertEquals("tawcroot:link:7", posix.readlink(other))
        assertEquals(entries, posix.list(name.parentFile).toSet())
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(name)!!.kind)
        assertTrue(original.sameNode(posix.lstat(name)!!))
        assertEquals("tawcroot:link:7", posix.readlink(name))
    }

    @Test fun pooledWriteReturnsOnlyAnIndependentGuestFileHandle() {
        val stored = File(root.parentFile, "tawcroot/link/7").apply { parentFile.mkdirs(); writeText("shared") }
        val name = link("root/workspace/item", "tawcroot:link:7")
        val poolIdentity = posix.lstat(stored)!!
        lateinit var opened: Handle
        val stream = documents.open(id("item"), "rw", all) { target, _, expected ->
            assertEquals(SafNodeKind.REGULAR, expected.kind)
            assertFalse(poolIdentity.sameNode(expected))
            handle(target, expected).also { opened = it }
        }
        val published = posix.lstat(name)!!
        assertEquals(SafNodeKind.REGULAR, published.kind)
        assertTrue(opened.stat().sameNode(published))
        assertEquals("shared", String(opened.bytes))
        stream.write(0, 7, "changed".toByteArray())
        stream.close()
        assertEquals("changed", String(opened.bytes))
        assertEquals(1, opened.closed)
        assertTrue(poolIdentity.sameNode(posix.lstat(stored)!!))
        assertEquals("shared", stored.readText())
        assertEquals(SafNodeKind.REGULAR, posix.lstat(name)!!.kind)
    }

    @Test fun aClosedAndReopenedShareDoesNotReviveAnOpenedHandle() {
        file("root/workspace/item")
        lateinit var opened: Handle
        val stream = documents.open(id("item"), "rw", all) { target, _, expected -> handle(target, expected).also { opened = it } }
        workspace(false)
        workspace(true)
        assertThrows(SecurityException::class.java) { stream.write(0, 1, byteArrayOf(1)) }
        stream.close()
        assertEquals("original", String(opened.bytes))
        assertEquals(1, opened.closed)
    }

    @Test fun movingAnOpenedExecutableIntoSshRetiresItsOldPermissionPolicy() {
        file("usr/bin/tool", "#!/bin/sh", 0x1ed)
        File(root, "root/.ssh").mkdirs()
        maintenance(true)
        lateinit var opened: Handle
        val stream = documents.open("rootfs:/usr/bin/tool", "rw", all) { target, _, expected ->
            handle(target, expected).also { opened = it }
        }
        assertEquals("rootfs:/root/.ssh/tool", documents.move("rootfs:/usr/bin/tool", "rootfs:/usr/bin", "rootfs:/root/.ssh", all))
        opened.mode = posix.lstat(File(root, "root/.ssh/tool"))!!.permissionBits
        assertEquals(0x1c0, opened.mode)
        assertThrows(SecurityException::class.java) { stream.write(0, 1, byteArrayOf(1)) }
        stream.close()
        assertEquals(0x1c0, opened.mode)
        assertEquals("#!/bin/sh", String(opened.bytes))
        assertEquals(1, opened.closed)
    }

    @Test fun renamingAnOpenedFileAndRecreatingItsNameCannotReviveTheOldStream() {
        file("root/workspace/item")
        lateinit var opened: Handle
        val stream = documents.open(id("item"), "rw", all) { target, _, expected ->
            handle(target, expected).also { opened = it }
        }
        documents.rename(id("item"), "retired", all)
        documents.create(id(), "text/plain", "item", all)
        assertThrows(SecurityException::class.java) { stream.read(0, 1, ByteArray(1)) }
        assertThrows(SecurityException::class.java) { stream.write(0, 1, byteArrayOf(1)) }
        stream.close()
        assertEquals("original", String(opened.bytes))
        assertEquals(0L, File(root, "root/workspace/item").length())
        assertEquals(1, opened.closed)
    }

    @Test fun anInstallerTransactionRetiresStreamsEvenWhenTheRootInodeSurvives() {
        file("root/workspace/item")
        val before = posix.lstat(root)!!
        lateinit var opened: Handle
        val stream = documents.open(id("item"), "rw", all) { target, _, expected ->
            handle(target, expected).also { opened = it }
        }
        state.withRootMutation({}, {}) { file("root/workspace/installed") }
        assertTrue(before.sameNode(posix.lstat(root)!!))
        assertThrows(SecurityException::class.java) { stream.write(0, 1, byteArrayOf(1)) }
        stream.close()
        assertEquals("original", String(opened.bytes))
        assertEquals(1, opened.closed)
    }

    @Test fun queuedCloseIsObservedInsideAnAdmittedCopyAndCleansStaging() {
        val source = file("root/workspace/item", "x".repeat(20_000))
        val target = File(root, "root/workspace/target").apply { mkdir() }
        var closing: Closeable? = null
        val backend = object : SafPosix by posix {
            override fun input(file: File) = object : FilterInputStream(posix.input(file)) {
                override fun read(bytes: ByteArray, offset: Int, length: Int): Int =
                    super.read(bytes, offset, length).also {
                        if (file == source && closing == null) closing = state.requestClose("workspace")
                    }
            }
        }
        val kernel = SafDocuments(SafPathResolver(root, backend), state, { true })
        try {
            assertThrows(SecurityException::class.java) { kernel.copy(id("item"), id("target"), all) }
            assertTrue(target.list()!!.isEmpty())
            assertEquals(20_000L, source.length())
        } finally { closing?.close() }
        assertEquals(id("item"), kernel.query(id("item"), all).id)
    }

    @Test fun pooledPreservationAndReadWriteModesRespectPresetReadAndWriteGrants() {
        val original = file("root/workspace/source", "preserved data")
        val pool = File(root.parentFile, "tawcroot/link/10").apply { parentFile.mkdirs() }
        Files.createSymbolicLink(pool.toPath(), Paths.get("../source"))
        for (mode in listOf("rw", "rwt", "wa")) {
            val name = link("root/workspace/allowed/$mode", "tawcroot:link:10")
            val writeOnlyTarget = grant(id("allowed/$mode") to 3, id("source") to 2)
            assertThrows(SecurityException::class.java) {
                documents.open(id("allowed/$mode"), mode, writeOnlyTarget) { _, _, _ -> throw AssertionError("missing source read grant") }
            }
            assertEquals(SafNodeKind.SYMLINK, posix.lstat(name)!!.kind)
            val both = grant(id("allowed/$mode") to 3, id("source") to 3)
            documents.open(id("allowed/$mode"), mode, both) { target, _, expected -> handle(target, expected) }.close()
        }
        val plain = file("root/workspace/plain")
        documents.open(id("plain"), "wa", grant(id("plain") to 2)) { target, _, expected ->
            assertEquals(plain, target)
            handle(target, expected)
        }.close()
        assertEquals("preserved data", original.readText())
    }
}
