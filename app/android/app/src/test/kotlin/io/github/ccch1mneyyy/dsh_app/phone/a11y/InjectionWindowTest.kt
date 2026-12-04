package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InjectionWindowTest {
    private var now = 10_000L
    private val window = InjectionWindow { now }

    @Test fun delayedNotificationChoiceWaitsForTheNextHumanTap() {
        assertFalse(window.blocksNotificationChoice())
        window.mark(60, dispatch = true)
        now += 4_999
        assertFalse(window.active())
        assertTrue(window.blocksNotificationChoice())
        now++
        assertFalse(window.blocksNotificationChoice())
    }

    @Test fun anotherDispatchRestartsTheWindowButGestureCleanupDoesNot() {
        window.mark(60, dispatch = true)
        now += 2_000
        window.mark(0, dispatch = true)
        now += 400
        window.mark(0)
        now += 4_599
        assertTrue(window.blocksNotificationChoice())
        now++
        assertFalse(window.blocksNotificationChoice())
    }

    @Test fun preparingAnUnsentGestureOnlyUsesTheExistingTouchWindow() {
        window.mark(60)
        assertTrue(window.blocksNotificationChoice())
        now += 460
        assertFalse(window.blocksNotificationChoice())
    }

    @Test fun aLongGestureStillBlocksChoicesUntilTheTouchGuardExpires() {
        window.mark(6_000, dispatch = true)
        now += 5_000
        assertTrue(window.blocksNotificationChoice())
        now += 1_400
        assertFalse(window.blocksNotificationChoice())
    }
}
