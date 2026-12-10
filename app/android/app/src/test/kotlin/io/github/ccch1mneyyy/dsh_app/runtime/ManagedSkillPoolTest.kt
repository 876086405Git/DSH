package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import java.nio.file.Files
import java.nio.file.LinkOption
import org.junit.Assert.*
import org.junit.Test

class ManagedSkillPoolTest {
    private val managed = "---\n# dsh-go:managed\nname: dsh-go-ui\n---\nManaged instructions.\n"

    private fun request(root: File, text: String) = ManagedSkillRequest.parse(
        mapOf(
            "requestId" to "pool-update",
            "expectedRoot" to root.path,
            "expectedToken" to "fixture-only",
            "expectedGeneration" to 1,
            "name" to "dsh-go-ui",
            "files" to mapOf("SKILL.md" to text),
        ),
    )!!

    @Test fun l2sManagedSkillSkipsIdenticalBytesAndOnlyReplacesTheUpdatedName() {
        val base = Files.createTempDirectory("managed-skill-pool-").toFile()
        val root = File(base, "rootfs")
        try {
            assertTrue(File(root, "root/.dsh").mkdirs())
            assertEquals("installed", ManagedSkillInstaller.install(root, request(root, managed)) { true }.result)
            val skill = File(root, "root/.dsh/skills/dsh-go-ui/SKILL.md")
            val original = skill.readBytes()
            assertArrayEquals(managed.toByteArray(), original)
            val backup = File(root, "root/skill-backup.md")
            val pool = File(root, "root/.l2s").apply { assertTrue(mkdirs()) }
            val intermediate = File(pool, ".l2s.SKILL.md0001")
            val backing = File(pool, ".l2s.SKILL.md0001.0002")
            Files.move(skill.toPath(), backing.toPath())
            val intermediateTarget = intermediate.toPath().toAbsolutePath()
            val backingTarget = backing.toPath().toAbsolutePath()
            Files.createSymbolicLink(intermediate.toPath(), backingTarget)
            Files.createSymbolicLink(skill.toPath(), intermediateTarget)
            Files.createSymbolicLink(backup.toPath(), intermediateTarget)
            assertTrue(Files.isRegularFile(backing.toPath(), LinkOption.NOFOLLOW_LINKS))
            assertEquals(intermediateTarget, Files.readSymbolicLink(skill.toPath()))
            assertArrayEquals(original, skill.readBytes())
            assertTrue(backing.setLastModified(1_234_567_000L))
            val modified = backing.lastModified()
            val poolEntries = setOf(intermediate.name, backing.name)
            fun assertPoolUnchanged() {
                assertEquals(intermediateTarget, Files.readSymbolicLink(backup.toPath()))
                assertEquals(backingTarget, Files.readSymbolicLink(intermediate.toPath()))
                assertArrayEquals(original, backup.readBytes())
                assertArrayEquals(original, backing.readBytes())
                assertEquals(modified, backing.lastModified())
                assertEquals(poolEntries, pool.list()!!.toSet())
                assertFalse(root.walkTopDown().any { it.name.endsWith(".dsh-go-tmp") })
            }
            assertPoolUnchanged()

            assertEquals("unchanged", ManagedSkillInstaller.install(root, request(root, managed)) { true }.result)
            assertEquals(intermediateTarget, Files.readSymbolicLink(skill.toPath()))
            assertArrayEquals(original, skill.readBytes())
            assertPoolUnchanged()

            val updated = "${managed}Updated instructions.\n"
            assertEquals("updated", ManagedSkillInstaller.install(root, request(root, updated)) { true }.result)
            assertEquals(updated, skill.readText())
            assertTrue(Files.isRegularFile(skill.toPath(), LinkOption.NOFOLLOW_LINKS))
            assertPoolUnchanged()
        } finally {
            base.deleteRecursively()
        }
    }

    @Test fun aPoolBackedUserOwnedSkillRemainsUntouched() = withRoot { base, root ->
        val skill = installed(root)
        val userText = managed.replace("# dsh-go:managed", "# user-owned")
        val pool = pool(root, "SKILL.md", userText)
        Files.delete(skill.toPath())
        pool.link(skill)
        assertEquals(userText, skill.readText())

        val outcome = ManagedSkillInstaller.install(root, request(root, "${managed}New content.\n")) { true }
        assertEquals("userOwned", outcome.result)
        assertEquals(pool.intermediateTarget, Files.readSymbolicLink(skill.toPath()))
        assertEquals(userText, skill.readText())
        pool.assertUnchanged()
        assertTrue(temporaryPaths(base).isEmpty())
    }

    @Test fun anOrdinaryEscapedSkillLinkRemainsUntouched() = withRoot { base, root ->
        val skill = installed(root)
        val outside = File(base, "outside/managed.md").apply { parentFile!!.mkdirs(); writeText(managed) }
        assertTrue(outside.setLastModified(1_234_567_000L))
        val modified = outside.lastModified()
        val target = outside.toPath().toAbsolutePath()
        Files.delete(skill.toPath())
        Files.createSymbolicLink(skill.toPath(), target)
        assertEquals(managed, skill.readText())

        val outcome = ManagedSkillInstaller.install(root, request(root, "${managed}New content.\n")) { true }
        assertEquals("userOwned", outcome.result)
        assertEquals(target, Files.readSymbolicLink(skill.toPath()))
        assertEquals(managed, outside.readText())
        assertEquals(modified, outside.lastModified())
        assertTrue(temporaryPaths(base).isEmpty())
    }

    @Test fun anEscapedParentCannotPublishAFileEvenWhenItsLeafUsesThePool() = withRoot { base, root ->
        val skill = installed(root)
        val outside = File(base, "outside").apply { assertTrue(mkdirs()) }
        val externalLeaf = File(outside, "data.txt")
        val pool = pool(root, "data.txt", "Original data.\n")
        pool.link(externalLeaf)
        val parent = File(skill.parentFile, "nested")
        val parentTarget = outside.toPath().toAbsolutePath()
        Files.createSymbolicLink(parent.toPath(), parentTarget)
        assertEquals("Original data.\n", File(parent, "data.txt").readText())
        val update = ManagedSkillRequest.parse(
            mapOf(
                "requestId" to "parent-boundary",
                "expectedRoot" to root.path,
                "expectedToken" to "fixture-only",
                "expectedGeneration" to 1,
                "name" to "dsh-go-ui",
                "files" to linkedMapOf("SKILL.md" to managed, "nested/data.txt" to "New data.\n"),
            ),
        )!!

        val outcome = ManagedSkillInstaller.install(root, update) { true }
        assertEquals("userOwned", outcome.result)
        assertEquals(parentTarget, Files.readSymbolicLink(parent.toPath()))
        assertEquals(pool.intermediateTarget, Files.readSymbolicLink(externalLeaf.toPath()))
        assertEquals("Original data.\n", externalLeaf.readText())
        assertEquals(setOf("data.txt"), outside.list()!!.toSet())
        assertEquals(managed, skill.readText())
        pool.assertUnchanged()
        assertTrue(temporaryPaths(base).isEmpty())
    }

    @Test fun aPreexistingStagingLinkToThePoolIsRejectedWithoutWritingThroughIt() = withRoot { base, root ->
        val skill = installed(root)
        val pool = pool(root, "staging", "Keep this pooled staging content.\n")
        val staging = File(skill.path + ".dsh-go-tmp")
        val target = pool.backing.toPath().toAbsolutePath()
        Files.createSymbolicLink(staging.toPath(), target)
        assertEquals("Keep this pooled staging content.\n", staging.readText())

        val outcome = ManagedSkillInstaller.install(root, request(root, "${managed}New content.\n")) { true }
        assertEquals("userOwned", outcome.result)
        assertEquals(target, Files.readSymbolicLink(staging.toPath()))
        assertEquals(managed, skill.readText())
        assertTrue(Files.isRegularFile(skill.toPath(), LinkOption.NOFOLLOW_LINKS))
        pool.assertUnchanged()
        assertEquals(setOf(staging.absolutePath), temporaryPaths(base))
    }

    private fun withRoot(block: (File, File) -> Unit) {
        val base = Files.createTempDirectory("managed-skill-boundary-").toFile()
        val root = File(base, "rootfs")
        try {
            assertTrue(File(root, "root/.dsh").mkdirs())
            block(base, root)
        } finally {
            base.deleteRecursively()
        }
    }

    private fun installed(root: File): File {
        assertEquals("installed", ManagedSkillInstaller.install(root, request(root, managed)) { true }.result)
        return File(root, "root/.dsh/skills/dsh-go-ui/SKILL.md").also { assertEquals(managed, it.readText()) }
    }

    private fun pool(root: File, stem: String, text: String): PoolFixture {
        val directory = File(root, "root/.l2s").apply { assertTrue(mkdirs()) }
        val intermediate = File(directory, ".l2s.${stem}0001")
        val backing = File(directory, ".l2s.${stem}0001.0002").apply { writeText(text) }
        val backup = File(root, "root/backup-$stem")
        Files.createSymbolicLink(intermediate.toPath(), backing.toPath().toAbsolutePath())
        Files.createSymbolicLink(backup.toPath(), intermediate.toPath().toAbsolutePath())
        assertTrue(backing.setLastModified(1_234_567_000L))
        return PoolFixture(directory, intermediate, backing, backup, text.toByteArray(), backing.lastModified())
            .also { it.assertUnchanged() }
    }

    private class PoolFixture(
        val directory: File,
        val intermediate: File,
        val backing: File,
        val backup: File,
        val original: ByteArray,
        val modified: Long,
    ) {
        val intermediateTarget get() = intermediate.toPath().toAbsolutePath()

        fun link(file: File) { Files.createSymbolicLink(file.toPath(), intermediateTarget) }

        fun assertUnchanged() {
            assertEquals(intermediateTarget, Files.readSymbolicLink(backup.toPath()))
            assertEquals(backing.toPath().toAbsolutePath(), Files.readSymbolicLink(intermediate.toPath()))
            assertTrue(Files.isRegularFile(backing.toPath(), LinkOption.NOFOLLOW_LINKS))
            assertArrayEquals(original, backing.readBytes())
            assertArrayEquals(original, backup.readBytes())
            assertEquals(modified, backing.lastModified())
            assertEquals(setOf(intermediate.name, backing.name), directory.list()!!.toSet())
        }
    }

    private fun temporaryPaths(base: File): Set<String> = Files.walk(base.toPath()).use { entries ->
        entries.iterator().asSequence().filter { it.fileName.toString().endsWith(".dsh-go-tmp") }
            .map { it.toString() }.toSet()
    }
}
