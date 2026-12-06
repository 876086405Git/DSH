package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.*
import org.junit.Test

class CoordinateGestureResultTest {
    @Test fun refusedAdmissionReportsNoGestureAndDoesNotCallSend() {
        var sends = 0
        val ticket = CoordinateDispatch(Thread.currentThread(), { true }, { false }) { sends++; true }
        ticket.run()
        assertFalse(ticket.awaitStart(0))
        assertEquals(0, sends)
        assertEquals("没有发出手势，请重新读屏（带截图）后再试。", coordinateFailureMessage(sends != 0))
    }

    @Test fun failedRevalidationReportsNoGestureAndDoesNotCallSend() {
        var sends = 0
        val ticket = CoordinateDispatch(Thread.currentThread(), { true }, { it() }, revalidate = { false }) { sends++; true }
        ticket.run()
        assertFalse(ticket.awaitStart(0))
        assertEquals(0, sends)
        assertFalse(coordinateFailureMessage(sends != 0).contains("部分效果"))
    }

    @Test fun anActualSendWithNoConfirmedResultRetainsThePossibleEffectMessage() {
        var sends = 0
        val ticket = CoordinateDispatch(Thread.currentThread(), { true }, { it() }) { sends++; false }
        ticket.run()
        assertFalse(ticket.awaitStart(0))
        assertEquals(1, sends)
        val message = coordinateFailureMessage(sends != 0)
        assertTrue(message.contains("可能已产生部分效果"))
        assertFalse(message.contains("可以重试"))
    }
}
