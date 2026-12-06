package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverWait
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import org.junit.Assert.*
import org.junit.Test

/** Real task ownership, with memory-only device results and no Android class dependency. */
class PhoneRecentObservationsTest {
    private class Driver(override val screen: PhoneScreen = PhoneScreen.MAIN) : PhoneDriver {
        var observationId = "s1"
        var observationHidden = false
        var runtime: RuntimeFrame? = null
        var actions = 0
        var focusPreparations = 0
        var focusPlan: FocusInput? = null
        var scope: VisualScope? = null
        var nativeForgetCalls = 0
        var nativeCommitAvailable = true
        var beforeReturnCommit: () -> Unit = {}
        var beforeCommit: () -> Unit = {}
        var capturedAllowed: (() -> Boolean)? = null
        var capturedReadAllowed: ((String?) -> Boolean)? = null
        var capturedSourcesAllowed: ((Set<String>) -> Boolean)? = null
        var collects = 0
        private val nativeIds = mutableListOf<String>()
        private val waits = RuntimeDriverWait()
        private class Native(override val screenId: String, val issuer: Driver, val allowed: () -> Boolean) : NativeReference
        override fun forgetObservations() { nativeForgetCalls++ }
        override fun nativeReference(screenId: String, allowed: () -> Boolean): NativeReference? =
            if (screenId in nativeIds && allowed()) Native(screenId, this, allowed) else null
        override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T) = waits.within(wait, block)
        val imageCommits = mutableListOf<String>()
        override fun availability() = Availability(true)
        override fun commitReturnedObservation(screenId: String): Boolean {
            if (screenId != observationId || observationHidden) return false
            beforeReturnCommit()
            if (!nativeCommitAvailable) return false
            nativeIds.remove(screenId)
            nativeIds.add(0, screenId)
            while (nativeIds.size > 2) nativeIds.removeAt(nativeIds.lastIndex)
            return true
        }
        override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
            return ScreenSnapshot(observationId, "screen", "App", "app", hidden = observationHidden)
        }
        override fun runtimeFrame(screenId: String) = runtime?.takeIf { it.snapshot.id == screenId }
        override fun target(screenId: String, elementId: Int) = TargetInfo(
            screenId, elementId, "button", "continue", "app", "App", false, false, false)
        override fun perform(action: PhoneAction): ActionResult { actions++; return ActionResult(true, "done") }
        override fun perform(action: PhoneAction, allowed: () -> Boolean,
                             coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                             actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult {
            capturedAllowed = allowed
            capturedSourcesAllowed = actionSourcesAllowed
            beforeCommit()
            val supplied = waits.current()?.request?.nativeReference
            val native = supplied as? Native
            if (supplied != null && (native == null || native.issuer !== this ||
                    native.screenId != action.screenId || !native.allowed())) return ActionResult(false, "stale reference")
            return if (allowed()) perform(action) else ActionResult(false, "stopped")
        }
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) =
            CollectResult(emptyList(), 0, "done", null)
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                             allowed: () -> Boolean, canRead: (String?) -> Boolean,
                             scrollSourcesAllowed: (Set<String>) -> Boolean): CollectResult {
            capturedAllowed = allowed
            capturedReadAllowed = canRead
            capturedSourcesAllowed = scrollSourcesAllowed
            beforeCommit()
            if (!allowed()) return CollectResult(emptyList(), 0, "stopped", null, rejection = CollectRejection.READ_REFUSED)
            collects++
            return collect(screenId, listElementId, maxPages, until)
        }
        override fun prepareFocusInput(screenId: String): Either<String, FocusInput> {
            focusPreparations++
            return focusPlan?.let { Either.Right(it) } ?: Either.Left("unavailable")
        }
        override fun visualScope(screenId: String) = scope.takeIf { screenId == observationId }
        override fun acceptVisualObservation(screenId: String) { imageCommits += screenId }
        override fun open(target: PhoneAppIdentity) = ActionResult(false, "unused")
        override fun foregroundPackage() = "app"
    }
    private fun owner(tasks: PhoneTasks) = (tasks.begin() as PhoneTasks.Begin.Go).owner
    private fun runtimeFrame(id: String) = RuntimeFrame(ScreenSnapshot(id, "screen", "App", "app"),
        FormattedScreen("screen", emptyList(), 0, false, emptySet(), 0), emptyList(), complete = true)

    private fun PhoneDriver.observeReturned(detail: Boolean, image: Boolean): ScreenSnapshot =
        observe(detail, image).also { commitReturnedObservation(it.id) }

    @Test fun privateReadsDoNotConsumeAnyReturnedScreenSlots() {
        for (screen in PhoneScreen.entries) {
            val tasks = PhoneTasks(); val physical = Driver(screen)
            val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
            val first = "${screen.prefix}1"
            physical.observationId = first; bound.observeReturned(false, false)
            assertNotNull(bound.nativeReference(first) { true })
            for (number in 2..3) {
                physical.observationId = "${screen.prefix}$number"
                bound.observe(false, false) // Capturing is not evidence that this screen reached the model.
            }
            assertNotNull("private reads must not evict the caller's returned screen", bound.nativeReference(first) { true })
            assertNotNull(bound.target(first, 1))
            assertNull(bound.nativeReference("${screen.prefix}2") { true })
            assertNull(bound.nativeReference("${screen.prefix}3") { true })
            assertEquals(0, physical.actions)
        }
    }

    @Test fun unavailableNativeStorageDoesNotPreserveIdsBeyondTwoActualDeliveries() {
        val tasks = PhoneTasks(); val physical = Driver()
        val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
        bound.observeReturned(false, false)
        assertNotNull(bound.nativeReference("s1") { true })
        val context = checkNotNull(bound.returnedObservationContext("s1"))
        physical.nativeCommitAvailable = false
        for (number in 2..3) {
            physical.observationId = "s$number"
            val snapshot = bound.observe(false, false)
            assertTrue(bound.commitReturnedObservation(snapshot.id))
            assertNull(bound.nativeReference(snapshot.id) { true })
            assertSame(context, bound.returnedObservationContext(snapshot.id))
        }
        assertNull(bound.target("s1", 1))
        assertNull(bound.returnedObservationContext("s1"))
        assertNull(bound.nativeReference("s1") { true })
        assertFalse(bound.perform(PhoneAction.Tap("s1", 1)).ok)
        assertEquals(0, physical.actions)
    }

    @Test fun deliveryRechecksTheOriginalContextAfterEnteringNativeStorage() {
        for (change in listOf("none", "forget", "forget_and_refresh")) {
            val tasks = PhoneTasks(); val physical = Driver()
            val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
            bound.observeReturned(false, false)
            physical.observationId = "s2"; bound.observe(false, false)
            var entries = 0
            physical.beforeReturnCommit = {
                entries++
                if (change != "none") bound.forgetObservations()
                if (change == "forget_and_refresh") bound.observe(false, false)
            }
            assertEquals(change == "none", bound.commitReturnedObservation("s2"))
            assertEquals(1, entries)
            assertEquals(change == "none", bound.target("s2", 1) != null)
            assertEquals(change == "none", bound.nativeReference("s1") { true } != null)
            assertEquals(0, physical.actions)
        }
    }

    @Test fun privateCapturesRemainLocalUntilTheExactDeliveredObservationIsCommitted() {
        for (screen in PhoneScreen.entries) {
            val tasks = PhoneTasks(); val ledger = PhoneTaskObservations(tasks); val physical = Driver(screen)
            val owner = owner(tasks); val bound = ledger.bind(physical, owner)
            val first = "${screen.prefix}1"; val second = "${screen.prefix}2"; val third = "${screen.prefix}3"
            physical.observationId = first; bound.observeReturned(false, false)
            val privateWait = RuntimeWait({ 1000 })
            bound.withRuntimeWait(privateWait) {
                // Core obtains fresh wrappers while executing the same owned driver invocation.
                val alias = ledger.bind(physical, owner)
                physical.observationId = second; physical.runtime = runtimeFrame(second)
                alias.observe(false, false)
                assertNotNull(alias.runtimeFrame(second)) // Local condition evidence is still available.
                assertNull(alias.target(second, 1)) // A wait scope alone grants no private action id.
                assertNull(alias.nativeReference(second) { true })
                assertNull(alias.returnedObservationContext(second))
                alias.withRuntimeWait(privateWait.copy(allowPrivateTargets = true)) {
                    assertNotNull(alias.target(second, 1))
                    assertTrue(alias.perform(PhoneAction.Tap(second, 1)).ok)
                    assertNull(alias.nativeReference(second) { true })
                    assertNull(alias.returnedObservationContext(second))
                }
                physical.observationId = third; physical.runtime = runtimeFrame(third)
                // A nested wait also supplies no evidence of model delivery.
                alias.withRuntimeWait(RuntimeWait({ 1000 })) { alias.observe(false, false) }
            }
            assertNotNull(bound.nativeReference(first) { true })
            assertNull(bound.nativeReference(second) { true }); assertNull(bound.nativeReference(third) { true })
            assertFalse(bound.perform(PhoneAction.TapXY(third, 1, 1)).ok)
            assertTrue(bound.prepareFocusInput(third) is Either.Left)
            assertEquals(0, physical.focusPreparations)
            assertFalse(bound.commitReturnedObservation(second)) // Never promote an earlier private id.
            assertTrue(bound.commitReturnedObservation(third))
            assertTrue(bound.commitReturnedObservation(third)) // Same-id publication is idempotent.
            assertNotNull(bound.nativeReference(first) { true }); assertNotNull(bound.nativeReference(third) { true })
            assertNull(bound.target(second, 1)); assertFalse(bound.perform(PhoneAction.Tap(second, 1)).ok)
            physical.observationId = "${screen.prefix}4"
            bound.withRuntimeWait(privateWait) { bound.observe(false, false) }
            assertNotNull(bound.nativeReference(first) { true })
            assertTrue(bound.commitReturnedObservation(physical.observationId))
            assertNull(bound.nativeReference(first) { true }); assertNotNull(bound.nativeReference(third) { true })
            assertEquals(1, physical.actions)
        }
    }

    @Test fun aRefusedPrivateObservationRevokesTheWholePublicContext() {
        for (hidden in listOf(false, true)) {
            val tasks = PhoneTasks(); val ledger = PhoneTaskObservations(tasks); val physical = Driver()
            val bound = ledger.bind(physical, owner(tasks))
            bound.observeReturned(false, false)
            val original = checkNotNull(bound.nativeReference("s1") { true })
            val privateWait = RuntimeWait({ 1000 })
            bound.withRuntimeWait(privateWait) {
                physical.observationId = "s2"; physical.observationHidden = hidden
                bound.observe(false, false)
                if (!hidden) bound.forgetObservations()
            }
            assertFalse(bound.commitReturnedObservation("s2"))
            assertNull(bound.nativeReference("s1") { true }); assertNull(bound.nativeReference("s2") { true })
            physical.observationId = "s3"; physical.observationHidden = false
            bound.withRuntimeWait(privateWait) { bound.observe(false, false) }
            assertTrue(bound.commitReturnedObservation("s3"))
            assertNull(bound.nativeReference("s1") { true })
            assertNotNull(bound.nativeReference("s3") { true })
            try {
                bound.withRuntimeWait(privateWait.copy(nativeReference = original)) { fail("revoked reference entered") }
                fail("revoked reference was accepted")
            } catch (_: InterruptedException) { }
            assertEquals(0, physical.actions)
        }
    }

    @Test fun ordinaryTargetsKeepTwoObservationsWithoutRetainingOldCoordinateOrFocusAdmission() {
        for (screen in PhoneScreen.entries) {
            val tasks = PhoneTasks(); val physical = Driver(screen)
            val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
            val first = "${screen.prefix}1"; val second = "${screen.prefix}2"; val third = "${screen.prefix}3"
            physical.observationId = first
            physical.runtime = runtimeFrame(first)
            bound.observeReturned(false, false)
            physical.observationId = second
            bound.observeReturned(false, false)
            bound.observeReturned(false, false) // Re-publishing one id does not evict the previous observation.
            assertNotNull(bound.target(first, 1))
            assertTrue(bound.resolveTarget(first, 1) is Either.Right)
            assertSame(physical.runtime, bound.runtimeFrame(first))
            assertTrue(bound.perform(PhoneAction.Tap(first, 1)).ok)
            assertTrue(bound.perform(PhoneAction.Scroll(first, 1, PhoneAction.Direction.DOWN)).ok)
            assertNull(bound.collect(first, 1, 1, null).rejection)
            assertEquals(2, physical.actions)
            assertFalse(bound.perform(PhoneAction.TapXY(first, 1, 1)).ok)
            assertTrue(bound.prepareFocusInput(first) is Either.Left)
            assertEquals(0, physical.focusPreparations)
            bound.acceptVisualObservation(first)
            assertTrue(physical.imageCommits.isEmpty())
            assertEquals(2, physical.actions)
            physical.observationId = third
            bound.observeReturned(false, false)
            assertNull(bound.target(first, 1))
            assertTrue(bound.resolveTarget(first, 1) is Either.Left)
            assertNull(bound.runtimeFrame(first))
            assertFalse(bound.perform(PhoneAction.Tap(first, 1)).ok)
            assertEquals(CollectRejection.INVALID_TARGET, bound.collect(first, 1, 1, null).rejection)
            assertNotNull(bound.target(second, 1))
            assertNotNull(bound.target(third, 1))
            assertEquals(2, physical.actions)
        }
    }

    @Test fun replacingDriverOrOwnerDropsBothRecentObservations() {
        for (replaceDriver in listOf(false, true)) {
            val tasks = PhoneTasks(); val ledger = PhoneTaskObservations(tasks); val physical = Driver()
            val original = owner(tasks)
            val bound = ledger.bind(physical, original)
            bound.observeReturned(false, false)
            physical.observationId = "s2"
            bound.observeReturned(false, false)
            val originalContext = checkNotNull(bound.returnedObservationContext("s2"))
            val replacement = if (replaceDriver) Driver() else physical
            if (!replaceDriver) { tasks.stop("retired"); tasks.clearStop(); tasks.begin() }
            val next = ledger.bind(replacement, checkNotNull(tasks.activeOwner()))
            for (id in listOf("s1", "s2")) {
                assertNull(next.target(id, 1))
                assertFalse(next.perform(PhoneAction.Tap(id, 1)).ok)
            }
            replacement.observationId = "s1"
            next.observeReturned(false, false)
            assertNotSame(originalContext, next.returnedObservationContext("s1"))
            assertNull(bound.returnedObservationContext("s1"))
            replacement.observationId = "s3"
            next.observeReturned(false, false)
            assertNull(next.target("s2", 1))
            assertNotNull(next.target("s3", 1))
            assertEquals(0, replacement.actions)
        }
    }

    @Test fun aHiddenObservationDropsRecentIdsBeforeAnotherVisiblePage() {
        val tasks = PhoneTasks(); val physical = Driver()
        val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
        bound.observeReturned(false, false)
        physical.observationId = "s2"
        bound.observeReturned(false, false)
        physical.observationId = "s3"; physical.observationHidden = true
        bound.observeReturned(false, false)
        for (id in listOf("s1", "s2", "s3")) assertNull(bound.target(id, 1))
        physical.observationId = "s4"; physical.observationHidden = false
        bound.observeReturned(false, false)
        assertNull(bound.target("s3", 1))
        assertNotNull(bound.target("s4", 1))
        assertEquals(0, physical.actions)
    }

    @Test fun returnedFocusResultKeepsOnlyTheOrdinaryPreviousId() {
        val tasks = PhoneTasks(); val physical = Driver()
        val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
        bound.observeReturned(false, false)
        physical.focusPlan = object : FocusInput {
            override val target = TargetInfo("s1", 1, "输入框", "query", "app", "App", false, false, true)
            override fun perform(text: String, allowed: () -> Boolean): ActionResult {
                if (!allowed()) return ActionResult(false, "stopped")
                physical.actions++
                physical.observationId = "s2"
                return ActionResult(true, "done", ScreenSnapshot("s2", "new input", "App", "app"))
            }
            override fun close() {}
        }
        val prepared = (bound.prepareFocusInput("s1") as Either.Right).value
        try {
            val result = prepared.perform("x") { true }
            assertTrue(result.ok)
            assertNull(bound.target("s2", 1))
            assertTrue(bound.commitReturnedObservation(checkNotNull(result.screen).id))
            assertNotNull(bound.target("s1", 1))
            assertNotNull(bound.target("s2", 1))
            assertTrue(bound.prepareFocusInput("s1") is Either.Left)
            assertFalse(prepared.perform("x") { true }.ok)
            assertEquals(1, physical.focusPreparations)
            assertEquals(1, physical.actions)
        } finally { prepared.close() }
    }

    @Test fun forgettingIdsClearsThisBindingWithoutCallingThePhysicalDriver() {
        val tasks = PhoneTasks(); val original = owner(tasks); val physical = Driver()
        val bound = PhoneTaskObservations(tasks).bind(physical, original)
        val visual = VisualScope.Main(Any(), Any(), 1, "app")
        physical.scope = visual
        bound.observeReturned(false, false)
        physical.observationId = "s2"; bound.observeReturned(false, false)
        assertTrue(tasks.confirmVisualIfCurrent(original, visual))
        bound.forgetObservations()
        assertNull(bound.target("s1", 1)); assertNull(bound.target("s2", 1))
        assertFalse(tasks.hasVisualGrant(original, visual))
        assertFalse(bound.perform(PhoneAction.Tap("s2", 1)).ok)
        assertEquals(0, physical.nativeForgetCalls)
        physical.observationId = "s3"; bound.observeReturned(false, false)
        assertNotNull(bound.target("s3", 1))
        assertNull(bound.target("s2", 1))
        assertFalse(tasks.hasVisualGrant(original, visual))
    }

    @Test fun aLateForgetCannotClearAReplacementDriversOrOwnersIdsAndVisualScope() {
        for (replaceOwner in listOf(false, true)) {
            val tasks = PhoneTasks(); val ledger = PhoneTaskObservations(tasks); val original = owner(tasks)
            val first = Driver(); val old = ledger.bind(first, original)
            old.observeReturned(false, false)
            if (replaceOwner) { tasks.stop("replacement"); tasks.clearStop(); tasks.begin() }
            val currentOwner = checkNotNull(tasks.activeOwner())
            val replacement = Driver()
            val current = ledger.bind(replacement, currentOwner)
            val visual = VisualScope.Main(Any(), Any(), 2, "app")
            replacement.scope = visual; replacement.observationId = "s2"
            current.observeReturned(false, false)
            assertTrue(tasks.confirmVisualIfCurrent(currentOwner, visual))
            old.forgetObservations()
            assertNotNull(current.target("s2", 1))
            assertTrue(tasks.hasVisualGrant(currentOwner, visual))
            if (!replaceOwner) {
                assertNull(old.target("s1", 1))
                assertTrue(tasks.hasVisualGrant(currentOwner, visual))
            }
            assertEquals(0, first.nativeForgetCalls + replacement.nativeForgetCalls)
        }
    }

    @Test fun aPlanMayUseItsOwnedNativeReferenceAfterTwoNewObservationsOnlyDuringThatCall() {
        val tasks = PhoneTasks(); val physical = Driver(); val ledger = PhoneTaskObservations(tasks)
        val original = owner(tasks)
        val bound = ledger.bind(physical, original)
        bound.observeReturned(false, false)
        var active = true
        val reference = checkNotNull(bound.nativeReference("s1") { active })
        physical.observationId = "s2"; bound.observeReturned(false, false)
        physical.observationId = "s3"; bound.observeReturned(false, false)
        assertNull(bound.target("s1", 1))
        assertNull(bound.nativeReference("s1") { true })
        val dispatch = ledger.bind(physical, original) // Core obtains a fresh wrapper around the same raw driver.
        dispatch.withRuntimeWait(RuntimeWait({ 100 }, nativeReference = reference)) {
            assertNotNull(dispatch.target("s1", 1))
            assertTrue(dispatch.perform(PhoneAction.Tap("s1", 1)).ok)
            assertFalse(dispatch.perform(PhoneAction.Tap("s3", 1)).ok)
            assertFalse(dispatch.perform(PhoneAction.TapXY("s1", 1, 1)).ok)
            assertTrue(dispatch.prepareFocusInput("s1") is Either.Left)
            assertEquals(0, physical.focusPreparations)
        }
        assertNull(bound.target("s1", 1))
        active = false
        assertThrows(InterruptedException::class.java) {
            bound.withRuntimeWait(RuntimeWait({ 100 }, nativeReference = reference)) { fail("closed call admitted") }
        }
        assertEquals(1, physical.actions)
    }

    @Test fun replacingARevokedContextKeepsTheCurrentCapturePrivateAndCancelsOldAdmissions() {
        for (screen in PhoneScreen.entries) {
            val tasks = PhoneTasks(); val physical = Driver(screen)
            val original = owner(tasks); val bound = PhoneTaskObservations(tasks).bind(physical, original)
            val first = "${screen.prefix}1"; val second = "${screen.prefix}2"
            val visual: VisualScope = if (screen == PhoneScreen.MAIN) VisualScope.Main(Any(), Any(), 1, "app")
                else VisualScope.Background("owner", PhoneAppIdentity("app", 1), Any())
            physical.scope = visual; physical.observationId = first
            bound.observeReturned(false, false)
            val context = checkNotNull(bound.returnedObservationContext(first))
            val reference = checkNotNull(bound.nativeReference(first) { true })
            assertTrue(tasks.confirmVisualIfCurrent(original, visual))
            physical.beforeCommit = {
                physical.observationId = second
                bound.observe(false, false)
                assertTrue(bound.replaceObservationContext(second, context))
                assertNull(bound.returnedObservationContext(first))
                assertNull(bound.returnedObservationContext(second))
                assertNull(bound.nativeReference(first) { true })
                assertNull(bound.nativeReference(second) { true })
                assertNull(bound.target(second, 1))
                assertFalse(tasks.hasVisualGrant(original, visual))
            }
            assertFalse(bound.perform(PhoneAction.Tap(first, 1)).ok)
            assertEquals(0, physical.actions)
            assertFalse(checkNotNull(physical.capturedAllowed)())
            assertTrue(bound.commitReturnedObservation(second))
            assertNotSame(context, bound.returnedObservationContext(second))
            assertNotNull(bound.nativeReference(second) { true })
            assertNull(bound.target(first, 1))
            assertFalse(checkNotNull(physical.capturedAllowed)())
            assertThrows(InterruptedException::class.java) {
                bound.withRuntimeWait(RuntimeWait({ 100 }, nativeReference = reference)) { fail("old reference revived") }
            }
            assertEquals(0, physical.nativeForgetCalls)
        }
    }

    @Test fun replacingAContextCannotAdoptAnotherCaptureDriverOwnerOrLifetime() {
        for (change in listOf("capture", "driver", "owner", "context")) {
            val tasks = PhoneTasks(); val ledger = PhoneTaskObservations(tasks); val physical = Driver()
            val original = owner(tasks); val bound = ledger.bind(physical, original)
            bound.observeReturned(false, false)
            val context = checkNotNull(bound.returnedObservationContext("s1"))
            physical.observationId = "s2"
            bound.observe(false, false)
            val replacement = if (change == "driver") Driver().also { it.observationId = "s2" } else physical
            if (change == "capture") replacement.observationId = "s3"
            if (change == "owner") { tasks.stop("replacement"); tasks.clearStop(); tasks.begin() }
            if (change == "context") bound.forgetObservations()
            val current = ledger.bind(replacement, checkNotNull(tasks.activeOwner()))
            current.observeReturned(false, false)
            val currentId = replacement.observationId
            val currentContext = checkNotNull(current.returnedObservationContext(currentId))
            assertFalse(change, bound.replaceObservationContext("s2", context))
            assertSame(change, currentContext, current.returnedObservationContext(currentId))
            assertNotNull(change, current.nativeReference(currentId) { true })
            assertEquals(0, physical.actions + if (replacement !== physical) replacement.actions else 0)
        }
    }

    @Test fun aReadRevocationNeverRevivesAnOldReferenceAfterANewObservation() {
        val tasks = PhoneTasks(); val physical = Driver()
        val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
        bound.observeReturned(false, false)
        val reference = checkNotNull(bound.nativeReference("s1") { true })
        bound.forgetObservations()
        bound.observeReturned(false, false) // Even the same public id belongs to a new revocation context.
        assertNotNull(bound.target("s1", 1))
        assertThrows(InterruptedException::class.java) {
            bound.withRuntimeWait(RuntimeWait({ 100 }, nativeReference = reference)) { fail("revoked reference revived") }
        }
        assertEquals(0, physical.actions)
    }

    @Test fun revocationBetweenResolutionAndCommitRejectsBothActionAndCollection() {
        for (collect in listOf(false, true)) {
            val tasks = PhoneTasks(); val physical = Driver()
            val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
            bound.observeReturned(false, false)
            val reference = checkNotNull(bound.nativeReference("s1") { true })
            physical.beforeCommit = { bound.forgetObservations() }
            bound.withRuntimeWait(RuntimeWait({ 100 }, nativeReference = reference)) {
                if (collect) assertEquals(CollectRejection.READ_REFUSED, bound.collect("s1", 1, 1, null).rejection)
                else assertFalse(bound.perform(PhoneAction.Tap("s1", 1)).ok)
            }
            assertEquals(0, physical.actions)
            assertEquals(0, physical.collects)
            physical.observationId = "s2"; bound.observeReturned(false, false)
            val worker = java.util.concurrent.Executors.newSingleThreadExecutor()
            try {
                assertFalse(worker.submit<Boolean> { checkNotNull(physical.capturedAllowed)() }
                    .get(5, java.util.concurrent.TimeUnit.SECONDS))
            } finally { worker.shutdownNow() }
        }
    }

    @Test fun aClosedCallOrReplacedOwnerCannotFallbackToAnOtherwiseCurrentId() {
        for (replace in listOf("closed", "driver", "owner")) {
            val tasks = PhoneTasks(); val ledger = PhoneTaskObservations(tasks); val physical = Driver()
            val original = owner(tasks); val bound = ledger.bind(physical, original)
            bound.observeReturned(false, false)
            var active = true
            val reference = checkNotNull(bound.nativeReference("s1") { active })
            var dispatch = bound
            when (replace) {
                "closed" -> active = false
                "driver" -> dispatch = ledger.bind(Driver(), original).also { it.observeReturned(false, false) }
                "owner" -> {
                    tasks.stop("replacement"); tasks.clearStop()
                    dispatch = ledger.bind(physical, owner(tasks)).also { it.observeReturned(false, false) }
                }
            }
            assertNotNull(dispatch.target("s1", 1))
            assertThrows(InterruptedException::class.java) {
                dispatch.withRuntimeWait(RuntimeWait({ 100 }, nativeReference = reference)) { fail("invalid reference fell back") }
            }
            assertEquals(0, physical.actions)
        }
    }

    @Test fun legacyNumberedAdmissionsSurviveRefreshButNotReadRevocation() {
        for (screen in PhoneScreen.entries) for (operation in listOf("tap", "type", "scroll", "collect"))
            for (change in listOf("refresh", "forget", "forgetAndRefresh", "hiddenAndRefresh")) {
                val tasks = PhoneTasks(); val physical = Driver(screen)
                val bound = PhoneTaskObservations(tasks).bind(physical, owner(tasks))
                val first = "${screen.prefix}1"
                physical.observationId = first
                bound.observeReturned(false, false)
                physical.beforeCommit = {
                    when (change) {
                        "forget", "forgetAndRefresh" -> bound.forgetObservations()
                        "hiddenAndRefresh" -> {
                            physical.observationHidden = true
                            bound.observeReturned(false, false)
                            physical.observationHidden = false
                        }
                    }
                    if (change != "forget") {
                        physical.observationId = if (change == "refresh") "${screen.prefix}2" else first
                        bound.observeReturned(false, false)
                    }
                }
                val allowed = change == "refresh"
                val label = "$screen/$operation/$change"
                if (operation == "collect") {
                    val result = bound.collect(first, 1, 1, null)
                    assertEquals(label, if (allowed) null else CollectRejection.READ_REFUSED, result.rejection)
                } else {
                    val action = when (operation) {
                        "tap" -> PhoneAction.Tap(first, 1)
                        "type" -> PhoneAction.Type(first, 1, "value")
                        else -> PhoneAction.Scroll(first, 1, PhoneAction.Direction.DOWN)
                    }
                    assertEquals(label, allowed, bound.perform(action).ok)
                }
                assertEquals(label, if (allowed && operation != "collect") 1 else 0, physical.actions)
                assertEquals(label, if (allowed && operation == "collect") 1 else 0, physical.collects)
                val worker = java.util.concurrent.Executors.newSingleThreadExecutor()
                try {
                    val checks = worker.submit<List<Boolean>> {
                        buildList {
                            add(checkNotNull(physical.capturedAllowed)())
                            add(checkNotNull(physical.capturedSourcesAllowed)(setOf("app")))
                            if (operation == "collect") add(checkNotNull(physical.capturedReadAllowed)("app"))
                        }
                    }.get(5, java.util.concurrent.TimeUnit.SECONDS)
                    assertEquals(label, List(if (operation == "collect") 3 else 2) { allowed }, checks)
                } finally { worker.shutdownNow() }
            }
    }
}
