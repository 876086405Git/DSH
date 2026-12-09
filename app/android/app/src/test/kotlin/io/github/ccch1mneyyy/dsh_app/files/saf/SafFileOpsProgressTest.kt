package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.ByteArrayInputStream
import java.io.File
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SafFileOpsProgressTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy { File(temp.root, "runtime/rootfs").apply { File(this, "root/workspace/target").mkdirs() } }
    private val posix = NioSafPosix()
    private fun id(path: String = "") = SafDocumentId.parse("workspace:/$path")
    private fun file(path: String, contents: String = "original") = File(root, "root/workspace/$path").apply {
        parentFile.mkdirs()
        writeText(contents)
    }
    private fun targetFiles() = File(root, "root/workspace/target").list()!!.toSet()

    @Test fun aContinuouslyGrowingSourceIsBoundedByItsObservedSize() {
        val source = file("item", "x".repeat(20_000))
        var consumed = 0
        val backend = object : SafPosix by posix {
            override fun input(file: File): InputStream = if (file != source) posix.input(file) else object : InputStream() {
                override fun read(): Int { consumed++; return 'x'.code }
                override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                    bytes.fill('x'.code.toByte(), offset, offset + length)
                    consumed += length
                    return length
                }
            }
        }
        SafFileOps(SafPathResolver(root, backend)).copy(id("item"), id("target"))
        assertEquals(20_000, consumed)
        assertEquals(source.readText(), File(root, "root/workspace/target/item").readText())
        assertEquals(setOf("item"), targetFiles())
    }

    @Test fun aShortenedSourceFailsWithoutPublishingAnIncompleteCopy() {
        val source = file("item")
        val backend = object : SafPosix by posix {
            override fun input(file: File): InputStream = if (file == source) ByteArrayInputStream(byteArrayOf(1, 2)) else posix.input(file)
        }
        val ops = SafFileOps(SafPathResolver(root, backend))
        assertThrows(IOException::class.java) { ops.copy(id("item"), id("target")) }
        assertEquals("original", source.readText())
        assertTrue(targetFiles().isEmpty())
    }

    @Test fun aCloseRequestedDuringCopyCleansThePrivateStagingFile() {
        val source = file("item", "x".repeat(20_000))
        var closing = false
        val backend = object : SafPosix by posix {
            override fun input(file: File): InputStream {
                val input = posix.input(file)
                return if (file != source) input else object : FilterInputStream(input) {
                    override fun read(bytes: ByteArray, offset: Int, length: Int): Int =
                        super.read(bytes, offset, length).also { closing = true }
                }
            }
        }
        val ops = SafFileOps(SafPathResolver(root, backend), checkActive = {
            if (closing) throw SecurityException("Share is closing")
        })
        assertThrows(SecurityException::class.java) { ops.copy(id("item"), id("target")) }
        assertEquals(20_000L, source.length())
        assertTrue(targetFiles().isEmpty())
    }

    @Test fun cancelledDirectoryCopiesCleanTheirChildrenWithoutReenteringAdmission() {
        file("tree/first")
        file("tree/second")
        val firstCopy = File(root, "root/workspace/target/tree/first")
        var closing = false
        val retired = mutableListOf<String>()
        val backend = object : SafPosix by posix {
            override fun list(directory: File) = posix.list(directory).sorted()
            override fun rename(source: File, target: File, replace: Boolean) {
                posix.rename(source, target, replace)
                if (target == firstCopy) closing = true
            }
        }
        val ops = SafFileOps(SafPathResolver(root, backend),
            invalidated = { id, _ -> retired += id.toString() },
            checkActive = { if (closing) throw SecurityException("Share is closing") })
        assertThrows(SecurityException::class.java) { ops.copy(id("tree"), id("target")) }
        assertEquals(setOf("first", "second"), File(root, "root/workspace/tree").list()!!.toSet())
        assertTrue(targetFiles().isEmpty())
        assertTrue(retired.isEmpty())
    }

    @Test fun cancellationBeforePublishingPreservedPoolContentsKeepsTheGuestLink() {
        val stored = File(root.parentFile, "tawcroot/link/7").apply { parentFile.mkdirs(); writeText("shared contents") }
        val guest = File(root, "root/workspace/item")
        Files.createSymbolicLink(guest.toPath(), Paths.get("tawcroot:link:7"))
        var closing = false
        val backend = object : SafPosix by posix {
            override fun input(file: File): InputStream {
                val input = posix.input(file)
                return if (file != stored) input else object : FilterInputStream(input) {
                    override fun read(bytes: ByteArray, offset: Int, length: Int): Int =
                        super.read(bytes, offset, length).also { closing = true }
                }
            }
        }
        val ops = SafFileOps(SafPathResolver(root, backend), checkActive = {
            if (closing) throw SecurityException("Share is closing")
        })
        assertThrows(SecurityException::class.java) { ops.prepareWrite(id("item"), SafOpenMode.READ_WRITE) }
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(guest)!!.kind)
        assertEquals("shared contents", stored.readText())
        assertFalse(guest.parentFile.list()!!.any { it.startsWith(".dsh-saf-") })
    }
}
