package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanAction
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillScriptEditingTest {
    @get:Rule val folder = TemporaryFolder()
    private val root get() = File(folder.root, "rootfs")
    private val native get() = File(folder.root, "native")
    private val name = "phone-search"
    private val service = PhoneSkillService(PhoneSkillRuns(PhoneTaskTrace()), { true }, {}, { true }, { "" }, {})
    private fun store(): PhoneSkillStore {
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
    }
    private fun script(): PhoneSkillScript {
        val query = mapOf("parameter" to "query")
        val scope = mapOf("parameter" to "scope")
        val input = mapOf("view_id" to "example:id/input")
        val nested = mapOf("desc" to query, "in" to mapOf("text" to scope))
        return PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 7, "screen" to "background",
            "parameters" to listOf(mapOf("name" to "query", "label" to "Search query"),
                mapOf("name" to "scope", "label" to "Scope")),
            "apps" to listOf(mapOf("package" to "example.app", "version" to 3, "signature" to "known")),
            "steps" to listOf(
                mapOf("do" to "type", "on" to input, "text" to query,
                    "expect" to mapOf("text_equals" to mapOf("on" to input, "text" to query))),
                mapOf("do" to "collect", "on" to nested, "max_pages" to 2, "until" to query),
                mapOf("do" to "wait", "until" to mapOf("all" to listOf(
                    mapOf("exists" to nested), mapOf("gone" to mapOf("view_id" to query)))),
                    "expect" to mapOf("any" to listOf(mapOf("exists" to mapOf("text" to query)), mapOf("app" to "example.app")))),
                mapOf("do" to "open", "url" to query),
                mapOf("do" to "tap", "on" to mapOf("text" to "query", "desc" to scope)))))
    }
    private fun install(s: PhoneSkillStore, value: Map<String, Any?>? = script().toMap()): PhoneSkillSaved =
        s.accept(s.putDraft(PhoneSkillDocument(name, "Search", "Find an item", "When searching",
            listOf("example.app"), PhoneSkillDocument.englishHeadings.mapValues { "Search and inspect the result." }, true),
            PhoneSkillOrigin("chat", 7), script = value).id)
    private fun call(method: String, s: PhoneSkillStore, args: Map<String, Any?> = emptyMap()) =
        service.ui(method, mapOf("name" to name) + args, s)
    private fun fails(code: String, block: () -> Unit) {
        try { block(); fail("Expected $code") }
        catch (problem: PhoneSkillProblem) { assertEquals(code, problem.code) }
    }

    @Test fun removeKeepsTheSkillAndArchivesItsScriptForRestore() {
        val s = store()
        install(s)
        val before = s.record(name, "miss", needsRelearn = true).skill
        val removed = call("skills.removeScript", s)
        assertEquals(false, removed["hasScript"])
        assertTrue(removed.containsKey("script"))
        assertNull(removed["script"])
        val saved = store().get(name)
        assertEquals(before.body, saved.body)
        assertEquals(before.document, saved.document)
        assertEquals(before.source, saved.source)
        assertEquals(before.from, saved.from)
        assertEquals(before.status.copy(needsRelearn = false), saved.status)
        assertNotEquals(before.readFingerprint, saved.readFingerprint)
        assertEquals(1, saved.history.size)
        assertFalse(File(root, "root/.dsh/skills/$name/script.json").exists())
        call("skills.removeScript", s)
        assertEquals(saved.history, store().get(name).history)
        val restored = call("skills.restore", store())
        assertEquals(true, restored["hasScript"])
        assertEquals(Json.write(before.script), Json.write(restored["script"]))
        assertEquals(before.body, restored["body"])
    }

    @Test fun renameRebindsAllParameterReferencesWithoutChangingLiteralTextOrMetadata() {
        val s = store()
        val before = install(s)
        val old = PhoneSkillScript.parse(checkNotNull(before.script))
        val reply = call("skills.renameScriptParameter", s, mapOf("parameter" to "query", "newName" to "搜索_2"))
        val changed = PhoneSkillScript.parse(reply["script"] as Map<*, *>)
        assertEquals(listOf("搜索_2", "scope"), changed.parameters.map { it.name })
        assertEquals(old.parameters.map { it.label }, changed.parameters.map { it.label })
        assertEquals(old.revision, changed.revision)
        assertEquals(old.apps, changed.apps)
        val bound = changed.bind(mapOf("搜索_2" to "item", "scope" to "folder"))
        assertEquals(old.bind(mapOf("query" to "item", "scope" to "folder")), bound)
        assertEquals("query", ((bound.steps.last().action as PlanAction.Tap).on as PlanSelector.Literal).text)
        val persisted = store().get(name)
        assertEquals(before.body, persisted.body)
        assertEquals(before.status, persisted.status)
        assertNotEquals(before.readFingerprint, persisted.readFingerprint)
        assertEquals(Json.write(changed.toMap()), Json.write(persisted.script))
        call("skills.renameScriptParameter", s, mapOf("parameter" to "搜索_2", "newName" to "搜索_2"))
        assertEquals(persisted.history, store().get(name).history)
        assertEquals(Json.write(before.script), Json.write(call("skills.restore", s)["script"]))
    }

    @Test fun invalidDuplicateAndMissingParameterNamesLeaveTheSavedPairUntouched() {
        val s = store()
        val original = install(s)
        for ((parameter, newName) in listOf("query" to "", "query" to "with space", "query" to "a-b",
            "query" to "a\nb", "query" to "scope", "missing" to "new_name")) {
            fails("invalid") { call("skills.renameScriptParameter", s,
                mapOf("parameter" to parameter, "newName" to newName)) }
            assertEquals(original, store().get(name))
        }
        // The compiler's character rule permits digits first, Unicode letters and underscores.
        for (newName in listOf("1query", "_", "查询")) {
            call("skills.renameScriptParameter", s, mapOf("parameter" to "query", "newName" to newName))
            assertEquals(newName, PhoneSkillScript.parse(checkNotNull(s.get(name).script)).parameters.first().name)
            call("skills.restore", s)
        }
    }

    @Test fun absentSkillsAndScriptlessSkillsUseTheExistingErrors() {
        val s = store()
        fails("changed") { call("skills.removeScript", s) }
        fails("changed") { call("skills.renameScriptParameter", s, mapOf("parameter" to "query", "newName" to "new_name")) }
        val original = install(s, null)
        assertNull(call("skills.removeScript", s)["script"])
        assertEquals(original, s.get(name))
        fails("invalid") { call("skills.renameScriptParameter", s, mapOf("parameter" to "query", "newName" to "new_name")) }
        assertEquals(original, s.get(name))
    }

    @Test fun externalEditsToEitherFileAreNotOverwrittenByScriptEditing() {
        val s = store()
        val original = install(s)
        for (file in listOf("SKILL.md", "script.json")) {
            val guest = File(root, "root/.dsh/skills/$name/$file")
            val approved = guest.readText()
            guest.writeText("Externally edited")
            fails("changed") { call("skills.removeScript", s) }
            fails("changed") { call("skills.renameScriptParameter", s,
                mapOf("parameter" to "query", "newName" to "new_name")) }
            assertEquals("Externally edited", guest.readText())
            assertEquals(original, s.get(name))
            guest.writeText(approved)
        }
    }
}
