package io.github.ccch1mneyyy.dsh_app.phone.skills

import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillImportTest {
    @get:Rule val folder = TemporaryFolder()
    private val root get() = File(folder.root, "rootfs")
    private val privateDir get() = File(folder.root, "native")
    private val name = "phone-forward-chat-record"
    private val markdown = """
        ---
        name: $name
        display: "多群转发聊天记录"
        description: "在聊天应用里转发已有消息。"
        whenToUse: "需要转发消息时。"
        apps: ["com.example.chat"]
        source: learned
        state: active
        learned-from: fake/7
        disable-model-invocation: false
        user-invocable: true
        ---

        ## 前提
        打开源聊天。

        ## 流程
        选中消息，核对目标群再确认。

        ## 容易出错的地方
        不要猜群名，例如「私人群」。

        ## 怎样算办成
        逐群核对结果。

        ## 什么时候停下交给你
        目标不明时停下。
    """.trimIndent()

    private fun store(): PhoneSkillStore {
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, privateDir, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
    }

    private fun error(code: String, action: () -> Unit) {
        try { action(); fail("Expected $code") } catch (e: PhoneSkillProblem) { assertEquals(code, e.code) }
    }

    @Test fun previewHasNoSideEffectsAndImportUsesExactlyTheReviewedProcedureAsATrial() {
        val s = store()
        val runs = PhoneSkillRuns(PhoneTaskTrace())
        val service = PhoneSkillService(runs, { false }, {}, { false }, { "" }, { fail("Unexpected event") })
        val args = mapOf("markdown" to ("\uFEFF" + markdown.replace("\n", "\r\n")))
        val preview = service.ui("skills.previewImport", args, s)
        assertEquals(listOf("com.example.chat"), preview["apps"])
        assertTrue((preview["sections"] as Map<*, *>)["pitfalls"].toString().contains("<参数>"))
        assertFalse(privateDir.exists())
        assertFalse(File(root, "root/.dsh/skills").exists())

        val result = service.ui("skills.importMarkdown", args, s)
        assertEquals(preview["sections"], result["sections"])
        assertEquals("trial", result["state"])
        assertEquals("written", result["source"])
        assertFalse(result.containsKey("learnedFrom"))
        assertEquals(false, result["hasScript"])
        val installed = store().list().skills.single()
        assertEquals(name, installed.document.name)
        assertEquals(0L, installed.status.uses)
        val mirror = File(root, "root/.dsh/skills/$name/SKILL.md").readText()
        assertFalse(mirror.contains("私人群"))
        assertEquals("false", PhoneSkillDocument.metadata(mirror)["user-invocable"])
        assertEquals("true", PhoneSkillDocument.metadata(mirror)["disable-model-invocation"])
    }

    @Test fun importLeavesExistingRecordsGuestFilesAndDraftsUntouched() {
        val store = store()
        val installed = store.importMarkdown(markdown)
        error("duplicate") { store.importMarkdown(markdown.replace("打开源聊天", "改写源聊天")) }
        assertEquals(installed.body, store.get(name).body)

        val draftName = "phone-draft"
        val draft = store.putDraft(installed.document.copy(name = draftName), PhoneSkillOrigin("chat", 1))
        error("duplicate") { store.importMarkdown(markdown.replace(name, draftName)) }
        assertEquals(draft.id, store.list().drafts.single().id)

        val guestName = "phone-existing"
        val guest = File(root, "root/.dsh/skills/$guestName/SKILL.md")
        guest.parentFile!!.mkdirs()
        guest.writeText("Existing file")
        error("duplicate") { store.importMarkdown(markdown.replace(name, guestName)) }
        assertEquals("Existing file", guest.readText())

        store.delete(name)
        val reimported = store.importMarkdown(markdown.replace("打开源聊天", "改写源聊天"))
        assertEquals("改写源聊天。", reimported.document.sections["entry"])
        assertEquals(1, reimported.history.size)
    }

    @Test fun importRejectsInvalidOrSensitiveFilesWithoutCreatingRecords() {
        val store = store()
        error("invalid") { store.importMarkdown(markdown.replace(name, "../escape")) }
        error("invalid") { store.importMarkdown(markdown.replace("## 流程", "## Other")) }
        error("invalid") { store.importMarkdown(markdown.replace("whenToUse:", "when-to-use: Once\nwhenToUse:")) }
        error("invalid") { store.importMarkdown(markdown + " ".repeat(32 * 1024)) }
        val withBareHeader = markdown.replace(Regex("(?m)^(source|state|learned-from|disable-model-invocation|user-invocable):.*\n"), "")
        val atLimit = withBareHeader.replace("在聊天应用里转发已有消息。",
            "a".repeat(32 * 1024 - withBareHeader.length + "在聊天应用里转发已有消息。".length))
        error("invalid") { store.previewImport(atLimit) }
        error("sensitive") { store.importMarkdown(markdown.replace("打开源聊天。", "输入密码。")) }
        assertFalse(privateDir.exists())
    }
}
