package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** A format fixture through the existing Store API, not a native observation fixture. */
class PhoneSkillKnowledgeV2Test {
    @get:Rule val folder = TemporaryFolder()

    @Test fun aVersionTwoDocumentReadsBothIndependentFactSetsWithoutRewritingIt() {
        val pkg = "example.shop"
        val group = mapOf("screen" to "main", "selectors" to listOf(
            mapOf("text" to "Results"), mapOf("view_id" to "example:id/search")))
        val native = File(folder.root, "native").apply { mkdir() }
        val file = File(native, "knowledge.json")
        file.writeText(Json.write(mapOf("version" to 2, "apps" to mapOf(pkg to listOf(group)),
            "closedControls" to mapOf(pkg to listOf("Skip")))))
        val original = file.readBytes()
        val store = PhoneSkillStore(File(folder.root, "rootfs"), native, { it }, { it }, { 17L })

        val reply = store.knowledge(pkg)

        assertEquals(2, reply["version"])
        assertEquals(listOf(group), reply["groups"])
        assertEquals(listOf("Skip"), reply["closedControls"])
        assertArrayEquals(original, file.readBytes())
    }
}
