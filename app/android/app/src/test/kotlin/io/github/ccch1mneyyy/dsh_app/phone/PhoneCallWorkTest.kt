package io.github.ccch1mneyyy.dsh_app.phone

import java.util.concurrent.CountDownLatch
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import org.junit.Assert.*
import org.junit.Test

class PhoneCallWorkTest {
    @Test fun successfulCommitPreventsALaterTimeoutAndEarlyWakeupDoesNotExpire() {
        var remaining = 10L
        var expirations = 0
        val work = PhoneCallWork({ "success" }, { remaining }, { expirations++; "timeout" })
        assertNull(work.expire())
        assertEquals("success", work.run())
        remaining = 0L
        assertNull(work.expire())
        assertEquals(0, expirations)
    }

    @Test fun actualSchedulerPublishesAnAlreadyDueReplyAndRetainsTheBodyForDrain() {
        val executor = ScheduledThreadPoolExecutor(1).apply { removeOnCancelPolicy = true }
        val delivered = CountDownLatch(1)
        val reply = java.util.concurrent.atomic.AtomicReference<String>()
        var bodies = 0
        val work = PhoneCallWork({ bodies++; "late" }, { 0L }, { "timeout" })
        try {
            work.schedule(executor) { reply.set(it); delivered.countDown() }
            assertTrue(delivered.await(5, TimeUnit.SECONDS))
            assertEquals("timeout", reply.get())
            assertEquals(0, bodies)
            assertNull(work.run())
            assertEquals(1, bodies)
        } finally { executor.shutdownNow() }
    }

    @Test fun numberedPublicationRequiresTheSameEncodedOutputAndNeverReplacesTheChosenReply() {
        for (stage in listOf("readable_error", "replacement", "throws", "different_line")) {
            var registrations = 0
            var releases = 0
            val ticket = PhoneReplyCommit()
            val server = McpServer(emptyList(), { _, _, _ ->
                val screen = ToolOutput("numbered", isError = true)
                PhoneCallWork.registerReturned(screen) {
                    registrations++
                    if (stage == "throws") throw IllegalStateException("retired driver")
                }
                PhoneCallWork.holdUntilReply { releases++ }.invoke()
                if (stage == "replacement") ToolOutput("replacement") else screen
            })
            val work = PhoneCallWork({
                val line = server.runCall(3, "screen", emptyMap(), null, nativeReplyCommit = ticket)
                assertEquals(0, registrations)
                assertEquals(0, releases)
                if (stage == "different_line") "replaced after encoding" else line
            }, { 1L }, { "timeout" }, ticket)
            val line = checkNotNull(work.run())
            assertTrue(line.contains(when (stage) {
                "replacement" -> "replacement"
                "different_line" -> "replaced after encoding"
                else -> "numbered"
            }))
            assertEquals(if (stage == "throws" || stage == "readable_error") 1 else 0, registrations)
            assertEquals(1, releases)
        }
    }

    @Test fun throwingDeferredCleanupCannotDropEitherReplyWinner() {
        for (normal in listOf(false, true)) {
            val ticket = PhoneReplyCommit()
            var published = 0
            var releases = 0
            val server = McpServer(emptyList(), { _, _, _ ->
                val out = ToolOutput("readable screen")
                PhoneCallWork.registerReturned(out) { published++ }
                PhoneCallWork.holdUntilReply {
                    releases++
                    throw IllegalStateException("observer failed during drain")
                }.invoke()
                out
            })
            val work = PhoneCallWork({ server.runCall(1, "screen", emptyMap(), null, nativeReplyCommit = ticket) },
                { if (normal) 1L else 0L }, { "timeout" }, ticket)
            val reply = checkNotNull(work.run())
            if (normal) assertTrue(reply.contains("readable screen")) else assertEquals("timeout", reply)
            assertEquals(if (normal) 1 else 0, published)
            assertEquals(1, releases)
            assertNull(work.expire())
        }
    }

    @Test fun successfulReplyRemovesItsPendingTimerWithoutWaitingForTheDeadline() {
        val executor = ScheduledThreadPoolExecutor(1).apply { removeOnCancelPolicy = true }
        val work = PhoneCallWork({ "success" }, { PhoneCore.MAX_TOTAL_MS }, { "timeout" })
        try {
            work.schedule(executor) { error("unexpected timeout") }
            assertEquals(1, executor.queue.size)
            assertEquals("success", work.run())
            assertTrue(executor.queue.isEmpty())
        } finally { executor.shutdownNow() }
    }

}
