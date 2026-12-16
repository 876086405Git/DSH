package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LastKnownGoodLockTest {
    private val boot = "1ef10a23-7496-416c-9fd6-4eb65b1bf096"
    private val proc = kotlin.io.path.createTempDirectory("lkg-proc").toFile().apply {
        File(this, "sys/kernel/random").mkdirs()
        File(this, "sys/kernel/random/boot_id").writeText("$boot\n")
        File(this, "4821").mkdirs()
        // Field 22 (starttime) is 31998502; the command name holds a space and a parenthesis.
        File(this, "4821/stat").writeText("4821 (node (x) S 1 4821 4821 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 31998502 0 0\n")
    }

    @Test
    fun legacyRecordWaitsForALiveHolderAndTakesOverAnExitedOne() {
        assertFalse(LastKnownGood.lockHolderExited("4821\n", proc))
        assertTrue(LastKnownGood.lockHolderExited("4822\n", proc))
    }

    @Test
    fun identityRecordWaitsOnlyForTheSameProcess() {
        assertFalse(LastKnownGood.lockHolderExited("4821\n$boot:31998502\n", proc))
        assertTrue(LastKnownGood.lockHolderExited("4821\n$boot:31990000\n", proc))
        assertTrue(LastKnownGood.lockHolderExited("4821\n00000000-0000-0000-0000-000000000000:31998502\n", proc))
        assertTrue(LastKnownGood.lockHolderExited("4822\n$boot:31998502\n", proc))
    }

    @Test
    fun unknownIdentityOrUnreadableRecordKeepsWaiting() {
        assertFalse(LastKnownGood.lockHolderExited("4821\n-\n", proc))
        assertFalse(LastKnownGood.lockHolderExited("", proc))
        assertFalse(LastKnownGood.lockHolderExited("not a pid\n", proc))
    }
}
