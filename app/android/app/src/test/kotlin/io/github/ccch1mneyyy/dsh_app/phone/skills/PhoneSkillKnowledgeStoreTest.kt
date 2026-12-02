package io.github.ccch1mneyyy.dsh_app.phone.skills

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermission
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PhoneSkillKnowledgeStoreTest {
    @get:Rule val folder = TemporaryFolder()
    private val pkg = "example.shop"
    private val native get() = File(folder.root, "native")
    private val file get() = File(native, "knowledge.json")
    private fun store() = PhoneSkillStore(File(folder.root, "rootfs"), native, { it }, { it }, { 17L })
    private fun group(label: String = "Results", screen: String = "main") = PhoneSkillPageKnowledge.project(screen,
        mapOf("all" to listOf(mapOf("exists" to mapOf("text" to label, "role" to "list")),
            mapOf("exists" to mapOf("view_id" to "example:id/search", "role" to "input")))))!!
    private fun invalid(action: () -> Unit) {
        val failure = assertThrows(PhoneSkillProblem::class.java) { action() }
        assertEquals("invalid", failure.code)
    }

    @Test fun missingKnowledgeReadsEmptyWithoutCreatingPrivateFiles() {
        assertEquals(mapOf("version" to 2, "package" to pkg, "groups" to emptyList<Any>(),
            "closedControls" to emptyList<String>()), store().knowledge(pkg))
        assertFalse(native.exists())
    }

    @Test fun setsSurviveRestartAndStaySeparateByPackageAndScreen() {
        val main = group()
        val background = group(screen = "background")
        store().rememberKnowledge(mapOf(pkg to listOf(main, background), "example.other" to listOf(group("Other"))))
        val saved = file.readBytes()
        store().rememberKnowledge(mapOf(pkg to listOf(background, main, main)))
        assertArrayEquals(saved, file.readBytes())
        assertEquals(setOf(main.toMap(), background.toMap()), (store().knowledge(pkg)["groups"] as List<*>).toSet())
        assertEquals(listOf(group("Other").toMap()), store().knowledge("example.other")["groups"])
        assertEquals(emptyList<Any>(), store().knowledge("unknown.app")["groups"])
    }

    @Test fun unknownMalformedAndOversizedFilesAreNotReplacedByLearning() {
        assertTrue(native.mkdir())
        val cases = listOf(
            "{\"version\":2,\"apps\":{}}".toByteArray(),
            "{\"version\":1,\"apps\":{},\"unknown\":true}".toByteArray(),
            "{\"version\":1,\"apps\":{},\"apps\":{}}".toByteArray(),
            "unfinished private file".toByteArray(),
            byteArrayOf(0xc3.toByte(), 0x28),
            ByteArray(PhoneSkillPageKnowledge.MAX_BYTES + 1) { ' '.code.toByte() },
        )
        for (original in cases) {
            file.writeBytes(original)
            invalid { store().knowledge(pkg) }
            invalid { store().rememberKnowledge(mapOf(pkg to listOf(group()))) }
            assertArrayEquals(original, file.readBytes())
            assertEquals(listOf("knowledge.json"), native.list()!!.toList())
        }
    }

    @Test fun directoriesAndLinksArePreservedWithoutFollowingThem() {
        assertTrue(file.mkdirs())
        val kept = File(file, "keep").apply { writeText("user data") }
        invalid { store().knowledge(pkg) }
        invalid { store().rememberKnowledge(mapOf(pkg to listOf(group()))) }
        assertEquals("user data", kept.readText())
        assertTrue(kept.delete()); assertTrue(file.delete())
        val target = File(folder.root, "outside.json").apply { writeText("outside bytes") }
        Files.createSymbolicLink(file.toPath(), target.toPath())
        invalid { store().knowledge(pkg) }
        invalid { store().rememberKnowledge(mapOf(pkg to listOf(group()))) }
        assertTrue(Files.isSymbolicLink(file.toPath()))
        assertEquals("outside bytes", target.readText())
    }

    @Test fun aRealAtomicWriteFailureKeepsTheOldSetAndCanBeRetried() {
        val first = group()
        val second = group("New results")
        store().rememberKnowledge(mapOf(pkg to listOf(first)))
        val original = file.readBytes()
        val path = native.toPath()
        val permissions = Files.getPosixFilePermissions(path)
        try {
            Files.setPosixFilePermissions(path, setOf(PosixFilePermission.OWNER_READ, PosixFilePermission.OWNER_EXECUTE))
            // An identical fact set needs no write, even while the directory cannot publish.
            store().rememberKnowledge(mapOf(pkg to listOf(first, first)))
            assertThrows(IOException::class.java) { store().rememberKnowledge(mapOf(pkg to listOf(second))) }
            assertArrayEquals(original, file.readBytes())
            assertEquals(listOf(first.toMap()), store().knowledge(pkg)["groups"])
        } finally { Files.setPosixFilePermissions(path, permissions) }
        store().rememberKnowledge(mapOf(pkg to listOf(second)))
        val after = file.readBytes()
        store().rememberKnowledge(mapOf(pkg to listOf(second)))
        assertArrayEquals(after, file.readBytes())
        assertEquals(setOf(first.toMap(), second.toMap()), (store().knowledge(pkg)["groups"] as List<*>).toSet())
    }

    @Test fun capacityRefusalKeepsPreviouslyReadableFacts() {
        val first = group()
        store().rememberKnowledge(mapOf(pkg to listOf(first)))
        val original = file.readBytes()
        val more = List(150) { group("Result $it " + "x".repeat(250)) }
        val failure = assertThrows(PhoneSkillProblem::class.java) { store().rememberKnowledge(mapOf(pkg to more)) }
        assertEquals("limit", failure.code)
        assertArrayEquals(original, file.readBytes())
        assertEquals(listOf(first.toMap()), store().knowledge(pkg)["groups"])
    }
}
