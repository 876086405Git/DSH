package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillScriptStoreTest {
    @get:Rule val tmp = TemporaryFolder()
    private var now = 1000L
    private val root get() = File(tmp.root, "rootfs")
    private val privateDir get() = File(tmp.root, "native")
    private val home get() = File(root, "root/.dsh")
    private val from = PhoneSkillOrigin("session-fixture", 7)
    private val document = PhoneSkillDocument("phone-search-notes", "Search notes", "Find a note", "When searching notes",
        listOf("com.example.notes"), linkedMapOf("entry" to "Open notes.", "steps" to "Enter the search parameter.",
            "pitfalls" to "Check the current app.", "success" to "The results are visible.", "handoff" to "Ask if unclear."), true)

    private fun store(): PhoneSkillStore {
        home.mkdirs()
        return PhoneSkillStore(root, privateDir, { it }, { it }) { now }
    }

    private fun script(revision: Long = 1) = linkedMapOf<String, Any?>(
        "version" to 1L, "revision" to revision,
        "steps" to listOf(mapOf("do" to "type", "text" to mapOf("parameter" to "query"),
            "on" to mapOf("view_id" to "com.example.notes:id/search", "role" to "input"))),
        "parameters" to listOf(mapOf("name" to "query", "label" to "Search")),
        "apps" to listOf(mapOf("package" to "com.example.notes", "version" to 1L)),
    )

    private fun guest(file: String, name: String = document.name) = File(home, "skills/$name/$file")
    private fun record(name: String = document.name) = File(privateDir, "records/$name.json")
    private fun install(s: PhoneSkillStore, value: Map<String, Any?>? = script()) =
        s.accept(s.putDraft(document, from, script = value).id)

    private fun changed(action: () -> Unit) {
        try { action(); fail("Expected changed") }
        catch (e: PhoneSkillProblem) { assertEquals("changed", e.code) }
    }

    @Test fun scriptWaitsForAcceptanceAndSurvivesRestartWithItsParameterSummary() {
        val pending = store().putDraft(document, from, script = script())
        assertFalse(guest("script.json").exists())
        assertEquals(script(), store().list().drafts.single().script)
        val accepted = store().accept(pending.id)
        assertEquals(script(), accepted.script)
        assertEquals(Json.write(script()), guest("script.json").readText())
        assertEquals(accepted.body, guest("SKILL.md").readText())
        val summary = store().list().skills.single().toMap(false)
        assertEquals(true, summary["hasScript"])
        assertEquals(script()["parameters"], summary["scriptParameters"])
        assertFalse(summary.containsKey("script"))
        assertEquals(script(), store().get(document.name).toMap()["script"])
    }

    @Test fun aProgramRepairPreservesTheCurrentSuspensionAndArchivesTheApprovedPair() {
        val s = store()
        fun program(revision: Int, target: String) = PhoneSkillScript.parse(script() + mapOf(
            "revision" to revision, "parameters" to emptyList<Any>(),
            "steps" to listOf(mapOf("do" to "tap", "on" to mapOf("text" to target)))))
        val original = program(1, "Old destination")
        val accepted = install(s, original.toMap())
        val read = PhoneSkillReadStamp(document.name, accepted.readFingerprint)
        s.record(document.name, "miss", needsRelearn = true)
        s.record(document.name, "miss")
        val current = s.record(document.name, "miss").skill
        assertEquals("suspended", current.status.state)
        val next = program(2, "New destination")
        val repaired = s.repairScript(read, next)
        assertEquals(current.status.copy(needsRelearn = false), repaired.status)
        assertFalse(repaired.status.needsRelearn)
        assertEquals(current.body, repaired.body)
        assertEquals(current.source, repaired.source)
        assertEquals(current.from, repaired.from)
        assertEquals(1, repaired.history.size)
        assertEquals(Json.write(next.toMap()), Json.write(store().get(document.name).script))
        changed { s.repairScript(read, next) }
        assertEquals(repaired.history, store().get(document.name).history)
        val restored = store().restore(document.name)
        assertEquals(Json.write(original.toMap()), Json.write(restored.script))
        assertEquals(current.body, restored.body)
    }

    @Test fun oldRecordsWithoutScriptFieldsKeepTheirOriginalIdentity() {
        val s = store()
        val old = install(s, null)
        s.save(document.name, display = "Renamed")
        val row = Json.parseStrict(record().readText()) as Map<*, *>
        val status = (row["status"] as Map<*, *>).filterKeys { it != "needsRelearn" }
        val versions = (row["versions"] as List<*>).map { (it as Map<*, *>).filterKeys { key -> key != "script" } }
        record().writeText(Json.write(row.filterKeys { it !in setOf("script", "previousScript") } +
            mapOf("status" to status, "versions" to versions)))
        val restored = store().restore(document.name)
        assertNull(restored.script)
        assertFalse(restored.status.needsRelearn)
        assertEquals(skillFingerprint(old.body), restored.fingerprint)
        assertEquals(skillFingerprint(document.render("trial", "learned", null)), restored.readFingerprint)
        assertFalse(guest("script.json").exists())
    }

    @Test fun scriptRevisionChangesBothReadAndUpdateIdentityWithoutChangingMarkdownHash() {
        val s = store()
        val old = install(s)
        val update = s.putDraft(document, from, old.targetSnapshot(), script = script(2))
        val next = s.accept(update.id)
        assertEquals(old.fingerprint, next.fingerprint)
        assertNotEquals(old.readFingerprint, next.readFingerprint)
        assertNotEquals(old.targetSnapshot().fingerprint, next.targetSnapshot().fingerprint)
        changed { s.record(document.name, "ok", expectedReadFingerprint = old.readFingerprint) }
        changed { s.putDraft(document, from, old.targetSnapshot(), script = script(3)) }
        val promoted = s.record(document.name, "ok", expectedReadFingerprint = next.readFingerprint).skill
        assertEquals(next.readFingerprint, promoted.readFingerprint)
        assertEquals(script(2), store().get(document.name).script)
    }

    @Test fun replacingPendingScriptRevokesTheOldCard() {
        val s = store()
        val first = s.putDraft(document, from, script = script())
        val second = s.putDraft(document, from, first.targetSnapshot(), script = script(2))
        changed { s.accept(first.id) }
        assertEquals(script(2), store().accept(second.id).script)
    }

    @Test fun integerRepresentationDoesNotChangeAPendingScriptIdentity() {
        val s = store()
        val value = script() + mapOf("version" to 1, "revision" to 1)
        val pending = s.putDraft(document, from, script = value)
        assertEquals(pending.targetSnapshot().fingerprint, store().list().drafts.single().targetSnapshot().fingerprint)
        val updated = s.putDraft(document, from, pending.targetSnapshot(), script = script(2))
        assertEquals(script(2), s.accept(updated.id).script)
    }

    @Test fun metadataEditsKeepTheScriptAndProcedureEditsArchiveItForRestore() {
        val s = store()
        install(s)
        assertEquals(script(), s.save(document.name, display = "Search saved notes").script)
        assertEquals(script(), s.save(document.name, sections = document.sections).script)
        val edited = s.save(document.name, sections = document.sections + ("steps" to "Choose a different page."))
        assertNull(edited.script)
        assertFalse(guest("script.json").exists())
        val restored = store().restore(document.name)
        assertEquals(script(), restored.script)
        assertEquals(document.sections, restored.document.sections)
        s.delete(document.name)
        assertFalse(guest("script.json").exists())
        assertFalse(guest("SKILL.md").exists())
        assertEquals(script(), store().restore(document.name).script)
        assertEquals(Json.write(script()), guest("script.json").readText())
    }

    @Test fun editingTheDraftProcedureDropsItsCompiledScript() {
        val s = store()
        val pending = s.putDraft(document, from, script = script())
        val saved = s.accept(pending.id, document.sections + ("steps" to "Follow a revised procedure."))
        assertNull(saved.script)
        assertFalse(guest("script.json").exists())
    }

    @Test fun foreignScriptEditsAreNotAdoptedOrReplacedAndDoNotVetoSuspension() {
        val s = store()
        val old = install(s)
        s.save(document.name, display = "Notes")
        guest("script.json").writeText("independently edited")
        changed { s.save(document.name, display = "Changed") }
        changed { s.restore(document.name) }
        changed { s.delete(document.name) }
        assertEquals("independently edited", guest("script.json").readText())
        assertEquals(old.script, store().get(document.name).script)
        assertEquals("suspended", s.setEnabled(document.name, false).status.state)
        assertEquals("independently edited", guest("script.json").readText())
        // Restoring the managed projection permits an explicit update again; no pending write wedges the skill.
        guest("script.json").writeText(Json.write(old.script))
        assertEquals("Changed", s.save(document.name, display = "Changed").document.display)
    }

    @Test fun documentOnlySkillLeavesAnUnownedScriptFileAlone() {
        val s = store()
        install(s, null)
        guest("script.json").writeText("user file")
        s.save(document.name, display = "Changed")
        assertEquals("user file", guest("script.json").readText())
        val current = s.get(document.name)
        changed { s.putDraft(current.document, from, current.targetSnapshot(), script = script()) }
        s.delete(document.name)
        assertEquals("user file", guest("script.json").readText())
        assertNull(s.restore(document.name).script)
        assertEquals("user file", guest("script.json").readText())
    }

    @Test fun relearnMarkerPersistsWithoutChangingTheFailureWindowAndClearsOnReplacement() {
        val s = store()
        val old = install(s)
        val first = s.record(document.name, "miss", expectedReadFingerprint = old.readFingerprint, needsRelearn = true).skill
        assertEquals("trial", first.status.state)
        assertTrue(store().get(document.name).status.needsRelearn)
        assertEquals(listOf("miss"), first.status.scored)
        val second = s.record(document.name, "miss").skill
        assertEquals("trial", second.status.state)
        assertTrue(second.status.needsRelearn)
        val third = s.record(document.name, "miss").skill
        assertEquals("suspended", third.status.state)
        assertTrue(third.status.needsRelearn)
        s.setEnabled(document.name, true)
        val current = s.get(document.name)
        assertTrue(current.status.needsRelearn)
        val learned = s.accept(s.putDraft(document, from, current.targetSnapshot(), script = script(2)).id)
        assertFalse(learned.status.needsRelearn)
        assertEquals(current.status.state, learned.status.state)
    }

    @Test fun deepConditionsSurviveDraftRestartAndVersionRestore() {
        var condition: Map<String, Any?> = mapOf("exists" to mapOf("role" to "input", "in" to mapOf("role" to "list")))
        repeat(5) { condition = mapOf("all" to listOf(condition)) }
        val deep = script() + ("steps" to listOf(mapOf("do" to "read", "expect" to condition)))
        assertEquals(deep, Json.parseStrict(Json.write(deep), maxDepth = 16))
        val pending = store().putDraft(document, from, script = deep)
        assertEquals(deep, store().list().drafts.single().script)
        store().accept(pending.id)
        store().save(document.name, display = "Updated")
        assertEquals(deep, store().restore(document.name).script)
    }

    @Test fun archiveKeepsFiveCompleteDocumentAndScriptVersions() {
        val s = store()
        var current = install(s)
        for (revision in 2L..8L) {
            current = s.accept(s.putDraft(document, from, current.targetSnapshot(), script = script(revision)).id)
        }
        assertEquals(5, current.history.size)
        val files = File(home, "skills/.archive/${document.name}").listFiles()!!.map { it.name }
        assertEquals(current.history.map { "$it.md" }.toSet(), files.filter { it.endsWith(".md") }.toSet())
        assertEquals(current.history.map { "$it.script.json" }.toSet(), files.filter { it.endsWith(".script.json") }.toSet())
        assertEquals(script(7), store().restore(document.name).script)
    }

    @Test fun failedProjectionKeepsTheAcceptedCardRecoverableAfterItsPathIsRepaired() {
        val s = store()
        val old = install(s, null)
        val pending = s.putDraft(document, from, old.targetSnapshot(), script = script())
        guest(".state.json").delete()
        guest(".state.json").mkdir()
        try { s.accept(pending.id); fail("Expected a filesystem error") } catch (_: java.io.IOException) { }
        guest(".state.json").delete()
        val recovered = store().get(document.name)
        assertEquals(script(), recovered.script)
        assertEquals(Json.write(script()), guest("script.json").readText())
        assertTrue(store().list().drafts.isEmpty())
        assertEquals(recovered, store().accept(pending.id))
    }

    @Test fun recoveryCompletesEachPartialProjectionWithoutDuplicatingHistory() {
        val s = store()
        for (cut in 0..3) {
            val doc = document.copy(name = "phone-partial-" + ('a' + cut))
            val old = s.accept(s.putDraft(doc, from, script = script()).id)
            val oldRecord = record(doc.name).readText()
            val next = s.accept(s.putDraft(doc.copy(display = "Updated"), from, old.targetSnapshot(), script = script(2)).id)
            val nextRecord = Json.parseStrict(record(doc.name).readText(), maxDepth = 19) as Map<*, *>
            // A killed writer leaves a durable proposal and any prefix of its two projected files.
            record(doc.name).writeText(if (cut == 3) Json.write(nextRecord) else oldRecord)
            File(privateDir, "records/${doc.name}.pending").writeText(Json.write(nextRecord + mapOf(
                "previous" to old.fingerprint, "previousScript" to skillFingerprint(Json.write(old.script)))))
            if (cut == 0) guest("SKILL.md", doc.name).writeText(old.body)
            if (cut <= 1) guest("script.json", doc.name).writeText(Json.write(old.script))
            val recovered = store().get(doc.name)
            assertEquals(next, recovered)
            assertEquals(next.body, guest("SKILL.md", doc.name).readText())
            assertEquals(Json.write(script(2)), guest("script.json", doc.name).readText())
            assertEquals(1, recovered.history.size)
            assertFalse(File(privateDir, "records/${doc.name}.pending").exists())
        }
    }
}
