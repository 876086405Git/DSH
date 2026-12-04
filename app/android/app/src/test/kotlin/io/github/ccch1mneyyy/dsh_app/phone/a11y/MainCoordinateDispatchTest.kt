package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.ActionDeadline
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class MainCoordinateDispatchTest {
    private val frame = Box(0, 0, 400, 800)
    private fun observation(label: String = "Continue", pkg: String = "example.app", empty: Boolean = false,
                            desc: String? = null, hint: String? = null) : ScreenObservation {
        val nodes = if (empty) emptyList() else listOf(UiNode(text = label, clickable = true, bounds = Box(160, 180, 240, 220),
            desc = desc, hint = hint))
        val windows = listOf(UiWindow(1, WindowKind.APP, pkg, null, frame, UiNode(bounds = frame, children = nodes)))
        return ScreenObservation(pkg, windows, frame, false, empty, false, ScreenFormat.observationKeys(windows))
    }

    private class Run(val state: MainVisualState = MainVisualState(Any()), val readableTree: Boolean = true) {
        var scope = state.observed(1, "example.app")
        var revision = state.transitions()
        var reads = 0
        var writes = 0
        val tasks = PhoneTasks()
        val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner

        fun ticket(deadline: ActionDeadline? = null, check: () -> Boolean): CoordinateDispatch =
            CoordinateDispatch(Thread.currentThread(), { state.isCurrent(scope, revision) }, { claim ->
                var accepted = false
                tasks.runIfCurrent(owner) { accepted = claim() }
                accepted
            }, deadline, revalidate = {
                val checked = state.revalidateCoordinates(revision, readableTree) { reads++; check() }
                if (checked == null) false else { revision = checked; true }
            }) { writes++; true }
    }

    @Test fun unchangedEventFreeCoordinatesDoNotReadTheTreeAgain() {
        val run = Run()
        val ticket = run.ticket { error("no window event requires no additional capture") }
        ticket.run()
        assertTrue(ticket.awaitStart(0))
        assertEquals(0, run.reads)
        assertEquals(1, run.writes)
    }

    @Test fun aWindowEventAfterVerificationRechecksOnceThenDispatchesAnUnchangedTarget() {
        val run = Run()
        val before = observation()
        val ticket = run.ticket { observation().reusableCoordinates(before, 200, 200) }
        run.state.windowChanged()
        ticket.run()
        assertTrue(ticket.awaitStart(0))
        assertEquals(1, run.reads)
        assertEquals(1, run.writes)
        ticket.run()
        assertEquals(1, run.reads)
        assertEquals(1, run.writes)
    }

    @Test fun aChangedLocalTargetOrForegroundAppStopsTheQueuedGesture() {
        for (changed in listOf(observation("发送"), observation(pkg = "another.app"))) {
            val run = Run()
            val before = observation()
            val ticket = run.ticket { changed.reusableCoordinates(before, 200, 200) }
            run.state.windowChanged()
            ticket.run()
            assertFalse(ticket.awaitStart(0))
            assertEquals(1, run.reads)
            assertEquals(0, run.writes)
        }
    }

    @Test fun aNewSensitiveDescriptionOrHintStopsTheQueuedGesture() {
        for (changed in listOf(observation(desc = "发送"), observation(hint = "支付"))) {
            val run = Run()
            val before = observation()
            val ticket = run.ticket { changed.reusableCoordinates(before, 200, 200) }
            run.state.windowChanged()
            ticket.run()
            assertFalse(ticket.awaitStart(0))
            assertEquals(1, run.reads)
            assertEquals(0, run.writes)
        }
    }

    @Test fun anOrdinaryDescriptionChangeStopsButAnOrdinaryHintChangeStillDispatches() {
        for ((changed, expected) in listOf(observation(desc = "下一页") to false, observation(hint = "继续") to true)) {
            val run = Run()
            val before = observation()
            val ticket = run.ticket { changed.reusableCoordinates(before, 200, 200) }
            run.state.windowChanged()
            ticket.run()
            assertEquals(expected, ticket.awaitStart(0))
            assertEquals(1, run.reads)
            assertEquals(if (expected) 1 else 0, run.writes)
        }
    }

    @Test fun anAcceptedEmptyTreeImageIsRetiredByAnEventWithoutAnotherRead() {
        val run = Run(readableTree = false)
        run.scope = run.state.observed(null, null)
        run.state.publish("image")
        run.state.candidate("image", run.revision, readableTree = false)
        assertFalse(run.state.consume("image"))
        run.state.accept("image")
        assertTrue(run.state.consume("image"))
        val before = observation(empty = true)
        val ticket = run.ticket { observation(empty = true).reusableCoordinates(before, 200, 200) }
        run.state.windowChanged()
        ticket.run()
        assertFalse(ticket.awaitStart(0))
        assertEquals(0, run.reads)
        assertEquals(0, run.writes)
        assertFalse(run.state.consume("image"))
    }

    @Test fun anAcceptedEmptyTreeImageCanDispatchWhenNoEventIntervenes() {
        val run = Run(readableTree = false)
        run.scope = run.state.observed(null, null)
        run.state.publish("image")
        assertTrue(run.state.candidate("image", run.revision, readableTree = false))
        run.state.accept("image")
        assertTrue(run.state.consume("image"))
        val ticket = run.ticket { error("no event needs no additional tree") }
        ticket.run()
        assertTrue(ticket.awaitStart(0))
        assertEquals(0, run.reads)
        assertEquals(1, run.writes)
    }

    @Test fun aLateChangeAtOnlyTheSwipeEndpointStopsTheActualSend() {
        val start = 200 to 200
        val end = 200 to 650
        fun screen(endLabel: String) : ScreenObservation {
            val nodes = listOf(UiNode(text = "Start", clickable = true, bounds = Box(160, 180, 240, 220)),
                UiNode(text = endLabel, clickable = true, bounds = Box(160, 630, 240, 670)))
            val windows = listOf(UiWindow(1, WindowKind.APP, "example.app", null, frame,
                UiNode(bounds = frame, children = nodes)))
            return ScreenObservation("example.app", windows, frame, false, false, false, ScreenFormat.observationKeys(windows))
        }
        val before = screen("End")
        for (changed in listOf(false, true)) {
            val run = Run()
            val current = screen(if (changed) "Changed" else "End")
            assertTrue(current.reusableCoordinates(before, start.first, start.second))
            val ticket = run.ticket { current.reusableCoordinates(before, start, end) }
            run.state.windowChanged()
            ticket.run()
            assertEquals(!changed, ticket.awaitStart(0))
            assertEquals(1, run.reads)
            assertEquals(if (changed) 0 else 1, run.writes)
        }
    }

    @Test fun stopDuringTheLocalReadWinsAndTheReadDoesNotHoldTheTaskLock() {
        val run = Run()
        val pool = Executors.newSingleThreadExecutor()
        try {
            var stoppedDuringRead = false
            val ticket = run.ticket {
                pool.submit { run.tasks.stop("during local recheck") }.get(5, TimeUnit.SECONDS)
                stoppedDuringRead = true
                true
            }
            run.state.windowChanged()
            ticket.run()
            assertTrue(stoppedDuringRead)
            assertFalse(ticket.awaitStart(0))
            assertEquals(1, run.reads)
            assertEquals(0, run.writes)
        } finally { pool.shutdownNow() }
    }

    @Test fun abortOrAnotherWindowEventDuringTheReadCannotAuthorizeTheQueuedStart() {
        for (abort in listOf(false, true)) {
            val run = Run()
            val ticket = run.ticket {
                if (abort) run.state.invalidate() else run.state.windowChanged()
                true
            }
            run.state.windowChanged()
            ticket.run()
            assertFalse(ticket.awaitStart(0))
            assertEquals(0, run.writes)
        }
    }

    @Test fun aDeadlineReachedDuringTheReadStillPreventsDispatch() {
        val run = Run()
        var now = 99L
        val deadline = ActionDeadline(100L) { now }
        val ticket = run.ticket(deadline) { now = 100L; true }
        run.state.windowChanged()
        ticket.run()
        assertFalse(ticket.awaitStart(0))
        assertTrue(deadline.blocked)
        assertEquals(0, run.writes)
    }

    @Test fun aCancelledQueuedTicketDoesNotPerformItsLateRead() {
        val run = Run()
        val ticket = run.ticket { true }
        run.state.windowChanged()
        assertFalse(ticket.awaitStart(0))
        ticket.run()
        assertEquals(0, run.reads)
        assertEquals(0, run.writes)
    }

    @Test fun cancellationDuringTheLocalReadCannotDispatchAfterThatReadCompletes() {
        val run = Run()
        val entered = CountDownLatch(1)
        val finish = CountDownLatch(1)
        val executor = Executors.newSingleThreadExecutor()
        try {
            val ticket = run.ticket { entered.countDown(); check(finish.await(5, TimeUnit.SECONDS)); true }
            run.state.windowChanged()
            val work = executor.submit { ticket.run() }
            assertTrue(entered.await(5, TimeUnit.SECONDS))
            assertFalse(ticket.awaitStart(0))
            finish.countDown()
            work.get(5, TimeUnit.SECONDS)
            assertEquals(1, run.reads)
            assertEquals(0, run.writes)
        } finally { finish.countDown(); executor.shutdownNow() }
    }

    @Test fun anImageThatExpiresDuringTheLocalReadCannotDispatch() {
        val image = ImageObservation(ImageGeometry(0, 0, 1f, 1f, 8, 8), 1_000,
            VisualFrame.capture(8, 8) { _, row -> row.fill(0xff808080.toInt()) }, readableTree = true)
        var now = 91_000L
        assertTrue(image.isFresh(now))
        var writes = 0
        val ticket = CoordinateDispatch(Thread.currentThread(), { image.isFresh(now) }, { it() },
            revalidate = { now++; true }) { writes++; true }
        ticket.run()
        assertFalse(ticket.awaitStart(0))
        assertEquals(0, writes)
    }

    @Test fun aLocallyRecheckedWindowDoesNotNeedToReviveItsOldVisualGrant() {
        val state = MainVisualState(Any())
        val old = state.observed(1, "example.app")
        state.publish("s1"); state.candidate("s1", state.transitions()); state.accept("s1")
        state.windowChanged()
        state.observed(null, null) // Strict visual eligibility was lost while IME was present.
        state.observed(1, "example.app") // The local tree is readable again before dispatch.
        val checked = state.currentScope()
        val revision = state.transitions()
        assertNotSame(old, checked)
        assertNull(state.scope("s1")) // Old per-visual permission remains retired.
        assertTrue(state.imageAccepted("s1"))
        assertTrue(state.isCurrent(checked, revision))
        state.observed(2, "another.app")
        assertFalse(state.isCurrent(checked, revision))
    }
}
