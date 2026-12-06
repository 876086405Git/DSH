package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.ActionDeadline
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

class CoordinateDispatchDeadlineTest {
    @Test fun aQueuedStartKeepsTheCapturedDeadlineOnTheDispatchThread() {
        val now = AtomicLong(99L)
        val deadline = ActionDeadline(100L, now::get)
        val writes = AtomicInteger()
        val caller = Thread.currentThread()
        val ticket = CoordinateDispatch(caller, { true }, { it() }, deadline) {
            assertNotSame(caller, Thread.currentThread())
            writes.incrementAndGet()
            true
        }
        now.set(100L)
        val dispatcher = Thread(ticket)
        dispatcher.start()
        dispatcher.join(5_000)
        assertFalse(dispatcher.isAlive)
        assertFalse(ticket.awaitStart(0))
        assertTrue(deadline.blocked)
        assertEquals(0, writes.get())
    }

    @Test fun aSuccessfulClaimCannotAuthorizeAWriteAfterTheDeadline() {
        var now = 99L
        val deadline = ActionDeadline(100L) { now }
        var claims = 0
        var writes = 0
        val ticket = CoordinateDispatch(Thread.currentThread(), { deadline.permits() }, { claim ->
            assertTrue(claim())
            claims++
            now = 100L
            true
        }, deadline) { writes++; true }
        ticket.run()
        assertFalse(ticket.awaitStart(0))
        assertTrue(deadline.blocked)
        assertEquals(1, claims)
        assertEquals(0, writes)
        ticket.run()
        assertEquals(1, claims)
        assertEquals(0, writes)
    }

    @Test fun anAdmittedGestureFinishesItsOriginalReleaseAfterTheDeadline() {
        var now = 99L
        val deadline = ActionDeadline(100L) { now }
        val events = mutableListOf<String>()
        val ticket = CoordinateDispatch(Thread.currentThread(), { true }, { it() }, deadline) {
            events += "DOWN"
            now = 101L
            events += "UP"
            true
        }
        ticket.run()
        assertTrue(ticket.awaitStart(0))
        assertFalse(deadline.blocked)
        assertEquals(listOf("DOWN", "UP"), events)
        ticket.run()
        assertEquals(listOf("DOWN", "UP"), events)
    }

    @Test fun anEarlierAdmissionRefusalIsNotRelabelledByAnExpiredDeadline() {
        for (current in listOf(false, true)) {
            val deadline = ActionDeadline(100L) { error("the original refusal wins before the write gate") }
            val ticket = CoordinateDispatch(Thread.currentThread(), { current }, { claim ->
                if (current) false else claim()
            }, deadline) { error("refused start must not write") }
            ticket.run()
            assertFalse(ticket.awaitStart(0))
            assertFalse(deadline.blocked)
        }
    }

    @Test fun aLegacyStartWithoutAnAbsoluteDeadlineKeepsItsOneDispatch() {
        var writes = 0
        val ticket = CoordinateDispatch(Thread.currentThread(), { true }, { it() }) { writes++; true }
        ticket.run()
        assertTrue(ticket.awaitStart(0))
        ticket.run()
        assertEquals(1, writes)
    }
}
