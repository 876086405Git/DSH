package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SafFileOpsInvalidationTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy { File(temp.root, "rootfs").apply { File(this, "root/workspace").mkdirs() } }
    private val posix = NioSafPosix()
    private val retired = mutableListOf<Pair<SafDocumentId, String>>()
    private fun id(path: String) = SafDocumentId.parse("workspace:/$path")
    private fun entry(path: String) = File(root, "root/workspace/$path")
    private fun file(path: String, text: String = "content") = entry(path).apply { parentFile.mkdirs(); writeText(text) }
    private fun link(path: String, target: String) = entry(path).apply {
        parentFile.mkdirs()
        Files.createSymbolicLink(toPath(), Paths.get(target))
    }
    private fun ops(adapter: SafPosix = posix) = SafFileOps(SafPathResolver(root, adapter), invalidated = { document, path ->
        assertNull("Invalidation preceded removal of $path", posix.lstat(File(root, path.removePrefix("/"))))
        retired += document to path
    })
    private fun expected(vararg paths: String) = paths.map { id(it) to "/root/workspace/$it" }.toSet()

    @Test fun partialDeleteRetiresOnlyChildrenActuallyRemoved() {
        file("tree/a-removed")
        file("tree/b-denied")
        file("tree/c-kept")
        val failure = IOException("Child cannot be removed")
        val adapter = object : SafPosix by posix {
            override fun list(directory: File) = posix.list(directory).sorted()
            override fun unlink(file: File) {
                if (file == entry("tree/b-denied")) throw failure
                posix.unlink(file)
            }
        }
        assertSame(failure, assertThrows(IOException::class.java) { ops(adapter).delete(id("tree")) })
        assertEquals(expected("tree/a-removed"), retired.toSet())
        assertNull(posix.lstat(entry("tree/a-removed")))
        assertEquals("content", entry("tree/b-denied").readText())
        assertEquals("content", entry("tree/c-kept").readText())
        assertEquals(SafNodeKind.DIRECTORY, posix.lstat(entry("tree"))!!.kind)
    }

    @Test fun failedParentRemovalDoesNotRetireTheSurvivingDirectory() {
        file("tree/child")
        val failure = IOException("Directory cannot be removed")
        val adapter = object : SafPosix by posix {
            override fun rmdir(directory: File) {
                if (directory == entry("tree")) throw failure
                posix.rmdir(directory)
            }
        }
        assertSame(failure, assertThrows(IOException::class.java) { ops(adapter).delete(id("tree")) })
        assertEquals(expected("tree/child"), retired.toSet())
        assertEquals(emptyList<String>(), posix.list(entry("tree")))
    }

    @Test fun directoryRenameRetiresEveryOldPhysicalEntryAfterCommit() {
        file("tree/first")
        file("tree/deep/second")
        entry("tree/empty").mkdirs()
        assertEquals(id("renamed"), ops().rename(id("tree"), "renamed"))
        assertEquals(expected("tree", "tree/first", "tree/deep", "tree/deep/second", "tree/empty"), retired.toSet())
        assertEquals(5, retired.size)
        assertNull(posix.lstat(entry("tree")))
        assertEquals("content", entry("renamed/deep/second").readText())
        assertEquals(SafNodeKind.DIRECTORY, posix.lstat(entry("renamed/empty"))!!.kind)
    }

    @Test fun failedDirectoryRenameDoesNotRetireItsPreparedSnapshot() {
        file("tree/deep/child")
        val failure = IOException("Rename unavailable")
        val adapter = object : SafPosix by posix {
            override fun rename(source: File, target: File, replace: Boolean) { throw failure }
        }
        assertSame(failure, assertThrows(IOException::class.java) { ops(adapter).rename(id("tree"), "renamed") })
        assertTrue(retired.isEmpty())
        assertEquals("content", entry("tree/deep/child").readText())
        assertNull(posix.lstat(entry("renamed")))
    }

    @Test fun directoryRenameMovesUnrepresentableNamesWithoutInventingDocumentIds() {
        file("tree/visible", "visible")
        file("tree/name:odd", "unlisted file")
        file("tree/dir:odd/child", "unlisted descendant")
        assertEquals(id("renamed"), ops().rename(id("tree"), "renamed"))
        assertEquals(expected("tree", "tree/visible"), retired.toSet())
        assertEquals(2, retired.size)
        assertEquals("visible", entry("renamed/visible").readText())
        assertEquals("unlisted file", entry("renamed/name:odd").readText())
        assertEquals("unlisted descendant", entry("renamed/dir:odd/child").readText())
        assertNull(posix.lstat(entry("tree")))
    }

    @Test fun aliasRenameRetainsLogicalIdsAndCanonicalEntryLocations() {
        file("real/tree/child")
        link("alias", "real")
        assertEquals(id("alias/renamed"), ops().rename(id("alias/tree"), "renamed"))
        assertEquals(setOf(
            id("alias/tree") to "/root/workspace/real/tree",
            id("alias/tree/child") to "/root/workspace/real/tree/child",
        ), retired.toSet())
        assertEquals("content", entry("real/renamed/child").readText())
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(entry("alias"))!!.kind)
    }

    @Test fun deletingADirectoryLinkRetiresTheLinkWithoutWalkingItsTarget() {
        file("kept/child")
        link("tree/shortcut", "../kept")
        ops().delete(id("tree"))
        assertEquals(expected("tree/shortcut", "tree"), retired.toSet())
        assertEquals("content", entry("kept/child").readText())
    }

    @Test fun movingADirectoryDoesNotSnapshotDirectoryLinkTargets() {
        file("kept/child")
        link("tree/shortcut", "/root/workspace/kept")
        val adapter = object : SafPosix by posix {
            override fun list(directory: File): List<String> {
                assertNotEquals(entry("kept"), directory)
                return posix.list(directory)
            }
        }
        assertEquals(id("renamed"), ops(adapter).rename(id("tree"), "renamed"))
        assertEquals(expected("tree", "tree/shortcut"), retired.toSet())
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(entry("renamed/shortcut"))!!.kind)
        assertEquals("content", entry("kept/child").readText())
    }

    @Test fun pooledCopyOnWritePreservesTheOriginalDocumentIdInEveryWriteMode() {
        for ((index, mode) in SafOpenMode.entries.filter { it.writable }.withIndex()) {
            val token = (600 + index).toString()
            val stored = File(root.parentFile, "tawcroot/link/$token").apply { parentFile.mkdirs(); writeText("shared") }
            val name = "file-$token"
            link(name, "tawcroot:link:$token")
            val written = ops().prepareWrite(id(name), mode)
            assertEquals(entry(name), written.file)
            assertEquals(SafNodeKind.REGULAR, written.stat.kind)
            assertEquals(if (mode.preserve) "shared" else "", written.file.readText())
            assertEquals("shared", stored.readText())
            assertTrue("A retained ID was retired for $mode", retired.isEmpty())
        }
    }
}
