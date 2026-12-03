package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.runtime.ENGINE_PATHS
import io.github.ccch1mneyyy.dsh_app.runtime.EngineUpgrade
import io.github.ccch1mneyyy.dsh_app.runtime.EngineUpgradeSpec
import io.github.ccch1mneyyy.dsh_app.runtime.ResetKeep
import io.github.ccch1mneyyy.dsh_app.runtime.phoneSkillRoot
import io.github.ccch1mneyyy.dsh_app.runtime.publishRuntimeVersion
import io.github.ccch1mneyyy.dsh_app.runtime.restoreKept
import io.github.ccch1mneyyy.dsh_app.runtime.retireRuntime
import java.io.File
import java.io.IOException
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillKeptRestoreTest {
    @get:Rule val tmp = TemporaryFolder()
    private val base get() = File(tmp.root, "runtime")
    private val rootfs get() = File(base, "rootfs")
    private val retired get() = File(tmp.root, "runtime.reset")
    private val keep get() = File(tmp.root, "runtime-keep")
    private val privateDir get() = File(tmp.root, "phone-skills")
    private val from = PhoneSkillOrigin("kept-skills", 7)
    private val service = PhoneSkillService(PhoneSkillRuns(PhoneTaskTrace()), { true }, {}, { true },
        { "Draft a procedure" }, {})
    private val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1,
        "parameters" to emptyList<Any>(), "apps" to listOf(mapOf("package" to "example.notes")),
        "steps" to listOf(mapOf("do" to "tap", "on" to mapOf("text" to "Read"),
            "expect" to mapOf("app" to "example.notes"))))).toMap()

    private fun store() = PhoneSkillStore(phoneSkillRoot(base, sync = {}), privateDir, PhoneSkillValidation::clean,
        PhoneSkillValidation::redactLegacy) { 1000L }
    private fun document(name: String) = PhoneSkillDocument(name, "Read notes", "Find a note", "When reading notes",
        listOf("example.notes"), PhoneSkillDocument.englishHeadings.mapValues { "Check the app." }, true)
    private fun guest(name: String, file: String = "SKILL.md", projectionRoot: File = rootfs) =
        File(projectionRoot, "root/.dsh/skills/$name/$file")
    private fun record(name: String) = File(privateDir, "records/$name.json")
    private fun pending(name: String) = File(privateDir, "records/$name.pending")
    private fun File.textOrNull() = takeIf { it.isFile }?.readText()

    private fun retireWithPendingSkill(otherKept: Boolean = false): Pair<PhoneSkillSaved, PhoneSkillPending> {
        File(rootfs, "root/.dsh/dsh-go").also { assertTrue(it.mkdirs()) }.resolve("ui.json").writeText("{}")
        if (otherKept) File(rootfs, "root/.agents/skills/shared/SKILL.md").apply {
            parentFile.mkdirs(); writeText("Shared procedure")
        }
        val before = store()
        val first = before.putDraft(document("phone-kept-notes"), from, script = script)
        service.ui("skills.accept", mapOf("draftId" to first.id), before)
        val old = before.get(first.document.name)
        val next = before.putDraft(document("phone-new-notes"), from, script = script)
        assertEquals("trial", old.status.state)
        assertEquals(first.id, old.status.lastAccepted)
        assertNull(next.baseFingerprint)
        assertEquals(listOf(next.id), before.list().drafts.map { it.id })
        val oldRecord = record(old.document.name).readBytes()

        retireRuntime(base, retired, keep, ResetKeep.UI_AND_SKILLS.paths, sync = {})

        assertFalse(base.exists())
        assertFalse(retired.exists())
        assertEquals(old.body, File(keep, "root/.dsh/skills/${old.document.name}/SKILL.md").readText())
        assertArrayEquals(oldRecord, record(old.document.name).readBytes())
        assertTrue(File(privateDir, "drafts.json").isFile)
        return old to next
    }

    private fun acceptPendingSkill(draft: PhoneSkillPending, expectedRoot: File = rootfs): PhoneSkillSaved {
        val reopened = store()
        val listing = service.ui("skills.list", emptyMap<String, Any?>(), reopened)
        val listed = (listing["drafts"] as List<*>).map { (it as Map<*, *>)["id"] }
        assertEquals(listOf(draft.id), listed)
        val reply = service.ui("skills.accept", mapOf("draftId" to draft.id), reopened)
        val accepted = reopened.get(draft.document.name)
        assertEquals(draft.document.name, reply["name"])
        assertEquals(draft.id, accepted.status.lastAccepted)
        assertNotNull(accepted.script)
        assertEquals(accepted.body, guest(draft.document.name, projectionRoot = expectedRoot).readText())
        assertEquals(Json.write(accepted.script), guest(draft.document.name, "script.json", expectedRoot).readText())
        assertTrue(record(draft.document.name).isFile)
        assertFalse(pending(draft.document.name).exists())
        assertTrue(reopened.list().drafts.isEmpty())
        assertEquals("[]", File(privateDir, "drafts.json").readText())
        return accepted
    }

    private fun restorePrefix(paths: List<String>) {
        assertEquals(paths, ResetKeep.ALL.take(paths.size))
        for (path in paths) {
            val target = File(rootfs, path)
            target.parentFile.mkdirs()
            assertTrue(File(keep, path).renameTo(target))
        }
    }

    private fun assertRecoveredSkillCanBeSaved(old: PhoneSkillSaved, accepted: PhoneSkillSaved, privateBefore: ByteArray) {
        val name = accepted.document.name
        val reopened = store()
        val oldBody = guest(old.document.name).textOrNull()
        val oldScript = guest(old.document.name, "script.json").textOrNull()
        val guestBody = guest(name).textOrNull()
        val guestScript = guest(name, "script.json").textOrNull()
        val privateAfter = record(name).readBytes()
        val confirmed = reopened.get(name)
        val staged = pending(name).exists()
        val drafts = reopened.list().drafts
        val draftsBody = File(privateDir, "drafts.json").readText()
        // Collect the actual save result before any final projection assertion can fail.
        val save = runCatching { service.ui("skills.save", mapOf("name" to name,
            "display" to "Updated accepted skill"), reopened) }
        val savedBody = guest(name).textOrNull()
        val savedScript = guest(name, "script.json").textOrNull()
        val saveError = (save.exceptionOrNull() as? PhoneSkillProblem)?.code
            ?: save.exceptionOrNull()?.javaClass?.name
        val evidence = Json.write(mapOf("guestBodyPresent" to (guestBody != null),
            "guestScriptPresent" to (guestScript != null), "privateUnchanged" to privateBefore.contentEquals(privateAfter),
            "privateReadable" to (confirmed == accepted), "pending" to staged, "draftCount" to drafts.size,
            "saveError" to saveError, "saveName" to save.getOrNull()?.get("name")))
        println("kept skill restore: $evidence")

        assertEquals(old.body, oldBody)
        assertEquals(Json.write(old.script), oldScript)
        assertArrayEquals(privateBefore, privateAfter)
        assertEquals(accepted, confirmed)
        assertFalse(staged)
        assertTrue(drafts.isEmpty())
        assertEquals("[]", draftsBody)
        assertEquals("The accepted skill's guest document must survive restore: $evidence", accepted.body, guestBody)
        assertEquals(Json.write(accepted.script), guestScript)
        assertTrue("Saving the restored accepted skill must succeed: $evidence", save.isSuccess)
        assertEquals("Updated accepted skill", save.getOrThrow()["display"])
        assertEquals(save.getOrThrow()["body"], savedBody)
        assertEquals(Json.write(accepted.script), savedScript)
    }

    @Test fun acceptingWhileKeptSkillsAwaitRestorePreservesThePublishedSkill() {
        val (old, draft) = retireWithPendingSkill()
        // The persisted prefix after restore's first rename, before the kept skills move.
        // This models ordinary directory operations, not an Android kill or a full install.
        restorePrefix(listOf("root/.dsh/dsh-go"))
        assertTrue(File(keep, "root/.dsh/skills").isDirectory)
        assertFalse(File(rootfs, "root/.dsh/skills").exists())
        assertFalse(File(base, "rootfs.version").exists())
        val accepted = acceptPendingSkill(draft, expectedRoot = keep)
        assertFalse(guest(accepted.document.name).exists())
        assertFalse(guest(accepted.document.name, "script.json").exists())
        val privateBefore = record(accepted.document.name).readBytes()

        restoreKept(keep, rootfs)

        assertRecoveredSkillCanBeSaved(old, accepted, privateBefore)
    }

    @Test fun acceptingAfterKeptSkillsAreRestoredCanBeSaved() {
        val (old, draft) = retireWithPendingSkill()
        restoreKept(keep, rootfs)
        val accepted = acceptPendingSkill(draft)
        val privateBefore = record(accepted.document.name).readBytes()

        assertRecoveredSkillCanBeSaved(old, accepted, privateBefore)
    }

    @Test fun managingKeptSkillsDoesNotCreateAnUninstalledRootfs() {
        val (old, draft) = retireWithPendingSkill()
        assertFalse(base.exists())

        val accepted = acceptPendingSkill(draft, expectedRoot = keep)
        val privateBefore = record(accepted.document.name).readBytes()
        assertFalse(base.exists())
        assertFalse(rootfs.exists())

        restoreKept(keep, rootfs)
        assertRecoveredSkillCanBeSaved(old, accepted, privateBefore)
    }

    @Test fun restoredSkillsStayCurrentWhileOtherKeptItemsAwaitRestore() {
        val (old, draft) = retireWithPendingSkill(otherKept = true)
        restorePrefix(listOf("root/.dsh/dsh-go", "root/.dsh/skills"))
        val remaining = "root/.agents/skills/shared/SKILL.md"
        assertEquals("Shared procedure", File(keep, remaining).readText())
        assertFalse(File(keep, "root/.dsh/skills").exists())

        val accepted = acceptPendingSkill(draft)
        val privateBefore = record(accepted.document.name).readBytes()
        assertFalse(guest(accepted.document.name, projectionRoot = keep).exists())

        restoreKept(keep, rootfs)
        assertEquals("Shared procedure", File(rootfs, remaining).readText())
        assertRecoveredSkillCanBeSaved(old, accepted, privateBefore)
    }

    private val engineDirectories = setOf("opt/dsh", "opt/node", "opt/dsh-go", "etc/dsh-app",
        "usr/local/lib/node_modules/pnpm")
    private fun engineEntry(tree: File, path: String) =
        File(tree, path + if (path in engineDirectories) "/version" else "")
    private fun engineFiles(tree: File, text: String) {
        for (path in ENGINE_PATHS) engineEntry(tree, path).apply { parentFile.mkdirs(); writeText(text) }
    }
    private fun snapshot(tree: File) = tree.walkTopDown().filter { it.isFile }
        .associate { it.relativeTo(tree).path to it.readBytes().toList() }

    private fun readySystemWithStaleKeep(): PhoneSkillSaved {
        val (old, _) = retireWithPendingSkill()
        // The existing ready-system contract permits an obsolete kept copy beside its current home.
        // Both projections below came from the real approved skill, never a handwritten record.
        assertTrue(File(keep, "root").copyRecursively(File(rootfs, "root")))
        engineFiles(rootfs, "old")
        publishRuntimeVersion(base, "old", syncDirectory = {})
        return old
    }

    private fun saveCurrentSkillWithoutChangingKeep(old: PhoneSkillSaved) {
        val keptBefore = snapshot(keep)
        val current = store()
        val saved = service.ui("skills.save", mapOf("name" to old.document.name,
            "display" to "Current saved notes"), current)
        assertEquals("Current saved notes", saved["display"])
        assertEquals(saved["body"], guest(old.document.name).readText())
        assertEquals(Json.write(old.script), guest(old.document.name, "script.json").readText())
        assertEquals(saved["body"], current.get(old.document.name).body)
        assertEquals(keptBefore, snapshot(keep))
    }

    @Test fun aReadySystemKeepsItsCurrentSkillProjectionDespiteStaleKeptFiles() {
        val old = readySystemWithStaleKeep()

        saveCurrentSkillWithoutChangingKeep(old)

        assertEquals("old", File(base, "rootfs.version").readText())
    }

    @Test fun aPublishedEngineUpgradeKeepsItsCurrentHomeAfterRetiringTheMarker() {
        val old = readySystemWithStaleKeep()
        engineFiles(File(base, "staging"), "new")
        val interrupted = IOException("Interrupted after retiring the engine marker")
        val upgrade = EngineUpgrade(base, sync = {}, syncDirectory = {}, afterStep = {
            if (it == "retired") throw interrupted
        })
        assertSame(interrupted, assertThrows(IOException::class.java) {
            upgrade.activate("new", EngineUpgradeSpec("a".repeat(64), "24.04.5", ENGINE_PATHS))
        })
        assertFalse(File(base, "rootfs.version").exists())
        val journal = File(base, "engine.upgrade")
        assertTrue(journal.isDirectory)
        val journalBefore = snapshot(journal)
        val engineBefore = ENGINE_PATHS.associateWith { engineEntry(rootfs, it).readBytes().toList() }

        saveCurrentSkillWithoutChangingKeep(old)

        assertFalse(File(base, "rootfs.version").exists())
        assertEquals(journalBefore, snapshot(journal))
        assertEquals(engineBefore, ENGINE_PATHS.associateWith { engineEntry(rootfs, it).readBytes().toList() })
    }

    private fun retireNextChoiceBeforeSettlement(paths: List<String>) {
        assertFalse(retired.exists())
        assertTrue(base.mkdirs())
        // The existing writer's ordinary prefix: its latest choice travels with the retired base.
        File(base, "reset.keep").writeText(paths.joinToString("\n"))
        assertTrue(base.renameTo(retired))
    }

    @Test fun aNewResetChoiceSettlesBeforeKeptSkillsAreOpened() {
        val (old, draft) = retireWithPendingSkill()
        retireNextChoiceBeforeSettlement(ResetKeep.UI_AND_SKILLS.paths)

        val accepted = acceptPendingSkill(draft, expectedRoot = keep)
        assertFalse(retired.exists())
        assertEquals(old.body, guest(old.document.name, projectionRoot = keep).readText())
        assertFalse(rootfs.exists())

        retireNextChoiceBeforeSettlement(emptyList())
        val cleared = store()
        val error = assertThrows(PhoneSkillProblem::class.java) {
            service.ui("skills.get", mapOf("name" to accepted.document.name), cleared)
        }
        assertEquals("changed", error.code)
        assertFalse(retired.exists())
        assertFalse(keep.exists())
        assertFalse(record(old.document.name).exists())
        assertFalse(record(accepted.document.name).exists())
        assertFalse(File(privateDir, "drafts.json").exists())
        assertFalse(rootfs.exists())
    }
}
