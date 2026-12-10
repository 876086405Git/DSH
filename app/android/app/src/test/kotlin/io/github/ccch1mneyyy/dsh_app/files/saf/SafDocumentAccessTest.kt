package io.github.ccch1mneyyy.dsh_app.files.saf

import org.junit.Assert.*
import org.junit.Test

class SafDocumentAccessTest {
    private fun id(value: String) = SafDocumentId.parse(value)

    @Test fun targetRequiresAnActualFullDocumentGrant() {
        val target = id("workspace:/folder/item")
        val seen = ArrayList<Pair<SafDocumentId, SafDocumentId>>()
        val access = SafDocumentAccess(
            direct = { _, _ -> false },
            tree = { parent, child, flags ->
                seen += parent to child
                parent == id("workspace:/folder") && child == target && flags == SafDocumentAccess.READ
            },
        )
        access.require(target, SafDocumentAccess.READ)
        assertTrue(seen.all { it.second == target })
        try { access.require(target, SafDocumentAccess.WRITE); fail() } catch (_: SecurityException) { }
        try { access.require(id("workspace:/sibling/item"), SafDocumentAccess.READ); fail() } catch (_: SecurityException) { }
    }

    @Test fun directTemporaryGrantDoesNotAuthorizeSiblingsOrAdditionalModes() {
        val target = id("rootfs:/usr/lib/libc.so.6")
        val access = SafDocumentAccess({ child, flags -> child == target && flags == 1 }, { _, _, _ -> false })
        access.require(target, 1)
        try { access.require(target, 3); fail() } catch (_: SecurityException) { }
        try { access.require(id("rootfs:/usr/lib/libm.so.6"), 1); fail() } catch (_: SecurityException) { }
    }

    @Test fun aGrantNeverChangesDocumentScope() {
        val access = SafDocumentAccess({ _, _ -> false }, { parent, _, _ -> parent == id("workspace:/") })
        access.require(id("workspace:/file"), 3)
        try { access.require(id("rootfs:/root/workspace/file"), 1); fail() } catch (_: SecurityException) { }
    }

    @Test fun resolvedTargetsUseGuestPathsAndPreserveLiteralPercentNames() {
        assertEquals(id("workspace:/sub/%2e%2e.txt"), SafDocumentAccess.target(SafScope.WORKSPACE, "/root/workspace/sub/%2e%2e.txt"))
        try {
            SafDocumentAccess.target(SafScope.WORKSPACE, "/root/workspace/sub/%2e%2e")
            fail("reserved encoded dot segment")
        } catch (_: IllegalArgumentException) { }
        assertEquals(id("rootfs:/usr/lib/a"), SafDocumentAccess.target(SafScope.ROOTFS, "/usr/lib/a"))
        assertEquals(id("workspace:/"), SafDocumentAccess.target(SafScope.WORKSPACE, "/root/workspace"))
        for (path in listOf("/root/workspace-other/a", "/root/.ssh/key", "/etc/passwd")) {
            try { SafDocumentAccess.target(SafScope.WORKSPACE, path); fail(path) } catch (_: SecurityException) { }
        }
    }
}
