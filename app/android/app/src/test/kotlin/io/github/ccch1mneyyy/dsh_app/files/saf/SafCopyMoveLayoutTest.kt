package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SafCopyMoveLayoutTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy { File(temp.root, "rootfs").apply { File(this, "root/workspace").mkdirs() } }
    private val posix = NioSafPosix()
    private val ops by lazy { SafFileOps(SafPathResolver(root, posix)) }
    private fun id(path: String = "") = SafDocumentId.parse("workspace:/$path")
    private fun file(path: String, contents: String = "keep") = File(root, "root/workspace/$path").apply {
        parentFile.mkdirs()
        writeText(contents)
    }
    private fun directory(path: String) = File(root, "root/workspace/$path").apply { mkdirs() }
    private fun link(path: String, target: String) = File(root, "root/workspace/$path").apply {
        parentFile.mkdirs()
        Files.createSymbolicLink(toPath(), Paths.get(target))
    }

    @Test fun realAndAliasedDescendantsRejectCopyAndMoveBeforeChangingTheSource() {
        val item = file("tree/inside/deeper/item")
        link("nested", "/root/workspace/tree/inside")
        link("same", "/root/workspace/tree")
        link("via", "/root/workspace")
        for (source in listOf("tree", "via/tree")) {
            for (target in listOf("tree", "tree/inside", "tree/inside/deeper", "nested", "same")) {
                assertThrows(IllegalArgumentException::class.java) { ops.copy(id(source), id(target)) }
                assertThrows(IllegalArgumentException::class.java) { ops.move(id(source), id(target)) }
                assertEquals("keep", item.readText())
            }
        }
    }

    @Test fun siblingsWithTheSameTextPrefixAreValidTargets() {
        for (move in listOf(false, true)) {
            val prefix = if (move) "move" else "copy"
            val source = file("$prefix/tree/inside/item")
            directory("$prefix/tree-two")
            val result = if (move) ops.move(id("$prefix/tree"), id("$prefix/tree-two"))
                else ops.copy(id("$prefix/tree"), id("$prefix/tree-two"))
            assertEquals(id("$prefix/tree-two/tree"), result)
            assertEquals("keep", File(root, "root/workspace/$prefix/tree-two/tree/inside/item").readText())
            assertEquals(!move, source.exists())
        }
    }

    @Test fun existingFilesDirectoriesAndDanglingLinksFailWithoutReplacingEitherSide() {
        for (operation in listOf("copy", "move", "rename")) {
            for (sourceDirectory in listOf(false, true)) {
                for (kind in listOf("file", "empty", "nonempty", "link")) {
                    val prefix = "$operation-$sourceDirectory-$kind"
                    val source = if (sourceDirectory) directory("$prefix/source").also { file("$prefix/source/item", "source") }
                        else file("$prefix/source", "source")
                    val name = if (operation == "rename") "$prefix/occupied" else "$prefix/target/source"
                    val target = when (kind) {
                        "file" -> file(name, "destination")
                        "empty" -> directory(name)
                        "nonempty" -> directory(name).also { file("$name/child", "destination") }
                        else -> link(name, "absent")
                    }
                    val beforeSource = posix.lstat(source)!!
                    val beforeTarget = posix.lstat(target)!!
                    assertThrows(FileAlreadyExistsException::class.java) {
                        when (operation) {
                            "copy" -> ops.copy(id("$prefix/source"), id("$prefix/target"))
                            "move" -> ops.move(id("$prefix/source"), id("$prefix/target"))
                            else -> ops.rename(id("$prefix/source"), "occupied")
                        }
                    }
                    assertTrue(beforeSource.sameNode(posix.lstat(source)!!))
                    assertTrue(beforeTarget.sameNode(posix.lstat(target)!!))
                    assertEquals("source", (if (sourceDirectory) File(source, "item") else source).readText())
                    when (kind) {
                        "file" -> assertEquals("destination", target.readText())
                        "empty" -> assertTrue(target.list()!!.isEmpty())
                        "nonempty" -> assertEquals("destination", File(target, "child").readText())
                        else -> assertEquals("absent", posix.readlink(target))
                    }
                }
            }
        }
    }

    @Test fun overlappingPhysicalTreesStillCannotBeCopiedOrMovedAcrossScopes() {
        val item = file("item")
        val treeItem = file("tree/item")
        val target = directory("target")
        for (name in listOf("item", "tree")) {
            for (fromWorkspace in listOf(false, true)) {
                val source = if (fromWorkspace) id(name) else SafDocumentId.parse("rootfs:/root/workspace/$name")
                val parent = if (fromWorkspace) SafDocumentId.parse("rootfs:/root/workspace/target") else id("target")
                assertThrows(IllegalArgumentException::class.java) { ops.copy(source, parent) }
                assertThrows(IllegalArgumentException::class.java) { ops.move(source, parent) }
            }
        }
        assertEquals("keep", item.readText())
        assertEquals("keep", treeItem.readText())
        assertTrue(target.list()!!.isEmpty())
    }

    @Test fun aDifferentLogicalAliasForTheSameDestinationIsAClearConflict() {
        val source = file("item")
        link("alias", "/root/workspace")
        assertThrows(FileAlreadyExistsException::class.java) { ops.copy(id("alias/item"), id()) }
        assertThrows(FileAlreadyExistsException::class.java) { ops.move(id("alias/item"), id()) }
        assertEquals("keep", source.readText())
        assertEquals(id("item"), ops.rename(id("item"), "item"))
        assertEquals(id("item"), ops.move(id("item"), id()))
    }

    @Test fun movingIntoSshTightensPhysicalChildrenWithoutFollowingDirectoryLinks() {
        val special = file("tree/name:odd")
        val nested = file("tree/dir:odd/item")
        val kept = file("kept/item")
        for (entry in listOf(special, nested, kept)) posix.chmod(entry, 0x1b6)
        posix.chmod(nested.parentFile, 0x1ff)
        link("tree/alias", "/root/workspace/kept")
        ops.create(id(), ".ssh", directory = true)
        ops.move(id("tree"), id(".ssh"))
        val moved = File(root, "root/workspace/.ssh/tree")
        assertEquals(0x1c0, posix.lstat(moved)!!.permissionBits)
        assertEquals(0x180, posix.lstat(File(moved, "name:odd"))!!.permissionBits)
        assertEquals(0x1c0, posix.lstat(File(moved, "dir:odd"))!!.permissionBits)
        assertEquals(0x180, posix.lstat(File(moved, "dir:odd/item"))!!.permissionBits)
        assertEquals(SafNodeKind.SYMLINK, posix.lstat(File(moved, "alias"))!!.kind)
        assertEquals(0x1b6, posix.lstat(kept)!!.permissionBits)
        assertEquals("keep", kept.readText())
    }
}
