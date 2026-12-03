package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.*
import org.junit.Test

class PrivateGesturePathTest {
    private val secret = Box(10, 20, 30, 40)

    @Test fun endpointsOutsideDoNotHideACrossingSwipe() {
        assertFalse(secret.contains(0, 30))
        assertFalse(secret.contains(40, 30))
        assertTrue(secret.intersectsSegment(0, 30, 40, 30))
        assertTrue(secret.intersectsSegment(40, 30, 0, 30))
        assertTrue(secret.intersectsSegment(0, 0, 40, 60))
    }

    @Test fun pathGeometryDoesNotUseOnlyItsBoundingRectangle() {
        assertFalse(secret.intersectsSegment(0, 35, 15, 55))
        assertFalse(secret.intersectsSegment(40, 10, 40, 50))
        assertTrue(secret.intersectsSegment(0, 10, 20, 30))
    }

    @Test fun pointsAndBoundaryTouchesKeepHalfOpenPixelSemantics() {
        assertTrue(secret.intersectsSegment(10, 20))
        assertFalse(secret.intersectsSegment(30, 25))
        assertFalse(secret.intersectsSegment(20, 40))
        assertTrue(secret.intersectsSegment(0, 10, 10, 20))
        assertFalse(secret.intersectsSegment(30, 40, 40, 50))
        assertFalse(secret.intersectsSegment(30, 10, 30, 50))
        assertTrue(secret.intersectsSegment(10, 10, 10, 50))
        assertFalse(Box(10, 20, 10, 40).intersectsSegment(0, 30, 20, 30))
    }

    @Test fun aCornerAtAFractionalStrokeTimeDoesNotRoundOutside() {
        val box = Box(1, 1, 10, 10)
        assertTrue(box.intersectsSegment(0, 2, 49, -47))
        assertTrue(box.intersectsSegment(49, -47, 0, 2))
        assertFalse(Box(0, 0, 1, 1).intersectsSegment(0, 2, 49, -47))
    }
}
