package io.github.ccch1mneyyy.dsh_app.root

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.*
import org.junit.Test
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.io.PrintWriter
import java.net.Socket
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class RootHostBridgeTest {
    private class FakeBackend : RootHostBridge.Backend {
        @Volatile var unlocked = true
        @Volatile var bridgeEnabled = true
        @Volatile var locked = false
        @Volatile var policy = RootApprovalPolicy.ASK_EVERY_TIME
        @Volatile var expiresAt: Long? = null
        @Volatile var confirmOutcome = RootConfirmation.Outcome.ALLOWED
        val confirmCalls = AtomicInteger(0)
        val confirmSummaries = mutableListOf<String>()
        val cancelledJobs = mutableListOf<String>()
        val cancelLatch = AtomicReference<CountDownLatch?>(null)
        val execStarted = AtomicReference<CountDownLatch?>(null)
        @Volatile var blockExec = false
        val audits = mutableListOf<String>()

        override fun isGateUnlocked(): Boolean = unlocked
        override fun isBridgeEnabled(): Boolean = bridgeEnabled
        override fun isLocked(): Boolean = locked
        override fun policy(): RootApprovalPolicy = policy
        override fun sessionExpiresAt(): Long? = expiresAt
        override fun statusPayload(): Map<String, Any?> = mapOf(
            "unlocked" to unlocked,
            "bridgeEnabled" to bridgeEnabled,
            "policy" to policy.wire,
            "activePty" to 0,
        )

        override fun confirm(client: String, method: String, summary: String, stillWanted: () -> Boolean): RootConfirmation.Outcome {
            confirmCalls.incrementAndGet()
            synchronized(confirmSummaries) { confirmSummaries += summary }
            return confirmOutcome
        }

        override fun execute(
            jobId: String,
            command: String,
            timeoutMs: Long,
            cwd: String?,
            maxOutputBytes: Int,
            stillWanted: () -> Boolean,
        ): Map<String, Any?> {
            execStarted.get()?.countDown()
            if (blockExec) {
                val deadline = System.currentTimeMillis() + 5_000L
                while (stillWanted() && System.currentTimeMillis() < deadline) {
                    Thread.sleep(20)
                }
                if (!stillWanted()) throw RootDaemonException("cancelled", "Cancelled")
            }
            return mapOf(
                "exitCode" to 0,
                "signal" to null,
                "stdout" to "ran:$command",
                "stderr" to "",
                "truncated" to false,
                "timedOut" to false,
                "durationMs" to 1L,
            )
        }

        override fun cancelJob(jobId: String) {
            synchronized(cancelledJobs) { cancelledJobs += jobId }
            cancelLatch.get()?.countDown()
        }

        override fun fsCall(op: String, params: Map<String, Any?>, stillWanted: () -> Boolean): Map<String, Any?> =
            mapOf("path" to params["path"], "ok" to true, "op" to op)

        override fun recordAudit(client: String, method: String, target: String, outcome: String) {
            synchronized(audits) { audits += "$client|$method|$target|$outcome" }
        }
    }

    private fun rpc(writer: PrintWriter, reader: BufferedReader, request: Map<String, Any?>): Map<*, *> {
        writer.println(Json.write(request))
        val line = reader.readLine() ?: error("EOF from bridge")
        return Json.parse(line) as Map<*, *>
    }

    @Test fun handshakeRejectsBadTokenAndSupportsHmacChallenge() {
        val backend = FakeBackend()
        val bridge = RootHostBridge(backend, enableAbstractSocket = false)
        val ep = bridge.start(withTcp = true)
        try {
            // Bad token is rejected with unauthorized error.
            val port = ep.tcpPort!!
            Socket("127.0.0.1", port).use { s ->
                s.soTimeout = 3000
                val w = PrintWriter(OutputStreamWriter(s.getOutputStream(), Charsets.UTF_8), true)
                val r = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
                w.println(Json.write(mapOf("dshRoot" to 1, "token" to "wrong-token", "client" to "test")))
                val resp = Json.parse(r.readLine()!!) as Map<*, *>
                assertEquals(false, resp["ok"])
                assertEquals("unauthorized", (resp["error"] as Map<*, *>)["code"])
            }

            // Valid token + challenge returns verified HMAC-SHA256.
            Socket("127.0.0.1", port).use { s ->
                s.soTimeout = 3000
                val w = PrintWriter(OutputStreamWriter(s.getOutputStream(), Charsets.UTF_8), true)
                val r = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
                val challenge = "0123456789abcdef"
                w.println(Json.write(mapOf("dshRoot" to 1, "token" to ep.token, "client" to "claude", "challenge" to challenge)))
                val ack = Json.parse(r.readLine()!!) as Map<*, *>
                assertEquals(true, ack["ok"])
                assertEquals(RootHostBridge.hmacSha256Hex(ep.token, challenge), ack["mac"])

                val st = rpc(w, r, mapOf("id" to 1, "method" to "root.status", "params" to emptyMap<String, Any>()))
                val result = st["result"] as Map<*, *>
                assertEquals(true, result["unlocked"])
                assertEquals("askEveryTime", result["policy"])
            }
        } finally {
            bridge.stop()
        }
    }

    @Test fun approvalPoliciesCannotBeBypassedOverBridgeAndRespectLockScreen() {
        val backend = FakeBackend()
        val bridge = RootHostBridge(backend, enableAbstractSocket = false)
        val ep = bridge.start(withTcp = true)
        try {
            Socket("127.0.0.1", ep.tcpPort!!).use { s ->
                s.soTimeout = 3000
                val w = PrintWriter(OutputStreamWriter(s.getOutputStream(), Charsets.UTF_8), true)
                val r = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
                w.println(Json.write(mapOf("dshRoot" to 1, "token" to ep.token, "client" to "codex")))
                assertEquals(true, (Json.parse(r.readLine()!!) as Map<*, *>)["ok"])

                // Policy mutation over bridge is strictly forbidden.
                val badMethod = rpc(w, r, mapOf("id" to 1, "method" to "root.setPolicy", "params" to mapOf("policy" to "timedSession")))
                assertEquals("invalid", (badMethod["error"] as Map<*, *>)["code"])

                // askEveryTime: prompts even when client attempts to pass bypass/autoApprove flags.
                backend.confirmOutcome = RootConfirmation.Outcome.DENIED
                val denied = rpc(
                    w,
                    r,
                    mapOf("id" to 2, "method" to "root.exec", "params" to mapOf("command" to "id", "bypass" to true, "autoApprove" to true)),
                )
                assertEquals("denied", (denied["error"] as Map<*, *>)["code"])
                assertEquals(1, backend.confirmCalls.get())

                // Hidden BiDi / control chars fail validation before prompting.
                val bidi = rpc(w, r, mapOf("id" to 3, "method" to "root.exec", "params" to mapOf("command" to "echo \u202eabc")))
                assertEquals("invalid", (bidi["error"] as Map<*, *>)["code"])
                assertEquals(1, backend.confirmCalls.get())

                // askForWrites skips confirmation for fs.read, still prompts for fs.write and exec.
                backend.policy = RootApprovalPolicy.ASK_FOR_WRITES
                backend.confirmOutcome = RootConfirmation.Outcome.ALLOWED
                val readOk = rpc(w, r, mapOf("id" to 4, "method" to "root.fs.read", "params" to mapOf("path" to "/proc/version")))
                assertNotNull(readOk["result"])
                assertEquals(1, backend.confirmCalls.get())

                val writeOk = rpc(w, r, mapOf("id" to 5, "method" to "root.fs.write", "params" to mapOf("path" to "/data/local/tmp/a", "data" to "x")))
                assertNotNull(writeOk["result"])
                assertEquals(2, backend.confirmCalls.get())

                // timedSession skips prompt while valid, but lock screen still hard-rejects.
                backend.policy = RootApprovalPolicy.TIMED_SESSION
                backend.expiresAt = System.currentTimeMillis() + 60_000L
                val timedOk = rpc(w, r, mapOf("id" to 6, "method" to "root.exec", "params" to mapOf("command" to "id")))
                assertEquals("ran:id", (timedOk["result"] as Map<*, *>)["stdout"])
                assertEquals(2, backend.confirmCalls.get())

                backend.locked = true
                val lockedResp = rpc(w, r, mapOf("id" to 7, "method" to "root.exec", "params" to mapOf("command" to "id")))
                assertEquals("locked", (lockedResp["error"] as Map<*, *>)["code"])
            }
        } finally {
            bridge.stop()
        }
    }

    @Test fun clientDisconnectCancelsInFlightExecImmediately() {
        val backend = FakeBackend().apply {
            policy = RootApprovalPolicy.TIMED_SESSION
            expiresAt = System.currentTimeMillis() + 60_000L
            blockExec = true
        }
        val started = CountDownLatch(1)
        val cancelled = CountDownLatch(1)
        backend.execStarted.set(started)
        backend.cancelLatch.set(cancelled)

        val bridge = RootHostBridge(backend, enableAbstractSocket = false)
        val ep = bridge.start(withTcp = true)
        try {
            val s = Socket("127.0.0.1", ep.tcpPort!!)
            s.soTimeout = 3000
            val w = PrintWriter(OutputStreamWriter(s.getOutputStream(), Charsets.UTF_8), true)
            val r = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
            w.println(Json.write(mapOf("dshRoot" to 1, "token" to ep.token, "client" to "agy")))
            assertEquals(true, (Json.parse(r.readLine()!!) as Map<*, *>)["ok"])

            w.println(Json.write(mapOf("id" to 99, "method" to "root.exec", "params" to mapOf("command" to "sleep 60"))))
            assertTrue("exec should enter handler", started.await(3, TimeUnit.SECONDS))

            // Abruptly close client socket -> bridge must cancel the in-flight root job.
            s.close()
            assertTrue("in-flight job must be cancelled on disconnect", cancelled.await(3, TimeUnit.SECONDS))
            assertEquals(1, backend.cancelledJobs.size)
        } finally {
            bridge.stop()
        }
    }

    @Test fun rootGuestConfigWritesAndClearsAtomically() {
        val rootfs = Files.createTempDirectory("root-guest-test-").toFile()
        try {
            val ep = RootGuest.Endpoint("dsh-app.root.deadbeef", 12345, "a".repeat(64))
            RootGuest.writeConfig(rootfs, ep)
            val file = RootGuest.guestFile(rootfs, RootGuest.CONFIG)
            assertTrue(file.isFile)
            val parsed = Json.parse(file.readText()) as Map<*, *>
            assertEquals(1L, parsed["v"])
            assertEquals("dsh-app.root.deadbeef", parsed["abstract"])
            assertEquals(12345L, parsed["tcpPort"])
            assertEquals("a".repeat(64), parsed["token"])

            RootGuest.clearConfig(rootfs)
            assertFalse(file.exists())
        } finally {
            rootfs.deleteRecursively()
        }
    }

    @Test fun sanitizesControlAndBidiCharsInFsConfirmationSummaryAndAudit() {
        val backend = FakeBackend().apply {
            policy = RootApprovalPolicy.ASK_EVERY_TIME
            confirmOutcome = RootConfirmation.Outcome.ALLOWED
        }
        val bridge = RootHostBridge(backend, enableAbstractSocket = false)
        val ep = bridge.start(withTcp = true)
        try {
            Socket("127.0.0.1", ep.tcpPort!!).use { s ->
                s.soTimeout = 3000
                val w = PrintWriter(OutputStreamWriter(s.getOutputStream(), Charsets.UTF_8), true)
                val r = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
                w.println(Json.write(mapOf("dshRoot" to 1, "token" to ep.token, "client" to "test")))
                assertEquals(true, (Json.parse(r.readLine()!!) as Map<*, *>)["ok"])

                val trickyPath = "/data/local/tmp/safe\nrm -rf /\r\u202e.txt"
                val res = rpc(
                    w,
                    r,
                    mapOf("id" to 1, "method" to "root.fs.write", "params" to mapOf("path" to trickyPath, "data" to "hi")),
                )
                assertNotNull(res["result"])
                val summary = synchronized(backend.confirmSummaries) { backend.confirmSummaries.single() }
                assertFalse("Summary must not contain raw newline", '\n' in summary)
                assertFalse("Summary must not contain raw CR", '\r' in summary)
                assertFalse("Summary must not contain raw BiDi override", '\u202e' in summary)
                assertTrue(summary.contains("\\u000A"))
                assertTrue(summary.contains("\\u000D"))
                assertTrue(summary.contains("\\u202E"))

                val audit = synchronized(backend.audits) { backend.audits.single() }
                assertFalse('\n' in audit)
                assertFalse('\u202e' in audit)
            }
        } finally {
            bridge.stop()
        }
    }

    @Test fun execConfirmationIncludesFullLongCommandAndSanitizedCwd() {
        val backend = FakeBackend().apply {
            policy = RootApprovalPolicy.ASK_EVERY_TIME
            confirmOutcome = RootConfirmation.Outcome.ALLOWED
        }
        val bridge = RootHostBridge(backend, enableAbstractSocket = false)
        val ep = bridge.start(withTcp = true)
        try {
            Socket("127.0.0.1", ep.tcpPort!!).use { s ->
                s.soTimeout = 3000
                val w = PrintWriter(OutputStreamWriter(s.getOutputStream(), Charsets.UTF_8), true)
                val r = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
                w.println(Json.write(mapOf("dshRoot" to 1, "token" to ep.token, "client" to "test")))
                assertEquals(true, (Json.parse(r.readLine()!!) as Map<*, *>)["ok"])

                val longCmd = "echo " + "a".repeat(150) + " && id"
                val cwd = "/data/adb/dir\u202e"
                val res = rpc(
                    w,
                    r,
                    mapOf("id" to 1, "method" to "root.exec", "params" to mapOf("command" to longCmd, "cwd" to cwd)),
                )
                assertNotNull(res["result"])
                val summary = synchronized(backend.confirmSummaries) { backend.confirmSummaries.single() }
                assertTrue("Summary must contain full command beyond 120 chars", summary.contains(longCmd))
                assertTrue("Summary must disclose sanitized cwd", summary.contains("cwd: /data/adb/dir\\u202E"))
            }
        } finally {
            bridge.stop()
        }
    }

    @Test fun boundsPerConnectionInFlightRequestsWhileAllowingCancel() {
        val backend = FakeBackend().apply {
            policy = RootApprovalPolicy.TIMED_SESSION
            expiresAt = System.currentTimeMillis() + 60_000L
            blockExec = true
        }
        val allStarted = CountDownLatch(RootHostBridge.MAX_IN_FLIGHT_PER_CONN)
        backend.execStarted.set(allStarted)
        val bridge = RootHostBridge(backend, enableAbstractSocket = false)
        val ep = bridge.start(withTcp = true)
        try {
            Socket("127.0.0.1", ep.tcpPort!!).use { s ->
                s.soTimeout = 3000
                val w = PrintWriter(OutputStreamWriter(s.getOutputStream(), Charsets.UTF_8), true)
                val r = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.UTF_8))
                w.println(Json.write(mapOf("dshRoot" to 1, "token" to ep.token, "client" to "flood")))
                assertEquals(true, (Json.parse(r.readLine()!!) as Map<*, *>)["ok"])

                for (i in 1..RootHostBridge.MAX_IN_FLIGHT_PER_CONN) {
                    w.println(Json.write(mapOf("id" to i, "method" to "root.exec", "params" to mapOf("command" to "sleep 60"))))
                }
                assertTrue(allStarted.await(3, TimeUnit.SECONDS))

                // Request beyond per-connection cap gets immediate busy without blocking cancel.
                val busy = rpc(w, r, mapOf("id" to 999, "method" to "root.exec", "params" to mapOf("command" to "id")))
                assertEquals("busy", (busy["error"] as Map<*, *>)["code"])

                // root.cancel still succeeds while all worker slots are occupied.
                val cancelReply = rpc(w, r, mapOf("id" to 1000, "method" to "root.cancel", "params" to mapOf("id" to 1)))
                assertEquals(true, (cancelReply["result"] as Map<*, *>)["ok"])
            }
        } finally {
            bridge.stop()
        }
    }
}
