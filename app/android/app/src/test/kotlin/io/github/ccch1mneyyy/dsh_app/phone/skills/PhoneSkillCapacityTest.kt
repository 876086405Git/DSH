package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.PhoneAction
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillCapacityTest {
    @get:Rule val folder = TemporaryFolder()
    private val root get() = File(folder.root, "rootfs")
    private val native get() = File(folder.root, "native")
    private val trace = PhoneTaskTrace()
    private val runs = PhoneSkillRuns(trace)
    private val owner = PhoneTasks.Owner(7, 1, true)
    private val from = PhoneSkillOrigin("capacity-fixture", owner.taskId)
    private val events = mutableListOf<Map<String, Any?>>()
    private val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, events::add)
    private val document = PhoneSkillDocument("phone-capacity", "Notes", "Read notes", "When checking notes",
        listOf("example.notes"), PhoneSkillDocument.englishHeadings.mapValues { "Check the app." }, true)
    private val script = PhoneSkillScript.parse(mapOf("version" to 1L, "revision" to 1L,
        "parameters" to emptyList<Any>(), "apps" to listOf(mapOf("package" to "example.notes")),
        "steps" to listOf(mapOf("do" to "read")))).toMap()

    private fun store(): PhoneSkillStore {
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy) { 1000L }
    }

    private fun install(): PhoneSkillSaved {
        val s = store()
        val pending = s.putDraft(document, from, script = script)
        service.ui("skills.accept", mapOf("draftId" to pending.id), s)
        return store().get(document.name)
    }

    private fun ui(method: String, extra: Map<String, Any?> = emptyMap()): Map<String, Any?> =
        service.ui(method, mapOf("name" to document.name) + extra, store())

    private fun disk(): Map<String, ByteArray> = folder.root.walkTopDown().filter { it.isFile }
        .associate { it.relativeTo(folder.root).path to it.readBytes() }

    private fun unchanged(before: Map<String, ByteArray>, after: Map<String, ByteArray>) =
        before.keys == after.keys && before.all { (path, bytes) -> bytes.contentEquals(after.getValue(path)) }

    private fun assertUnchanged(before: Map<String, ByteArray>, after: Map<String, ByteArray>) {
        assertEquals("A refusal must not add or remove stored files", before.keys, after.keys)
        for ((path, bytes) in before) assertArrayEquals(path, bytes, after.getValue(path))
    }

    private fun failure(action: () -> Unit): Throwable? = try { action(); null } catch (e: Exception) { e }

    private fun error(value: Throwable?): String = when (value) {
        null -> "none"
        is PhoneSkillProblem -> value.code + ":" + value.detail
        else -> value.javaClass.simpleName
    }

    private fun rawRecord(): Map<*, *> = Json.parseStrict(
        File(native, "records/${document.name}.json").readText(), maxDepth = 19) as Map<*, *>

    private fun checkOversizedEdit(field: String) {
        val saved = install()
        store().putDraft(document.copy(name = "phone-waiting", display = "Waiting"), from)
        val before = disk()
        val rejected = failure { ui("skills.save", mapOf(field to "x".repeat(32768))) }
        val after = disk()
        val getError = failure { store().get(document.name) }
        val listError = failure { store().list() }
        println("CAPACITY_EDIT field=$field error=${error(rejected)} files_preserved=${unchanged(before, after)} " +
            "body_chars=${(rawRecord()["body"] as String).length} get=${error(getError)} list=${error(listError)}")
        assertTrue("Oversized edit must be refused", rejected is PhoneSkillProblem && rejected.code == "invalid")
        assertUnchanged(before, after)
        assertEquals(saved, store().get(document.name))
        assertEquals(saved, store().list().skills.single())
        assertEquals("Short description", ui("skills.save", mapOf(field to "Short description"))[field])
    }

    @Test fun oversizedDisplayPreservesApprovedFiles() = checkOversizedEdit("display")
    @Test fun oversizedDescriptionPreservesApprovedFiles() = checkOversizedEdit("description")
    @Test fun oversizedWhenToUsePreservesApprovedFiles() = checkOversizedEdit("whenToUse")

    private fun installBoundary(): PhoneSkillSaved {
        val installed = install()
        val one = installed.document.copy(description = "x").render("trial", installed.source, installed.from)
        val description = "x".repeat(32768 - one.length + 1)
        val returned = ui("skills.save", mapOf("description" to description))
        assertEquals(32768, (returned["body"] as String).length)
        val reopened = store().get(document.name)
        assertEquals(32768, reopened.body.length)
        assertEquals("trial", reopened.status.state)
        assertEquals(script, reopened.script)
        assertEquals(reopened, store().list().skills.single())
        println("CAPACITY_BOUNDARY saved_chars=${reopened.body.length} status=${reopened.status.state} readable=true")
        return reopened
    }

    private fun reportStatus(operation: String, problem: Throwable?) {
        val raw = rawRecord()
        val state = (raw["status"] as Map<*, *>)["state"]
        val getError = failure { store().get(document.name) }
        val listError = failure { store().list() }
        println("CAPACITY_STATUS operation=$operation error=${error(problem)} stored_state=$state " +
            "body_chars=${(raw["body"] as String).length} get=${error(getError)} list=${error(listError)}")
    }

    @Test fun aReadableBoundaryDocumentCanBeDisabledAndReenabled() {
        val old = installBoundary()
        val rejected = failure { ui("skills.setEnabled", mapOf("on" to false)) }
        reportStatus("disable", rejected)
        assertNull("A valid stored boundary document must remain disableable", rejected)
        val suspended = store().get(document.name)
        assertEquals("suspended", suspended.status.state)
        assertEquals("manual", suspended.status.suspensionReason)
        assertEquals(old.document, suspended.document)
        assertEquals(old.script, suspended.script)
        assertEquals(suspended, store().list().skills.single())
        val md = File(root, "root/.dsh/skills/${document.name}/SKILL.md")
        assertEquals(suspended.body, md.readText())
        assertEquals("trial", ui("skills.setEnabled", mapOf("on" to true))["state"])
        assertEquals(old.document, store().get(document.name).document)
    }

    @Test fun aReadableBoundaryDocumentCanBePromotedAndAutomaticallySuspended() {
        val old = installBoundary()
        val rejected = failure { store().record(document.name, "ok", expectedReadFingerprint = old.readFingerprint) }
        reportStatus("record-ok", rejected)
        assertNull("Successful use must not commit an unreadable document", rejected)
        assertEquals("active", store().get(document.name).status.state)
        assertEquals(1L, store().get(document.name).status.uses)
        store().record(document.name, "miss")
        store().record(document.name, "miss")
        store().record(document.name, "miss")
        val suspended = store().get(document.name)
        assertEquals("suspended", suspended.status.state)
        assertEquals("misses", suspended.status.suspensionReason)
        assertEquals(4L, suspended.status.uses)
        assertEquals(old.document, suspended.document)
        assertEquals(old.script, suspended.script)
        assertEquals(suspended, store().list().skills.single())
    }

    @Test fun aParseableModelResponseCannotPoisonExistingDraftsAfterOriginRendering() {
        install()
        store().putDraft(document.copy(name = "phone-waiting", display = "Waiting"), from)
        val key = PhoneSkillRuns.Key(from.sessionId, "capacity-turn")
        val epoch = checkNotNull(runs.start(owner, key.session, key.run))
        repeat(3) {
            val ticket = trace.beginAction(owner, PhoneAction.Tap("s1", 1), null, "example.notes")
            trace.finish(ticket, true, false, true)
        }
        assertTrue(runs.complete(owner, epoch, "completed"))
        val drained = checkNotNull(runs.awaitFinish(key, epoch))
        val reply = service.engine(mapOf("op" to "finish", "draft" to true, "observationComplete" to true),
            store(), epoch, drained)
        val ticket = reply["ticket"] as String
        val proposed = document.copy(name = "phone-proposal", display = "Proposal", description = "x")
        fun response(d: PhoneSkillDocument): String = d.render("trial", "learned", null)
            .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "").trim()
        val sized = proposed.copy(description = "x".repeat(32768 - response(proposed).length + 1))
        val raw = response(sized)
        assertEquals(32768, raw.length)
        assertEquals(sized, PhoneSkillDocument.parseMarkdown(raw))
        assertEquals(sized, PhoneSkillValidation.clean(sized))
        val before = disk()
        val rejected = failure {
            service.engine(mapOf("op" to "offer", "ticket" to ticket, "response" to raw), store(), epoch, null)
        }
        val after = disk()
        val listError = failure { store().list() }
        println("CAPACITY_DRAFT response_chars=${raw.length} rendered_chars=${sized.render("trial", "learned", from).length} " +
            "error=${error(rejected)} files_preserved=${unchanged(before, after)} list=${error(listError)}")
        assertTrue("The final rendered draft must be refused before writing", rejected is PhoneSkillProblem)
        assertUnchanged(before, after)
        assertEquals("phone-waiting", store().list().drafts.single().document.name)
        assertEquals(document.name, store().list().skills.single().document.name)
    }

    private fun markdownAt(size: Int, state: String?, prefix: String = ""): String {
        fun render(description: String) = document.copy(description = description).render("trial", "learned", from)
            .replace("\nstate: trial\n", if (state == null) "\n" else "\n$state\n")
        val description = prefix + "x".repeat(size - render(prefix).length)
        return render(description).also { assertEquals(size, it.length) }
    }

    private fun invalidMarkdown(markdown: String) {
        assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) {
            PhoneSkillDocument.metadata(markdown)
        }.code)
        assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) {
            PhoneSkillDocument.parseMarkdown(markdown)
        }.code)
    }

    @Test fun existingStateSyntaxHasOnlyItsKnownValueGrowthAllowance() {
        val states = listOf(
            Triple("state: trial", "trial", 0),
            Triple("state: active", "active", 1),
            Triple("state: suspended", "suspended", 4),
            Triple("state: \"active\"", "active", 1),
            Triple("state: 'suspended'", "suspended", 4),
            Triple("state:   suspended  ", "suspended", 4),
            Triple("state: \"suspended \"", "suspended ", 0),
            Triple("state: future", "future", 0),
            Triple(null, null, 0),
        )
        for ((line, value, growth) in states) {
            val old = markdownAt(32768, line)
            assertEquals(value, PhoneSkillDocument.metadata(old)["state"])
            assertEquals(document.name, PhoneSkillDocument.parseMarkdown(old).name)
            val full = markdownAt(32768 + growth, line)
            assertEquals(value, PhoneSkillDocument.metadata(full)["state"])
            assertEquals(document.name, PhoneSkillDocument.parseMarkdown(full).name)
            invalidMarkdown(markdownAt(32769 + growth, line))
        }
    }

    @Test fun duplicateStateNeverGrantsAnAllowance() {
        for (size in listOf(32768, 32772))
            invalidMarkdown(markdownAt(size, "state: active\nstate: suspended"))
    }

    @Test fun stateTextOutsideTheHeaderNeverGrantsAnAllowance() {
        invalidMarkdown(markdownAt(32769, null, prefix = "state: suspended "))
        invalidMarkdown(markdownAt(32769, "state: future", prefix = "state: suspended "))
    }
}
