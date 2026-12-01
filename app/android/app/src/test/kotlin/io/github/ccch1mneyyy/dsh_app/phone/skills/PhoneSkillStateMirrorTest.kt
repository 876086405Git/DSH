package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import java.io.IOException
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillStateMirrorTest {
    @get:Rule val tmp = TemporaryFolder()
    private val root get() = File(tmp.root, "rootfs")
    private val native get() = File(tmp.root, "native")
    private val from = PhoneSkillOrigin("fixture", 7)
    private val document = PhoneSkillDocument("phone-first", "First", "Find notes", "When reading notes",
        listOf("example.notes"), PhoneSkillDocument.englishHeadings.mapValues { "Check the result." }, true)

    private fun store(): PhoneSkillStore {
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, native, { it }, { it }) { 1000L }
    }
    private fun install(d: PhoneSkillDocument = document): PhoneSkillSaved = store().let {
        it.accept(it.putDraft(d, from).id)
    }
    private fun guest(file: String) = File(root, "root/.dsh/skills/${document.name}/$file")
    private fun pending() = File(native, "records/${document.name}.pending")
    private fun collide(): File {
        val mirror = guest(".state.json")
        Files.delete(mirror.toPath())
        Files.createDirectory(mirror.toPath())
        return File(mirror, "keep.txt").apply { writeText("unowned fixture bytes") }
    }
    private fun ioFailure(action: () -> Unit) {
        try { action(); fail("Expected mirror I/O failure") } catch (_: IOException) { }
    }

    @Test fun derivedMirrorFailureDoesNotKeepAuthoritativeSuspensionAndOtherSkillsUnreadable() {
        install()
        install(document.copy(name = "phone-second", display = "Second"))
        val unowned = collide()
        guest("SKILL.md").writeText("external document bytes")
        ioFailure { store().setEnabled(document.name, false) }
        val listing = store().list()
        assertEquals(2, listing.skills.size)
        val suspended = listing.skills.single { it.document.name == document.name }
        assertEquals("suspended", suspended.status.state)
        assertEquals("manual", suspended.status.suspensionReason)
        assertFalse(pending().exists())
        assertEquals("external document bytes", guest("SKILL.md").readText())
        assertEquals("unowned fixture bytes", unowned.readText())
    }

    @Test fun reportedOutcomeProjectionFailureDoesNotRepeatAccounting() {
        install()
        collide()
        ioFailure { store().record(document.name, "miss") }
        repeat(3) {
            val current = store().get(document.name)
            assertEquals(1L, current.status.uses)
            assertEquals(listOf("miss"), current.status.recent)
            assertEquals(current, store().list().skills.single())
        }
        ioFailure { store().record(document.name, "miss") }
        val suspended = store().get(document.name)
        assertEquals(2L, suspended.status.uses)
        assertEquals("suspended", suspended.status.state)
        assertEquals("misses", suspended.status.suspensionReason)
        assertFalse(pending().exists())
    }

    @Test fun reportedSaveProjectionFailureCommitsExactlyOneVersion() {
        install()
        collide()
        ioFailure { store().save(document.name, display = "Updated") }
        repeat(3) {
            val current = store().get(document.name)
            assertEquals("Updated", current.document.display)
            assertEquals(1, current.history.size)
            assertEquals(current.body, guest("SKILL.md").readText())
            assertEquals(current, store().list().skills.single())
        }
        assertFalse(pending().exists())
    }

    @Test fun confirmedAcceptReceiptRetiresTheDraftAfterItsMirrorError() {
        val original = install()
        val draft = store().putDraft(document.copy(display = "Accepted update"), from, original.targetSnapshot())
        collide()
        ioFailure { store().accept(draft.id) }
        val listing = store().list()
        val accepted = listing.skills.single()
        assertEquals("Accepted update", accepted.document.display)
        assertEquals(1, accepted.history.size)
        assertTrue(listing.drafts.isEmpty())
        assertEquals(accepted, store().accept(draft.id))
        assertFalse(pending().exists())
    }

    @Test fun deleteConfirmsTheArchiveWithoutRemovingUnknownMirrorDirectoryContents() {
        install()
        val unowned = collide()
        ioFailure { store().delete(document.name) }
        val listing = store().list()
        assertTrue(listing.skills.isEmpty())
        assertEquals(listOf(document.name), listing.archived)
        assertFalse(guest("SKILL.md").exists())
        assertFalse(pending().exists())
        store().delete(document.name)
        assertEquals("unowned fixture bytes", unowned.readText())
    }

    @Test fun anOlderPendingStatusCommitsBeforeReportingItsRemainingMirrorFailure() {
        val original = install()
        val suspended = original.status.enable(false)
        val current = Json.parseStrict(File(native, "records/${document.name}.json").readText()) as Map<*, *>
        pending().writeText(Json.write(current + mapOf("body" to document.render(suspended.state, original.source, from),
            "status" to suspended.toMap(), "previous" to original.fingerprint, "statusOnly" to true)))
        collide()
        ioFailure { store().list() }
        assertFalse(pending().exists())
        assertEquals("suspended", store().list().skills.single().status.state)
        assertEquals("manual", store().get(document.name).status.suspensionReason)
    }
}
