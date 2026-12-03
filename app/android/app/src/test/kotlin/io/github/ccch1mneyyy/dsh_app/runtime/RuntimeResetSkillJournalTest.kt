package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

class RuntimeResetSkillJournalTest {
    private val files = Files.createTempDirectory("reset-skill-journal").toFile()
    private val base = File(files, "runtime")
    private val retired = File(files, "runtime.reset")
    private val keep = File(files, "runtime-keep")
    private val record = File(files, "phone-skills/records/phone-open-notes.json")
    private val skillPath = "root/.dsh/skills/phone-open-notes/SKILL.md"
    private val keptSkill get() = File(keep, skillPath)

    @After fun cleanUp() { files.deleteRecursively() }

    private fun keepSkillsWithoutReinstalling() {
        File(base, "rootfs/$skillPath").apply { parentFile.mkdirs(); writeText("guest skill fixture") }
        record.apply { parentFile.mkdirs(); writeText("private authority fixture") }
        retireRuntime(base, retired, keep, ResetKeep.UI_AND_SKILLS.paths, sync = {})
        assertFalse(base.exists())
        assertFalse(retired.exists())
        assertPreserved()
    }

    private fun assertPreserved() {
        assertEquals("guest skill fixture", keptSkill.readText())
        assertEquals("private authority fixture", record.readText())
    }

    private class PublishedResetInterrupted : RuntimeException()

    @Test fun aNoRuntimeResetPublishesItsChoiceBeforeDiscardingKeptSkills() {
        keepSkillsWithoutReinstalling()
        val interruptedBase = object : File(base.path) {
            override fun renameTo(destination: File): Boolean {
                if (!super.renameTo(destination)) return false
                throw PublishedResetInterrupted()
            }
        }
        // Exercise retireRuntime itself, stopping immediately after its real publication rename.
        assertThrows(PublishedResetInterrupted::class.java) {
            retireRuntime(interruptedBase, retired, keep, emptyList(), sync = {})
        }
        assertFalse(base.exists())
        assertTrue(retired.isDirectory)
        assertEquals("", File(retired, "reset.keep").readText())
        assertPreserved()

        // The next installation consumes the published choice before restoring a fresh rootfs.
        settleReset(base, retired, keep, sync = {})
        assertFalse(retired.exists())
        assertFalse(keep.exists())
        assertFalse(File(files, "phone-skills").exists())
        val rootfs = File(base, "rootfs").apply { mkdirs() }
        restoreKept(keep, rootfs)
        assertFalse(File(rootfs, skillPath).exists())
    }

    @Test fun aFailedNoRuntimeRetirementPreservesThePreviousKeepAndPrivateAuthority() {
        keepSkillsWithoutReinstalling()
        val refusingBase = object : File(base.path) {
            override fun renameTo(destination: File): Boolean = false
        }
        assertThrows(IllegalStateException::class.java) {
            retireRuntime(refusingBase, retired, keep, emptyList(), sync = {})
        }
        assertFalse(retired.exists())
        assertFalse(File(base, "reset.keep").exists())
        assertPreserved()

        // This reset never published a choice; installation can still restore the earlier keep.
        settleReset(base, retired, keep, sync = {})
        val rootfs = File(base, "rootfs").apply { mkdirs() }
        restoreKept(keep, rootfs)
        assertEquals("guest skill fixture", File(rootfs, skillPath).readText())
        assertEquals("private authority fixture", record.readText())
    }
}
