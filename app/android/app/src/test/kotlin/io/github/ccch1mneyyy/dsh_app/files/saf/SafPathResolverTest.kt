package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SafPathResolverTest {
    @get:Rule val temp = TemporaryFolder()
    private val root: File get() = File(temp.root, "runtime/rootfs").apply { mkdirs() }
    private val workspace: File get() = File(root, "root/workspace").apply { mkdirs() }
    private val objects: File get() = File(root.parentFile, "tawcroot/link").apply { mkdirs() }
    private val posix = NioSafPosix()
    private val resolver: SafPathResolver get() = SafPathResolver(root, posix)

    private fun id(path: String) = SafDocumentId.parse(path)
    private fun file(path: String, text: String = "keep"): File = File(root, path).apply { parentFile.mkdirs(); writeText(text) }
    private fun link(path: String, target: String): File {
        val name = File(root, path).apply { parentFile.mkdirs() }
        Files.createSymbolicLink(name.toPath(), Paths.get(target))
        return name
    }
    private fun objectFile(token: String, text: String = "pooled"): File = File(objects, token).apply { writeText(text) }
    private fun objectLink(token: String, target: String): File = File(objects, token).also {
        Files.createSymbolicLink(it.toPath(), Paths.get(target))
    }
    private fun resolve(path: String) = resolver.resolve(id(path))
    private fun denied(path: String) { assertThrows(path, SecurityException::class.java) { resolve(path) } }

    @Test fun rootsAndRegularFilesResolveWithoutHostCanonicalization() {
        val item = file("root/workspace/文件 name.txt")
        assertEquals(root, resolve("rootfs:/").file)
        assertEquals(workspace, resolve("workspace:/").file)
        assertEquals(item, resolve("workspace:/文件 name.txt").file)
        assertEquals("/root/workspace/文件 name.txt", resolve("workspace:/文件 name.txt").guestPath)
        assertNull(resolve("workspace:/文件 name.txt").poolLink)
    }

    @Test fun absoluteAndRelativeLinksAreWalkedInTheGuestNamespace() {
        val item = file("usr/lib/library")
        link("lib", "/usr/lib")
        link("usr/lib/current", "./library")
        link("current", "lib/current")
        assertEquals(item, resolve("rootfs:/lib/current").file)
        assertEquals(item, resolve("rootfs:/current").file)
    }

    @Test fun workspaceLinksCanUseRelativeParentsWithinTheirScope() {
        val item = file("root/workspace/assets/item")
        link("root/workspace/project/item", "../assets/./item")
        link("root/workspace/absolute", "/root/workspace/project/item")
        assertEquals(item, resolve("workspace:/absolute").file)
    }

    @Test fun redundantDotsInAnAbsoluteScopePrefixAreHarmless() {
        val item = file("root/workspace/item")
        link("root/workspace/alias", "/./root/./workspace/./item")
        assertEquals(item, resolve("workspace:/alias").file)
    }

    @Test fun workspaceLinksCannotReadOtherGuestPaths() {
        file("etc/passwd", "outside workspace")
        file("root/.ssh/id_rsa", "private key")
        link("root/workspace/passwd", "/etc/passwd")
        link("root/workspace/key", "/root/.ssh/id_rsa")
        denied("workspace:/passwd")
        denied("workspace:/key")
        assertEquals(SafNodeKind.SYMLINK, resolver.entry(id("workspace:/key")).stat!!.kind)
    }

    @Test fun workspaceCannotLeaveAndReenterByDotDot() {
        file("root/workspace/item")
        link("root/workspace/out", "../workspace/item")
        link("root/workspace/absolute-out", "/root/workspace/../workspace/item")
        denied("workspace:/out")
        denied("workspace:/absolute-out")
    }

    @Test fun rootfsRejectsRelativeEscapeAndHostSiblingPaths() {
        File(root.parentFile, "shared_prefs").mkdir()
        link("escape", "../../shared_prefs")
        link("sibling", File(root.parentFile, "shared_prefs").absolutePath)
        link("prefix", root.absolutePath + "-other/file")
        denied("rootfs:/escape")
        denied("rootfs:/sibling")
        denied("rootfs:/prefix")
    }

    @Test fun hiddenTreesAndAliasesToThemAreNotReadable() {
        for (name in listOf("proc", "sys", "dev", "sdcard", "storage", "root/.l2s")) {
            file("$name/secret")
            assertTrue(resolver.isHidden(id("rootfs:/$name")))
            assertThrows(SecurityException::class.java) { resolver.entry(id("rootfs:/$name/secret")) }
            val alias = name.replace('/', '-')
            link("alias-$alias", "/$name")
            denied("rootfs:/alias-$alias")
        }
        file("etc/passwd")
        link("wash", "/proc/../etc/passwd")
        denied("rootfs:/wash")
    }

    @Test fun fortyHopsResolveAndFortyOneOrCyclesFail() {
        val actual = file("chain/end")
        for (index in 39 downTo 0) link("chain/n$index", if (index == 39) "end" else "n${index + 1}")
        assertEquals(actual, resolve("rootfs:/chain/n0").file)
        link("chain/extra", "n0")
        link("cycle", "cycle")
        link("cycle-a", "cycle-b")
        link("cycle-b", "cycle-a")
        denied("rootfs:/chain/extra")
        denied("rootfs:/cycle")
        denied("rootfs:/cycle-a")
    }

    @Test fun missingTerminalAndDanglingLinkRemainDifferentEntries() {
        workspace
        val dangling = link("root/workspace/broken", "missing")
        assertFalse(dangling.exists())
        assertEquals(SafNodeKind.SYMLINK, resolver.entry(id("workspace:/broken")).stat!!.kind)
        assertNull(resolver.entry(id("workspace:/missing"), allowMissing = true).stat)
        assertThrows(FileNotFoundException::class.java) { resolve("workspace:/broken") }
        assertThrows(FileNotFoundException::class.java) { resolver.entry(id("workspace:/missing/child"), allowMissing = true) }
    }

    @Test fun regularFilesCannotBeTraversedAsDirectories() {
        file("plain")
        link("slash", "plain/")
        assertThrows(FileNotFoundException::class.java) { resolve("rootfs:/plain/child") }
        // Paths.get strips trailing separators when creating a link; retain the raw POSIX target.
        val rawTarget = object : SafPosix by posix {
            override fun readlink(file: File): String = if (file.name == "slash") "plain/" else posix.readlink(file)
        }
        assertThrows(FileNotFoundException::class.java) { SafPathResolver(root, rawTarget).resolve(id("rootfs:/slash")) }
    }

    @Test fun tawcObjectsResolveOnlyThroughLegalExistingNames() {
        for (token in listOf("123", "123-2")) {
            val stored = objectFile(token)
            val name = link("root/workspace/name-$token", "tawcroot:link:$token")
            val result = resolve("workspace:/name-$token")
            assertEquals(stored, result.file)
            assertEquals(SafPoolLink(name, SafPoolKind.TAWCROOT), result.poolLink)
            assertTrue(result.poolObject)
            assertEquals("/root/workspace/name-$token", result.guestPath)
            assertThrows(FileNotFoundException::class.java) { resolve("workspace:/name-$token/child") }
        }
        assertThrows(FileNotFoundException::class.java) { resolve("rootfs:/tawcroot/link/123") }
    }

    @Test fun invalidTawcTokensCannotIndexTheStore() {
        for ((index, token) in listOf("", "../1", "1/2", "1-2-3", "12x", "-1").withIndex()) {
            link("root/workspace/bad$index", "tawcroot:link:$token")
            denied("workspace:/bad$index")
        }
        link("root/workspace/wrong-prefix", "tawcroot:other:123")
        denied("workspace:/wrong-prefix")
    }

    @Test fun absentAndDirectoryTawcObjectsCannotBeOpened() {
        File(objects, "10").mkdir()
        link("root/workspace/missing", "tawcroot:link:11")
        link("root/workspace/directory", "tawcroot:link:10")
        assertThrows(FileNotFoundException::class.java) { resolve("workspace:/missing") }
        assertThrows(FileNotFoundException::class.java) { resolve("workspace:/directory") }
    }

    @Test fun tawcStoredSymlinksUseTheGuestNameParent() {
        val actual = file("root/workspace/assets/item")
        objectLink("10", "../assets/item")
        objectLink("11", "/root/workspace/assets/item")
        for (token in listOf("10", "11")) {
            val name = link("root/workspace/project/name-$token", "tawcroot:link:$token")
            val result = resolve("workspace:/project/name-$token")
            assertEquals(actual, result.file)
            assertEquals(name, result.poolLink!!.file)
            assertFalse(result.poolObject)
        }
    }

    @Test fun storedSymlinksStillCannotEscapeWorkspace() {
        file("root/.ssh/id_rsa")
        objectLink("10", "/root/.ssh/id_rsa")
        objectLink("11", "../../.ssh/id_rsa")
        for (token in listOf("10", "11")) {
            link("root/workspace/project/name-$token", "tawcroot:link:$token")
            denied("workspace:/project/name-$token")
        }
    }

    @Test fun aTawcDirectorySymlinkDoesNotMarkItsChildForDecoupling() {
        val actual = file("root/workspace/directory/child")
        objectLink("10", "/root/workspace/directory")
        link("root/workspace/linked-directory", "tawcroot:link:10")
        val child = resolve("workspace:/linked-directory/child")
        assertEquals(actual, child.file)
        assertNull(child.poolLink)
        val stored = objectFile("20")
        val name = link("root/workspace/directory/pooled", "tawcroot:link:20")
        assertEquals(stored, resolve("workspace:/linked-directory/pooled").file)
        assertEquals(name, resolve("workspace:/linked-directory/pooled").poolLink!!.file)
    }

    @Test fun ordinaryAliasMarksTheGuestPoolNameInsteadOfTheAlias() {
        objectFile("10")
        val name = link("root/workspace/name", "tawcroot:link:10")
        link("root/workspace/alias", "name")
        assertEquals(name, resolve("workspace:/alias").poolLink!!.file)
    }

    @Test fun nestedPoolSymlinksShareTheHopBudget() {
        objectLink("10", "tawcroot:link:11")
        objectLink("11", "tawcroot:link:10")
        link("root/workspace/loop", "tawcroot:link:10")
        denied("workspace:/loop")
    }

    @Test fun prootHostAbsoluteChainsResolveWithoutExposingThePool() {
        val stored = file("root/.l2s/.l2s.library0001.0002")
        val intermediate = link("root/.l2s/.l2s.library0001", stored.absolutePath)
        val name = link("root/workspace/lib", intermediate.absolutePath)
        val result = resolve("workspace:/lib")
        assertEquals(stored, result.file)
        assertEquals(SafPoolLink(name, SafPoolKind.PROOT), result.poolLink)
        denied("rootfs:/root/.l2s/.l2s.library0001.0002")
        assertThrows(FileNotFoundException::class.java) { resolve("workspace:/lib/child") }
    }

    @Test fun prootGuestAbsoluteAndRelativePoolNamesAreRecognized() {
        val stored = file("root/.l2s/.l2s.item.0002")
        link("root/workspace/absolute", "/root/.l2s/.l2s.item.0002")
        link("root/workspace/relative", "../.l2s/.l2s.item.0002")
        assertEquals(stored, resolve("workspace:/absolute").file)
        assertEquals(stored, resolve("workspace:/relative").file)
    }

    @Test fun prootStoredSymlinksUseTheGuestAliasParent() {
        val actual = file("root/workspace/actual")
        val stored = link("root/.l2s/.l2s.item.0002", "actual")
        link("root/workspace/name", stored.absolutePath)
        assertEquals(actual, resolve("workspace:/name").file)
    }

    @Test fun prootPoolCannotBeUsedAsADirectoryOrDotDotShortcut() {
        file("root/.l2s/.l2s.item.0002")
        link("root/workspace/dir", "/root/.l2s")
        link("root/workspace/child", "/root/.l2s/.l2s.item.0002/child")
        link("root/workspace/wash", "/proc/../root/.l2s/.l2s.item.0002")
        denied("workspace:/dir")
        denied("workspace:/child")
        denied("workspace:/wash")
    }

    @Test fun poolAnchorsCannotBeReplacedBySymlinks() {
        objectFile("10")
        val store = objects.parentFile
        val original = File(store.parentFile, "other-store")
        Files.move(store.toPath(), original.toPath())
        Files.createSymbolicLink(store.toPath(), original.toPath())
        link("root/workspace/name", "tawcroot:link:10")
        denied("workspace:/name")
    }

    @Test fun workspaceAndRootfsAnchorsMustBeRealDirectories() {
        val actual = file("actual/item").parentFile
        File(root, "root").mkdir()
        Files.createSymbolicLink(File(root, "root/workspace").toPath(), actual.toPath())
        denied("workspace:/item")
        val alias = File(temp.root, "alias")
        Files.createSymbolicLink(alias.toPath(), root.toPath())
        assertThrows(SecurityException::class.java) { SafPathResolver(alias).resolve(id("rootfs:/")) }
    }

    @Test fun specialNodesAreRecognizedWithoutOpeningThem() {
        val item = file("root/workspace/pipe")
        val fifo = SafStat(0x1000 or 0x180, 0, 0, 1, 2)
        val special = object : SafPosix by posix {
            override fun lstat(file: File): SafStat? = if (file == item) fifo else posix.lstat(file)
            override fun input(file: File) = throw AssertionError("Path resolution must not open a stream")
        }
        assertTrue(SafPathResolver(root, special).resolve(id("workspace:/pipe")).stat.isSpecial)
    }

    @Test fun scopedMembershipChecksRealParentDirectories() {
        file("root/workspace/real/child")
        link("root/workspace/alias", "real")
        assertTrue(resolver.isChildDocument(id("workspace:/alias"), id("workspace:/alias/child")))
        assertFalse(resolver.isChildDocument(id("workspace:/alias"), id("workspace:/real/child")))
        assertFalse(resolver.isChildDocument(id("workspace:/"), id("rootfs:/root/workspace/real/child")))
        assertFalse(resolver.isChildDocument(id("workspace:/"), id("workspace:/")))
    }

    @Test fun danglingLinksRemainMembersButForbiddenTargetsDoNot() {
        file("etc/passwd")
        link("root/workspace/broken", "missing")
        link("root/workspace/outside", "/etc")
        val parent = id("workspace:/")
        assertTrue(resolver.isChildDocument(parent, id("workspace:/broken")))
        assertFalse(resolver.isChildDocument(parent, id("workspace:/outside")))
        assertFalse(resolver.isChildDocument(parent, id("workspace:/outside/passwd")))
        assertThrows(FileNotFoundException::class.java) { resolve("workspace:/broken") }
        denied("workspace:/outside")
    }

    @Test fun aGrantedSubtreeCannotFollowOrdinaryOrPooledSymlinksToItsSibling() {
        file("root/workspace/secret")
        link("root/workspace/sub/ordinary", "../secret")
        objectLink("10", "../secret")
        link("root/workspace/sub/pooled-symlink", "tawcroot:link:10")
        objectFile("20")
        link("root/workspace/sub/pooled-file", "tawcroot:link:20")
        val parent = id("workspace:/sub")
        assertFalse(resolver.isChildDocument(parent, id("workspace:/sub/ordinary")))
        assertFalse(resolver.isChildDocument(parent, id("workspace:/sub/pooled-symlink")))
        assertTrue(resolver.isChildDocument(parent, id("workspace:/sub/pooled-file")))
    }

    @Test fun aPoolCowAnchorDoesNotAuthorizeALaterPoolNameOutsideTheSubtree() {
        objectFile("20", "sibling secret")
        val proot = file("root/.l2s/.l2s.secret.0002", "another sibling secret")
        link("root/workspace/tawc-secret", "tawcroot:link:20")
        link("root/workspace/proot-secret", proot.absolutePath)
        for ((token, secret) in listOf("10" to "tawc-secret", "11" to "proot-secret")) {
            objectLink(token, "../$secret")
            val first = link("root/workspace/sub/link-$token", "tawcroot:link:$token")
            val document = id("workspace:/sub/link-$token")
            val result = resolver.resolve(document)
            assertEquals(first, result.poolLink!!.file)
            assertTrue(result.poolObject)
            assertEquals("/root/workspace/$secret", result.guestPath)
            assertFalse(resolver.isChildDocument(id("workspace:/sub"), document))
            assertTrue(resolver.isChildDocument(id("workspace:/"), document))
        }
        link("root/workspace/sub/ordinary", "../tawc-secret")
        assertFalse(resolver.isChildDocument(id("workspace:/sub"), id("workspace:/sub/ordinary")))
    }

    @Test fun realSharedRootsCannotBeChangedEvenThroughParentAliases() {
        workspace
        link("alias", "/")
        link("root-link", "/root")
        for (path in listOf("rootfs:/", "workspace:/", "rootfs:/root", "rootfs:/root/workspace", "rootfs:/alias/root")) {
            assertTrue(path, resolver.isProtected(id(path)))
            assertThrows(path, SecurityException::class.java) { resolver.requireMutableEntry(id(path)) }
        }
        assertFalse(resolver.isProtected(id("rootfs:/root-link")))
        assertEquals(SafNodeKind.SYMLINK, resolver.requireMutableEntry(id("rootfs:/root-link")).stat!!.kind)
    }
}
