package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import org.junit.Assert.*
import org.junit.Test

/** The real observation ledger around the same native resolution API used by Core. */
class PhoneTargetResolutionTest {
    private class Driver : PhoneDriver {
        override val screen = PhoneScreen.MAIN
        var resolutions = 0
        var lastDirection: PhoneAction.Direction? = null
        var duringResolve: () -> Unit = {}
        var next: Either<ActionResult, TargetInfo>? = null
        var frame: RuntimeFrame? = null
        override fun availability() = Availability(true)
        override fun foregroundPackage() = "example.app"
        override fun observe(detail: Boolean, image: Boolean) = ScreenSnapshot("s1", "initial", "Example", "example.app")
        override fun runtimeFrame(screenId: String) = frame?.takeIf { it.snapshot.id == screenId }
        override fun target(screenId: String, elementId: Int) =
            TargetInfo(screenId, elementId, "button", "Continue", "example.app", "Example", false, false, false)
        override fun resolveTarget(screenId: String, elementId: Int): Either<ActionResult, TargetInfo> {
            resolutions++
            duringResolve()
            return next ?: Either.Right(target(screenId, elementId))
        }
        override fun resolveTarget(screenId: String, elementId: Int, direction: PhoneAction.Direction): Either<ActionResult, TargetInfo> {
            lastDirection = direction
            return resolveTarget(screenId, elementId)
        }
        override fun perform(action: PhoneAction): ActionResult = error("target lookup must not dispatch")
        override fun open(target: PhoneAppIdentity): ActionResult = error("unused")
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult = error("unused")
    }

    private fun owner(tasks: PhoneTasks) = (tasks.begin() as PhoneTasks.Begin.Go).owner
    private fun frame(id: String) = RuntimeFrame(ScreenSnapshot(id, "fresh", "Example", "example.app"),
        FormattedScreen("fresh", emptyList(), 0, false, emptySet(), 0), emptyList(), complete = true)

    @Test fun resolutionCannotBorrowAnUnobservedTaskOrReplacementDriver() {
        val physical = Driver()
        val tasks = PhoneTasks()
        val ledger = PhoneTaskObservations(tasks)
        val original = owner(tasks)
        val first = ledger.bind(physical, original)
        first.observe(false, false)
        assertTrue(first.resolveTarget("s1", 1) is Either.Right)
        val calls = physical.resolutions
        val otherTasks = PhoneTasks()
        val other = PhoneTaskObservations(otherTasks).bind(physical, owner(otherTasks))
        assertTrue(other.resolveTarget("s1", 1) is Either.Left)
        assertEquals(calls, physical.resolutions)
        val replacement = Driver()
        assertTrue(ledger.bind(replacement, original).resolveTarget("s1", 1) is Either.Left)
        assertEquals(0, replacement.resolutions)
    }

    @Test fun numberedScrollLooksUpItsDirectionOnlyOnTheCurrentOwnedFrame() {
        val tasks = PhoneTasks()
        val physical = Driver()
        val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
        bound.observe(false, false)
        assertTrue(bound.resolveTarget("old", 1, PhoneAction.Direction.DOWN) is Either.Left)
        assertNull(physical.lastDirection)
        assertTrue(bound.resolveTarget("s1", 1, PhoneAction.Direction.UP) is Either.Right)
        assertEquals(PhoneAction.Direction.UP, physical.lastDirection)
        physical.duringResolve = { tasks.stop("retired"); tasks.clearStop(); owner(tasks) }
        assertThrows(InterruptedException::class.java) { bound.resolveTarget("s1", 1, PhoneAction.Direction.DOWN) }
        assertEquals(2, physical.resolutions)
    }

    @Test fun aFreshMatchingRefusalRegistersOnlyItsReturnedScreenForTheSameOwner() {
        val tasks = PhoneTasks()
        val physical = Driver()
        val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
        bound.observe(false, false)
        val fresh = frame("s2")
        physical.frame = fresh
        val refusal = ActionResult(false, "target moved ambiguously", fresh.snapshot, targetMatchRefused = true)
        physical.next = Either.Left(refusal)
        assertSame(refusal, (bound.resolveTarget("s1", 1) as Either.Left).value)
        assertSame(fresh, bound.runtimeFrame("s2"))
        assertNull(bound.target("s1", 1))
        assertNotNull(bound.target("s2", 1))
        assertEquals(1, physical.resolutions)
    }

    @Test fun retiringDuringResolutionCannotPublishItsLateFrameOrReturnATarget() {
        for (refused in listOf(false, true)) {
            val tasks = PhoneTasks()
            val ledger = PhoneTaskObservations(tasks)
            val physical = Driver()
            val bound = ledger.bind(physical, owner(tasks))
            bound.observe(false, false)
            val late = frame("sLate")
            physical.frame = late
            if (refused) physical.next = Either.Left(ActionResult(false, "late mismatch", late.snapshot, targetMatchRefused = true))
            physical.duringResolve = { tasks.stop("retired"); tasks.clearStop(); owner(tasks) }
            assertThrows(InterruptedException::class.java) { bound.resolveTarget("s1", 1) }
            assertEquals(1, physical.resolutions)
            val replacement = ledger.bind(physical, checkNotNull(tasks.activeOwner()))
            assertNull(replacement.runtimeFrame("sLate"))
            assertNull(replacement.target("sLate", 1))
            assertThrows(InterruptedException::class.java) { bound.resolveTarget("s1", 1) }
            assertEquals(1, physical.resolutions)
        }
    }
}
