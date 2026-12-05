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
        try { action(); fail("Expected I/O failure") } catch (_: IOException) { }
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
        assertEquals("trial", store().get(document.name).status.state)
        ioFailure { store().record(document.name, "miss") }
        val suspended = store().get(document.name)
        assertEquals(3L, suspended.status.uses)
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

    @Test fun restoreMirrorFailuresDoNotChangeTheVersionChosenByARetry() {
        val original = install()
        val updated = store().save(document.name, display = "Updated")
        val record = File(native, "records/${document.name}.json")
        val confirmed = record.readText()
        val unowned = collide()
        repeat(2) {
            ioFailure { store().restore(document.name) }
            assertEquals(updated, store().get(document.name))
            assertEquals(updated.body, guest("SKILL.md").readText())
            assertEquals(confirmed, record.readText())
            assertEquals("unowned fixture bytes", unowned.readText())
        }
        val preserved = File(tmp.root, "preserved-restore-mirror")
        Files.move(unowned.parentFile.toPath(), preserved.toPath())
        val restored = store().restore(document.name)
        assertEquals(original.document, restored.document)
        assertEquals(1, restored.history.size)
        repeat(2) { assertEquals(restored, store().get(document.name)) }
        assertEquals("unowned fixture bytes", File(preserved, "keep.txt").readText())
    }

    @Test fun archivedRestoreCanLeaveTheMirrorAbsentUntilTheNextStatusChange() {
        val script = mapOf("version" to 1L, "revision" to 1L,
            "steps" to listOf(mapOf("do" to "read")), "parameters" to emptyList<Any>(), "apps" to emptyList<Any>())
        store().let { it.accept(it.putDraft(document, from, script = script).id) }
        val suspended = store().setEnabled(document.name, false)
        store().delete(document.name)
        assertFalse(guest("").exists())
        val restored = store().restore(document.name)
        assertEquals(document, restored.document)
        assertEquals(script, restored.script)
        assertEquals(suspended.status, restored.status)
        assertEquals(restored.body, guest("SKILL.md").readText())
        assertEquals(Json.write(script), guest("script.json").readText())
        assertFalse(guest(".state.json").exists())
        assertEquals(restored, store().list().skills.single())
        val enabled = store().setEnabled(document.name, true)
        assertEquals("trial", enabled.status.state)
        val projected = Json.parseStrict(guest(".state.json").readText()) as Map<*, *>
        assertEquals("trial", projected["state"])
    }

    @Test fun interruptedRestoreRecoversItsPublicationWithoutRewritingTheMirror() {
        val original = install()
        val updated = store().save(document.name, display = "Updated")
        val version = File(root, "root/.dsh/skills/.archive/${document.name}/${updated.history.single() + 1}.md")
        assertFalse(version.exists())
        Files.createDirectory(version.toPath())
        File(version, "keep.txt").writeText("archive obstacle bytes")
        ioFailure { store().restore(document.name) }
        assertTrue(pending().isFile)
        assertEquals(updated.body, guest("SKILL.md").readText())
        val unowned = collide()
        val preserved = File(tmp.root, "preserved-archive-obstacle")
        Files.move(version.toPath(), preserved.toPath())
        val restored = store().list().skills.single()
        assertEquals(original.document, restored.document)
        assertEquals(1, restored.history.size)
        repeat(2) {
            assertEquals(restored, store().get(document.name))
            assertEquals(restored, store().list().skills.single())
        }
        assertFalse(pending().exists())
        assertEquals(restored.body, guest("SKILL.md").readText())
        assertEquals("unowned fixture bytes", unowned.readText())
        assertEquals("archive obstacle bytes", File(preserved, "keep.txt").readText())
    }

    @Test fun retryCanEditOnlyTheVersionConfirmedBeforeTheMirrorFailed() {
        val original = install()
        val draft = store().putDraft(document.copy(display = "Updated"), from, original.targetSnapshot())
        val service = PhoneSkillService(PhoneSkillRuns(PhoneTaskTrace()), { true }, {}, { true }, { "" }, {})
        val mirror = collide()
        val request = mapOf("draftId" to draft.id, "edited" to draft.document.sections)
        val error = service.ui("skills.accept", request, store())
        assertEquals("io", error["error"])
        val receipt = error["acceptedFingerprint"] as String
        val changed = draft.document.sections + ("entry" to "Read the second chapter.")
        val retry = mapOf("draftId" to draft.id, "edited" to changed, "acceptedFingerprint" to receipt)
        val secondError = service.ui("skills.accept", retry, store())
        assertEquals("io", secondError["error"])
        val current = secondError["acceptedFingerprint"] as String
        assertNotEquals(receipt, current)

        mirror.delete()
        mirror.parentFile.delete()
        assertEquals(changed, store().get(document.name).document.sections)
        val final = changed + ("entry" to "Read the third chapter.")
        try {
            service.ui("skills.accept", retry + ("edited" to final), store())
            fail("An earlier receipt cannot change a later version")
        } catch (error: PhoneSkillProblem) { assertEquals("changed", error.code) }
        val last = retry + mapOf("edited" to final, "acceptedFingerprint" to current)
        assertEquals(final, service.ui("skills.accept", last, store())["sections"])
        val count = store().get(document.name).history.size
        assertEquals(final, service.ui("skills.accept", last, store())["sections"])
        assertEquals(count, store().get(document.name).history.size)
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

    @Test fun deletedNameCanBeReusedDirectlyAfterTheMirrorObstacleIsMoved() {
        install()
        val unowned = collide()
        ioFailure { store().delete(document.name) }
        val preserved = File(tmp.root, "preserved-mirror")
        Files.move(unowned.parentFile.toPath(), preserved.toPath())
        val listing = store().list()
        assertTrue(listing.skills.isEmpty())
        assertEquals(listOf(document.name), listing.archived)
        val draft = store().putDraft(document.copy(display = "Reused name"), from)
        store().accept(draft.id)
        assertEquals("Reused name", store().get(document.name).document.display)
        assertEquals("unowned fixture bytes", File(preserved, "keep.txt").readText())
    }

    @Test fun pendingDeletionCanBeReusedAfterItsArchiveObstacleIsRemoved() {
        install()
        store().record(document.name, "ok", needsRelearn = true)
        store().setEnabled(document.name, false)
        val archive = File(root, "root/.dsh/skills/.archive")
        val outside = tmp.newFolder("outside")
        Files.createSymbolicLink(archive.toPath(), outside.toPath())
        assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) {
            store().delete(document.name)
        }.code)
        assertTrue(pending().isFile)
        Files.delete(archive.toPath())
        val listing = store().list()
        assertTrue(listing.skills.isEmpty())
        assertEquals(listOf(document.name), listing.archived)
        assertTrue(outside.list()!!.isEmpty())
        val draft = store().putDraft(document.copy(display = "Reused after recovery"), from)
        store().accept(draft.id)
        assertEquals("Reused after recovery", store().get(document.name).document.display)
    }

    @Test fun archivedNamesStayOccupiedWhileUnknownFilesRemain() {
        install()
        val unowned = collide()
        ioFailure { store().delete(document.name) }
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) {
            store().putDraft(document, from)
        }.code)
        assertEquals("unowned fixture bytes", unowned.readText())
        Files.move(unowned.parentFile.toPath(), File(tmp.root, "preserved-mirror").toPath())
        val mirror = guest(".state.json").apply { writeText("external state bytes") }
        for (file in listOf("notes.txt", "SKILL.md")) {
            val external = guest(file).apply { writeText("external $file bytes") }
            assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) {
                store().putDraft(document, from)
            }.code)
            assertEquals("external $file bytes", external.readText())
            assertEquals("external state bytes", mirror.readText())
            Files.delete(external.toPath())
        }
    }

    @Test fun archivedMirrorDirectoriesAndLinksAreNotReclaimed() {
        install()
        store().delete(document.name)
        assertTrue(guest("").mkdirs())
        val mirror = guest(".state.json")
        assertTrue(mirror.mkdir())
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) {
            store().putDraft(document, from)
        }.code)
        assertTrue(mirror.isDirectory)
        Files.delete(mirror.toPath())
        val outside = tmp.newFile("external-state").apply { writeText("external target bytes") }
        Files.createSymbolicLink(mirror.toPath(), outside.toPath())
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) {
            store().putDraft(document, from)
        }.code)
        assertTrue(Files.isSymbolicLink(mirror.toPath()))
        assertEquals("external target bytes", outside.readText())
    }

    @Test fun aRecreatedUnknownLoneMirrorIsPreservedWithoutAcceptingADraft() {
        install()
        store().delete(document.name)
        assertFalse(guest("").exists())
        assertTrue(guest("").mkdirs())
        val external = "{\"state\":\"external\",\"uses\":41}"
        val mirror = guest(".state.json").apply { writeText(external) }
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) {
            store().putDraft(document, from)
        }.code)
        assertEquals(external, mirror.readText())
        assertTrue(store().list().drafts.isEmpty())
    }

    @Test fun aLoneMirrorWithOlderDifferentBytesIsPreserved() {
        install()
        val current = Json.parseStrict(guest(".state.json").readText()) as Map<*, *>
        val legacy = Json.write(current.filterKeys { it != "needsRelearn" })
        assertNotEquals(guest(".state.json").readText(), legacy)
        store().delete(document.name)
        assertTrue(guest("").mkdirs())
        val mirror = guest(".state.json").apply { writeText(legacy) }
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) {
            store().putDraft(document, from)
        }.code)
        assertEquals(legacy, mirror.readText())
        assertTrue(store().list().drafts.isEmpty())
    }

    @Test fun unmanagedEmptyDirectoriesAndDirectoryLinksAreNotReclaimed() {
        store()
        val dir = guest("")
        assertTrue(dir.mkdirs())
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) {
            store().putDraft(document, from)
        }.code)
        assertTrue(dir.isDirectory)
        val unownedMirror = guest(".state.json").apply { writeText("unmanaged state bytes") }
        assertEquals("changed", assertThrows(PhoneSkillProblem::class.java) {
            store().putDraft(document, from)
        }.code)
        assertEquals("unmanaged state bytes", unownedMirror.readText())
        Files.delete(unownedMirror.toPath())
        Files.delete(dir.toPath())
        install()
        store().delete(document.name)
        val outside = tmp.newFolder("outside")
        Files.createSymbolicLink(dir.toPath(), outside.toPath())
        assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) {
            store().putDraft(document, from)
        }.code)
        assertTrue(Files.isSymbolicLink(dir.toPath()))
        assertTrue(outside.isDirectory)
        assertTrue(outside.list()!!.isEmpty())
    }

    @Test fun anOlderPendingStatusRecoversWithoutWritingTheDerivedMirror() {
        val original = install()
        val suspended = original.status.enable(false)
        val current = Json.parseStrict(File(native, "records/${document.name}.json").readText()) as Map<*, *>
        pending().writeText(Json.write(current + mapOf("body" to document.render(suspended.state, original.source, from),
            "status" to suspended.toMap(), "previous" to original.fingerprint, "statusOnly" to true)))
        val unowned = collide()
        assertEquals("suspended", store().list().skills.single().status.state)
        assertFalse(pending().exists())
        assertEquals("suspended", store().list().skills.single().status.state)
        assertEquals("manual", store().get(document.name).status.suspensionReason)
        assertEquals("unowned fixture bytes", unowned.readText())
    }
}
