package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.FilterOutputStream
import java.io.IOException
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.AccessDeniedException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.OpenOption
import java.nio.file.Paths
import java.nio.file.StandardOpenOption.READ
import java.nio.file.StandardOpenOption.WRITE
import org.junit.After
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Fixed fixtures for ordinary I/O failures and sequential recovery. */
class SafFailureRecoveryTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy {
        File(temp.root, "runtime/rootfs").apply { File(this, "root/workspace").mkdirs() }
    }
    private val posix = NioSafPosix()
    private val state = SafShareState(workspace = true)
    private val all = SafDocumentAccess({ _, _ -> true }, { _, _, _ -> false })
    private val shared = "shared contents"
    private fun id(path: String = "") = "workspace:/$path"
    private fun at(path: String) = File(root, "root/workspace/$path")
    private fun documents(backend: SafPosix = posix) = SafDocuments(SafPathResolver(root, backend), state, { true })

    private data class Pool(
        val stored: File,
        val name: File,
        val other: File,
        val storedStat: SafStat,
        val nameStat: SafStat,
        val otherStat: SafStat,
        val entries: Set<String>,
    )

    private fun pool(mode: Int = 0x1a4): Pool {
        val stored = File(root.parentFile, "tawcroot/link/7").apply {
            parentFile.mkdirs()
            writeText(shared)
            posix.chmod(this, mode)
        }
        val name = at("item")
        val other = at("other")
        Files.createSymbolicLink(name.toPath(), Paths.get("tawcroot:link:7"))
        Files.createSymbolicLink(other.toPath(), Paths.get("tawcroot:link:7"))
        return Pool(stored, name, other, posix.lstat(stored)!!, posix.lstat(name)!!,
            posix.lstat(other)!!, posix.list(name.parentFile).toSet())
    }

    private fun assertPoolUnchanged(pool: Pool) {
        assertTrue(pool.storedStat.sameNode(posix.lstat(pool.stored)!!))
        assertEquals(shared, pool.stored.readText())
        assertTrue(pool.otherStat.sameNode(posix.lstat(pool.other)!!))
        assertEquals("tawcroot:link:7", posix.readlink(pool.other))
        assertEquals(pool.entries, posix.list(pool.name.parentFile).toSet())
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(pool.name)!!.kind)
        assertTrue(pool.nameStat.sameNode(posix.lstat(pool.name)!!))
        assertEquals("tawcroot:link:7", posix.readlink(pool.name))
    }

    /** Independent of document operations, so a product failure cannot become an assumption. */
    private fun requireReadOnlyFileEnforcement() {
        val probe = File(temp.root, "readonly-file-probe").apply { writeText("probe") }
        posix.chmod(probe, 0x100) // 0400
        val denied = try {
            try {
                Files.newByteChannel(probe.toPath(), setOf(WRITE, NOFOLLOW_LINKS)).use { }
                false
            } catch (_: AccessDeniedException) { true }
        } finally { posix.chmod(probe, 0x180) }
        assumeTrue("The host bypasses owner file write permission", denied)
    }

    private fun requireReadOnlyParentEnforcement() {
        val probe = File(temp.root, "readonly-parent-probe").apply { mkdir() }
        posix.chmod(probe, 0x140) // 0500
        val denied = try {
            try {
                Files.createFile(File(probe, "child").toPath())
                false
            } catch (_: AccessDeniedException) { true }
        } finally { posix.chmod(probe, 0x1c0) }
        assumeTrue("The host bypasses owner directory write permission", denied)
    }

    @After fun restoreFixturePermissions() {
        fun restore(file: File) {
            val stat = posix.lstat(file) ?: return
            when (stat.kind) {
                SafNodeKind.DIRECTORY -> {
                    posix.chmod(file, stat.permissionBits or 0x1c0)
                    posix.list(file).forEach { restore(File(file, it)) }
                }
                SafNodeKind.REGULAR -> posix.chmod(file, stat.permissionBits or 0x180)
                else -> Unit
            }
        }
        restore(temp.root)
    }

    /** No truncate option: the kernel must finish its checks before requesting truncation. */
    private fun open(file: File, mode: SafOpenMode, expected: SafStat): FixtureHandle {
        val actual = posix.lstat(file)!!
        assertTrue(expected.sameNode(actual))
        val readable = mode == SafOpenMode.READ || mode == SafOpenMode.READ_WRITE ||
            mode == SafOpenMode.READ_WRITE_TRUNCATE
        val options = mutableSetOf<OpenOption>(NOFOLLOW_LINKS)
        if (readable) options += READ
        if (mode.writable) options += WRITE
        return FixtureHandle(FileChannel.open(file.toPath(), options), actual, readable)
    }

    private class FixtureHandle(
        private val channel: FileChannel,
        private val identity: SafStat,
        override val canReadPrefix: Boolean,
    ) : SafFileHandle {
        var closed = 0
        override fun stat() = identity.copy(size = channel.size())
        override fun readAt(offset: Long, data: ByteArray, size: Int) =
            channel.read(ByteBuffer.wrap(data, 0, size), offset).coerceAtLeast(0)
        override fun writeAt(offset: Long, data: ByteArray, size: Int) =
            channel.write(ByteBuffer.wrap(data, 0, size), offset)
        override fun append(data: ByteArray, size: Int) = writeAt(channel.size(), data, size)
        override fun truncate(size: Long) { channel.truncate(size) }
        override fun flush() { channel.force(false) }
        override fun chmod(mode: Int) {
            assertEquals("These non-system fixtures require no mode change", identity.permissionBits, mode)
        }
        override fun close() { closed++; channel.close() }
    }

    private class PartialWriteFailure(private val delegate: SafPosix) : SafPosix by delegate {
        var failing = true
        var written = 0
        var failedOutputClosed = 0
        override fun output(file: File, append: Boolean): OutputStream {
            val output = delegate.output(file, append)
            if (!failing) return output
            return object : FilterOutputStream(output) {
                override fun write(bytes: ByteArray, offset: Int, length: Int) {
                    if (length == 0) return
                    val count = minOf(3, length)
                    out.write(bytes, offset, count)
                    out.flush()
                    written += count
                    throw IOException("synthetic I/O failure after partial output")
                }
                override fun write(value: Int) {
                    out.write(value)
                    out.flush()
                    written++
                    throw IOException("synthetic I/O failure after partial output")
                }
                override fun close() {
                    try { super.close() } finally { failedOutputClosed++ }
                }
            }
        }
    }

    @Test fun readOnlyPoolOpenFailureKeepsTheLinkAndCanBeRetriedAfterRepair() {
        requireReadOnlyFileEnforcement()
        val pool = pool(0x100) // 0400, outside executable and private-SSH paths
        val kernel = documents()
        var attempts = 0
        assertThrows(AccessDeniedException::class.java) {
            kernel.open(id("item"), "w", all) { file, mode, expected ->
                attempts++
                open(file, mode, expected)
            }
        }
        assertEquals(1, attempts)
        assertEquals(0x100, posix.lstat(pool.stored)!!.permissionBits)
        assertPoolUnchanged(pool)

        // Repair the fixed fixture only after the failed call has returned.
        posix.chmod(pool.stored, 0x180)
        lateinit var handle: FixtureHandle
        kernel.open(id("item"), "rw", all) { file, mode, expected ->
            open(file, mode, expected).also { handle = it }
        }.use { stream ->
            val bytes = ByteArray(shared.length)
            assertEquals(bytes.size, stream.read(0, bytes.size, bytes))
            assertEquals(shared, String(bytes))
        }
        assertEquals(1, handle.closed)
        assertEquals(SafNodeKind.REGULAR, posix.lstat(pool.name)!!.kind)
        assertFalse(pool.storedStat.sameNode(posix.lstat(pool.name)!!))
        assertEquals(shared, pool.stored.readText())
        assertEquals("tawcroot:link:7", posix.readlink(pool.other))
        assertEquals(pool.entries, posix.list(pool.name.parentFile).toSet())
    }

    @Test fun aPartialCopyWriteFailureCleansStagingAndAllowsSequentialRetry() {
        val source = at("item").apply { writeText("original file contents") }
        val identity = posix.lstat(source)!!
        val target = at("target").apply { mkdir() }
        val backend = PartialWriteFailure(posix)
        val kernel = documents(backend)
        assertThrows(IOException::class.java) { kernel.copy(id("item"), id("target"), all) }
        assertEquals(3, backend.written)
        assertEquals(1, backend.failedOutputClosed)
        assertTrue(identity.sameNode(posix.lstat(source)!!))
        assertEquals("original file contents", source.readText())
        assertNull(posix.lstat(File(target, "item")))
        assertTrue(posix.list(target).isEmpty())

        backend.failing = false
        assertEquals(id("target/item"), kernel.copy(id("item"), id("target"), all))
        assertEquals("original file contents", File(target, "item").readText())
        assertEquals(setOf("item"), posix.list(target).toSet())
        assertTrue(identity.sameNode(posix.lstat(source)!!))
        assertEquals("original file contents", source.readText())
    }

    @Test fun aPartialCowWriteFailureKeepsPoolNamesAndAllowsSequentialRetry() {
        val pool = pool()
        val backend = PartialWriteFailure(posix)
        val kernel = documents(backend)
        assertThrows(IOException::class.java) {
            kernel.open(id("item"), "rw", all) { _, _, _ ->
                throw AssertionError("A partial copy must not reach the descriptor factory")
            }
        }
        assertEquals(3, backend.written)
        assertEquals(1, backend.failedOutputClosed)
        assertPoolUnchanged(pool)

        backend.failing = false
        lateinit var handle: FixtureHandle
        kernel.open(id("item"), "rw", all) { file, mode, expected ->
            open(file, mode, expected).also { handle = it }
        }.use { stream ->
            val bytes = ByteArray(shared.length)
            assertEquals(bytes.size, stream.read(0, bytes.size, bytes))
            assertEquals(shared, String(bytes))
        }
        assertEquals(1, handle.closed)
        assertEquals(SafNodeKind.REGULAR, posix.lstat(pool.name)!!.kind)
        assertFalse(pool.storedStat.sameNode(posix.lstat(pool.name)!!))
        assertEquals(shared, pool.stored.readText())
        assertEquals("tawcroot:link:7", posix.readlink(pool.other))
        assertEquals(pool.entries, posix.list(pool.name.parentFile).toSet())
    }

    @Test fun aReadOnlyParentRejectsCreateAndAllowsSequentialRetryAfterRepair() {
        requireReadOnlyParentEnforcement()
        val parent = at("locked").apply { mkdir(); posix.chmod(this, 0x140) }
        val identity = posix.lstat(parent)!!
        val kernel = documents()
        assertThrows(AccessDeniedException::class.java) {
            kernel.create(id("locked"), "text/plain", "item", all)
        }
        assertTrue(identity.sameNode(posix.lstat(parent)!!))
        assertEquals(0x140, posix.lstat(parent)!!.permissionBits)
        assertTrue(posix.list(parent).isEmpty())

        posix.chmod(parent, 0x1c0)
        assertEquals(id("locked/item"), kernel.create(id("locked"), "text/plain", "item", all))
        assertEquals(SafNodeKind.REGULAR, posix.lstat(File(parent, "item"))!!.kind)
        assertEquals(0x1a4, posix.lstat(File(parent, "item"))!!.permissionBits)
        assertEquals(setOf("item"), posix.list(parent).toSet())
    }

    @Test fun aDirectoryDeleteWithAnUnrepresentableChildFailsBeforeUnlinkingSiblings() {
        val dir = at("project").apply { mkdir() }
        val notes = File(dir, "a-notes.txt").apply { writeText("keep me") }
        val colon = File(dir, "build:local")
        try {
            colon.writeText("linux colon name")
        } catch (error: IOException) {
            org.junit.Assume.assumeNoException("The host filesystem cannot create colon filenames", error)
        }
        val kernel = documents()
        assertThrows(IllegalArgumentException::class.java) {
            kernel.delete(id("project"), all)
        }
        assertTrue(notes.isFile)
        assertEquals("keep me", notes.readText())
        assertTrue(colon.isFile)
    }
}
