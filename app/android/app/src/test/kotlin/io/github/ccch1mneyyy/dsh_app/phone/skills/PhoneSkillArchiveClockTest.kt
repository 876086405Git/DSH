package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import java.io.IOException
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillArchiveClockTest {
    @get:Rule val folder = TemporaryFolder()
    private var now = 1000L
    private val root get() = File(folder.root, "rootfs")
    private val native get() = File(folder.root, "native")
    private val name = "phone-archive-clock"
    private val live get() = File(root, "root/.dsh/skills/$name")
    private val archive get() = File(root, "root/.dsh/skills/.archive/$name")
    private val record get() = File(native, "records/$name.json")
    private val pending get() = File(native, "records/$name.pending")
    private val from = PhoneSkillOrigin("archive-clock", 1)
    private val document = PhoneSkillDocument(name, "A", "Find notes", "When searching notes",
        listOf("example.notes"), PhoneSkillDocument.englishHeadings.mapValues { "Search and inspect the result." }, true)

    private fun store(): PhoneSkillStore {
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, native, { it }, { it }) { now }
    }

    private fun script(revision: Long) = linkedMapOf<String, Any?>(
        "version" to 1L, "revision" to revision,
        "steps" to listOf(mapOf("do" to "type", "text" to mapOf("parameter" to "query"),
            "on" to mapOf("view_id" to "example.notes:id/search", "role" to "input"))),
        "parameters" to listOf(mapOf("name" to "query", "label" to "Search")),
        "apps" to listOf(mapOf("package" to "example.notes")),
    )

    private fun accept(display: String, revision: Long, previous: PhoneSkillSaved? = null): PhoneSkillSaved {
        val s = store()
        return s.accept(s.putDraft(document.copy(display = display), from,
            previous?.targetSnapshot(), script = script(revision)).id)
    }

    private fun readRecord(file: File = record) = Json.parseStrict(file.readText(), maxDepth = 19) as Map<*, *>

    private fun assertPair(at: Long, body: String, script: Any?) {
        assertArrayEquals(body.toByteArray(Charsets.UTF_8), File(archive, "$at.md").readBytes())
        assertArrayEquals(Json.write(script).toByteArray(Charsets.UTF_8), File(archive, "$at.script.json").readBytes())
    }

    private fun failedRestorePreservesTheSelectedArchive(restoreTime: Long) {
        val a = accept("A", 1)
        val b = accept("B", 2, a)
        val c = accept("C", 3, b)
        assertEquals(listOf(1001L, 1000L), c.history)
        assertPair(1001L, b.body, b.script)
        assertPair(1000L, a.body, a.script)
        val oldRecord = record.readBytes()
        val selectedVersion = (readRecord()["versions"] as List<*>).first() as Map<*, *>
        assertEquals(1001L, selectedVersion["at"])
        assertEquals(b.body, selectedVersion["body"])
        assertEquals(b.script, selectedVersion["script"])
        val selectedBody = File(archive, "1001.md").readBytes()
        val selectedScript = File(archive, "1001.script.json").readBytes()

        // Fail in preparation of the second archive, before either old or new pruning order.
        val obstacle = File(archive, "1000.md")
        val preserved = File(folder.root, "preserved-oldest.md")
        Files.move(obstacle.toPath(), preserved.toPath())
        assertTrue(obstacle.mkdir())
        File(obstacle, "keep").writeText("Independent archive-directory content")
        now = restoreTime
        assertThrows(IOException::class.java) { store().restore(name) }
        assertTrue(pending.isFile)
        assertArrayEquals(oldRecord, record.readBytes())
        assertEquals(c.body, File(live, "SKILL.md").readText())
        assertEquals(Json.write(c.script), File(live, "script.json").readText())
        val stagedFirst = (readRecord(pending)["versions"] as List<*>).first() as Map<*, *>
        assertEquals(c.body, stagedFirst["body"])
        assertEquals(c.script, stagedFirst["script"])
        assertPair(stagedFirst["at"] as Long, c.body, c.script)
        assertArrayEquals(selectedBody, File(archive, "1001.md").readBytes())
        assertArrayEquals(selectedScript, File(archive, "1001.script.json").readBytes())
        assertEquals("Independent archive-directory content", File(obstacle, "keep").readText())
        assertArrayEquals(a.body.toByteArray(Charsets.UTF_8), preserved.readBytes())

        val foreign = "Externally edited after the interrupted restore"
        File(live, "SKILL.md").writeText(foreign)
        val reloaded = store().get(name)
        assertEquals(c, reloaded)
        assertFalse(pending.exists())
        assertArrayEquals(oldRecord, record.readBytes())
        assertEquals(foreign, File(live, "SKILL.md").readText())
        assertEquals(Json.write(c.script), File(live, "script.json").readText())
        assertArrayEquals(selectedBody, File(archive, "1001.md").readBytes())
        assertArrayEquals(selectedScript, File(archive, "1001.script.json").readBytes())
        assertEquals("Independent archive-directory content", File(obstacle, "keep").readText())
        assertEquals(reloaded, store().get(name))
    }

    @Test fun aStoppedClockCannotOverwriteTheSelectedArchiveBeforeRestoreCommits() {
        failedRestorePreservesTheSelectedArchive(1000L)
    }

    @Test fun aRolledBackClockCannotOverwriteTheSelectedArchiveBeforeRestoreCommits() {
        failedRestorePreservesTheSelectedArchive(500L)
    }

    @Test fun restoringWithFiveVersionsRetainsTheOtherFourAndArchivesTheCurrentPair() {
        var current = accept("Version 1", 1)
        for (revision in 2L..6L) current = accept("Version $revision", revision, current)
        assertEquals(5, current.history.size)
        val oldVersions = (readRecord()["versions"] as List<*>).map { it as Map<*, *> }
        val selected = oldVersions.first()
        val restored = store().restore(name)
        assertEquals(selected["body"], restored.body)
        assertEquals(selected["script"], restored.script)
        assertEquals(current.status, restored.status)
        assertEquals(5, restored.history.size)
        val newest = restored.history.first()
        assertTrue(newest > current.history.maxOrNull()!!)
        assertEquals(listOf(newest) + current.history.drop(1), restored.history)
        val nextVersions = (readRecord()["versions"] as List<*>).map { it as Map<*, *> }
        assertEquals(current.body, nextVersions.first()["body"])
        assertEquals(current.script, nextVersions.first()["script"])
        assertEquals(oldVersions.drop(1), nextVersions.drop(1))
        assertEquals(restored.history, nextVersions.map { it["at"] })
        val expectedFiles = restored.history.flatMap { listOf("$it.md", "$it.script.json") }.toSet()
        assertEquals(expectedFiles, checkNotNull(archive.list()).toSet())
        for (version in nextVersions)
            assertPair(version["at"] as Long, version["body"] as String, version["script"])
        assertEquals(restored.body, readRecord()["body"])
        assertEquals(restored.script, readRecord()["script"])
        assertEquals(restored.body, File(live, "SKILL.md").readText())
        assertEquals(Json.write(restored.script), File(live, "script.json").readText())
        assertFalse(pending.exists())
        val committedRecord = record.readBytes()
        assertEquals(restored, store().get(name))
        assertArrayEquals(committedRecord, record.readBytes())
    }

    private val service = PhoneSkillService(PhoneSkillRuns(PhoneTaskTrace()), { true }, {}, { true }, { "" }, {})
    private fun restoreVersion(at: Any?) = service.ui("skills.restore",
        mapOf("name" to name, "expectedVersion" to at), store())

    @Test fun onlyTheDisplayedActiveArchiveCanBeRestoredAfterClockRollback() {
        val a = accept("A", 1)
        val b = accept("B", 2, a)
        now = 500L
        val c = accept("C", 3, b)
        val selected = c.history.first()
        assertEquals(b.body, restoreVersion(selected.toInt())["body"])
        assertEquals(b.script, store().get(name).script)
        val committed = record.readBytes()
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) { restoreVersion(selected) }.code)
        assertArrayEquals(committed, record.readBytes())
        assertEquals(b.body, File(live, "SKILL.md").readText())

        val undo = store().get(name).history.first()
        assertEquals(c.body, restoreVersion(undo)["body"])
        assertEquals(c.script, store().get(name).script)
        // Legacy name-only requests retain the original explicit undo.
        assertEquals(b.body, service.ui("skills.restore", mapOf("name" to name), store())["body"])
    }

    @Test fun deletingAndRecreatingTheNameCannotRedirectAnOpenActiveArchiveRow() {
        val a = accept("A", 1)
        val b = accept("B", 2, a)
        val selected = b.history.first()
        store().delete(name)
        val deleted = record.readBytes()
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) { restoreVersion(selected) }.code)
        assertArrayEquals(deleted, record.readBytes())
        val restored = store().restore(name)
        assertEquals(selected, restored.history.first())
        assertPair(selected, a.body, a.script)

        store().delete(name)
        now = 500L
        val fresh = accept("Fresh", 4)
        assertTrue(fresh.history.first() > selected)
        val committed = record.readBytes()
        for (bad in listOf(null, selected.toString(), selected.toDouble(), -1L)) {
            assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) { restoreVersion(bad) }.code)
        }
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) { restoreVersion(selected) }.code)
        assertArrayEquals(committed, record.readBytes())
        assertEquals(fresh, store().get(name))
    }

    @Test fun recoveringAnInterruptedRestoreCannotReverseItOnRetry() {
        val a = accept("A", 1)
        val b = accept("B", 2, a)
        val c = accept("C", 3, b)
        val selected = c.history.first()
        // Interrupt archive preparation after the recovery record is written.
        val staging = File(archive, "1002.md")
        assertTrue(staging.mkdir())
        File(staging, "keep").writeText("temporary file-system obstacle")
        assertThrows(IOException::class.java) { restoreVersion(selected) }
        assertTrue(pending.isFile)
        assertEquals(c.body, File(live, "SKILL.md").readText())
        assertTrue(staging.deleteRecursively())

        now = 500L
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) { restoreVersion(selected) }.code)
        val recovered = store().get(name)
        assertEquals(b.body, recovered.body)
        assertEquals(b.script, recovered.script)
        assertEquals(listOf(1002L, 1000L), recovered.history)
        assertFalse(pending.exists())
        assertEquals(b.body, File(live, "SKILL.md").readText())
        assertEquals(Json.write(b.script), File(live, "script.json").readText())
    }
}
