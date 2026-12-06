package io.github.ccch1mneyyy.dsh_app.phone.background

import org.junit.Assert.assertEquals
import org.junit.Test

class BackgroundDisplayPurposeTest {
    @Test fun taskSurvivesRemovalAndBothMaintenancePathsKeepTheirOriginalFlags() {
        val common = setOf("PUBLIC", "OWN_CONTENT_ONLY", "SUPPORTS_TOUCH", "TRUSTED", "OWN_FOCUS", "STEAL_TOP_FOCUS_DISABLED")
        val destroy = "DESTROY_CONTENT_ON_REMOVAL"
        val presentation = "PRESENTATION"
        val values = (common + destroy + presentation).mapIndexed { index, name -> name to (1 shl index) }.toMap()
        fun check(purpose: BackgroundDisplayPurpose, expected: Set<String>) {
            val resolved = mutableSetOf<String>()
            val flags = purpose.flags { name -> resolved.add(name); values.getValue(name) }
            assertEquals(expected, resolved)
            assertEquals(expected.sumOf(values::getValue), flags)
        }
        check(BackgroundDisplayPurpose.TASK, common)
        check(BackgroundDisplayPurpose.TARGET_SELF_CHECK, common + destroy)
        check(BackgroundDisplayPurpose.INPUT_PROBE, common + destroy + presentation)
    }
}
