package io.github.ccch1mneyyy.dsh_app.notify

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class XiaomiFocusTest {
    private fun sample(
        kind: LiveContent.Kind = LiveContent.Kind.RUNNING,
        title: String = "Fix private auth token rotation",
        text: String = "Running: git push origin main",
        chip: String? = "Working",
        focusChip: String? = null,
        publicText: String = "DSH is working",
        badgeCount: Int = 0,
    ) = LiveContent(
        kind = kind,
        title = title,
        text = text,
        chip = chip,
        publicText = publicText,
        focusChip = focusChip,
        badgeCount = badgeCount,
    )

    @Suppress("UNCHECKED_CAST")
    private fun parseV2(json: String): Map<String, Any?> =
        (Json.parse(json) as Map<String, Any?>)["param_v2"] as Map<String, Any?>

    @Test fun businessIdStaysStableAcrossAllStates() {
        for (kind in LiveContent.Kind.values()) {
            val v2 = parseV2(XiaomiFocus.param(sample(kind = kind)))
            assertEquals("dsh_live", v2["business"])
        }
    }

    @Test fun shortWordPrefersFocusChipAndNeverClipsEnglishMidWord() {
        assertEquals("Work", XiaomiFocus.shortWord(sample(chip = "Working", focusChip = "Work")))
        assertEquals("待确认", XiaomiFocus.shortWord(sample(chip = "待确认", focusChip = "待确认")))

        // Known >6 char English chips map cleanly without mid-word chopping.
        assertEquals("Work", XiaomiFocus.shortWord(sample(chip = "Working")))
        assertEquals("Think", XiaomiFocus.shortWord(sample(chip = "Thinking")))
        assertEquals("Wait", XiaomiFocus.shortWord(sample(kind = LiveContent.Kind.WAITING, chip = "Approve")))
        assertEquals("Help", XiaomiFocus.shortWord(sample(chip = "Helpers")))
        assertEquals("Tidy", XiaomiFocus.shortWord(sample(chip = "Tidying")))

        // Unknown >6 char single English word falls back cleanly to kind word, never "Orches".
        assertEquals("Run", XiaomiFocus.shortWord(sample(kind = LiveContent.Kind.RUNNING, chip = "Orchestrating")))
        assertEquals("Wait", XiaomiFocus.shortWord(sample(kind = LiveContent.Kind.WAITING, chip = "Verification")))

        // Multi-word English takes first whole short word.
        assertEquals("Fix", XiaomiFocus.shortWord(sample(chip = "Fix login bug")))

        // CJK chips stay concise within 6 chars.
        assertEquals("修一下非常长", XiaomiFocus.shortWord(sample(chip = null, title = "修一下非常长的登录页面")))
    }

    @Test fun lockScreenRedactsTitleTextAndActions() {
        val secret = sample(
            kind = LiveContent.Kind.WAITING,
            title = "Secret Salary Spreadsheet",
            text = "Run: rm -rf /tmp/secret-key",
            chip = null,
            focusChip = null,
            publicText = "DSH is waiting for you",
        )
        val actions = listOf(
            XiaomiFocus.ActionRef("${XiaomiFocus.ACTION_PREFIX}0", "Decline"),
            XiaomiFocus.ActionRef("${XiaomiFocus.ACTION_PREFIX}1", "Allow once"),
        )
        val json = XiaomiFocus.param(secret, locked = true, protocolVersion = 3, actions = actions)
        assertFalse(json.contains("Secret Salary"))
        assertFalse(json.contains("secret-key"))
        assertFalse(json.contains("Allow once"))
        assertFalse(json.contains("Decline"))

        val v2 = parseV2(json)
        assertEquals(3L, v2["protocol"])
        assertEquals("Wait", v2["aodTitle"])
        assertEquals("DSH is waiting for you", v2["ticker"])
        assertNull(v2["actions"])
        val base = v2["baseInfo"] as Map<*, *>
        assertEquals(AppStrings.APP_NAME, base["title"])
        assertEquals("DSH is waiting for you", base["content"])
    }

    @Test fun unlockedTemplateIncludesProtocolBadgeAndCappedActions() {
        val actions = listOf(
            XiaomiFocus.ActionRef("${XiaomiFocus.ACTION_PREFIX}0", "拒绝"),
            XiaomiFocus.ActionRef("${XiaomiFocus.ACTION_PREFIX}1", "允许本次"),
            XiaomiFocus.ActionRef("${XiaomiFocus.ACTION_PREFIX}2", "忽略"),
        )
        val json = XiaomiFocus.param(
            sample(kind = LiveContent.Kind.WAITING, focusChip = "待确认", badgeCount = 2),
            locked = false,
            protocolVersion = 3,
            actions = actions,
        )
        val v2 = parseV2(json)
        assertEquals(3L, v2["protocol"])
        val island = v2["param_island"] as Map<*, *>
        val big = island["bigIslandArea"] as Map<*, *>
        val right = big["textInfo"] as Map<*, *>
        assertEquals("+2", right["title"])

        val focusActions = v2["actions"] as List<*>
        assertEquals(2, focusActions.size)
        val first = focusActions[0] as Map<*, *>
        assertEquals(0L, first["type"])
        assertEquals("${XiaomiFocus.ACTION_PREFIX}0", first["action"])
        assertEquals("拒绝", first["actionTitle"])
        val second = focusActions[1] as Map<*, *>
        assertEquals("${XiaomiFocus.ACTION_PREFIX}1", second["action"])
        assertEquals("允许本次", second["actionTitle"])
    }

    @Test fun protocolVersionIsClampedAndByteCapHoldsWithActions() {
        val huge = sample(
            kind = LiveContent.Kind.WAITING,
            title = "标".repeat(LiveContent.TITLE_MAX),
            text = "文".repeat(4000),
            focusChip = "待确认",
        )
        val actions = listOf(
            XiaomiFocus.ActionRef("${XiaomiFocus.ACTION_PREFIX}0", "拒绝"),
            XiaomiFocus.ActionRef("${XiaomiFocus.ACTION_PREFIX}1", "允许本次"),
        )
        val json = XiaomiFocus.param(huge, locked = false, protocolVersion = 9, actions = actions)
        assertTrue(json.toByteArray(Charsets.UTF_8).size <= XiaomiFocus.PARAM_MAX_BYTES)
        val v2 = parseV2(json)
        assertEquals(3L, v2["protocol"])
        assertEquals(1L, parseV2(XiaomiFocus.param(sample(), protocolVersion = 0))["protocol"])
    }
}
