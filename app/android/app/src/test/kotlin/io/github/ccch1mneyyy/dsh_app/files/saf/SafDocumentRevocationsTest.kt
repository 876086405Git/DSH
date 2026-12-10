package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class SafDocumentRevocationsTest {
    private fun id(value: String) = SafDocumentId.parse(value)

    @Test fun aliasesAndCanonicalEntriesIncludeBothOverlappingScopes() {
        assertEquals(setOf(
            "workspace:/alias/file",
            "rootfs:/root/workspace/alias/file",
            "workspace:/real/file",
            "rootfs:/root/workspace/real/file",
        ), SafDocumentRevocations.affectedIds(id("workspace:/alias/file"), "/root/workspace/real/file"))
    }

    @Test fun rootfsAliasesGainOnlyTheWorkspaceViewOfTheirCanonicalEntry() {
        assertEquals(setOf(
            "rootfs:/var/alias/file",
            "workspace:/real/file",
            "rootfs:/root/workspace/real/file",
        ), SafDocumentRevocations.affectedIds(id("rootfs:/var/alias/file"), "/root/workspace/real/file"))
        assertEquals(setOf("rootfs:/root/workspace-extra/file"),
            SafDocumentRevocations.affectedIds(id("rootfs:/root/workspace-extra/file"), "/root/workspace-extra/file"))
    }

    @Test fun scopeRootsMapWithoutEmptyIdsOrDuplicateCanonicalNames() {
        assertEquals(setOf("workspace:/", "rootfs:/root/workspace"),
            SafDocumentRevocations.affectedIds(id("workspace:/"), "/root/workspace"))
        assertEquals(setOf("rootfs:/"), SafDocumentRevocations.affectedIds(id("rootfs:/"), "/"))
        assertEquals(setOf("workspace:/file", "rootfs:/root/workspace/file"),
            SafDocumentRevocations.affectedIds(id("workspace:/file"), "/root/workspace/file"))
    }

    @Test fun ancestorChainsIncludeTheDocumentAndStopAtTheirOwnScopeRoot() {
        assertEquals(listOf("workspace:/dir/file", "workspace:/dir", "workspace:/"),
            SafDocumentRevocations.ancestors(id("workspace:/dir/file")).map { it.toString() })
        assertEquals(listOf("rootfs:/root/file", "rootfs:/root", "rootfs:/"),
            SafDocumentRevocations.ancestors(id("rootfs:/root/file")).map { it.toString() })
        assertEquals(listOf(id("workspace:/")), SafDocumentRevocations.ancestors(id("workspace:/")))
    }

    @Test fun directAndBareTreeGrantsMatchOnlyTheOldIdAndItsLogicalDescendants() {
        val old = id("workspace:/dir")
        for (kind in listOf("document", "tree")) {
            assertTrue(SafDocumentRevocations.isRetiredGrant(old, listOf(kind, "workspace:/dir")))
            assertTrue(SafDocumentRevocations.isRetiredGrant(old, listOf(kind, "workspace:/dir/child")))
            assertFalse(SafDocumentRevocations.isRetiredGrant(old, listOf(kind, "workspace:/directory")))
            assertFalse(SafDocumentRevocations.isRetiredGrant(old, listOf(kind, "workspace:/")))
            assertFalse(SafDocumentRevocations.isRetiredGrant(old, listOf(kind, "rootfs:/root/workspace/dir")))
        }
    }

    @Test fun fullTreeDocumentGrantsUseTheDocumentIdInsteadOfTheTreeRoot() {
        val old = id("workspace:/dir")
        assertTrue(SafDocumentRevocations.isRetiredGrant(old,
            listOf("tree", "workspace:/", "document", "workspace:/dir")))
        assertTrue(SafDocumentRevocations.isRetiredGrant(old,
            listOf("tree", "workspace:/", "document", "workspace:/dir/child")))
        assertFalse(SafDocumentRevocations.isRetiredGrant(old,
            listOf("tree", "workspace:/dir", "document", "workspace:/sibling")))
        assertFalse(SafDocumentRevocations.isRetiredGrant(old,
            listOf("tree", "workspace:/", "document", "rootfs:/root/workspace/dir")))
    }

    @Test fun unrelatedUriShapesAndInvalidDocumentIdsAreNotRetired() {
        val old = id("workspace:/dir")
        val unrelated = listOf(
            emptyList(), listOf("document"), listOf("root", "workspace:/dir"),
            listOf("document", "workspace:/dir", "children"),
            listOf("tree", "workspace:/", "children", "workspace:/dir"),
            listOf("tree", "workspace:/", "document", "workspace:/dir", "children"),
            listOf("document", "workspace:/dir/../other"),
            listOf("document", "workspace:/dir/"),
            listOf("document", "unknown:/dir"),
            listOf("document", "workspace%3A%2Fdir"),
        )
        for (segments in unrelated) assertFalse(segments.toString(), SafDocumentRevocations.isRetiredGrant(old, segments))
    }

    @Test fun literalEncodedNamesAreNotDecodedIntoAnotherDocument() {
        assertFalse(SafDocumentRevocations.isRetiredGrant(id("workspace:/dir"),
            listOf("document", "workspace:/dir%2Fchild")))
        assertTrue(SafDocumentRevocations.isRetiredGrant(id("workspace:/dir%2Fchild"),
            listOf("document", "workspace:/dir%2Fchild")))
        assertFalse(SafDocumentRevocations.isRetiredGrant(id("workspace:/dir/child"),
            listOf("tree", "workspace:/", "document", "workspace:/dir%2Fchild")))
    }

    @Test fun retiringAScopeRootDoesNotSelectTheOtherScope() {
        val old = id("workspace:/")
        assertTrue(SafDocumentRevocations.isRetiredGrant(old, listOf("document", "workspace:/dir/file")))
        assertFalse(SafDocumentRevocations.isRetiredGrant(old, listOf("document", "rootfs:/root/workspace/dir/file")))
    }

    @Test fun directInvalidationRevokesImmediately() {
        val revoked = mutableListOf<String>()
        val grants = SafDocumentRevocations { revoked += it }
        grants.invalidate("old")
        assertEquals(listOf("old"), revoked)
    }

    @Test fun frameworkCanTransferTheOldGrantBeforeItIsRevoked() {
        val events = mutableListOf<String>()
        val grants = SafDocumentRevocations { events += "revoke:$it" }
        val result = grants.call {
            events += "move"
            grants.invalidate("old")
            assertEquals(listOf("move"), events)
            events += "grant:new"
            "new"
        }
        assertEquals("new", result)
        assertEquals(listOf("move", "grant:new", "revoke:old"), events)
    }

    @Test fun failedMoveDoesNotInventAnInvalidationButLaterFrameworkFailureRetiresCompletedMove() {
        val revoked = mutableListOf<String>()
        val grants = SafDocumentRevocations { revoked += it }
        assertThrows(IOException::class.java) { grants.call { throw IOException("move failed") } }
        assertTrue(revoked.isEmpty())
        val failure = SecurityException("grant transfer failed")
        assertSame(failure, assertThrows(SecurityException::class.java) {
            grants.call {
                grants.invalidate("moved")
                throw failure
            }
        })
        assertEquals(listOf("moved"), revoked)
    }

    @Test fun nestedCallsRetireOnlyTheirOwnIdsAndRestoreTheOuterCall() {
        val revoked = mutableListOf<String>()
        val grants = SafDocumentRevocations { revoked += it }
        grants.call {
            grants.invalidate("outer")
            grants.call {
                grants.invalidate("inner")
                grants.invalidate("inner")
            }
            assertEquals(listOf("inner"), revoked)
            assertThrows(IOException::class.java) {
                grants.call {
                    grants.invalidate("failed-inner")
                    throw IOException("after move")
                }
            }
            grants.invalidate("outer-later")
            assertEquals(listOf("inner", "failed-inner"), revoked)
        }
        assertEquals(listOf("inner", "failed-inner", "outer", "outer-later"), revoked)
        grants.invalidate("direct")
        assertEquals("direct", revoked.last())
    }

    @Test fun revocationMayReenterWithoutLosingTheOuterCall() {
        val revoked = mutableListOf<String>()
        lateinit var grants: SafDocumentRevocations
        grants = SafDocumentRevocations { id ->
            revoked += id
            if (id == "inner") grants.call { grants.invalidate("reentrant") }
        }
        grants.call {
            grants.invalidate("outer")
            grants.call { grants.invalidate("inner") }
            grants.invalidate("outer-later")
        }
        assertEquals(listOf("inner", "reentrant", "outer", "outer-later"), revoked)
    }

    @Test fun overlappingBinderThreadsHaveIndependentPendingRevocations() {
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val revoked = java.util.Collections.synchronizedList(mutableListOf<String>())
        val grants = SafDocumentRevocations { revoked += it }
        val executor = Executors.newSingleThreadExecutor()
        try {
            val first = executor.submit {
                grants.call {
                    grants.invalidate("first")
                    entered.countDown()
                    check(release.await(5, TimeUnit.SECONDS))
                }
            }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            grants.call { grants.invalidate("second") }
            assertEquals(listOf("second"), revoked.toList())
            release.countDown()
            first.get(5, TimeUnit.SECONDS)
            assertEquals(listOf("second", "first"), revoked.toList())
        } finally {
            release.countDown()
            executor.shutdownNow()
        }
    }

    @Test fun revocationFailuresDoNotSkipOtherIdsOrHideTheOriginalFailure() {
        val revoked = mutableListOf<String>()
        val revokeFailure = IOException("revocation failed")
        val grants = SafDocumentRevocations {
            revoked += it
            if (it == "first") throw revokeFailure
        }
        val operationFailure = IOException("framework failed")
        assertSame(operationFailure, assertThrows(IOException::class.java) {
            grants.call {
                grants.invalidate("first")
                grants.invalidate("second")
                throw operationFailure
            }
        })
        assertEquals(listOf("first", "second"), revoked)
        assertEquals(listOf(revokeFailure), operationFailure.suppressed.toList())
        assertSame(revokeFailure, assertThrows(IOException::class.java) {
            grants.call { grants.invalidate("first") }
        })
    }
}
