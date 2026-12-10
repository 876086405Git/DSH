package io.github.ccch1mneyyy.dsh_app.files.saf

import org.junit.Assert.*
import org.junit.Test

class SafDocumentIdTest {
    @Test fun rootsAndNamesRoundTripWithoutUrlDecoding() {
        for (scope in SafScope.values()) {
            val root = SafDocumentId.of(scope)
            assertEquals("${scope.id}:/", root.toString())
            assertEquals(root, SafDocumentId.of(scope, ""))
            assertEquals(root, SafDocumentId.parse(root.toString()))
            assertEquals(scope.guestRoot, root.guestPath)
            assertTrue(root.isRoot)
            assertNull(root.parent())
            val file = root.child("中文 文件").child(".config%2fbackup")
            assertEquals(file, SafDocumentId.parse(file.toString()))
            assertEquals(root.child("中文 文件"), file.parent())
            assertEquals(".config%2fbackup", file.segments.last())
        }
    }

    @Test fun rejectsAmbiguousScopesAndNonCanonicalPaths() {
        val invalid = listOf(
            "", "/root/workspace/a", "workspace", "workspace:", "WORKSPACE:/a", "other:/a",
            "rootfs://", "rootfs://a", "rootfs:/a/", "rootfs:/a//b", "rootfs:/./a", "rootfs:/a/../b",
            "workspace:/..", "workspace:/a\\b", "workspace:/a\u0000b", "rootfs:/rootfs:/a",
        )
        for (text in invalid) assertThrows(text, IllegalArgumentException::class.java) { SafDocumentId.parse(text) }
    }

    @Test fun childNamesCannotIntroducePathSegments() {
        val root = SafDocumentId.of(SafScope.WORKSPACE)
        for (name in listOf("", ".", "..", "a/b", "a\\b", "a:b", "a\u0000b")) {
            assertThrows(name, IllegalArgumentException::class.java) { root.child(name) }
        }
    }

    @Test fun descendantCheckUsesScopeAndWholeSegments() {
        val parent = SafDocumentId.parse("workspace:/a")
        assertTrue(parent.child("b").isDescendantOf(parent))
        assertTrue(parent.isDescendantOf(SafDocumentId.parse("workspace:/")))
        assertFalse(parent.isDescendantOf(parent))
        assertFalse(SafDocumentId.parse("workspace:/ab/c").isDescendantOf(parent))
        assertFalse(SafDocumentId.parse("rootfs:/a/b").isDescendantOf(parent))
    }

    @Test fun encodedDotSegmentsAreRejectedWithoutDecodingOtherNames() {
        val reserved = listOf("%2e", "%2E", ".%2e", "%2E.", "%2e%2e", "%2E%2e", "%2e%2E", "%2E%2E")
        for (scope in SafScope.values()) {
            val root = SafDocumentId.of(scope)
            for (name in reserved) {
                assertThrows(name, IllegalArgumentException::class.java) { root.child(name) }
                assertThrows(name, IllegalArgumentException::class.java) { SafDocumentId.of(scope, name) }
                assertThrows(name, IllegalArgumentException::class.java) { SafDocumentId.of(scope, "folder/$name/item") }
                assertThrows(name, IllegalArgumentException::class.java) { SafDocumentId.parse("${scope.id}:/$name") }
                assertThrows(name, IllegalArgumentException::class.java) { SafDocumentId.parse("${scope.id}:/folder/$name/item") }
            }
            for (name in listOf("a%2Fb", "a%3Ab", ".config%2fbackup", "%2e%2e.txt", "%2ehidden", "%2e%2e%2e", "...")) {
                val child = root.child(name)
                assertEquals(name, child.relativePath)
                assertEquals(child, SafDocumentId.parse("${scope.id}:/$name"))
                assertEquals(child, SafDocumentId.of(scope, name))
            }
        }
    }
}
