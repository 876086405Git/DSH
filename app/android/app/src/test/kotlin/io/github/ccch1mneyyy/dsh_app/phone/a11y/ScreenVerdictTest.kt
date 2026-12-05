package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenVerdictTest {
    private fun observation(text: String, keyboard: Boolean = false, incomplete: Boolean = false): ScreenObservation {
        val frame = Box(0, 0, 400, 800)
        val windows = listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame, null))
        return ScreenObservation("example.app", windows, frame, keyboard, false, incomplete, listOf(text))
    }

    @Test fun anEarlierPageOrKeyboardChangeIsNotTheEffectOfANumberedTap() {
        val retained = observation("old row", keyboard = true)
        val dispatch = observation("updated row")
        val observations = ActionObservations(retained, dispatch)
        val post = observation("updated row")
        val effect = ScreenVerdict.effect(observations, post, numberedTap = true,
            ok = true, scrolled = false, appReported = false)
        assertEquals(false, effect.screenChanged)
        assertEquals(ScreenVerdict.UNCHANGED, effect.note)

        val unseen = ScreenVerdict.effect(observations, post, numberedTap = true,
            ok = true, scrolled = false, appReported = true)
        assertNull(unseen.screenChanged)
        assertEquals(ScreenVerdict.UNSEEN_CHANGE, unseen.note)
        val unconfirmed = ScreenVerdict.effect(observations, post, numberedTap = true,
            ok = false, scrolled = false, appReported = false)
        assertEquals(false, unconfirmed.screenChanged)
        assertTrue(unconfirmed.note, unconfirmed.note.contains("未确认"))

        val other = ScreenVerdict.effect(observations, post, numberedTap = false,
            ok = true, scrolled = false, appReported = false)
        assertEquals(true, other.screenChanged)
        assertEquals(ScreenVerdict.KEYBOARD_HIDDEN, other.note)
    }

    @Test fun aLocalDismissalComparesItsEffectWithTheCaptureThatActuallyPermittedIt() {
        val retained = observation("retained")
        val resolved = observation("resolved")
        val admitted = observation("updated before admission", keyboard = true)
        val observations = ActionObservations(retained, resolved)

        val unchanged = ScreenVerdict.effect(observations, observation("updated before admission", keyboard = true),
            numberedTap = true, ok = true, scrolled = false, appReported = false, admittedTap = admitted)
        assertEquals(false, unchanged.screenChanged)
        assertEquals(ScreenVerdict.UNCHANGED, unchanged.note)

        val returned = ScreenVerdict.effect(observations, observation("resolved"),
            numberedTap = true, ok = true, scrolled = false, appReported = false, admittedTap = admitted)
        assertEquals(true, returned.screenChanged)
        assertEquals(ScreenVerdict.KEYBOARD_HIDDEN, returned.note)

        val ordinary = ScreenVerdict.effect(observations, observation("resolved"),
            numberedTap = true, ok = true, scrolled = false, appReported = false)
        assertEquals(false, ordinary.screenChanged)
        assertEquals(ScreenVerdict.UNCHANGED, ordinary.note)
        assertTrue(observations.waitBaseline!!.sameState(resolved))
        assertFalse(observations.waitBaseline!!.sameState(admitted))

        val refused = ScreenVerdict.effect(observations, admitted, numberedTap = true,
            ok = false, scrolled = false, appReported = false, admittedTap = null)
        assertNull(refused.screenChanged)
        assertTrue(refused.note, refused.note.contains("未确认"))
    }

    @Test fun returningToTheRetainedPageCanBeARealChangeAfterDispatch() {
        val retained = observation("old row", keyboard = true)
        val dispatch = observation("updated row")
        val post = observation("old row", keyboard = true)
        val effect = ScreenVerdict.effect(ActionObservations(retained, dispatch), post,
            numberedTap = true, ok = true, scrolled = false, appReported = false)
        assertEquals(true, effect.screenChanged)
        assertEquals(ScreenVerdict.KEYBOARD_SHOWN, effect.note)
    }

    @Test fun aRetainedPageCannotFillInMissingTapEvidence() {
        val retained = observation("old row")
        val post = observation("updated row")
        for (dispatch in listOf(null, observation("updated row", incomplete = true))) {
            val effect = ScreenVerdict.effect(ActionObservations(retained, dispatch), post,
                numberedTap = true, ok = true, scrolled = false, appReported = false)
            assertNull(effect.screenChanged)
            assertEquals(ScreenVerdict.UNVERIFIABLE, effect.note)
        }
        val partialPost = observation("updated row", incomplete = true)
        val effect = ScreenVerdict.effect(ActionObservations(retained, post), partialPost,
            numberedTap = true, ok = true, scrolled = false, appReported = false)
        assertNull(effect.screenChanged)
        assertEquals(ScreenVerdict.UNVERIFIABLE, effect.note)
    }

    @Test fun failedOrUnconfirmedActionCannotAcquireACompletedOrEndOfListClaim() {
        for (comparable in listOf(false, true)) for (changed in listOf(false, true)) {
            val note = unconfirmedActionNote(comparable, changed, null)
            assertFalse(note.contains("动作已提交"))
            assertFalse(note.contains("到头"))
            if (!comparable || !changed) {
                assertTrue(note.contains("未确认"))
                assertTrue(note.contains("不要自动重试"))
            }
        }
        assertEquals(ScreenVerdict.KEYBOARD_HIDDEN,
            unconfirmedActionNote(false, false, ScreenVerdict.KEYBOARD_HIDDEN))
        assertEquals("", unconfirmedActionNote(true, true, null))
    }

    @Test fun aChangedTreeNeedsNoExplanation() {
        assertEquals("", ScreenVerdict.note(comparable = true, changed = true, keyboard = null, scrolled = false))
        assertEquals("", ScreenVerdict.note(comparable = true, changed = true, keyboard = null, scrolled = true))
    }

    @Test fun theKeyboardIsPartOfTheScreen() {
        assertEquals(
            ScreenVerdict.KEYBOARD_HIDDEN,
            ScreenVerdict.note(comparable = true, changed = false, keyboard = ScreenVerdict.KEYBOARD_HIDDEN, scrolled = false),
        )
        assertEquals(
            ScreenVerdict.KEYBOARD_SHOWN,
            ScreenVerdict.note(comparable = true, changed = true, keyboard = ScreenVerdict.KEYBOARD_SHOWN, scrolled = false),
        )
    }

    @Test fun nothingToCompareIsNotTheSameAsNoChange() {
        for (scrolled in listOf(false, true)) {
            for (changed in listOf(false, true)) {
                val note = ScreenVerdict.note(comparable = false, changed = changed, keyboard = null, scrolled = scrolled)
                assertEquals(ScreenVerdict.UNVERIFIABLE, note)
                assertFalse(note, note.contains("没有明显变化"))
                assertFalse(note, note.contains("到头"))
            }
        }
    }

    /** vivo's calculator: the digits change on screen, the readable tree does not, the app sends events. */
    @Test fun anAppReportedUpdateIsNotNoChange() {
        val note = ScreenVerdict.note(comparable = true, changed = false, keyboard = null, scrolled = false, appReported = true)
        assertEquals(ScreenVerdict.UNSEEN_CHANGE, note)
        assertFalse(note, note.contains("没有明显变化"))
        assertTrue(note, note.contains("不要直接重复"))
        // List rows are in the tree: a scroll that left it unchanged did not move, whatever else redrew.
        assertEquals(ScreenVerdict.SCROLL_END, ScreenVerdict.note(comparable = true, changed = false, keyboard = null, scrolled = true, appReported = true))
        // A readable change or a missing comparison keeps its own verdict.
        assertEquals("", ScreenVerdict.note(comparable = true, changed = true, keyboard = null, scrolled = false, appReported = true))
        assertEquals(ScreenVerdict.UNVERIFIABLE, ScreenVerdict.note(comparable = false, changed = false, keyboard = null, scrolled = false, appReported = true))
        assertNull(ScreenVerdict.screenChanged(comparable = true, changed = false, appReported = true))
        assertEquals(false, ScreenVerdict.screenChanged(comparable = true, changed = false, appReported = false))
        assertEquals(true, ScreenVerdict.screenChanged(comparable = true, changed = true, appReported = false))
        assertNull(ScreenVerdict.screenChanged(comparable = false, changed = true, appReported = false))
    }

    @Test fun scrollEndOnlyWithTwoReadableScreens() {
        assertEquals(
            ScreenVerdict.SCROLL_END,
            ScreenVerdict.note(comparable = true, changed = false, keyboard = null, scrolled = true),
        )
        assertEquals(
            ScreenVerdict.UNCHANGED,
            ScreenVerdict.note(comparable = true, changed = false, keyboard = null, scrolled = false),
        )
    }
}
