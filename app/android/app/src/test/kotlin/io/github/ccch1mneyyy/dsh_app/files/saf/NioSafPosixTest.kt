package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class NioSafPosixTest {
    @get:Rule val temp = TemporaryFolder()
    private val posix = NioSafPosix()

    @Test fun lstatRetainsDanglingLinkAndOriginalModeBits() {
        val file = File(temp.root, "plain")
        posix.createFile(file, 0x9ed)
        val stat = posix.lstat(file)!!
        assertEquals(SafNodeKind.REGULAR, stat.kind)
        assertEquals(0x9ed, stat.permissionBits)
        assertEquals(stat, posix.lstat(file))
        val link = File(temp.root, "link")
        Files.createSymbolicLink(link.toPath(), Paths.get("missing"))
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(link)!!.kind)
        assertEquals("missing", posix.readlink(link))
        assertFalse(link.exists())
        assertNull(posix.lstat(File(temp.root, "missing")))
    }

    @Test fun createsModesAndWritesWithoutChangingInode() {
        val dir = File(temp.root, "private")
        posix.mkdir(dir, 0x1c0)
        assertEquals(0x1c0, posix.lstat(dir)!!.permissionBits)
        val file = File(dir, "key")
        posix.createFile(file, 0x180)
        val before = posix.lstat(file)!!
        posix.output(file).use { it.write("one".toByteArray()) }
        posix.output(file, append = true).use { it.write("two".toByteArray()) }
        assertEquals("onetwo", posix.input(file).bufferedReader().use { it.readText() })
        assertTrue(before.sameNode(posix.lstat(file)!!))
        assertEquals(0x180, posix.lstat(file)!!.permissionBits)
        assertEquals(listOf("key"), posix.list(dir))
    }

    @Test fun fileStreamsNeverFollowLeafSymlinks() {
        val real = temp.newFile("real").apply { writeText("keep") }
        val link = File(temp.root, "link")
        Files.createSymbolicLink(link.toPath(), real.toPath())
        assertThrows(IOException::class.java) { posix.input(link) }
        assertThrows(IOException::class.java) { posix.output(link) }
        assertEquals("keep", real.readText())
        posix.unlink(link)
        assertEquals("keep", real.readText())
    }

    @Test fun nodeKindsRecognizeEveryBlockingSpecialFile() {
        val types = mapOf(0x1000 to SafNodeKind.FIFO, 0xc000 to SafNodeKind.SOCKET,
            0x6000 to SafNodeKind.BLOCK, 0x2000 to SafNodeKind.CHARACTER)
        for ((mode, kind) in types) {
            val stat = SafStat(mode or 0x180, 0, 0, 1, 2)
            assertEquals(kind, stat.kind)
            assertTrue(stat.isSpecial)
        }
        assertFalse(SafStat(0x8000, 0, 0, 1, 2).isSpecial)
        assertFalse(SafStat(0x4000, 0, 0, 1, 2).isSpecial)
        assertFalse(SafStat(0xa000, 0, 0, 1, 2).isSpecial)
    }
}
