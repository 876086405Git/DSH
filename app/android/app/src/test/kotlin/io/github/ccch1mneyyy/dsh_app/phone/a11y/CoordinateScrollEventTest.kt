package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.view.accessibility.AccessibilityEvent
import org.junit.Assert.*
import org.junit.Test

class CoordinateScrollEventTest {
    @Test fun scrollMovesCoordinatesWithoutClaimingTheAppChangedItsContent() {
        val clock = EventClock { 100L }
        clock.tick("reader", AccessibilityEvent.TYPE_VIEW_SCROLLED)
        assertEquals(1L, clock.coordinateRevision)
        assertFalse(clock.contentChangedSince("reader", 0))

        clock.tick("reader", AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED)
        assertEquals(1L, clock.coordinateRevision)
        assertEquals(2L, clock.count)

        clock.tick("reader", AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED)
        assertEquals(3L, clock.coordinateRevision)
        assertTrue(clock.contentChangedSince("reader", 2))
    }
}
