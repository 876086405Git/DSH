package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity
import io.github.ccch1mneyyy.dsh_app.phone.VisualBounds
import org.junit.Assert.*
import org.junit.Test

class BackgroundCoordinateBoundsTest {
    @Test fun invalidBoundsKeepTheAcceptedReceiptAndItsTargetFacts() {
        val receipt = BackgroundCoordinateImage.Receipt("same-nonce", 48, 48)
        val risk = BackgroundCoordinateTarget.from(2, VisualBounds(20, 20, 30, 30),
            VisualBounds(0, 0, 48, 48), "支付", null, null, null)!!
        val invalid = listOf(
            BackgroundCoordinateRequest(receipt.nonce, "tap", 48, 1),
            BackgroundCoordinateRequest(receipt.nonce, "tap", 1, 48),
            BackgroundCoordinateRequest(receipt.nonce, "swipe", 1, 1, 48, 20),
            BackgroundCoordinateRequest(receipt.nonce, "swipe", 1, 1, 20, 48))
        for (request in invalid) {
            val state = BackgroundCoordinateImage()
            state.publishScope("b1", true, "owner", PhoneAppIdentity("example.app", 10123))
            state.candidate("b1", receipt, mapOf(1 to VisualBounds(0, 0, 10, 10)), listOf(risk),
                secretBounds = listOf(VisualBounds(35, 35, 40, 40)))
            state.accept("b1")
            assertNull(state.take("b1") { request.fits(it.width, it.height) })
            assertEquals(1, state.targetAt("b1", 1, 1))
            assertEquals(risk, state.sensitiveTargetAt("b1", 25, 25))
            assertTrue(state.secretAlong("b1", 37, 37))

            val corrected = if (request.gesture == "swipe") request.copy(x2 = 47, y2 = 47)
                else request.copy(x = 47, y = 47)
            assertSame(receipt, state.take("b1") { corrected.fits(it.width, it.height) })
            assertNull(state.targetAt("b1", 1, 1))
            assertNull(state.sensitiveTargetAt("b1", 25, 25))
            assertFalse(state.secretAlong("b1", 37, 37))
            assertNull(state.take("b1"))
        }
    }

    @Test fun validationCannotApproveAnUnacceptedOrMismatchedCandidate() {
        val state = BackgroundCoordinateImage()
        val receipt = BackgroundCoordinateImage.Receipt("nonce", 48, 48)
        var checks = 0
        state.candidate("b1", receipt)
        assertNull(state.take("b1") { checks++; true })
        state.accept("b1")
        assertNull(state.take("b1"))
        state.candidate("b2", receipt); state.accept("b2")
        assertNull(state.take("b1") { checks++; true })
        assertNull(state.take("b2"))
        assertEquals(0, checks)
    }
}
