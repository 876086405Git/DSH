package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.*
import org.junit.Test

class ScreenCoordinateReuseTest {
    private val frame = Box(0, 0, 400, 800)
    private val targetBox = Box(160, 180, 240, 220)
    private fun target(text: String = "Continue", bounds: Box = targetBox, enabled: Boolean = true,
                       desc: String? = null, hint: String? = null) =
        UiNode(className = "android.widget.Button", text = text, bounds = bounds, clickable = true, enabled = enabled,
            desc = desc, hint = hint)
    private fun window(nodes: List<UiNode>, id: Int = 1, pkg: String = "example.app", bounds: Box = frame) =
        UiWindow(id, WindowKind.APP, pkg, null, bounds, UiNode(bounds = bounds, children = nodes))
    private fun observation(windows: List<UiWindow>, pkg: String = "example.app", keyboard: Boolean? = false,
                            unavailable: Boolean = false, occlusions: List<Box> = emptyList(),
                            packages: Set<String>? = windows.mapNotNull { it.packageName }.toSet()) =
        ScreenObservation(pkg, windows, frame, keyboard, unavailable, false,
            ScreenFormat.observationKeys(windows), occlusions, packages)
    private fun screen(nodes: List<UiNode>, keyboard: Boolean? = false, unavailable: Boolean = false) =
        observation(listOf(window(nodes)), keyboard = keyboard, unavailable = unavailable)

    @Test fun distantTickerChangesDoNotInvalidateAnUnchangedTarget() {
        fun capture(ticker: String) = screen(listOf(target(), UiNode(text = ticker, bounds = Box(0, 600, 400, 650))))
        val before = capture("09:00")
        val current = capture("09:01")
        assertTrue(current.reusableCoordinates(before, 200, 200))
        assertFalse(current.reusableCoordinates(before)) // Existing scroll/OCR context still compares the full screen.
    }

    @Test fun unreadableWindowIdentityCannotPassAnUnchangedLocalTarget() {
        val windows = listOf(window(listOf(target())))
        val known = observation(windows)
        val unknown = observation(windows, packages = null)
        assertFalse(unknown.reusableCoordinates(known, 200, 200))
        assertFalse(known.reusableCoordinates(unknown, 200, 200))
        assertFalse(unknown.reusableCoordinates(unknown, 200, 200))
    }

    @Test fun targetLabelStateAndBoundsChangesRequireANewObservation() {
        val before = screen(listOf(target()))
        for (changed in listOf(target("发送"), target(enabled = false), target(bounds = Box(165, 180, 245, 220)))) {
            assertFalse(screen(listOf(changed)).reusableCoordinates(before, 200, 200))
        }
    }

    @Test fun aRiskHiddenByTheDisplayedLabelStillRetiresTheCoordinate() {
        val before = screen(listOf(target()))
        for (changed in listOf(target(desc = "发送"), target(hint = "支付"), target(hint = "验证码"))) {
            val current = screen(listOf(changed))
            assertFalse(current.reusableCoordinates(before, 200, 200))
        }
    }

    @Test fun descriptionIsIdentityWhileAnOrdinaryHiddenHintCanChange() {
        val before = screen(listOf(target()))
        assertFalse(screen(listOf(target(desc = "下一页"))).reusableCoordinates(before, 200, 200))
        assertTrue(screen(listOf(target(hint = "继续"))).reusableCoordinates(before, 200, 200))
        val sensitive = screen(listOf(target(desc = "发送")))
        assertTrue(screen(listOf(target(desc = "发送"))).reusableCoordinates(sensitive, 200, 200))
        assertFalse(screen(listOf(target(desc = "下一页"))).reusableCoordinates(sensitive, 200, 200))
    }

    @Test fun aDistantRiskChangeDoesNotRetireTheCoordinate() {
        fun capture(description: String) = screen(listOf(target(),
            target(bounds = Box(0, 600, 100, 650), desc = description)))
        val before = capture("继续")
        assertTrue(capture("发送").reusableCoordinates(before, 200, 200))
        assertTrue(capture("支付").reusableCoordinates(before, 200, 200))
    }

    @Test fun aFoldedAncestorRiskStillBelongsToItsTargetNeighbourhood() {
        fun capture(hint: String?) = observation(listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame,
            UiNode(bounds = frame, hint = hint, children = listOf(target())))))
        val before = capture(null)
        val current = capture("发送")
        assertEquals(before.elements, current.elements)
        assertFalse(current.reusableCoordinates(before, 200, 200))
    }

    @Test fun theNeighbourhoodUsesOneEighthOfEachScreenDimensionIncludingItsBoundary() {
        val before = screen(listOf(target()))
        // For (200,200), x=150..250 and y=100..300 belong to the neighbourhood.
        for (bounds in listOf(Box(150, 150, 151, 151), Box(250, 150, 251, 151),
            Box(190, 100, 191, 101), Box(190, 300, 191, 301))) {
            assertFalse(screen(listOf(target(), UiNode(text = "new", bounds = bounds))).reusableCoordinates(before, 200, 200))
        }
        for (bounds in listOf(Box(148, 150, 150, 151), Box(251, 150, 252, 151),
            Box(190, 98, 191, 100), Box(190, 301, 191, 302))) {
            assertTrue(screen(listOf(target(), UiNode(text = "new", bounds = bounds))).reusableCoordinates(before, 200, 200))
        }
    }

    @Test fun aDistantPopupAndKeyboardCanChangeWithoutRetiringTheTarget() {
        val main = window(listOf(target()))
        val packages = setOf("example.app", "keyboard.app")
        val before = observation(listOf(main), packages = packages)
        val toast = window(listOf(UiNode(text = "Saved", bounds = Box(10, 650, 200, 700))), id = 2,
            bounds = Box(0, 620, 400, 720))
        val current = observation(listOf(toast, main), keyboard = true, occlusions = listOf(Box(0, 500, 400, 800)), packages = packages)
        assertTrue(current.reusableCoordinates(before, 200, 200))
        assertFalse(current.reusableCoordinates(before))
    }

    @Test fun aNewPopupOrImeCoveringTheTargetRequiresANewObservation() {
        val main = window(listOf(target()))
        val before = observation(listOf(main))
        val popup = window(emptyList(), id = 2, bounds = Box(150, 100, 260, 300))
        assertFalse(observation(listOf(popup, main)).reusableCoordinates(before, 200, 200))
        assertFalse(observation(listOf(main), keyboard = true, occlusions = listOf(Box(0, 250, 400, 800)))
            .reusableCoordinates(before, 200, 200))
    }

    @Test fun emptyOrUnreadableContentNeedsTheWholeObservedContextToStayIdentical() {
        for (unreadable in listOf(false, true)) {
            val before = screen(emptyList(), keyboard = null, unavailable = unreadable)
            assertFalse(before.readableTree)
            assertTrue(screen(emptyList(), keyboard = null, unavailable = unreadable).reusableCoordinates(before, 200, 200))
            val current = screen(emptyList(), keyboard = true, unavailable = unreadable)
            assertFalse(current.reusableCoordinates(before, 200, 200))
            assertFalse(current.reusableCoordinates(before))
            assertFalse(current.comparableTo(before)) // The gesture still does not prove semantic success.
        }
    }

    @Test fun secretFieldsAndRealAppOrWindowChangesStillRejectEmptyTreeCoordinates() {
        val before = screen(emptyList(), unavailable = true)
        val secret = UiNode(bounds = targetBox, password = true, editable = true)
        assertFalse(screen(listOf(secret), unavailable = true).reusableCoordinates(before, 200, 200))
        assertFalse(observation(listOf(window(emptyList(), pkg = "another.app")), pkg = "another.app", unavailable = true)
            .reusableCoordinates(before, 200, 200))
        assertFalse(observation(listOf(window(emptyList(), id = 2)), unavailable = true).reusableCoordinates(before, 200, 200))
        assertFalse(before.reusableCoordinates(before, -1, 200))
        assertFalse(before.reusableCoordinates(before, 400, 200))
    }

    @Test fun anUnreadableImageAlsoRetainsItsWholeOcclusionContext() {
        val windows = listOf(window(emptyList()))
        val occlusions = listOf(Box(0, 600, 400, 800))
        val before = observation(windows, unavailable = true, occlusions = occlusions)
        assertTrue(observation(windows, unavailable = true, occlusions = occlusions).reusableCoordinates(before, 200, 200))
        assertFalse(observation(windows, unavailable = true, occlusions = listOf(Box(0, 150, 400, 800)))
            .reusableCoordinates(before, 200, 200))
    }

    @Test fun aChangedInputValueInTheNeighbourhoodIsComparedPastTheDisplayBudget() {
        fun capture(value: String) = screen(listOf(UiNode(className = "android.widget.EditText", editable = true,
            hint = "Search", text = value, bounds = targetBox), UiNode(text = "Stable", bounds = Box(0, 600, 400, 650))))
        val before = capture("a".repeat(200))
        assertFalse(capture("a".repeat(200) + "b").reusableCoordinates(before, 200, 200))
        assertTrue(capture("a".repeat(200)).reusableCoordinates(before, 200, 200))
    }

    @Test fun aRealDisplaySizeChangeRejectsOtherwiseIdenticalLocalElements() {
        val windows = listOf(window(listOf(target())))
        val before = observation(windows)
        val rotated = ScreenObservation("example.app", windows, Box(0, 0, 800, 400), false, false, false,
            ScreenFormat.observationKeys(windows))
        assertFalse(rotated.reusableCoordinates(before, 200, 200))
    }

    @Test fun localChecksRemoveOnlyTheUnrelatedRefusalsInAFixedTenCaseSet() {
        val main = window(listOf(target()))
        val before = observation(listOf(main))
        val empty = screen(emptyList(), unavailable = true)
        val farPopup = window(emptyList(), id = 2, bounds = Box(0, 600, 400, 700))
        val nearPopup = window(emptyList(), id = 2, bounds = targetBox)
        val cases = listOf(
            before to observation(listOf(main)),
            before to screen(listOf(target(), UiNode(text = "09:01", bounds = Box(0, 600, 400, 650)))),
            before to observation(listOf(main), keyboard = true, occlusions = listOf(Box(0, 500, 400, 800))),
            before to observation(listOf(farPopup, main)),
            empty to screen(emptyList(), unavailable = true),
            before to screen(listOf(target("发送"))),
            before to observation(listOf(nearPopup, main)),
            before to observation(listOf(window(listOf(target()), pkg = "another.app")), pkg = "another.app"),
            before to screen(listOf(target(), UiNode(password = true, editable = true, bounds = Box(160, 240, 240, 280)))),
            before to ScreenObservation("example.app", listOf(main), Box(0, 0, 800, 400), false, false, false,
                ScreenFormat.observationKeys(listOf(main))),
        )
        assertEquals(1, cases.count { (old, current) -> current.reusableCoordinates(old) })
        assertEquals(5, cases.count { (old, current) -> current.reusableCoordinates(old, 200, 200) })
    }

    @Test fun aSwipeComparesItsEndNeighbourhoodAsWellAsItsStart() {
        val end = 200 to 650
        val before = screen(listOf(target(), target("End", Box(160, 630, 240, 670))))
        val changed = screen(listOf(target(), target("Changed", Box(160, 630, 240, 670))))
        assertTrue(changed.reusableCoordinates(before, 200, 200))
        assertFalse(changed.reusableCoordinates(before, 200 to 200, end))
        assertTrue(before.reusableCoordinates(before, 200 to 200, end))
    }

    @Test fun swipeStillIgnoresAChangeOutsideBothEndpointNeighbourhoods() {
        val before = screen(listOf(target(), target("End", Box(160, 630, 240, 670))))
        val far = screen(listOf(target(), target("End", Box(160, 630, 240, 670)),
            UiNode(text = "09:01", bounds = Box(0, 380, 80, 410))))
        assertTrue(far.reusableCoordinates(before, 200 to 200, 200 to 650))
    }

    @Test fun aNewImageSourceOutsideTheTargetStillRetiresItsCoordinates() {
        val windows = listOf(window(listOf(target())))
        fun sources(packages: Set<String>) = ScreenObservation("example.app", windows, frame, false, false, false,
            ScreenFormat.observationKeys(windows), imagePackages = packages)
        val before = sources(setOf("example.app", "keyboard.app"))
        assertTrue(sources(setOf("example.app", "keyboard.app")).reusableCoordinates(before, 200, 200))
        assertTrue(sources(setOf("example.app")).reusableCoordinates(before, 200, 200))
        assertFalse(sources(setOf("example.app", "keyboard.app", "denied.app")).reusableCoordinates(before, 200, 200))
    }
}
