package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import java.io.File
import java.text.Normalizer
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillPackageMentionTest {
    @get:Rule val folder = TemporaryFolder()
    private val owner = PhoneTasks.Owner(7, 1, true)
    private val from = PhoneSkillOrigin("package-fixture", owner.taskId)
    private val packageName = "phone.notes"
    private val document = PhoneSkillDocument("phone-find-notes", "Find notes", "Find a note",
        "When reading a note", listOf(packageName), linkedMapOf(
            "entry" to "Open the app.", "steps" to "Select the note.",
            "pitfalls" to "Check the selected account.", "success" to "Verify the note is visible.",
            "handoff" to "Ask the user if the note is ambiguous."), true)
    private val service = PhoneSkillService(PhoneSkillRuns(PhoneTaskTrace()),
        { true }, {}, { true }, { "Draft a procedure" }, {})

    private fun store(): PhoneSkillStore {
        val root = File(folder.root, "rootfs")
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, File(folder.root, "native"),
            PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy) { 1000L }
    }

    private fun proposal(steps: String, app: String = packageName): PhoneSkillDrafter.Proposal {
        val trace = PhoneTaskTrace()
        trace.start(owner)
        repeat(3) {
            val ticket = trace.beginAction(owner, PhoneAction.Tap("s1", 1), null, app)
            assertNotNull(ticket)
            trace.finish(ticket, true, false, true)
        }
        trace.complete(owner, true)
        val snapshot = trace.snapshot(owner)!!
        assertEquals(listOf(app), snapshot.steps.mapNotNull { it.packageName }.distinct())
        val request = PhoneSkillDrafter.prepare("Draft a procedure", true, snapshot, emptyList())!!
        val body = document.copy(apps = listOf(app), sections = document.sections + ("steps" to steps))
            .render("trial", "learned", null)
            .replace("source: learned\nstate: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
        return request.parse(body)!!
    }

    private fun install(steps: String = document.sections.getValue("steps"), app: String = packageName,
        script: Map<String, Any?>? = null): PhoneSkillSaved {
        val proposed = proposal(steps, app)
        val store = store()
        return store.accept(store.putDraft(proposed.document, from, proposed.target, script = script).id)
    }

    private fun save(steps: String): Map<String, Any?> = service.ui("skills.save",
        mapOf("name" to document.name, "sections" to (document.sections + ("steps" to steps))), store())

    @Test fun declaredPackageInAProposalSurvivesAcceptanceAndReload() {
        val steps = "Open phone.notes."
        val saved = install(steps)
        val reloaded = store().get(document.name)
        assertEquals(listOf(packageName), reloaded.document.apps)
        assertEquals(steps, reloaded.document.sections["steps"])
        assertEquals(saved.body, reloaded.body)
    }

    @Test fun declaredPackageInAnEditSurvivesSaveAndReload() {
        install()
        val steps = "Open phone.notes."
        val reply = save(steps)
        val reloaded = store().get(document.name)
        assertEquals(listOf(packageName), reloaded.document.apps)
        assertEquals(steps, reloaded.document.sections["steps"])
        assertEquals(reloaded.document.sections, reply["sections"])
        assertEquals(reloaded.body, reply["body"])
    }

    @Test fun declaredPackageDigitsSurviveSaveAndReload() {
        val app = "phone.notes12"
        install(app = app)
        val steps = "Open phone.notes12."
        val reply = save(steps)
        val reloaded = store().get(document.name)
        assertEquals(listOf(app), reloaded.document.apps)
        assertEquals(steps, reloaded.document.sections["steps"])
        assertEquals(reloaded.document.sections, reply["sections"])
        assertEquals(reloaded.body, reply["body"])
    }

    @Test fun aLegacyTitleOnlyEditPreservesPackageDigitsAndItsScript() {
        // Exact output of the 5f2321a14 Validation/Compiler/Store writer, including guest mirrors.
        val fixture = javaClass.getResourceAsStream("/phone/skills/legacy-package-mention.json")!!
            .bufferedReader(Charsets.UTF_8).use { Json.parseStrict(it.readText()) as Map<*, *> }
        assertEquals("5f2321a14c646af1afd2690cb43763aae913e3c1", fixture["source"])
        for ((path, contents) in fixture["files"] as Map<*, *>) {
            File(folder.root, path as String).apply { parentFile.mkdirs() }.writeText(contents as String, Charsets.UTF_8)
        }
        val before = store().get(document.name)
        val steps = "Use the com.example.app42-specific guide."
        assertEquals(listOf("com.example.app42"), before.document.apps)
        assertEquals(steps, before.document.sections["steps"])
        assertNotNull(before.script)

        val reply = service.ui("skills.save", mapOf("name" to document.name, "display" to "Updated notes"), store())
        val reloaded = store().get(document.name)
        assertEquals("Updated notes", reloaded.document.display)
        assertEquals(listOf(steps, true), listOf(reloaded.document.sections["steps"], reloaded.script != null))
        assertEquals(before.document.sections, reloaded.document.sections)
        assertEquals(before.script, reloaded.script)
        assertEquals(before.status, reloaded.status)
        assertEquals(reloaded.body, reply["body"])
        assertEquals(reloaded.script, reply["script"])
    }

    @Test fun aNormalizedPackageMentionRemainsEditableAfterReload() {
        install(app = "phone.notes12")
        // NFKC turns this currency symbol into letters; the original-value mask must still run.
        save("The fee is \u20a85")
        assertEquals("The fee is <parameter>", store().get(document.name).document.sections["steps"])

        val first = save("Open phone\uff0enotes12")
        val reopened = store().get(document.name)
        assertEquals(reopened.body, first["body"])
        val second = try {
            service.ui("skills.save", mapOf("name" to document.name, "display" to "Updated notes"), store())
        } catch (problem: PhoneSkillProblem) {
            throw AssertionError("Saved steps must remain editable after reload: ${reopened.document.sections["steps"]}", problem)
        }
        val reloaded = store().get(document.name)
        assertEquals("Open phone.notes12", Normalizer.normalize(reopened.document.sections.getValue("steps"), Normalizer.Form.NFKC))
        assertEquals(reopened.document.sections, reloaded.document.sections)
        assertEquals("Updated notes", reloaded.document.display)
        assertEquals(reloaded.body, second["body"])
    }

    @Test fun aCurrencyMaskCannotLeaveAnUnsaveableToolReference() {
        val currency = PhoneSkillValidation.clean(document.copy(apps = listOf("com.Rs5"),
            sections = document.sections + ("steps" to "Open com.\u20a85")))
        assertEquals("Open com.<parameter>", currency.sections["steps"])

        val app = "phone.notes12Rs5"
        val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1,
            "parameters" to emptyList<Any>(), "apps" to emptyList<Any>(), "steps" to List(3) {
                mapOf("do" to "tap", "on" to mapOf("view_id" to "$app:id/next"), "expect" to mapOf("app" to app))
            })).toMap()
        val before = install(app = app, script = script)
        assertNotNull(before.script)
        try {
            save("Open phone.notes12\u20a85")
            val written = store().get(document.name)
            fail("Expected invalid steps before publication; saved=${written.document.sections["steps"]}, hasScript=${written.script != null}")
        } catch (problem: PhoneSkillProblem) {
            assertEquals("invalid", problem.code)
            assertEquals("steps", problem.detail)
        }
        val reloaded = store().get(document.name)
        assertEquals(before.body, reloaded.body)
        assertEquals(before.script, reloaded.script)
        assertEquals(before.status, reloaded.status)
    }

    @Test fun actualToolsRemainValidAndUndeclaredNamesRemainRejected() {
        install()
        for (tool in listOf("phone.tap", "mcp__phone__tap")) {
            val steps = "Use $tool to select the note."
            assertEquals(steps, proposal(steps).document.sections["steps"])
            save(steps)
            assertEquals(steps, store().get(document.name).document.sections["steps"])
        }
        val before = store().get(document.name).body
        for (token in listOf("phone.invented", "mcp__phone__invented", "phone.notes.unlisted", "phone.notes-other")) {
            val steps = "Use $token to select the note."
            invalidSteps { proposal(steps) }
            invalidSteps { save(steps) }
            assertEquals(before, store().get(document.name).body)
        }
    }

    private fun invalidSteps(action: () -> Unit) {
        try {
            action()
            fail("Expected an invalid tool reference.")
        } catch (problem: PhoneSkillProblem) {
            assertEquals("invalid", problem.code)
            assertEquals("steps", problem.detail)
        }
    }
}
