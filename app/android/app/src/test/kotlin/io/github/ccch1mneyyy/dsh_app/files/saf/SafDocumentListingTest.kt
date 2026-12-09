package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.File
import java.nio.file.FileSystems
import java.nio.file.Files
import java.nio.file.Paths
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Real NIO metadata and fixed grants; Android Binder and URI grants are not instantiated. */
class SafDocumentListingTest {
    @get:Rule val temp = TemporaryFolder()
    private val root by lazy { File(temp.root, "runtime/rootfs").apply { File(this, "root/workspace").mkdirs() } }
    private val state = SafShareState(workspace = true)
    private val documents by lazy { SafDocuments(SafPathResolver(root), state, { true }) }
    private fun id(path: String = "") = "workspace:/$path"
    private fun file(path: String) = File(root, "root/workspace/$path").apply {
        parentFile.mkdirs()
        writeText("value")
    }
    private fun link(path: String, target: String) = File(root, "root/workspace/$path").apply {
        parentFile.mkdirs()
        Files.createSymbolicLink(toPath(), Paths.get(target))
    }

    @Before fun requireUnixAttributes() {
        assumeTrue("NioSafPosix metadata requires unix file attributes",
            "unix" in FileSystems.getDefault().supportedFileAttributeViews())
    }

    @Test fun aThousandOrdinaryRowsCheckEachLeafReadAndWriteOnlyOnce() {
        val count = 1_000
        val names = (0 until count).map { "item-${it.toString().padStart(4, '0')}.txt" }
        for (name in names) file("items/$name")
        val calls = mutableMapOf<Pair<String, Int>, Int>()
        val access = SafDocumentAccess({ document, flags ->
            val key = document.toString() to flags
            calls[key] = (calls[key] ?: 0) + 1
            true
        }, { _, _, _ -> false })
        val rows = documents.children(id("items"), access)
        assertEquals(names.toSet(), rows.map { it.name }.toSet())
        assertEquals(count, rows.size)
        assertTrue(rows.all { row ->
            row.id == id("items/${row.name}") && row.size == 5L && !row.directory &&
                row.readable && row.writable && row.canDelete && row.canRename && row.canMove &&
                row.canCopy && !row.canCreate
        })
        val reads = rows.sumOf { calls[it.id to SafDocumentAccess.READ] ?: 0 }
        val writes = rows.sumOf { calls[it.id to SafDocumentAccess.WRITE] ?: 0 }
        val budget = "rows=$count leaf READ=$reads WRITE=$writes; parent admission is counted separately"
        assertEquals(budget, count, reads)
        assertEquals(budget, count, writes)
        for (row in rows) {
            assertEquals(row.id, 1, calls[row.id to SafDocumentAccess.READ])
            assertEquals(row.id, 1, calls[row.id to SafDocumentAccess.WRITE])
        }
    }

    @Test fun readAndWriteResultsRemainSeparateForEachRow() {
        for (name in listOf("readonly", "writeonly", "both")) file("items/$name")
        val grants = mapOf(id("items") to 1, id("items/readonly") to 1,
            id("items/writeonly") to 2, id("items/both") to 3)
        val access = SafDocumentAccess({ document, flags ->
            (grants[document.toString()] ?: 0) and flags == flags
        }, { _, _, _ -> false })
        val rows = documents.children(id("items"), access).associateBy { it.name }
        val readable = rows.getValue("readonly")
        assertTrue(readable.readable)
        assertTrue(readable.canCopy)
        assertFalse(readable.writable)
        assertFalse(readable.canDelete)
        assertFalse(readable.canRename)
        assertFalse(readable.canMove)
        val writeOnly = rows.getValue("writeonly")
        assertFalse(writeOnly.readable)
        assertFalse(writeOnly.writable)
        assertFalse(writeOnly.canCopy)
        assertTrue(writeOnly.canDelete)
        assertTrue(writeOnly.canRename)
        assertTrue(writeOnly.canMove)
        val both = rows.getValue("both")
        assertTrue(both.readable && both.writable && both.canCopy && both.canDelete)
        assertTrue(rows.values.none { it.directory || it.canCreate })
    }

    @Test fun aliasPermissionsNeverStandInForTheDifferentTargetId() {
        file("objects/shared")
        link("views/alias", "../objects/shared")
        for (targetFlags in listOf(0, SafDocumentAccess.READ)) {
            val calls = mutableListOf<Pair<String, Int>>()
            val access = SafDocumentAccess({ document, flags ->
                val raw = document.toString()
                calls += raw to flags
                val granted = when (raw) {
                    id("views") -> SafDocumentAccess.READ
                    id("views/alias") -> SafDocumentAccess.READ or SafDocumentAccess.WRITE
                    id("objects/shared") -> targetFlags
                    else -> 0
                }
                granted and flags == flags
            }, { _, _, _ -> false })
            val row = documents.children(id("views"), access).single()
            assertEquals(id("views/alias"), row.id)
            assertEquals(targetFlags == SafDocumentAccess.READ, row.readable)
            assertEquals(row.readable, row.canCopy)
            assertFalse(row.writable)
            assertTrue(row.canDelete && row.canRename && row.canMove)
            assertTrue(calls.contains(id("views/alias") to SafDocumentAccess.READ))
            assertTrue(calls.contains(id("objects/shared") to SafDocumentAccess.READ))
            if (row.readable) assertTrue(calls.contains(id("objects/shared") to SafDocumentAccess.WRITE))
        }
    }

    @Test fun aliasesInDifferentRowsCheckTheirSharedTargetIndependently() {
        file("objects/shared")
        link("views/first", "../objects/shared")
        link("views/second", "../objects/shared")
        val calls = mutableMapOf<Pair<String, Int>, Int>()
        val access = SafDocumentAccess({ document, flags ->
            val key = document.toString() to flags
            calls[key] = (calls[key] ?: 0) + 1
            true
        }, { _, _, _ -> false })
        val rows = documents.children(id("views"), access)
        assertEquals(setOf("first", "second"), rows.map { it.name }.toSet())
        assertTrue(rows.all { it.readable && it.writable })
        assertEquals(2, calls[id("objects/shared") to SafDocumentAccess.READ])
        assertEquals(2, calls[id("objects/shared") to SafDocumentAccess.WRITE])
    }

    @Test fun directoryAliasesKeepCanonicalEntriesWriteProtected() {
        file("objects/physical/ordinary")
        file("payload/shared")
        link("objects/physical/linked", "../../payload/shared")
        link("views/mount", "../objects/physical")
        val calls = mutableListOf<Pair<String, Int>>()
        val grants = mapOf(
            id("views/mount") to SafDocumentAccess.READ,
            id("objects/physical") to SafDocumentAccess.READ,
            id("views/mount/ordinary") to 3,
            id("views/mount/linked") to 3,
            id("objects/physical/ordinary") to SafDocumentAccess.READ,
            id("objects/physical/linked") to SafDocumentAccess.READ,
            id("payload/shared") to 3,
        )
        val access = SafDocumentAccess({ document, flags ->
            calls += document.toString() to flags
            (grants[document.toString()] ?: 0) and flags == flags
        }, { _, _, _ -> false })
        val rows = documents.children(id("views/mount"), access)
        assertEquals(setOf("ordinary", "linked"), rows.map { it.name }.toSet())
        for (row in rows) {
            assertEquals(id("views/mount/${row.name}"), row.id)
            assertTrue(row.readable && row.canCopy)
            assertFalse(row.writable)
            assertFalse(row.canDelete)
            assertFalse(row.canRename)
            assertFalse(row.canMove)
            assertTrue(calls.contains(id("objects/physical/${row.name}") to SafDocumentAccess.WRITE))
        }
        assertTrue(calls.contains(id("payload/shared") to SafDocumentAccess.READ))
    }

    @Test fun revocationBetweenQueriesChangesCapabilitiesAndBlocksTheNextOpen() {
        file("item")
        var writeAllowed = true
        val access = SafDocumentAccess({ _, flags ->
            flags and SafDocumentAccess.WRITE == 0 || writeAllowed
        }, { _, _, _ -> false })
        val first = documents.query(id("item"), access)
        assertTrue(first.readable && first.writable && first.canDelete)
        writeAllowed = false
        val second = documents.query(id("item"), access)
        assertTrue(second.readable && second.canCopy)
        assertFalse(second.writable)
        assertFalse(second.canDelete)
        assertFalse(second.canRename)
        assertFalse(second.canMove)
        var opens = 0
        assertThrows(SecurityException::class.java) {
            documents.open(id("item"), "w", access) { _, _, _ ->
                opens++
                throw AssertionError("A revoked write must not reach the file backend")
            }
        }
        assertEquals(0, opens)
        assertEquals("value", File(root, "root/workspace/item").readText())
    }
}
