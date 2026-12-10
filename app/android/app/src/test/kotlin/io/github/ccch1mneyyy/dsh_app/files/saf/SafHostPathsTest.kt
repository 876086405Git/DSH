package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import org.junit.Assert.*
import org.junit.Test

class SafHostPathsTest {
    private val root = File("/app/files/runtime/rootfs")
    private val paths = SafHostPaths(root)

    @Test fun normalGuestFilesAreRelativeToTheTrustedFilesDirectory() {
        val plan = paths.plan(File(root, "root/workspace/中文 file"), SafHostAccess.WRITE)
        assertEquals(File("/app/files"), paths.base)
        assertEquals(listOf("runtime", "rootfs", "root", "workspace", "中文 file"), plan.segments)
        assertFalse(plan.pool)
    }

    @Test fun hostPrivateAndNoncanonicalPathsAreRejected() {
        for (path in listOf("/app/shared_prefs/config", "/app/files/runtime/rootfs-other/file",
            "/app/files/runtime/rootfs/../tawcroot/link/1", "/app/files/runtime/rootfs/a/../file")) {
            assertThrows(path, SecurityException::class.java) { paths.plan(File(path), SafHostAccess.METADATA) }
        }
    }

    @Test fun virtualMountTreesAreDeniedByTheNativeBoundaryToo() {
        for (path in listOf("proc", "sys", "dev", "sdcard", "storage")) {
            for (access in SafHostAccess.values()) {
                assertThrows(SecurityException::class.java) { paths.plan(File(root, "$path/node"), access) }
            }
        }
    }

    @Test fun tawcPoolAllowsOnlyMetadataAnchorsAndReadOnlyValidTokens() {
        val store = File(root.parentFile, "tawcroot")
        for (anchor in listOf(store, File(store, "link"))) {
            assertTrue(paths.plan(anchor, SafHostAccess.METADATA).pool)
            assertThrows(SecurityException::class.java) { paths.plan(anchor, SafHostAccess.READ) }
            assertThrows(SecurityException::class.java) { paths.plan(anchor, SafHostAccess.LIST) }
        }
        for (token in listOf("1", "23-4")) {
            val objectFile = File(store, "link/$token")
            assertTrue(paths.plan(objectFile, SafHostAccess.READ).pool)
            assertThrows(SecurityException::class.java) { paths.plan(objectFile, SafHostAccess.WRITE) }
        }
        for (name in listOf("link/1/child", "link/1-2-3", "intent", "work/1")) {
            assertThrows(SecurityException::class.java) { paths.plan(File(store, name), SafHostAccess.METADATA) }
        }
    }

    @Test fun prootPoolCannotBeEnumeratedMutatedOrUsedAsAnAncestor() {
        val pool = File(root, "root/.l2s")
        assertTrue(paths.plan(pool, SafHostAccess.METADATA).pool)
        val objectFile = File(pool, ".l2s.library.0002")
        assertTrue(paths.plan(objectFile, SafHostAccess.READ).pool)
        assertThrows(SecurityException::class.java) { paths.plan(pool, SafHostAccess.LIST) }
        assertThrows(SecurityException::class.java) { paths.plan(objectFile, SafHostAccess.WRITE) }
        assertThrows(SecurityException::class.java) { paths.plan(File(objectFile, "child"), SafHostAccess.READ) }
        assertThrows(SecurityException::class.java) { paths.plan(File(pool, "unrelated"), SafHostAccess.READ) }
    }

    @Test fun rootsAndPoolAncestorsCannotBeMovedOrDeleted() {
        for (file in listOf(root, File(root, "root"), File(root, "root/workspace"))) {
            assertThrows(SecurityException::class.java) { paths.requireMutableName(file) }
        }
        paths.requireMutableName(File(root, "usr"))
        paths.requireMutableName(File(root, "root/workspace/file"))
    }
}
