package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import java.io.IOException
import java.nio.file.AccessDeniedException
import java.nio.file.DirectoryNotEmptyException
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Real filesystem faults. A privileged runner that bypasses the requested permissions must fail the precondition. */
class PhoneSkillArchivePruneTest {
    @get:Rule val folder = TemporaryFolder()
    private var now = 1000L
    private val root get() = File(folder.root, "rootfs")
    private val native get() = File(folder.root, "native")
    private val name = "phone-archive-prune"
    private val live get() = File(root, "root/.dsh/skills/$name")
    private val archive get() = File(root, "root/.dsh/skills/.archive/$name")
    private val record get() = File(native, "records/$name.json")
    private val pending get() = File(native, "records/$name.pending")
    private val document = PhoneSkillDocument(name, "Search", "Find an item", "When searching",
        listOf("example.app"), PhoneSkillDocument.englishHeadings.mapValues { "Search and inspect the result." }, true)

    private fun store(): PhoneSkillStore {
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, native, { it }, { it }) { now }
    }

    private fun script(parameter: String) = linkedMapOf<String, Any?>(
        "version" to 1L, "revision" to 1L,
        "steps" to listOf(mapOf("do" to "type", "on" to mapOf("view_id" to "example:id/search", "role" to "input"),
            "text" to mapOf("parameter" to parameter))),
        "parameters" to listOf(mapOf("name" to parameter, "label" to "Search")),
        "apps" to listOf(mapOf("package" to "example.app")),
    )

    private fun fiveVersions(): PhoneSkillSaved {
        val s = store()
        var saved = s.accept(s.putDraft(document, PhoneSkillOrigin("archive-test", 1), script = script("query0")).id)
        for (index in 1..5) {
            now++
            saved = s.renameScriptParameter(name, "query${index - 1}", "query$index")
        }
        assertFivePairs(saved)
        return saved
    }

    private fun archiveBytes(saved: PhoneSkillSaved): Map<String, ByteArray> = saved.history.flatMap {
        listOf("$it.md", "$it.script.json")
    }.associateWith { File(archive, it).readBytes() }

    private fun assertRetained(bytes: Map<String, ByteArray>) {
        for ((file, expected) in bytes) {
            val path = File(archive, file)
            assertTrue("The retained archive must still exist: $file", path.isFile)
            assertArrayEquals(file, expected, path.readBytes())
        }
    }

    private fun assertFivePairs(saved: PhoneSkillSaved) {
        assertEquals(5, saved.history.size)
        val expected = saved.history.flatMap { listOf("$it.md", "$it.script.json") }.toSet()
        assertEquals(expected, checkNotNull(archive.list()).toSet())
        for (file in expected) assertTrue(file, File(archive, file).isFile)
        val versions = nativeRecord()["versions"] as List<*>
        assertEquals(saved.history, versions.map { (it as Map<*, *>)["at"] })
        for (value in versions) {
            val version = value as Map<*, *>
            val at = version["at"]
            assertArrayEquals((version["body"] as String).toByteArray(Charsets.UTF_8), File(archive, "$at.md").readBytes())
            assertArrayEquals(Json.write(version["script"]).toByteArray(Charsets.UTF_8),
                File(archive, "$at.script.json").readBytes())
        }
    }

    private fun nativeRecord() = Json.parseStrict(record.readText(), maxDepth = 19) as Map<*, *>

    private fun ioFailure(block: () -> Unit): IOException {
        val failure = try { block(); null } catch (error: IOException) { error }
        assertNotNull("The real filesystem operation must fail", failure)
        return checkNotNull(failure)
    }

    private fun withPermissions(dir: File, permissions: String, block: () -> Unit) {
        val path = dir.toPath()
        assertTrue("These fault tests require POSIX permissions", Files.getFileStore(path).supportsFileAttributeView("posix"))
        val before = Files.getPosixFilePermissions(path)
        try {
            Files.setPosixFilePermissions(path, PosixFilePermissions.fromString(permissions))
            block()
        } finally {
            Files.setPosixFilePermissions(path, before)
        }
    }

    private fun withLiveWritesDenied(block: () -> Unit) = withPermissions(live, "r-x------") {
        val probe = ioFailure {
            Files.createTempFile(live.toPath(), "permission-probe-", ".tmp").also { Files.delete(it) }
        }
        assertTrue("The runner must actually deny creating a file in the live directory", probe is AccessDeniedException)
        block()
    }

    @Test fun aRejectedPendingPublicationRetainsAllFiveOldArchivePairs() {
        val before = fiveVersions()
        val oldRecord = record.readBytes()
        val oldPairs = archiveBytes(before)
        val oldScript = File(live, "script.json").readBytes()
        now++
        withLiveWritesDenied {
            val failure = ioFailure { store().renameScriptParameter(name, "query5", "query6") }
            assertTrue(failure is AccessDeniedException)
            assertTrue((failure as AccessDeniedException).file?.startsWith(live.path) == true)
            assertTrue(pending.isFile)
            assertArrayEquals(oldRecord, record.readBytes())
            assertArrayEquals(oldScript, File(live, "script.json").readBytes())
            // A new non-authoritative pair may already exist; the five committed pairs must survive.
            assertRetained(oldPairs)
        }
        val foreign = "Externally edited after the failed publication"
        File(live, "SKILL.md").writeText(foreign)
        val recovered = store().get(name)
        assertEquals(before, recovered)
        assertFalse(pending.exists())
        assertArrayEquals(oldRecord, record.readBytes())
        assertRetained(oldPairs)
        assertEquals(foreign, File(live, "SKILL.md").readText())
        assertEquals(before, store().get(name))
        assertRetained(oldPairs)
    }

    @Test fun aPendingPublicationCompletesAndPrunesAfterLivePermissionsRecover() {
        val before = fiveVersions()
        val oldRecord = record.readBytes()
        val oldPairs = archiveBytes(before)
        now++
        withLiveWritesDenied {
            assertTrue(ioFailure { store().renameScriptParameter(name, "query5", "query6") } is AccessDeniedException)
            assertTrue(pending.isFile)
            assertArrayEquals(oldRecord, record.readBytes())
            assertRetained(oldPairs)
        }
        val recovered = store().get(name)
        assertEquals(script("query6"), recovered.script)
        assertEquals(before.body, recovered.body)
        assertEquals(before.status, recovered.status)
        assertFalse(pending.exists())
        assertFivePairs(recovered)
        assertFalse(File(archive, "${before.history.last()}.md").exists())
        assertFalse(File(archive, "${before.history.last()}.script.json").exists())
        assertEquals(Json.write(recovered.script), File(live, "script.json").readText())
        assertEquals(recovered, store().get(name))
        assertFivePairs(recovered)
    }

    @Test fun aSuccessfulPublicationPrunesOnlyAfterKeepingTheNewFivePairs() {
        val before = fiveVersions()
        now++
        val saved = store().renameScriptParameter(name, "query5", "query6")
        assertEquals(script("query6"), saved.script)
        assertFalse(pending.exists())
        assertFivePairs(saved)
        assertFalse(File(archive, "${before.history.last()}.md").exists())
        assertFalse(File(archive, "${before.history.last()}.script.json").exists())
        assertEquals(saved, store().get(name))
    }

    @Test fun aCommittedPublicationSurvivesPruneFailureAndConvergesOnTheNextWrite() {
        val before = fiveVersions()
        val oldRecord = record.readBytes()
        val oldest = File(archive, "${before.history.last()}.md")
        val preserved = File(folder.root, "preserved-archive.md")
        Files.move(oldest.toPath(), preserved.toPath())
        assertTrue(oldest.mkdir())
        File(oldest, "keep").writeText("Independent archive-directory content")
        assertTrue(ioFailure { Files.delete(oldest.toPath()) } is DirectoryNotEmptyException)
        now++
        val published = store().renameScriptParameter(name, "query5", "query6")
        assertEquals(script("query6"), published.script)
        assertFalse(before.history.last() in published.history)
        assertFalse(pending.exists())
        assertFalse(oldRecord.contentEquals(record.readBytes()))
        assertEquals(script("query6"), nativeRecord()["script"])
        assertEquals(Json.write(script("query6")), File(live, "script.json").readText())
        val committedRecord = record.readBytes()
        val foreign = "Externally edited after the committed publication"
        File(live, "SKILL.md").writeText(foreign)
        val committed = store().get(name)
        assertEquals(published, committed)
        assertEquals(script("query6"), committed.script)
        assertEquals(before.body, committed.body)
        assertEquals(before.status, committed.status)
        assertEquals(5, committed.history.size)
        assertArrayEquals(committedRecord, record.readBytes())
        assertEquals(foreign, File(live, "SKILL.md").readText())
        assertEquals("Independent archive-directory content", File(oldest, "keep").readText())
        assertEquals(committed, store().get(name))

        val moved = File(folder.root, "preserved-archive-directory")
        Files.move(oldest.toPath(), moved.toPath())
        File(live, "SKILL.md").writeText(committed.body)
        now++
        val next = store().renameScriptParameter(name, "query6", "query7")
        assertEquals(script("query7"), next.script)
        assertFivePairs(next)
        assertFalse(pending.exists())
        assertEquals("Independent archive-directory content", File(moved, "keep").readText())
        assertTrue(preserved.isFile)
    }

    @Test fun aRestoreReportsItsCommittedVersionWhenPruningItsArchiveFails() {
        val before = fiveVersions()
        val oldRecord = record.readBytes()
        val targetAt = before.history.first()
        val target = File(archive, "$targetAt.md")
        val preserved = File(folder.root, "preserved-restore-target.md")
        val targetScript = File(archive, "$targetAt.script.json").readText()
        Files.move(target.toPath(), preserved.toPath())
        assertTrue(target.mkdir())
        File(target, "keep").writeText("Independent restore-target content")
        assertTrue(ioFailure { Files.delete(target.toPath()) } is DirectoryNotEmptyException)
        // The new archive must not reuse the consumed version's obstructed timestamp.
        now = before.history.maxOrNull()!! + 1
        val restored = store().restore(name)
        assertEquals(script("query4"), restored.script)
        assertEquals(before.body, restored.body)
        assertEquals(before.status, restored.status)
        assertEquals(5, restored.history.size)
        assertEquals(now, restored.history.first())
        assertFalse(targetAt in restored.history)
        assertFalse(pending.exists())
        assertFalse(oldRecord.contentEquals(record.readBytes()))
        assertEquals(restored.script, nativeRecord()["script"])
        assertEquals(restored.body, File(live, "SKILL.md").readText())
        assertEquals(targetScript, File(live, "script.json").readText())
        val committedRecord = record.readBytes()
        assertEquals(restored, store().get(name))
        assertArrayEquals(committedRecord, record.readBytes())
        assertFalse(pending.exists())
        assertEquals(targetScript, File(live, "script.json").readText())
        assertEquals("Independent restore-target content", File(target, "keep").readText())
        assertTrue(preserved.isFile)
    }

    @Test fun statusChangesDoNotDependOnArchiveDirectoryPermissions() {
        val before = fiveVersions()
        val oldPairs = archiveBytes(before)
        withPermissions(archive, "---------") {
            val probe = ioFailure { Files.newDirectoryStream(archive.toPath()).use { it.iterator().hasNext() } }
            assertTrue("The runner must actually deny reading the archive directory", probe is AccessDeniedException)
            val scored = store().record(name, "miss").skill
            assertEquals(before.status.record("miss"), scored.status)
            val suspended = store().setEnabled(name, false)
            assertEquals("suspended", suspended.status.state)
            assertEquals(before.history, suspended.history)
            assertEquals(before.script, suspended.script)
            assertFalse(pending.exists())
            assertEquals(suspended, store().get(name))
        }
        assertRetained(oldPairs)
        assertFivePairs(store().get(name))
    }
}
