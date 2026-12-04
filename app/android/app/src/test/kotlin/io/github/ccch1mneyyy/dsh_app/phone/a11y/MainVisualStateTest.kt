package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.*
import org.junit.Test

class MainVisualStateTest {
    @Test fun windowEventAfterScreenshotKeepsItsCandidateForLocalVerification() {
        val state = MainVisualState(Any())
        val scope = state.observed(1, "example.app")
        state.publish("s1")
        val capturedTransitions = state.transitions()
        state.windowChanged()
        assertTrue(state.candidate("s1", capturedTransitions, packages = setOf("example.app")) { setOf("example.app") })
        assertFalse(state.imageAccepted("s1"))
        state.accept("s1")
        assertTrue(state.imageAccepted("s1"))
        assertTrue(state.consume("s1"))
        assertSame(scope, state.scope("s1"))
    }

    @Test fun aTransientAppDuringCaptureCannotBorrowTheOriginalAppsFinalMetadata() {
        val state = MainVisualState(Any())
        state.observed(1, "example.app")
        state.publish("s1")
        val captureStarted = state.transitions()
        state.windowChanged() // denied.app supplies the frame
        state.windowChanged() // example.app is visible again before the metadata read
        val captureCompleted = state.transitions()
        var metadataReads = 0
        assertFalse(state.candidate("s1", captureStarted, packages = setOf("example.app"),
            completedTransitions = captureCompleted) { metadataReads++; setOf("example.app") })
        state.accept("s1")
        assertFalse(state.imageAccepted("s1"))
        assertEquals(0, metadataReads)
    }

    @Test fun repeatedWindowEventsDoNotPreventFinalImageAcceptance() {
        val state = MainVisualState(Any())
        state.observed(1, "example.app")
        state.publish("s1")
        val capturedTransitions = state.transitions()
        state.candidate("s1", capturedTransitions, packages = setOf("example.app")) { setOf("example.app") }
        state.accept("s1")
        state.windowChanged()
        state.windowChanged()
        state.candidate("s1", capturedTransitions, packages = setOf("example.app")) { setOf("example.app") }
        state.accept("s1")
        assertTrue(state.consume("s1"))
        assertFalse(state.consume("s1"))
    }

    @Test fun sameWindowNewCandidatePreservesScopeButNeedsItsOwnFinalAcceptance() {
        val state = MainVisualState(Any())
        val scope = state.observed(11, "example.app")
        state.publish("s1"); state.candidate("s1", state.transitions())
        assertFalse(state.imageAccepted("s1"))
        state.accept("s1"); assertTrue(state.imageAccepted("s1"))
        assertSame(scope, state.observed(11, "example.app"))
        state.publish("s2"); state.candidate("s2", state.transitions())
        assertSame(scope, state.scope("s2")); assertNull(state.scope("s1"))
        assertFalse(state.imageAccepted("s2")); state.accept("s1")
        assertFalse(state.imageAccepted("s2"))
        state.accept("s2"); assertTrue(state.consume("s2")); assertFalse(state.consume("s2"))
    }

    @Test fun intermediateWindowOrUnknownCannotReviveEvenBeforeAnotherPublish() {
        val state = MainVisualState(Any())
        val first = state.observed(1, "example.app"); state.publish("s1")
        state.observed(2, "example.app")
        val returned = state.observed(1, "example.app")
        assertNotSame(first, returned); assertNull(state.scope("s1"))
        state.publish("s2"); assertSame(returned, state.scope("s2"))
        state.observed(null, null)
        assertNotSame(returned, state.observed(1, "example.app")); assertNull(state.scope("s2"))
    }

    @Test fun windowEventsAfterTheScreenshotKeepCoordinatesForLocalVerification() {
        val state = MainVisualState(Any())
        val scope = state.observed(1, "example.app"); state.publish("s1"); state.candidate("s1", state.transitions()); state.accept("s1")
        assertTrue(state.imageAccepted("s1"))
        // Toast/IME events alone are not evidence that the target neighbourhood changed.
        state.windowChanged(); state.windowChanged()
        assertTrue(state.imageAccepted("s1")); assertTrue(state.consume("s1"))
        state.accept("s1"); assertFalse(state.imageAccepted("s1"))
        assertSame(scope, state.scope("s1"))
        state.publish("s2"); state.candidate("s2", state.transitions()); state.accept("s2"); assertTrue(state.consume("s2"))
    }

    @Test fun filteredCandidateAndTextOnlySnapshotsNeverAuthorizeAnyCoordinate() {
        val state = MainVisualState(Any())
        state.observed(1, "example.app"); state.publish("s1"); state.candidate("s1", state.transitions())
        // Real Core drops the image and therefore does not call acceptVisualObservation.
        assertFalse(state.consume("s1"))
        state.publish("s2"); state.accept("s2") // no actual candidate
        assertFalse(state.consume("s2"))
        // UNKNOWN may still receive one-shot human approval, but must first have a delivered image.
        state.observed(null, null); state.publish("s3"); state.candidate("s3", state.transitions())
        assertFalse(state.consume("s3")); state.accept("s3"); assertTrue(state.consume("s3"))
    }

    @Test fun abortAndConnectionEpochRejectLateAcceptanceAndOldWindow() {
        val epoch = Any(); val state = MainVisualState(epoch)
        val old = state.observed(1, "example.app"); state.publish("s1"); state.candidate("s1", state.transitions())
        state.invalidate(); state.accept("s1")
        assertNull(state.scope("s1")); assertFalse(state.imageAccepted("s1")); assertFalse(state.isCurrent(old, state.transitions()))
        assertNotEquals(old, MainVisualState(Any()).observed(1, "example.app"))
    }
    @Test fun anEventKeepsTheCandidateButDoesNotReplaceFinalAcceptance() {
        val state = MainVisualState(Any())
        state.observed(1, "example.app")
        state.publish("s1")
        val captured = state.transitions()
        state.windowChanged()
        assertTrue(state.candidate("s1", captured, packages = setOf("example.app")) { setOf("example.app") })
        assertFalse(state.imageAccepted("s1"))
        state.accept("s1")
        assertTrue(state.imageAccepted("s1"))
        state.publish("s2")
        assertTrue(state.candidate("s2", state.transitions()))
        assertFalse(state.imageAccepted("s2"))
        state.accept("s2")
        assertTrue(state.consume("s2"))
    }

    @Test fun candidateResultRejectsReplacedPublishAndInvalidation() {
        val state = MainVisualState(Any())
        state.publish("s1")
        val captured = state.transitions()
        state.publish("s2")
        assertFalse(state.candidate("s1", captured))
        assertTrue(state.candidate("s2", captured))
        state.invalidate()
        assertFalse(state.candidate("s2", captured))
    }

    @Test fun aNewAppDuringScreenshotCannotBecomeAPublishedImageCandidate() {
        val state = MainVisualState(Any())
        state.publish("s1")
        val captureStarted = state.transitions()
        state.windowChanged()
        var metadataReads = 0
        assertFalse(state.candidate("s1", captureStarted, packages = setOf("example.app", "system.ui")) {
            metadataReads++; setOf("example.app", "system.ui", "denied.app")
        })
        state.accept("s1")
        assertFalse(state.imageAccepted("s1"))
        assertEquals(1, metadataReads)
    }

    @Test fun sameAppToastImeAndPopupEventsNeedOnlyOneMetadataRead() {
        val state = MainVisualState(Any())
        state.publish("s1")
        val captureStarted = state.transitions()
        repeat(3) { state.windowChanged() }
        var metadataReads = 0
        val packages = setOf("example.app", "keyboard.app", "system.ui")
        assertTrue(state.candidate("s1", captureStarted, packages = packages) { metadataReads++; packages })
        state.accept("s1")
        assertTrue(state.imageAccepted("s1"))
        assertEquals(1, metadataReads)
    }

    @Test fun anEventFreeScreenshotDoesNotEnumerateWindowsAgain() {
        val state = MainVisualState(Any())
        state.publish("s1")
        var metadataReads = 0
        assertTrue(state.candidate("s1", state.transitions(), packages = setOf("example.app")) {
            metadataReads++; error("must not read")
        })
        assertEquals(0, metadataReads)
    }

    @Test fun anUnreadableScreenshotRejectsEveryEventBeforeOrAfterAcceptance() {
        for (duringCapture in listOf(false, true)) {
            val state = MainVisualState(Any())
            state.publish("s1")
            val captureStarted = state.transitions()
            if (duringCapture) state.windowChanged()
            var metadataReads = 0
            assertEquals(!duringCapture, state.candidate("s1", captureStarted, readableTree = false) {
                metadataReads++
                error("an unreadable image cannot use package metadata to survive an event")
            })
            assertEquals(0, metadataReads)
            state.accept("s1")
            if (!duringCapture) {
                assertTrue(state.imageAccepted("s1"))
                state.windowChanged()
            }
            assertFalse(state.imageAccepted("s1"))
            assertFalse(state.consume("s1"))
        }
    }

    @Test fun anotherEventOrUnavailableListDuringMetadataReadCannotPublishAnOldCandidate() {
        for (anotherEvent in listOf(false, true)) {
            val state = MainVisualState(Any())
            state.publish("s1")
            val captureStarted = state.transitions()
            state.windowChanged()
            assertFalse(state.candidate("s1", captureStarted, packages = setOf("example.app")) {
                if (anotherEvent) { state.windowChanged(); setOf("example.app") } else null
            })
            state.accept("s1")
            assertFalse(state.imageAccepted("s1"))
        }
    }

    @Test fun aFailedMetadataReadDropsOnlyTheCandidateAndDoesNotConsumeCancellation() {
        val state = MainVisualState(Any())
        state.publish("s1")
        val captureStarted = state.transitions()
        state.windowChanged()
        assertFalse(state.candidate("s1", captureStarted) { throw IllegalStateException("window disappeared") })
        assertFalse(state.imageAccepted("s1"))
        try {
            state.candidate("s1", captureStarted) { throw InterruptedException("stop") }
            fail("cancellation must propagate")
        } catch (_: InterruptedException) { }
    }
}
