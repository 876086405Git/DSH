package io.github.ccch1mneyyy.dsh_app.update.privileged

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.io.PipedInputStream
import java.io.PipedOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class SelfUpdateRootTest {
    private fun fakeSimpleProcess(
        stdoutText: String,
        stderrBytes: ByteArray = ByteArray(0),
        exitCode: Int = 0,
        stderrDrained: CountDownLatch? = null,
    ): Process = object : Process() {
        private val outStream = ByteArrayOutputStream()
        private val inStream = ByteArrayInputStream(stdoutText.toByteArray(Charsets.UTF_8))
        private val errStream = object : ByteArrayInputStream(stderrBytes) {
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                val n = super.read(b, off, len)
                if (n < 0) stderrDrained?.countDown()
                return n
            }
        }
        override fun getOutputStream(): OutputStream = outStream
        override fun getInputStream(): InputStream = inStream
        override fun getErrorStream(): InputStream = errStream
        override fun waitFor(): Int = exitCode
        override fun waitFor(timeout: Long, unit: TimeUnit): Boolean = true
        override fun exitValue(): Int = exitCode
        override fun destroy() = Unit
        override fun destroyForcibly(): Process = this
        override fun isAlive(): Boolean = false
    }

    @Test fun lockedGateRefusesConnectWithoutSpawningSu() {
        val spawns = AtomicInteger(0)
        try {
            SelfUpdateRoot.connect(isUnlocked = { false }, spawn = { spawns.incrementAndGet(); error("no spawn") })
            fail("Expected rootPluginRequired")
        } catch (e: SelfUpdateException) {
            assertEquals("rootPluginRequired", e.code)
        }
        assertEquals(0, spawns.get())
    }

    @Test fun rejectsNonZeroUidAndAcceptsUidZeroWithNoisyStderr() {
        // Non-zero UID is strictly refused for root self-update.
        try {
            SelfUpdateRoot.connect(isUnlocked = { true }, spawn = { fakeSimpleProcess("2000\n") })
            fail("Expected unsupportedIdentity")
        } catch (e: SelfUpdateException) {
            assertEquals("unsupportedIdentity", e.code)
        }

        // UID 0 succeeds even when su floods stderr (never merged into stdout).
        val drained = CountDownLatch(1)
        val capturedCmd = AtomicReference<List<String>>()
        val transport = SelfUpdateRoot.connect(
            isUnlocked = { true },
            spawn = { cmd ->
                capturedCmd.set(cmd)
                fakeSimpleProcess("0\n", ByteArray(64 * 1024) { 'M'.code.toByte() }, exitCode = 0, stderrDrained = drained)
            },
        )
        try {
            assertEquals(0, transport.uid)
            assertEquals(SelfUpdateRoot.PROBE_COMMAND, capturedCmd.get())
            assertTrue(drained.await(2, TimeUnit.SECONDS))
        } finally {
            transport.close()
        }
    }

    @Test fun installStreamsVerifiedApkDrainsStderrSeparatelyAndParsesSuccessAndFailure() {
        val apkBytes = "fake-verified-apk-payload-bytes".repeat(512).toByteArray()
        val sha = SelfUpdatePolicy.hash(ByteArrayInputStream(apkBytes))
        val unlocked = AtomicBoolean(true)
        val capturedInstallCmd = AtomicReference<List<String>>()
        val receivedApk = ByteArrayOutputStream()
        val stderrDrained = CountDownLatch(1)

        fun installProcess(replyLine: String, exitCode: Int): Process {
            val stdinIn = PipedInputStream(65536)
            val stdinOut = PipedOutputStream(stdinIn)
            val stdoutIn = PipedInputStream(4096)
            val stdoutOut = PipedOutputStream(stdoutIn)
            val done = CountDownLatch(1)
            Thread({
                try {
                    val buf = ByteArray(4096)
                    var total = 0
                    while (total < apkBytes.size) {
                        val n = stdinIn.read(buf, 0, minOf(buf.size, apkBytes.size - total))
                        if (n < 0) break
                        receivedApk.write(buf, 0, n)
                        total += n
                    }
                    stdoutOut.write(replyLine.toByteArray(Charsets.UTF_8))
                    stdoutOut.flush()
                } finally {
                    runCatching { stdoutOut.close() }
                    runCatching { stdinIn.close() }
                    done.countDown()
                }
            }, "fake-pm-install").apply { isDaemon = true; start() }
            return object : Process() {
                private val errStream = object : ByteArrayInputStream("Magisk: warning noise\n".toByteArray()) {
                    override fun read(b: ByteArray, off: Int, len: Int): Int {
                        val n = super.read(b, off, len)
                        if (n < 0) stderrDrained.countDown()
                        return n
                    }
                }
                override fun getOutputStream(): OutputStream = stdinOut
                override fun getInputStream(): InputStream = stdoutIn
                override fun getErrorStream(): InputStream = errStream
                override fun waitFor(): Int { done.await(3, TimeUnit.SECONDS); return exitCode }
                override fun waitFor(timeout: Long, unit: TimeUnit): Boolean = done.await(timeout, unit)
                override fun exitValue(): Int = exitCode
                override fun destroy() { runCatching { stdinOut.close() }; runCatching { stdoutOut.close() } }
                override fun destroyForcibly(): Process { destroy(); return this }
                override fun isAlive(): Boolean = done.count > 0
            }
        }

        val transport = SelfUpdateRoot.connect(
            isUnlocked = { unlocked.get() },
            spawn = { cmd ->
                if (cmd == SelfUpdateRoot.PROBE_COMMAND) {
                    fakeSimpleProcess("0\n")
                } else {
                    capturedInstallCmd.set(cmd)
                    installProcess("Success\n", 0)
                }
            },
        )
        try {
            val receipt = transport.installStream(ByteArrayInputStream(apkBytes), apkBytes.size.toLong(), sha, userId = 0)
            assertEquals("success", receipt.status)
            assertTrue(receipt.submitted)
            assertFalse(receipt.outcomeUnknown)
            assertArrayEquals(apkBytes, receivedApk.toByteArray())
            assertEquals(
                listOf("su", "-c", "exec /system/bin/cmd package install -r --user 0 -S ${apkBytes.size} -"),
                capturedInstallCmd.get(),
            )
            assertTrue(stderrDrained.await(2, TimeUnit.SECONDS))

            // Revoking gate before install rejects immediately.
            unlocked.set(false)
            try {
                transport.installStream(ByteArrayInputStream(apkBytes), apkBytes.size.toLong(), sha, userId = 0)
                fail("Expected rootPluginRequired")
            } catch (e: SelfUpdateException) {
                assertEquals("rootPluginRequired", e.code)
            }
        } finally {
            transport.close()
        }
    }

    @Test fun revocationImmediatelyAbortsInFlightSuProbe() {
        val unlocked = AtomicBoolean(true)
        val spawned = CountDownLatch(1)
        val destroyed = CountDownLatch(1)
        val done = CountDownLatch(1)
        val errorCode = AtomicReference<String?>()
        val closed = CountDownLatch(1)

        val hangingProbe = object : Process() {
            private val out = ByteArrayOutputStream()
            private val err = ByteArrayInputStream(ByteArray(0))
            private val input = object : InputStream() {
                override fun read(): Int {
                    closed.await(10, TimeUnit.SECONDS)
                    return -1
                }
            }
            override fun getOutputStream(): OutputStream = out
            override fun getInputStream(): InputStream = input
            override fun getErrorStream(): InputStream = err
            override fun waitFor(): Int = 1
            override fun waitFor(timeout: Long, unit: TimeUnit): Boolean = true
            override fun exitValue(): Int = 1
            override fun destroy() {
                closed.countDown()
                destroyed.countDown()
            }
            override fun destroyForcibly(): Process { destroy(); return this }
            override fun isAlive(): Boolean = closed.count > 0
        }

        Thread({
            try {
                SelfUpdateRoot.connect(
                    isUnlocked = { unlocked.get() },
                    spawn = { spawned.countDown(); hangingProbe },
                    initialProbeTimeoutMs = 30_000L,
                )
            } catch (e: SelfUpdateException) {
                errorCode.set(e.code)
            } finally {
                done.countDown()
            }
        }, "self-update-root-probe").apply { isDaemon = true; start() }

        assertTrue(spawned.await(2, TimeUnit.SECONDS))
        Thread.sleep(50)

        unlocked.set(false)
        val startNs = System.nanoTime()
        SelfUpdateRoot.revokeAll()
        assertTrue("In-flight su probe must be destroyed on revocation", destroyed.await(2, TimeUnit.SECONDS))
        assertTrue("connect() must unblock promptly on revocation", done.await(2, TimeUnit.SECONDS))
        val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - startNs)
        assertTrue("Revocation took too long: ${elapsedMs}ms", elapsedMs < 2_000L)
        assertEquals("rootPluginRequired", errorCode.get())
    }
}
