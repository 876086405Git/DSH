package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermission
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillClosedControlStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val pkg = "example.shop"
    private val native get() = File(folder.root, "native")
    private val file get() = File(native, "knowledge.json")
    private fun store() = PhoneSkillStore(File(folder.root, "rootfs"), native, { it }, { it }, { 17L })
    private fun group(text: String = "Results") = PhoneSkillPageKnowledge.project("main",
        mapOf("all" to listOf(mapOf("exists" to mapOf("text" to text)),
            mapOf("exists" to mapOf("view_id" to "example:id/search")))))!!

    @Test fun exactVersionOneIsReadOnlyUntilANewFactRequiresVersionTwo() {
        assertTrue(native.mkdir())
        val group = group()
        file.writeText(Json.write(mapOf("version" to 1, "apps" to mapOf(pkg to listOf(group.toMap())))))
        val old = file.readBytes()
        assertEquals(listOf(group.toMap()), store().knowledge(pkg)["groups"])
        assertEquals(emptyList<String>(), store().knowledge(pkg)["closedControls"])
        store().rememberKnowledge(mapOf(pkg to listOf(group)))
        assertArrayEquals(old, file.readBytes())

        store().rememberKnowledge(emptyMap(), mapOf(pkg to listOf("Skip")))

        val disk = Json.parseStrict(file.readText()) as Map<*, *>
        assertEquals(setOf("version", "apps", "closedControls"), disk.keys)
        assertEquals(2L, disk["version"])
        assertEquals(listOf(group.toMap()), store().knowledge(pkg)["groups"])
        assertEquals(listOf("Skip"), store().knowledge(pkg)["closedControls"])
    }

    @Test fun bothSetsSurviveRestartWithoutTurningOneLabelIntoACoexistingGroup() {
        val page = group()
        store().rememberKnowledge(mapOf(pkg to listOf(page)), mapOf(pkg to listOf("Skip", "Not now", "Skip"),
            "example.popup" to listOf("Got it")))
        val original = file.readBytes()
        store().rememberKnowledge(mapOf(pkg to listOf(page, page)), mapOf(pkg to listOf("Not now", "Skip")))
        assertArrayEquals(original, file.readBytes())
        assertEquals(listOf("Not now", "Skip"), store().knowledge(pkg)["closedControls"])
        assertEquals(listOf(page.toMap()), store().knowledge(pkg)["groups"])
        assertEquals(listOf("Got it"), store().knowledge("example.popup")["closedControls"])
        assertEquals(emptyList<Any>(), store().knowledge("example.popup")["groups"])
        val disk = file.readText()
        for (discarded in listOf("traceIndex", "resolved", "owner", "localActions")) assertFalse(disk.contains(discarded))
    }

    @Test fun incompleteOrUnknownDocumentsKeepTheirExactBytesAndRejectBothKindsOfLearning() {
        assertTrue(native.mkdir())
        val cases = listOf(
            "{\"version\":1,\"apps\":{},\"closedControls\":{}}",
            "{\"version\":2,\"apps\":{}}",
            "{\"version\":2,\"closedControls\":{}}",
            "{\"version\":2,\"apps\":{},\"closedControls\":{},\"extra\":true}",
            "{\"version\":3,\"apps\":{},\"closedControls\":{}}",
            "{\"version\":2,\"apps\":{},\"closedControls\":null}",
            "{\"version\":2,\"apps\":{},\"closedControls\":{\"example.shop\":[null]}}",
            "{\"version\":2,\"apps\":{},\"closedControls\":{\"example.shop\":[\" \"]}}",
            "{\"version\":2,\"apps\":{},\"closedControls\":{\"example.shop\":{\"label\":\"Skip\"}}}",
            "{\"version\":2,\"apps\":{},\"closedControls\":{},\"closedControls\":{}}",
        )
        for (text in cases) {
            file.writeText(text)
            val old = file.readBytes()
            assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) { store().knowledge(pkg) }.code)
            assertEquals("invalid", assertThrows(PhoneSkillProblem::class.java) {
                store().rememberKnowledge(mapOf(pkg to listOf(group())), mapOf(pkg to listOf("Skip")))
            }.code)
            assertArrayEquals(old, file.readBytes())
        }
    }

    @Test fun aFailedAtomicPublicationChangesNeitherTableAndCanBeRetried() {
        val first = group()
        val second = group("Updated results")
        store().rememberKnowledge(mapOf(pkg to listOf(first)), mapOf(pkg to listOf("Skip")))
        val old = file.readBytes()
        val path = native.toPath()
        val permissions = Files.getPosixFilePermissions(path)
        try {
            Files.setPosixFilePermissions(path, setOf(PosixFilePermission.OWNER_READ, PosixFilePermission.OWNER_EXECUTE))
            store().rememberKnowledge(mapOf(pkg to listOf(first)), mapOf(pkg to listOf("Skip", "Skip")))
            assertThrows(IOException::class.java) {
                store().rememberKnowledge(mapOf(pkg to listOf(second)), mapOf(pkg to listOf("Not now")))
            }
            assertArrayEquals(old, file.readBytes())
            assertEquals(listOf(first.toMap()), store().knowledge(pkg)["groups"])
            assertEquals(listOf("Skip"), store().knowledge(pkg)["closedControls"])
        } finally { Files.setPosixFilePermissions(path, permissions) }
        store().rememberKnowledge(mapOf(pkg to listOf(second)), mapOf(pkg to listOf("Not now")))
        assertEquals(setOf(first.toMap(), second.toMap()), (store().knowledge(pkg)["groups"] as List<*>).toSet())
        assertEquals(listOf("Not now", "Skip"), store().knowledge(pkg)["closedControls"])
    }

    @Test fun theCombinedCapacityLimitDoesNotPublishOnlyThePageHalf() {
        val first = group()
        store().rememberKnowledge(mapOf(pkg to listOf(first)), mapOf(pkg to listOf("Skip")))
        val old = file.readBytes()
        // Synthetic storage pressure, not a claim that Core produces these control labels.
        val labels = List(140) { "Synthetic control $it " + "x".repeat(250) }
        val problem = assertThrows(PhoneSkillProblem::class.java) {
            store().rememberKnowledge(mapOf(pkg to listOf(group("New page"))), mapOf(pkg to labels))
        }
        assertEquals("limit", problem.code)
        assertArrayEquals(old, file.readBytes())
        assertEquals(listOf(first.toMap()), store().knowledge(pkg)["groups"])
        assertEquals(listOf("Skip"), store().knowledge(pkg)["closedControls"])
    }
}
