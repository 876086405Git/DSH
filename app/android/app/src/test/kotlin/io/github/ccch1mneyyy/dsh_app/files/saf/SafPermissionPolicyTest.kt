package io.github.ccch1mneyyy.dsh_app.files.saf

import org.junit.Assert.*
import org.junit.Test

class SafPermissionPolicyTest {
    @Test fun defaultsAndSshNamesUseExactSegments() {
        assertEquals(0x1ed, SafPermissionPolicy.mode("/root/workspace/dir", true))
        assertEquals(0x1a4, SafPermissionPolicy.mode("/root/workspace/file", false))
        assertEquals(0x1c0, SafPermissionPolicy.mode("/root/.ssh/subdir", true))
        assertEquals(0x180, SafPermissionPolicy.mode("/root/.ssh/id_rsa", false))
        assertEquals(0x1a4, SafPermissionPolicy.mode("/root/.ssh-backup/id_rsa", false))
        assertEquals(0x1c0, SafPermissionPolicy.mode("/usr/lib/.ssh/tool", false, 0x1ff, "#!".toByteArray()))
        assertEquals(0x180, SafPermissionPolicy.mode("/root/.ssh/id_rsa", false, 0x1b6))
    }

    @Test fun sharedLibrariesAndExecutableContentsReceiveReadableExecutableModes() {
        for (path in listOf("/usr/lib/a/libc.so.6", "/lib64/ld-linux.so", "/lib/pkg/lib.so.debug")) {
            assertEquals(path, 0x1ed, SafPermissionPolicy.mode(path, false, 0x180))
        }
        for (path in listOf("/bin/program", "/sbin/program", "/usr/bin/program", "/usr/sbin/program",
            "/usr/local/bin/program", "/usr/lib64/program")) {
            assertEquals(path, 0x1ed, SafPermissionPolicy.mode(path, false, prefix = byteArrayOf(0x7f, 0x45, 0x4c, 0x46)))
            assertEquals(path, 0x1ed, SafPermissionPolicy.mode(path, false, prefix = "#!/bin/sh".toByteArray()))
        }
    }

    @Test fun unrelatedNamesAndPartialMagicDoNotGainExecution() {
        for (path in listOf("/root/workspace/a.txt", "/root/workspace/a.so", "/usr/library/a.so", "/usr/bin-tools/a.so")) {
            assertEquals(path, 0x1a4, SafPermissionPolicy.mode(path, false, prefix = "#!".toByteArray()))
        }
        assertEquals(0x1a4, SafPermissionPolicy.mode("/usr/lib/readme.txt", false))
        assertEquals(0x1a4, SafPermissionPolicy.mode("/usr/bin/data", false, prefix = byteArrayOf(0x7f, 0x45, 0x4c)))
        assertEquals(0x1a4, SafPermissionPolicy.mode("/usr/bin/data", false, prefix = byteArrayOf(0x7f, 0x45, 0x4c, 0)))
        assertEquals(0x1a4, SafPermissionPolicy.mode("/usr/bin/data", false, prefix = "#".toByteArray()))
    }

    @Test fun ordinaryReplacementPreservesSpecialAndOwnerBits() {
        assertEquals(0x9ed, SafPermissionPolicy.mode("/root/workspace/program", false, 0x9ed))
        assertEquals(0, SafPermissionPolicy.mode("/root/workspace/locked", false, 0))
        assertEquals(0x180, SafPermissionPolicy.mode("/root/workspace/private", false, 0x8180))
    }

    @Test fun allStandardOpenModesHaveExplicitPreservationRules() {
        assertFalse(SafOpenMode.parse("r").writable)
        for (mode in listOf("wa", "rw")) assertTrue(SafOpenMode.parse(mode).preserve)
        for (mode in listOf("w", "wt", "rwt")) assertFalse(SafOpenMode.parse(mode).preserve)
        assertTrue(SafOpenMode.parse("wa").append)
        for (mode in listOf("", "r+", "a", "w+", "rwtw")) {
            try { SafOpenMode.parse(mode); fail(mode) } catch (_: IllegalArgumentException) { }
        }
    }
}
