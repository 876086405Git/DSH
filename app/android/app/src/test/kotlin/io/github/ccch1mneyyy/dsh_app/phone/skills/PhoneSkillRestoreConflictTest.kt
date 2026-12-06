package io.github.ccch1mneyyy.dsh_app.phone.skills

import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillRestoreConflictTest {
    @get:Rule val tmp = TemporaryFolder()
    private var now = 1000L
    private val root get() = File(tmp.root, "rootfs")
    private val home get() = File(root, "root/.dsh")
    private val document = PhoneSkillDocument("phone-notes", "Notes", "Read notes", "When reading notes",
        listOf("example.notes"), PhoneSkillDocument.englishHeadings.mapValues { "Check the app." }, true)
    private val guest get() = File(home, "skills/${document.name}/SKILL.md")

    private fun store(): PhoneSkillStore {
        home.mkdirs()
        return PhoneSkillStore(root, File(tmp.root, "native"), { it }, { it }) { now++ }
    }

    private fun withHistory(store: PhoneSkillStore): PhoneSkillSaved {
        store.accept(store.putDraft(document, PhoneSkillOrigin("test-session", 7)).id)
        return store.save(document.name, display = "Updated notes")
    }

    @Test fun restoringAnOlderVersionKeepsAnIndependentlyEditedDocument() {
        val store = store()
        val current = withHistory(store)
        val edited = current.body + "\nA change made directly in the skill file.\n"
        guest.writeText(edited)

        try {
            store.restore(document.name)
            fail("Expected a conflict with the independently edited file")
        } catch (failure: PhoneSkillProblem) {
            assertEquals("changed", failure.code)
        }

        assertEquals(edited, guest.readText())
        val unchanged = store().get(document.name)
        assertEquals(current.body, unchanged.body)
        assertEquals(current.history, unchanged.history)
    }

    @Test fun restoringAMissingMirrorStillRecoversTheEarlierVersion() {
        val store = store()
        withHistory(store)
        assertTrue(guest.delete())

        val restored = store.restore(document.name)

        assertEquals(document.display, restored.document.display)
        assertEquals(restored.body, guest.readText())
    }

    @Test fun restoringADeletedSkillDoesNotAdoptANewFileAtItsOldPath() {
        val store = store()
        withHistory(store)
        store.delete(document.name)
        guest.parentFile.mkdirs()
        guest.writeText("A different skill at the same path.")

        try {
            store.restore(document.name)
            fail("Expected a conflict with the newly occupied path")
        } catch (failure: PhoneSkillProblem) {
            assertEquals("changed", failure.code)
        }

        assertEquals("A different skill at the same path.", guest.readText())
        assertTrue(store().list().archived.contains(document.name))
    }
}
