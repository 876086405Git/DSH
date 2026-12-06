package io.github.ccch1mneyyy.dsh_app.speech

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceCallServiceStateTest {
    @Test
    fun startPromoteMuteAndStopLifecycle() {
        val state = VoiceCallServiceState()
        assertTrue(state.beginStart("  Weekend chat  ", muted = false, nowMs = 1_000L))
        assertTrue(state.active)
        assertTrue(state.startPending)
        assertFalse(state.running)
        assertEquals("Weekend chat", state.title)
        assertEquals(1_000L, state.startedAtMs)

        // Second start while pending updates metadata without dispatching a duplicate startForegroundService.
        assertFalse(state.beginStart("Updated", muted = true, nowMs = 2_000L))
        assertEquals("Updated", state.title)
        assertTrue(state.muted)
        assertEquals(1_000L, state.startedAtMs)

        assertTrue(state.onForegroundPromoted())
        assertTrue(state.running)
        assertFalse(state.startPending)

        assertTrue(state.updateMuted(false))
        assertFalse(state.updateMuted(false))

        assertTrue(state.stop())
        assertFalse(state.active)
        assertFalse(state.running)
        assertFalse(state.updateMuted(true))
    }

    @Test
    fun stopBeforeForegroundPromotionTellsServiceToTearDownAfterPromote() {
        val state = VoiceCallServiceState()
        assertTrue(state.beginStart("Quick hangup", muted = false, nowMs = 5_000L))
        assertFalse(state.stop())
        assertFalse(state.active)

        // Android still delivers onStartCommand; promotion returns false so the service stops immediately.
        assertFalse(state.onForegroundPromoted())
        assertFalse(state.running)
        assertFalse(state.startPending)
    }

    @Test
    fun dispatchOrPromotionFailureResetsStateSoNextCallCanRetry() {
        val state = VoiceCallServiceState()
        assertTrue(state.beginStart("Call 1", muted = false, nowMs = 100L))
        state.onStartDispatchFailed()
        assertFalse(state.active)
        assertFalse(state.startPending)

        assertTrue(state.beginStart("Call 2", muted = false, nowMs = 200L))
        state.onForegroundPromotionFailed()
        assertFalse(state.active)
        assertFalse(state.running)

        assertTrue(state.beginStart("Call 3", muted = false, nowMs = 300L))
        assertEquals(300L, state.startedAtMs)
    }
}
