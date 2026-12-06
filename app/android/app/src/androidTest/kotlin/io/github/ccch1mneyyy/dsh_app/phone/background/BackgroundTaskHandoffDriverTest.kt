package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Bundle
import android.test.AndroidTestCase
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

@Suppress("DEPRECATION")
class BackgroundTaskHandoffDriverTest : AndroidTestCase() {
    fun testSealedDriverUsesOnlyOriginalPeerAndHandoffNeverCompletesRelease() {
        val requests = mutableListOf<Bundle>()
        var wrongOwner = false
        var state: String? = "moved"
        val peer = object : PrivilegedChannel {
            override val backgroundLimit = 1
            override fun alive() = true
            override fun close() {}
            override fun execute(request: Bundle, beforeSend: () -> Unit): Bundle {
                beforeSend()
                requests.add(Bundle(request))
                return Bundle().apply {
                    putInt(Proto.OWNER_SCOPE_VERSION, 1)
                    putString(Proto.OWNER, if (wrongOwner) "other" else request.getString(Proto.OWNER))
                    putBoolean(Proto.OK, true)
                    state?.let { putString(Proto.HANDOFF_STATE, it) }
                    putString(Proto.FG_PKG, "owned.app")
                }
            }
        }
        val driver = BackgroundDisplay({ error("cannot repin an existing display") }, { false }, { false })
        @Suppress("UNCHECKED_CAST")
        val io = BackgroundDisplay::class.java.getDeclaredField("resourceIo").run {
            isAccessible = true
            get(driver) as BackgroundDisplayIo<PrivilegedChannel>
        }
        io.call { io.startResource(peer, { send -> send() }) { true } }
        driver.seal()
        try {
            assertEquals(BackgroundTaskHandoff(HandoffMoveState.MOVED, "owned.app"), driver.handoffToMain { true })
            state = "notMoved"
            assertEquals(BackgroundTaskHandoff(HandoffMoveState.NOT_MOVED), driver.handoffToMain { true })
            state = null
            assertEquals(HandoffMoveState.UNCONFIRMED, driver.handoffToMain { true }.state)
            wrongOwner = true
            state = "moved"
            val other = driver.handoffToMain { true }
            assertEquals(HandoffMoveState.UNCONFIRMED, other.state)
            assertNull(other.packageName)
            assertTrue(io.previewClosed())
            assertEquals(4, requests.size)
            for (request in requests) {
                assertEquals(setOf(Proto.OP, Proto.OWNER, Proto.OWNER_SCOPE_VERSION), request.keySet())
                assertEquals(Proto.OP_HANDOFF_TO_MAIN, request.get(Proto.OP))
                assertEquals(driver.ownerToken, request.get(Proto.OWNER))
            }
        } finally {
            var releasedOriginal = false
            assertTrue(io.release { releasedOriginal = it === peer; true })
            assertTrue(releasedOriginal)
        }
    }

    fun testRevocationWhileQueuedBehindPreviewOrWhileWaitingForTransportSendsNothing() {
        for (delayAtTransport in listOf(false, true)) {
            val permit = AtomicBoolean(true)
            val writes = AtomicInteger()
            val blocked = CountDownLatch(1)
            val resume = CountDownLatch(1)
            val peer = object : PrivilegedChannel {
                override val backgroundLimit = 1
                override fun alive() = true
                override fun close() {}
                override fun execute(request: Bundle, beforeSend: () -> Unit): Bundle {
                    if (delayAtTransport) { blocked.countDown(); check(resume.await(5, TimeUnit.SECONDS)) }
                    beforeSend()
                    writes.incrementAndGet()
                    return Bundle()
                }
            }
            val driver = BackgroundDisplay({ error("unbound") }, { false }, { false })
            @Suppress("UNCHECKED_CAST")
            val io = BackgroundDisplay::class.java.getDeclaredField("resourceIo").run {
                isAccessible = true
                get(driver) as BackgroundDisplayIo<PrivilegedChannel>
            }
            io.call { io.startResource(peer, { send -> send() }) { true } }
            val preview = if (delayAtTransport) null else Thread {
                io.tryPreview { blocked.countDown(); check(resume.await(5, TimeUnit.SECONDS)) }
            }.apply { start() }
            val answer = AtomicReference<BackgroundTaskHandoff>()
            val caller = Thread { answer.set(driver.handoffToMain(permit::get)) }
            try {
                if (preview != null) assertTrue(blocked.await(5, TimeUnit.SECONDS))
                caller.start()
                if (delayAtTransport) assertTrue(blocked.await(5, TimeUnit.SECONDS))
                else {
                    val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
                    while (!io.previewClosed() && System.nanoTime() < deadline) Thread.yield()
                    assertTrue(io.previewClosed())
                }
                permit.set(false)
                resume.countDown()
                caller.join(5_000)
                assertFalse(caller.isAlive)
                assertEquals(HandoffMoveState.NOT_MOVED, answer.get().state)
                assertEquals(0, writes.get())
            } finally {
                resume.countDown()
                caller.join(5_000)
                preview?.join(5_000)
                io.release { true }
            }
        }
    }

    fun testNoPinnedOwnerDoesNotAcquireAnAvailablePeer() {
        val driver = BackgroundDisplay({ error("handoff must not create a resource") }, { false }, { false })
        assertEquals(HandoffMoveState.NOT_MOVED, driver.handoffToMain { true }.state)
    }
}
