package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.ProbeReplyFiles
import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files

class PhoneProbeCommandsTest {
    private fun make(cmd: String, values: Map<String, Any?>): PhoneProbeCommand =
        PhoneProbeCommand.from(cmd, { values[it] as? String }, { values[it] as? Int }, { values[it] == true })

    @Test fun fixedMainCommandsKeepOnlyTheirOwnTypedArguments() {
        val extras = mapOf("sid" to "s14", "id" to 3, "detail" to true, "image" to false, "text" to "fixture",
            "submit" to true, "long" to false, "dir" to "up", "key" to "home", "x" to 12, "y" to 7, "pkg" to "test.app",
            "pages" to 2, "until" to "end", "background" to true, "runId" to "unused", "tool" to "unused")
        val expected = mapOf(
            "screen" to mapOf("detail" to true, "image" to false),
            "tap" to mapOf("screen" to "s14", "id" to 3, "long" to false),
            "type" to mapOf("screen" to "s14", "id" to 3, "text" to "fixture", "submit" to true),
            "scroll" to mapOf("screen" to "s14", "id" to 3, "direction" to "up"),
            "key" to mapOf("key" to "home", "screen" to "s14"),
            "tapxy" to mapOf("observation" to "s14", "x" to 12, "y" to 7),
            "open" to mapOf("app" to "test.app"),
            "collect" to mapOf("screen" to "s14", "list" to 3, "max_pages" to 2, "until" to "end"),
        )
        assertEquals(expected.keys, PhoneProbeCommand.names)
        for ((name, args) in expected) {
            val mapped = make(name, extras)
            assertEquals(if (name == "tapxy") PhoneToolCatalog.TAP_XY else name, mapped.tool)
            assertEquals(name, args, mapped.args)
        }
        for (name in listOf("tap", "type", "collect", "scroll", "key", "tapxy"))
            assertTrue(name, runCatching { make(name, extras + ("sid" to "b1")) }.isFailure)
        assertTrue(runCatching { make("run", extras) }.isFailure)
        assertEquals(mapOf("key" to "back"), make("key", emptyMap()).args)
        assertTrue(runCatching { make("tap", emptyMap()) }.isFailure)
    }

    @Test fun onlyTheCurrentSelectedReplyRemainsInTheFixedPrivateFiles() {
        val dir = Files.createTempDirectory("managed-probe").toFile()
        val files = ProbeReplyFiles(dir)
        val body = File(dir, "last.txt")
        val image = File(dir, "last.jpg")
        var failures = 0
        try {
            files.publish(1, "screen", { 15 }, { failures++ }) { "id=s1" to byteArrayOf(1, 2) }
            assertEquals("seq=1 cmd=screen ms=15\nid=s1\n", body.readText())
            assertArrayEquals(byteArrayOf(1, 2), image.readBytes())
            files.publish(2, "screen", { 19 }, { failures++ }) { "permission refused" to null }
            assertFalse(image.exists())
            assertEquals("seq=2 cmd=screen ms=19\npermission refused\n", body.readText())
            files.publish(3, "screen", { 23 }, { failures++ }) { throw java.io.IOException("private fixture marker") }
            assertEquals(1, failures)
            assertEquals("seq=3 cmd=screen ms=23\nok=false\n", body.readText())
            assertEquals(listOf("last.txt"), dir.list()!!.toList())
        } finally { dir.deleteRecursively() }
    }
    @Test fun anOldBindingCannotReplaceOrDeleteTheReplacementReply() {
        val dir = Files.createTempDirectory("probe-rebind").toFile()
        try {
            for (oldFails in listOf(false, true)) {
                var attached = true
                val old = ProbeReplyFiles(dir) { attached }
                val replacement = ProbeReplyFiles(dir)
                old.publish(1, "screen", { 10 }, {}) {
                    attached = false
                    replacement.publish(2, "screen", { 20 }, {}) { "new owner" to byteArrayOf(2) }
                    if (oldFails) throw java.io.IOException("old call")
                    "old owner" to byteArrayOf(1)
                }
                assertEquals("seq=2 cmd=screen ms=20\nnew owner\n", File(dir, "last.txt").readText())
                assertArrayEquals(byteArrayOf(2), File(dir, "last.jpg").readBytes())
            }
        } finally { dir.deleteRecursively() }
    }

    @Test fun textOnlyDiagnosticAndMaterialCannotPublishFromAnOldBinding() {
        val dir = Files.createTempDirectory("probe-diagnostic").toFile()
        try {
            var attached = true
            val old = ProbeReplyFiles(dir) { attached }
            assertTrue(old.publishText(byteArrayOf(0, 1, 2)))
            assertArrayEquals(byteArrayOf(0, 1, 2), File(dir, "last.txt").readBytes())
            attached = false
            ProbeReplyFiles(dir).publish(9, "screen", { 3 }, {}) { "replacement" to byteArrayOf(9) }
            assertFalse(old.publishText("old diagnostic".toByteArray()))
            assertFalse(old.publishText(byteArrayOf(2, 1, 0)))
            assertEquals("seq=9 cmd=screen ms=3\nreplacement\n", File(dir, "last.txt").readText())
            assertArrayEquals(byteArrayOf(9), File(dir, "last.jpg").readBytes())
        } finally { dir.deleteRecursively() }
    }

    @Test fun diagnosticReturnsOnlyTheNumberedControlActuallyDisplayed() {
        val text = "屏幕 s1\n  [1] 输入 搜索 = \"extra   [9] literal\"   +⚠[2] 按钮 确认\n列表 [3] 项目"
        assertEquals("[1] 输入 搜索 = \"extra   [9] literal\"", ProbeDisplayedRow.find(text, 1))
        assertEquals("+⚠[2] 按钮 确认", ProbeDisplayedRow.find(text, 2))
        assertEquals("列表 [3] 项目", ProbeDisplayedRow.find(text, 3))
        assertNull(ProbeDisplayedRow.find(text, 9))
    }

}
