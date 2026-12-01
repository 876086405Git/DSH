package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenInput
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiNode
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiWindow
import io.github.ccch1mneyyy.dsh_app.phone.a11y.WindowKind
import io.github.ccch1mneyyy.dsh_app.phone.a11y.secretFieldBounds
import org.junit.Assert.*
import org.junit.Test

class RuntimeSensitiveStopTest {
    private val bounds = Box(0, 0, 400, 800)
    private val run = RuntimeWait({ 1_000 }, stopOnSensitive = true)
    private fun windows(nodes: List<UiNode>) = listOf(UiWindow(1, WindowKind.APP, "example.app", null,
        bounds, UiNode(bounds = bounds, children = nodes)))

    @Test fun aFreshPasswordElsewhereStopsEvenWhenTheOldButtonStillMatchesAndTheFieldIsNotRendered() {
        val button = UiNode(text = "Continue", clickable = true, bounds = Box(20, 20, 380, 70))
        val filler = UiNode(text = "Description ".repeat(30), bounds = Box(20, 100, 380, 150))
        val password = UiNode(editable = true, password = true, hint = "Password", text = "private value",
            bounds = Box(20, 300, 380, 350))
        val before = windows(listOf(button, filler))
        val fresh = windows(listOf(button, filler, password))
        val originalTarget = ScreenFormat.index(before).single { it.fullText == "Continue" }
        val freshTarget = ScreenFormat.index(fresh).single { it.fullText == "Continue" }
        assertEquals(originalTarget.fingerprint, freshTarget.fingerprint)
        val rendered = ScreenFormat.format(ScreenInput("s2", "Example", "example.app", 400, 800, false,
            fresh, charBudget = 150))
        assertTrue(rendered.hidden > 0)
        assertTrue(rendered.elements.none { it.password || it.secret })
        assertTrue(run.shouldStopForSensitive(hidden = false) { secretFieldBounds(fresh).isNotEmpty() })
        assertFalse(rendered.text.contains("private value"))
    }

    @Test fun theNewGuardIsDisabledByDefaultWithoutInspectingTheTree() {
        val ordinaryRequest = RuntimeWait({ 1_000 })
        for (hidden in listOf(false, true)) {
            assertFalse(ordinaryRequest.shouldStopForSensitive(hidden) {
                fail("A default request must not introduce an extra field inspection")
                true
            })
        }
    }

    @Test fun anExplicitHiddenWindowStopsWithoutRequiringReadableFields() {
        assertTrue(run.shouldStopForSensitive(hidden = true) {
            fail("The hidden-window marker is already sufficient")
            false
        })
    }

    @Test fun unknownContentAndOrdinaryTextAreNotInventedSensitiveEvidence() {
        val ordinary = windows(listOf(
            UiNode(text = "Login, password and verification code help", bounds = Box(20, 20, 380, 70)),
            UiNode(editable = true, hint = "Search", text = "password verification code otp", showingHint = false,
                bounds = Box(20, 100, 380, 150)),
        ))
        val unknown = listOf(UiWindow(1, WindowKind.APP, null, null, bounds, null))
        for (captured in listOf(ordinary, unknown, emptyList())) {
            assertFalse(run.shouldStopForSensitive(hidden = false) { secretFieldBounds(captured).isNotEmpty() })
        }
    }

    @Test fun anObservedCodeFieldUsesTheExistingWholeTreeClassification() {
        val captured = windows(listOf(UiNode(editable = true, hint = "验证码", bounds = Box(20, 20, 380, 70))))
        assertTrue(run.shouldStopForSensitive(hidden = false) { secretFieldBounds(captured).isNotEmpty() })
    }
}
