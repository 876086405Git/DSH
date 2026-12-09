package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.OpenOption
import java.nio.file.StandardOpenOption.READ
import java.nio.file.StandardOpenOption.WRITE
import org.junit.Assert.*
import org.junit.Assume.assumeNoException
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SafWritePermissionsTest {
    @get:Rule val temp = TemporaryFolder()
    private val posix = NioSafPosix()
    private val original = "ordinary fixture data\n".toByteArray()
    private val originalMode = 0x9ed // 04755

    @Test fun writingAnExistingFilePreservesItsOriginalModeAndInode() {
        val expected = original.copyOf().apply { this[0] = 'Z'.code.toByte() }
        verify(SafOpenMode.READ_WRITE, expected) { stream ->
            assertEquals(1, stream.write(0, 1, byteArrayOf('Z'.code.toByte())))
        }
    }

    @Test fun truncatingAnExistingFilePreservesItsOriginalModeAndInode() {
        verify(SafOpenMode.WRITE, byteArrayOf()) { }
    }

    @Test fun laterWritesAndCloseRespectSequentialOwnerPermissionChanges() {
        val expected = original.copyOf().apply { this[0] = 'Z'.code.toByte(); this[1] = 'Y'.code.toByte() }
        verify(SafOpenMode.READ_WRITE, expected, expectedMode = 0x180) { stream ->
            val file = File(temp.root, "runtime/rootfs/root/workspace/ordinary-data.txt")
            assertEquals(1, stream.write(0, 1, byteArrayOf('Z'.code.toByte())))
            posix.chmod(file, 0x1a0) // The owner selects 0640 before another write.
            assertEquals(0x1a0, requireNotNull(posix.lstat(file)).permissionBits)
            assertEquals(1, stream.write(1, 1, byteArrayOf('Y'.code.toByte())))
            assertEquals(0x1a0, requireNotNull(posix.lstat(file)).permissionBits)
            posix.chmod(file, 0x180) // The owner selects 0600 before close.
            assertEquals(0x180, requireNotNull(posix.lstat(file)).permissionBits)
        }
    }

    private fun verify(
        mode: SafOpenMode,
        expected: ByteArray,
        expectedMode: Int = originalMode,
        action: (SafDocumentStream) -> Unit,
    ) {
        val root = File(temp.root, "runtime/rootfs")
        val file = File(root, "root/workspace/ordinary-data.txt")
        Files.createDirectories(file.parentFile.toPath())
        Files.write(file.toPath(), original)
        assumeTrue("The file system must expose Unix permission attributes",
            file.toPath().fileSystem.supportedFileAttributeViews().contains("unix"))
        try {
            Files.setAttribute(file.toPath(), "unix:mode", originalMode, NOFOLLOW_LINKS)
        } catch (failure: UnsupportedOperationException) {
            assumeNoException("The file system cannot set the required original mode", failure)
        } catch (failure: IOException) {
            assumeNoException("The file system cannot set the required original mode", failure)
        }
        val preset = (Files.getAttribute(file.toPath(), "unix:mode", NOFOLLOW_LINKS) as Number).toInt() and 0xfff
        assumeTrue("The file system did not retain 04755 before the operation: ${preset.toString(8)}",
            preset == originalMode)
        val before = requireNotNull(posix.lstat(file))
        assertEquals(originalMode, before.permissionBits)

        val documents = SafDocuments(SafPathResolver(root, posix), SafShareState(workspace = true), { true })
        val access = SafDocumentAccess({ _, _ -> true }, { _, _, _ -> false })
        lateinit var handle: NioHandle
        documents.open("workspace:/ordinary-data.txt", mode.wire, access) { target, actualMode, expectedNode ->
            assertEquals(file.canonicalFile, target.canonicalFile)
            assertEquals(mode, actualMode)
            assertTrue(expectedNode.sameNode(requireNotNull(posix.lstat(target))))
            NioHandle(target, posix, actualMode).also { handle = it }
        }.use(action)

        assertFalse("Closing the document must close its real file channel", handle.isOpen)
        val after = requireNotNull(posix.lstat(file))
        assertTrue("Writing must retain the original inode", before.sameNode(after))
        assertArrayEquals(expected, file.readBytes())
        assertEquals("Writing and closing must retain the owner's permission bits", expectedMode, after.permissionBits)
    }

    /** Fixed, owned paths only: real NIO I/O and Unix attributes, without concurrent name changes. */
    private class NioHandle(
        private val file: File,
        private val posix: NioSafPosix,
        mode: SafOpenMode,
    ) : SafFileHandle {
        override val canReadPrefix = mode == SafOpenMode.READ_WRITE
        private val channel: FileChannel
        val isOpen: Boolean get() = channel.isOpen

        init {
            require(mode == SafOpenMode.READ_WRITE || mode == SafOpenMode.WRITE)
            val options = linkedSetOf<OpenOption>(WRITE, NOFOLLOW_LINKS)
            if (canReadPrefix) options += READ
            channel = FileChannel.open(file.toPath(), options)
        }

        override fun stat() = requireNotNull(posix.lstat(file))
        override fun readAt(offset: Long, data: ByteArray, size: Int): Int =
            maxOf(0, channel.read(ByteBuffer.wrap(data, 0, size), offset))
        override fun writeAt(offset: Long, data: ByteArray, size: Int): Int =
            channel.write(ByteBuffer.wrap(data, 0, size), offset)
        override fun append(data: ByteArray, size: Int): Int =
            throw UnsupportedOperationException("This fixture only opens rw and w modes")
        override fun truncate(size: Long) { channel.truncate(size) }
        override fun flush() = channel.force(true)
        override fun chmod(mode: Int) = posix.chmod(file, mode)
        override fun close() = channel.close()
    }
}
