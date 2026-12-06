package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.*
import org.junit.Test

class NativeSecretPathTest {
    private val frame = Box(0, 0, 400, 800)
    private val far = Box(250, 620, 390, 680)
    private fun windows(vararg nodes: UiNode) = listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame,
        UiNode(bounds = frame, children = nodes.toList())))
    private fun observe(windows: List<UiWindow>, unavailable: Boolean = false, incomplete: Boolean = false,
                        keyboard: Boolean? = false,
                        imagePackages: Set<String>? = windows.mapNotNull { it.packageName }.toSet()) =
        ScreenObservation("example.app", windows, frame, keyboard, unavailable, incomplete,
            ScreenFormat.observationKeys(windows), imagePackages = imagePackages)
    private fun password(bounds: Box = far) = UiNode(bounds = bounds, password = true, editable = true)
    private fun point(current: ScreenObservation, previous: ScreenObservation = current,
                      x: Int = 80, y: Int = 70, unlocked: Boolean = false) =
        current.reusableCoordinates(previous, x, y, x, y, unlocked)

    @Test fun allNativeSecretKindsAllowASeparatePointAndProtectTheirOwnBounds() {
        val fields = listOf(password(),
            UiNode(bounds = far, editable = true, hint = "验证码"),
            UiNode(bounds = far, editable = true, desc = "支付密码"),
            UiNode(bounds = far, editable = true, viewId = "example.app:id/otp_input"),
            UiNode(bounds = far, editable = true, text = "verification code", showingHint = true))
        for (field in fields) {
            val observed = observe(windows(field))
            assertTrue(point(observed))
            assertFalse(point(observed, x = 300, y = 650))
            assertTrue(point(observed, x = 300, y = 650, unlocked = true))
        }
    }

    @Test fun swipeChecksTheSegmentBetweenOrdinaryEndpoints() {
        val observed = observe(windows(password(Box(180, 360, 220, 440))))
        assertTrue(point(observed, x = 50, y = 100))
        assertTrue(point(observed, x = 350, y = 700))
        assertFalse(observed.reusableCoordinates(observed, 50, 100, 350, 700, false))
        assertFalse(observed.reusableCoordinates(observed, 350, 700, 50, 100, false))
        assertTrue(observed.reusableCoordinates(observed, 50, 100, 350, 700, true))
    }

    @Test fun pathRetainsBothOriginalAndCurrentNativeSecretExtents() {
        val original = observe(windows(password(Box(20, 40, 180, 100))))
        val current = observe(windows(password()))
        assertTrue(current.secretFieldsOnPath(original, 80, 70, 80, 70))
        assertTrue(current.secretFieldsOnPath(original, 300, 650, 300, 650))
        assertFalse(current.secretFieldsOnPath(original, 210, 200, 210, 200))
    }

    @Test fun anUnknownSecretExtentDoesNotEstablishASeparateLockedPoint() {
        for (bounds in listOf(Box(0,0,0,0), Box(300,600,250,680), Box(250,680,390,620))) {
            val unknown = observe(windows(password(bounds)))
            val ordinary = observe(windows())
            assertTrue(unknown.secretFieldsOnPath(ordinary, 80, 70, 80, 70))
            assertTrue(ordinary.secretFieldsOnPath(unknown, 80, 70, 80, 70))
            assertFalse(point(unknown))
            assertTrue(point(unknown, unlocked = true))
        }
    }

    @Test fun reversedNativeExtentsRemainUnknownWhenIntegerSubtractionOverflows() {
        for (bounds in listOf(Box(Int.MAX_VALUE,620,Int.MIN_VALUE,680),
                              Box(250,Int.MAX_VALUE,390,Int.MIN_VALUE))) {
            val observed = observe(windows(password(bounds)))
            assertFalse(point(observed))
            assertTrue(point(observed, unlocked = true))
        }
    }

    @Test fun fieldsOutsideTheVisibleTextBudgetStillProtectTheirNativePath() {
        val filler = (0 until 40).map { UiNode(bounds = Box(0, it * 10, 200, it * 10 + 9),
            text = "Ordinary listing item $it with enough description to use the page budget") }
        val windows = windows(*(filler + password()).toTypedArray())
        val screen = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800,
            false, windows, charBudget = 150))
        assertTrue(screen.elements.none { it.password || it.secret })
        assertEquals(listOf(far), secretFieldBounds(windows))
        val observed = observe(windows)
        assertTrue(point(observed))
        assertFalse(point(observed, x = 300, y = 650))
    }

    @Test fun changedUnreadabilityIncompleteRootsAndUnknownImageSourcesStillRefuse() {
        val known = observe(windows(password()))
        val states = listOf(observe(windows(password()), unavailable = true),
            observe(windows(password()), incomplete = true),
            observe(windows(password()), imagePackages = null))
        for (state in states) for (unlocked in listOf(false, true)) {
            assertFalse(point(state, known, unlocked = unlocked))
            assertFalse(point(known, state, unlocked = unlocked))
        }
    }

    @Test fun unlockDoesNotPermitChangedWindowContextOrContent() {
        val known = observe(windows(password()))
        val changedWindow = observe(listOf(UiWindow(2, WindowKind.APP, "example.app", null, frame,
            UiNode(bounds = frame, children = listOf(password())))))
        val changedContent = observe(windows(password(), UiNode(bounds = Box(0,0,100,40), text = "New content")))
        assertFalse(point(changedWindow, known, unlocked = true))
        assertFalse(point(changedContent, known, unlocked = true))
    }

    @Test fun aSeparateSecretDoesNotRestoreWholePageOrKeyboardEquality() {
        fun page(label: String, ticker: String) = windows(password(),
            UiNode(bounds = Box(20, 40, 180, 100), text = label, clickable = true),
            UiNode(bounds = Box(20, 500, 180, 550), text = ticker))
        val previous = observe(page("Continue", "Before"))
        val distant = observe(page("Continue", "After"), keyboard = null)
        assertTrue(point(distant, previous))
        assertTrue(point(distant, previous, unlocked = true))
        assertFalse(distant.reusableCoordinates(previous))
        val local = observe(page("Pay", "After"), keyboard = null)
        assertFalse(point(local, previous, unlocked = true))
    }

    @Test fun callsWithoutAGestureKeepTheirExistingSecretRestriction() {
        val ordinary = observe(windows(UiNode(bounds = far, editable = true, hint = "Search")))
        assertTrue(ordinary.reusableCoordinates(ordinary))
        val secret = observe(windows(password()))
        assertTrue(point(secret))
        assertFalse(secret.reusableCoordinates(secret))
    }

    @Test fun nativeRectanglesRetainTheirHalfOpenEdges() {
        val observed = observe(windows(password()))
        assertFalse(point(observed, x = 250, y = 620))
        assertFalse(point(observed, x = 389, y = 679))
        assertTrue(point(observed, x = 390, y = 650))
        assertTrue(point(observed, x = 300, y = 680))
    }
}
