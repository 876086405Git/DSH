package io.github.ccch1mneyyy.dsh_app.notify

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveContentTest {
    private val running = mapOf(
        "kind" to "running",
        "title" to "修一下登录页",
        "text" to "正在工作 · 2 个对话在跑",
        "chip" to "工作中",
        "publicText" to "DSH 正在工作",
        "sinceMs" to 1_793_000_000_000L,
        "packId" to "deepy",
        "mood" to "working",
        "sessionId" to "s1",
        "host" to "{\"kind\":\"local\",\"id\":\"local\"}",
    )

    @Test fun readsTheAgentsActivity() {
        val c = LiveContent.fromMap(running)!!
        assertEquals(LiveContent.Kind.RUNNING, c.kind)
        assertEquals("修一下登录页", c.title)
        assertEquals("工作中", c.chip)
        assertEquals(1_793_000_000_000L, c.sinceMs)
        assertEquals("deepy", c.packId)
        assertEquals("s1", c.sessionId)
        assertTrue(c.busy)
        assertFalse(c.ending)
        assertTrue(c.canStop)
        assertFalse(c.canApprove)
        assertTrue(c.hasActiveRuns)
        assertEquals(0, c.badgeCount)
    }

    @Test fun readsWireContractFieldsFromNestedAndTopLevelExtras() {
        val topLevel = mapOf(
            "focusChip" to "Wait",
            "requestId" to "req-42",
            "approveLabel" to "Allow",
            "declineLabel" to "Deny",
            "hasActiveRuns" to true,
            "accentArgb" to 0xFF4D6BFE.toInt(),
            "badgeCount" to 3,
            "locale" to "en",
        )
        val waiting = LiveContent.fromMap(
            running + ("kind" to "waiting") + ("chip" to "Approve"),
            topLevel,
        )!!
        assertEquals("Wait", waiting.focusChip)
        assertEquals("req-42", waiting.requestId)
        assertEquals("Allow", waiting.approveLabel)
        assertEquals("Deny", waiting.declineLabel)
        assertTrue(waiting.hasActiveRuns)
        assertEquals(0xFF4D6BFE.toInt(), waiting.accentArgb)
        assertEquals(3, waiting.badgeCount)
        assertEquals("en", waiting.locale)
        assertTrue(waiting.canApprove)
        assertFalse(waiting.canStop)

        // Nested fields take precedence over top-level extras when both are present, and unsigned 32-bit Longs convert cleanly.
        val overridden = LiveContent.fromMap(
            running + ("kind" to "waiting") + ("focusChip" to "待确认") + ("badgeCount" to 1),
            topLevel + ("accentArgb" to 0xFF4D6BFEL),
        )!!
        assertEquals("待确认", overridden.focusChip)
        assertEquals(1, overridden.badgeCount)
        assertEquals("req-42", overridden.requestId)
        assertEquals(0xFF4D6BFE.toInt(), overridden.accentArgb)
    }

    @Test fun requestIdOnlyAppliesToWaitingKind() {
        val c = LiveContent.fromMap(running + ("requestId" to "req-1"))!!
        assertNull(c.requestId)
        assertFalse(c.canApprove)
    }

    @Test fun canStopFollowsDartEligibilityFlagAndNonBlankTarget() {
        // Legacy callers omitting canStop default to allowed when host & sessionId are present.
        val defaultAllowed = LiveContent.fromMap(running)!!
        assertTrue(defaultAllowed.stopAllowed)
        assertTrue(defaultAllowed.canStop)

        // Explicit top-level canStop = false suppresses the Stop action and participates in equality.
        val blockedTopLevel = LiveContent.fromMap(running, mapOf("canStop" to false))!!
        assertFalse(blockedTopLevel.stopAllowed)
        assertFalse(blockedTopLevel.canStop)
        assertNotEquals(defaultAllowed, blockedTopLevel)

        // Explicit nested canStop = false also suppresses Stop.
        val blockedNested = LiveContent.fromMap(running + ("canStop" to false))!!
        assertFalse(blockedNested.canStop)

        // Blank host or sessionId suppresses Stop even when canStop = true.
        val blankHost = LiveContent.fromMap(running + ("host" to "   "), mapOf("canStop" to true))!!
        assertFalse(blankHost.canStop)
        val blankSession = LiveContent.fromMap(running + ("sessionId" to "   "), mapOf("canStop" to true))!!
        assertFalse(blankSession.canStop)
    }

    @Test fun equalityTracksAccentRequestBadgeFocusChipAndLocale() {
        val base = LiveContent.fromMap(running + ("kind" to "waiting") + ("requestId" to "r1"))!!
        assertNotEquals(base, base.copy(accentArgb = 0xFF123456.toInt()))
        assertNotEquals(base, base.copy(requestId = "r2"))
        assertNotEquals(base, base.copy(badgeCount = 2))
        assertNotEquals(base, base.copy(focusChip = "Wait"))
        assertNotEquals(base, base.copy(locale = "en"))
    }

    @Test fun acceptsAllSixSupportedLocalesAndRejectsUnknown() {
        for (lang in listOf("zh", "en", "ja", "ru", "es", "ko")) {
            val c = LiveContent.fromMap(running, mapOf("locale" to lang))!!
            assertEquals(lang, c.locale)
        }
        assertEquals("zh", LiveContent.fromMap(running, mapOf("locale" to "zh-Hans"))!!.locale)
        assertNull(LiveContent.fromMap(running, mapOf("locale" to "system"))!!.locale)
        assertNull(LiveContent.fromMap(running, mapOf("locale" to "fr"))!!.locale)
    }

    @Test fun derivesNotifyGroupMatchingDartFormat() {
        val local = LiveContent.fromMap(running)!!
        assertEquals("local:local|s1", local.notifyGroup())
        val ssh = LiveContent.fromMap(running + ("host" to "{\"kind\":\"ssh\",\"id\":\"lab\"}") + ("sessionId" to "r9"))!!
        assertEquals("ssh:lab|r9", ssh.notifyGroup())
        assertEquals("live|s1", LiveContent.groupFor("plain-host", "s1"))
    }

    @Test fun rejectsWhatDartNeverSends() {
        assertNull(LiveContent.fromMap(null))
        assertNull(LiveContent.fromMap(running - "title"))
        assertNull(LiveContent.fromMap(running + ("title" to "  ")))
        assertNull(LiveContent.fromMap(running + ("kind" to "sleeping")))
        // Phone control is native's alone: Dart can't post a 「正在操作手机」.
        assertNull(LiveContent.fromMap(running + ("kind" to "phone")))
    }

    @Test fun noPetAndNoClockAreReadAsNone() {
        val c = LiveContent.fromMap(running + ("packId" to "none") + ("sinceMs" to 0) + ("badgeCount" to -4))!!
        assertNull(c.packId)
        assertNull(c.sinceMs)
        assertEquals(0, c.badgeCount)
    }

    @Test fun longTextIsCut() {
        val c = LiveContent.fromMap(running + ("title" to "长".repeat(500)) + ("chip" to "很长很长很长很长很长的胶囊"))!!
        assertEquals(LiveContent.TITLE_MAX, c.title.length)
        assertEquals(LiveContent.CHIP_MAX, c.chip!!.length)
    }

    @Test fun aRunsChipShowsItsClockAndTheRestTheirWords() {
        val run = LiveContent.fromMap(running)!!
        assertNull(run.chipWords)
        assertEquals("工作中", run.copy(sinceMs = null).chipWords)
        assertEquals("待确认", run.copy(kind = LiveContent.Kind.WAITING, chip = "待确认").chipWords)
        val done = run.copy(kind = LiveContent.Kind.DONE, chip = "完成")
        assertEquals("完成", done.chipWords)
        assertTrue(done.ending)
        assertFalse(done.busy)
    }

    @Test fun phoneControlOutranksTheAgent() {
        val agent = LiveContent.fromMap(running)!!
        val phone = LiveContent(LiveContent.Kind.PHONE, "DSH 正在操作手机", "点击「发送」", "操作中", "DSH 正在操作手机")
        assertSame(phone, LiveContent.pick(phone, agent))
        assertSame(agent, LiveContent.pick(null, agent))
        assertNull(LiveContent.pick(null, null))
    }

    @Test fun xiaomiFocusTemplate() {
        val c = LiveContent.fromMap(running + ("kind" to "waiting") + ("chip" to "待确认") + ("text" to "运行：git push"))!!
        @Suppress("UNCHECKED_CAST")
        val v2 = (Json.parse(XiaomiFocus.param(c)) as Map<String, Any?>)["param_v2"] as Map<String, Any?>
        assertEquals(XiaomiFocus.BUSINESS_ID, v2["business"])
        assertEquals(true, v2["updatable"])
        assertEquals(false, v2["enableFloat"])
        assertEquals("待确认", v2["aodTitle"])
        @Suppress("UNCHECKED_CAST")
        val island = v2["param_island"] as Map<String, Any?>
        val big = (island["bigIslandArea"] as Map<*, *>)["imageTextInfoLeft"] as Map<*, *>
        assertEquals(XiaomiFocus.PIC_ICON, (big["picInfo"] as Map<*, *>)["pic"])
        assertEquals("待确认", (big["textInfo"] as Map<*, *>)["title"])
        val base = v2["baseInfo"] as Map<*, *>
        assertEquals("修一下登录页", base["title"])
        assertEquals("运行：git push", base["content"])
    }

    @Test fun xiaomiFocusTemplateStaysWithinItsCap() {
        val huge = LiveContent(LiveContent.Kind.WAITING, "题".repeat(LiveContent.TITLE_MAX), "字".repeat(5000), "待确认", "x")
        val json = XiaomiFocus.param(huge)
        assertTrue(json.toByteArray(Charsets.UTF_8).size <= XiaomiFocus.PARAM_MAX_BYTES)
        Json.parse(json)
    }
}
