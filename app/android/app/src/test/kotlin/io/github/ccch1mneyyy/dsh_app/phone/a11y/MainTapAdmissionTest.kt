package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import org.junit.Assert.*
import org.junit.Test

class MainTapAdmissionTest {
    private val screen = Box(0, 0, 400, 800)
    private data class Native(val window: Int, val source: Long)

    private fun frame(label: String = "Skip", bounds: Box = Box(10, 10, 310, 50),
                      complete: Boolean = true, sources: Set<String> = setOf("sample.app")): RuntimeFrame {
        val root = UiNode(bounds = screen, children = listOf(UiNode(ref = 1,
            className = "android.widget.Button", text = label, clickable = true,
            viewId = "sample.app:id/skip", bounds = bounds)))
        val windows = listOf(UiWindow(1, WindowKind.APP, "sample.app", null, screen, root))
        val formatted = ScreenFormat.format(ScreenInput("s0", "Sample", "sample.app", 400, 800, false, windows))
        return RuntimeFrame(ScreenSnapshot("s0", formatted.text, "Sample", "sample.app", readPackages = sources),
            formatted, ScreenFormat.observationKeys(windows), complete)
    }

    private inner class Fixture(localDismiss: Boolean = true) {
        val resolved = frame()
        val native = Native(1, 10)
        var current = resolved
        var currentNative: Native? = native
        var afterCapture: () -> Unit = {}
        var active = true
        var captures = 0
        var policyChecks = 0
        var writes = 0
        var admittedSources: Set<String>? = null
        val admission = MainTapAdmission(localDismiss, resolved.formatted.elements.single(), native,
            resolved.snapshot.readPackages,
            withCapture = { check ->
                captures++
                afterCapture()
                check(current, currentNative)
            },
            allowed = { sources ->
                policyChecks++
                admittedSources = sources
                active
            })

        fun dispatch(target: Native? = native): Boolean {
            if (!admission.permits(target)) return false
            writes++
            return true
        }
    }

    @Test fun aDeclinedTapReportsOnlyAFreshAdmissionFrameOrRequestsANewRead() {
        for (long in listOf(false, true)) for (captured in listOf(false, true)) {
            val f = Fixture(localDismiss = captured)
            f.active = false
            f.current = frame(label = "different page")
            assertFalse(f.dispatch())
            val fresh = if (f.captures == 1) f.current.snapshot.copy(id = "s23") else null
            val result = undispatchedMainTap(long, fresh)
            assertFalse(result.ok)
            assertTrue(result.stoppedBeforeWrite)
            assertEquals(if (captured) 1 else 0, f.captures)
            assertEquals(0, f.writes)
            assertSame(fresh, result.screen)
            assertTrue(result.message.contains(if (long) "长按" else "点击"))
            assertEquals(!captured, result.message.contains("先用 screen"))
        }
    }

    @Test fun aDirectNodeDispatchRechecksTheDismissFingerprint() {
        val f = Fixture()
        f.current = frame(label = "Continue")
        assertFalse(f.dispatch())
        assertEquals(0, f.writes)
    }

    @Test fun anAncestorDispatchCannotBorrowTheCandidatesNativeIdentity() {
        val f = Fixture()
        assertFalse(f.dispatch(Native(1, 9)))
        assertEquals(0, f.writes)
    }

    @Test fun aCoordinateFallbackRechecksItsOriginalDismissBounds() {
        val f = Fixture()
        f.current = frame(bounds = Box(10, 100, 310, 140))
        assertFalse(f.dispatch(null))
        assertEquals(0, f.writes)
    }

    @Test fun aSameFingerprintCloneCannotAuthorizeTheOldNativeNode() {
        val f = Fixture()
        f.currentNative = Native(1, 20)
        assertEquals(f.resolved.formatted.elements.single().fingerprint,
            f.current.formatted.elements.single().fingerprint)
        assertFalse(f.dispatch())
        assertEquals(0, f.writes)
    }

    @Test fun cancellationDuringTheCaptureIsRecheckedBeforeDispatch() {
        val f = Fixture()
        f.afterCapture = { f.active = false }
        assertFalse(f.dispatch())
        assertEquals(1, f.captures)
        assertEquals(1, f.policyChecks)
        assertEquals(0, f.writes)
    }

    @Test fun incompleteOrMissingNativeCapturesNeverAdmitTheLocalTap() {
        for (missingNative in listOf(false, true)) {
            val f = Fixture()
            if (missingNative) f.currentNative = null else f.current = frame(complete = false)
            assertFalse(f.dispatch())
            assertEquals(0, f.writes)
        }
    }

    @Test fun anUnchangedNativeTargetUsesTheFreshFramesReadSources() {
        for (coordinate in listOf(false, true)) {
            val f = Fixture()
            f.current = frame(sources = setOf("sample.app", "overlay.app"))
            assertTrue(f.dispatch(if (coordinate) null else f.native.copy()))
            assertEquals(1, f.captures)
            assertEquals(1, f.policyChecks)
            assertEquals(setOf("sample.app", "overlay.app"), f.admittedSources)
            assertEquals(1, f.writes)
        }
    }

    @Test fun anOrdinaryTapKeepsItsOriginalAdmissionWithoutAnotherCapture() {
        for (target in listOf(Native(1, 10), Native(1, 9), null)) {
            val f = Fixture(localDismiss = false)
            f.current = frame(label = "Changed")
            f.afterCapture = { error("ordinary taps must not sample the local-dismiss gate") }
            assertTrue(f.dispatch(target))
            assertEquals(0, f.captures)
            assertEquals(1, f.policyChecks)
            assertEquals(setOf("sample.app"), f.admittedSources)
            assertEquals(1, f.writes)
        }
    }

    @Test fun anExistingPolicyRefusalStillPreventsDispatch() {
        for (localDismiss in listOf(false, true)) {
            val f = Fixture(localDismiss)
            f.active = false
            assertFalse(f.dispatch())
            assertEquals(0, f.writes)
        }
    }
}
