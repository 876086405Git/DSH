package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenFormat
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenInput
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiNode
import io.github.ccch1mneyyy.dsh_app.phone.a11y.UiWindow
import io.github.ccch1mneyyy.dsh_app.phone.a11y.WindowKind
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait
import java.time.ZoneId
import java.util.Collections
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test

/** Actual Sessions -> Core -> interpreter -> owner ledger; only device services are synthetic. */
class PhoneRuntimeResourcesTest {
    private data class Opened(val tasks: PhoneTasks, val app: PhoneAppIdentity)

    private class Fixture : AutoCloseable {
        val time = AtomicLong(1_000)
        private val ids = AtomicLong()
        private val captures = AtomicLong()
        val worker = SerialWorker("runtime-resources-main", time::get) { false }
        private val backgroundWorkers = Collections.synchronizedList(mutableListOf<SerialWorker>())
        val pool = Executors.newCachedThreadPool()
        val apps = (1..20).map { PhoneAppIdentity("sample.app$it", 10_000 + it) }
        val a = apps[0]
        val b = apps[1]
        val c = apps[2]
        val alias = PhoneAppIdentity("sample.alias", b.uid)
        val opened = CopyOnWriteArrayList<Opened>()
        val prompts = CopyOnWriteArrayList<ConfirmRequest>()
        @Volatile var policies = PhonePolicies(confirmMode = ConfirmMode.ALWAYS)
        @Volatile var answer: (ConfirmRequest) -> Decision = { Decision.ALLOW_APP_FOR_TASK }
        @Volatile var confirmed: (PhoneAppIdentity) -> Boolean = { true }
        @Volatile var beforeOpen: (PhoneTasks, PhoneAppIdentity) -> Unit = { _, _ -> }
        @Volatile var afterInvoke: (PhoneTasks) -> Unit = {}
        @Volatile var changed: () -> Unit = {}

        private fun core(tasks: PhoneTasks): PhoneCore {
            val ledger = PhoneTaskObservations(tasks)
            val drivers = PhoneScreen.entries.associateWith { screen -> object : PhoneDriver {
                override val screen = screen
                private var packageName: String? = null
                private var frame: RuntimeFrame? = null
                override fun availability() = Availability(true)
                override fun foregroundPackage(): String? = null
                private fun capture(): ScreenSnapshot {
                    val id = "${screen.prefix}${captures.incrementAndGet()}"
                    val box = Box(0, 0, 400, 600)
                    val formatted = ScreenFormat.format(ScreenInput(id, "Example", packageName, 400, 600, false,
                        listOf(UiWindow(1, WindowKind.APP, packageName, null, box,
                            UiNode(bounds = box, children = listOf(UiNode(text = "Ready", clickable = true,
                                className = "android.widget.Button", bounds = Box(0, 0, 300, 80))))))))
                    val snapshot = ScreenSnapshot(id, formatted.text, "Example", packageName,
                        readPackages = setOfNotNull(packageName))
                    frame = RuntimeFrame(snapshot, formatted, listOf(packageName.orEmpty()), complete = true)
                    return snapshot
                }
                override fun observe(detail: Boolean, image: Boolean) = capture()
                override fun runtimeFrame(screenId: String) = frame?.takeIf { it.snapshot.id == screenId }
                override fun open(target: PhoneAppIdentity): ActionResult {
                    opened += Opened(tasks, target)
                    beforeOpen(tasks, target)
                    packageName = target.packageName
                    return ActionResult(true, "opened", screen = capture(), backgroundOpenConfirmed = confirmed(target))
                }
                override fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T): RuntimeDriverResult<T> {
                    val result = block()
                    // The real Core has already aggregated the open receipt; the body has not drained.
                    afterInvoke(tasks)
                    return RuntimeDriverResult(result)
                }
                override fun target(screenId: String, elementId: Int): TargetInfo? = null
                override fun perform(action: PhoneAction) = error("unused")
                override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
            } }
            return PhoneCore(object : PhoneEnv {
                override fun enabled() = true
                override fun policies() = this@Fixture.policies
                override fun isLocked() = false
                override fun driver(screen: PhoneScreen) = drivers.getValue(screen)
                override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) = ledger.bind(drivers.getValue(screen), owner)
                override fun gate() = object : UserGate {
                    override fun confirm(request: ConfirmRequest): Decision { prompts += request; return answer(request) }
                    override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
                    override fun status(text: String?) {}
                }
                override fun a11yState() = A11yState.CONNECTED
                override fun backgroundUnavailable() = "unavailable"
                override fun notifyFix(kind: String) {}
                override fun zone() = ZoneId.of("UTC")
                override fun sleep(ms: Long) {}
                override fun nowMs() = time.get()
                override fun system() = object : SystemApi {
                    override fun apps() = (this@Fixture.apps + alias).mapIndexed { index, app -> AppEntry("App${index + 1}", app) }
                    override fun isInstalled(pkg: String) = true
                    override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = Either.Right(TestSystemLaunch(SystemTarget.Known(app)))
                    override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("unused")
                    override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("unused")
                    override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult = error("unused")
                    override fun notify(title: String, text: String): SysResult = error("unused")
                    override fun clipboardSet(text: String): SysResult = error("unused")
                    override fun clipboardGet(): SysResult = error("unused")
                }
            }, tasks, ActionLog(), worker)
        }

        private val legacy = PhoneTasks(clock = time::get, idSource = ids::incrementAndGet)
        val sessions = PhoneTaskSessions(time::get, ids::incrementAndGet,
            { tasks, _ -> core(tasks) }, legacy, core(legacy), { changed() },
            createBackgroundWorker = {
                SerialWorker("runtime-resources-background", time::get) { false }.also { backgroundWorkers += it }
            }, backgroundCapacity = { 3 })

        fun task(session: String) = sessions.all().single { it.sessionId == session }
        fun view(session: String) = sessions.snapshot().single { it["sessionId"] == session }
        fun open(session: String, app: PhoneAppIdentity): ToolOutput = sessions.run(
            sessions.admit(PhoneCaller(session, "run", "call", runLifecycle = 1)), PhoneToolCatalog.OPEN,
            mapOf("app" to app.packageName, "background" to true))
        fun screen(session: String): ToolOutput = sessions.run(
            sessions.admit(PhoneCaller(session, "run", "call", runLifecycle = 1)), PhoneToolCatalog.SCREEN, emptyMap())
        fun run(session: String, vararg targets: PhoneAppIdentity): ToolOutput = sessions.run(
            sessions.admit(PhoneCaller(session, "run", "call", runLifecycle = 1)), PhoneToolCatalog.RUN,
            mapOf("screen" to "background", "steps" to targets.map { mapOf("do" to "open", "app" to it.packageName) }))
        fun physicalOpens(session: String) = opened.filter { it.tasks === task(session).tasks }.map { it.app }
        fun waitFor(session: String, predicate: (Map<String, Any?>) -> Boolean): CountDownLatch {
            val waiting = CountDownLatch(1)
            changed = {
                if (sessions.snapshot().any { it["sessionId"] == session && predicate(it) }) waiting.countDown()
            }
            return waiting
        }
        fun waitForApp(session: String, app: PhoneAppIdentity) = waitFor(session) {
            it["waitingForApp"] == mapOf("kind" to "known", "packageName" to app.packageName)
        }
        fun waitForMain(session: String) = waitFor(session) { it["waitingForScreen"] == "main" }
        fun end(session: String) { sessions.admitEnd(session, "run")?.let(sessions::settleEnd) }
        override fun close() {
            pool.shutdownNow()
            worker.shutdown()
            backgroundWorkers.toList().forEach { it.shutdown() }
        }
    }

    private fun assertDone(output: ToolOutput) {
        assertFalse(output.text, output.isError)
        assertEquals(PlanOutcome.DONE, output.nativePlanResult?.outcome)
    }

    private fun awaitUninterruptibly(latch: CountDownLatch) {
        var interrupted = false
        try {
            while (true) try { check(latch.await(5, TimeUnit.SECONDS)); return }
            catch (_: InterruptedException) { interrupted = true }
        } finally { if (interrupted) Thread.currentThread().interrupt() }
    }

    @Test fun runClaimsEveryApplicationBeforeItsFirstPhysicalOpen() {
        Fixture().use { f ->
            val expected = setOf(f.a, f.b)
            f.beforeOpen = { _, _ ->
                val task = f.task("plan")
                assertEquals(expected, task.heldApps)
                assertFalse(task.holdsUnknownApp)
                assertEquals(true, f.view("plan")["backgroundSlot"])
            }
            assertDone(f.run("plan", f.a, f.b))
            assertEquals(listOf(f.a, f.b), f.physicalOpens("plan"))
            assertEquals(expected, f.task("plan").heldApps)
        }
    }

    @Test fun aSecondApplicationConflictWaitsAtomicallyIncludingUidAliases() {
        for (sharedUid in listOf(false, true)) Fixture().use { f ->
            val second = if (sharedUid) f.alias else f.b
            assertFalse(f.open("holder", f.b).isError)
            val waiting = f.waitForApp("plan", second)
            val plan = f.pool.submit<ToolOutput> { f.run("plan", f.a, second) }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                assertTrue(f.physicalOpens("plan").isEmpty())
                assertTrue(f.task("plan").heldApps.isEmpty())
                assertFalse(f.task("plan").holdsUnknownApp)
                assertEquals(false, f.view("plan")["backgroundSlot"])
                // A waiter cannot reserve the free first app or MAIN before its second app is free.
                assertFalse(f.open("independent", f.a).isError)
                f.end("independent")
                f.end("holder")
                assertDone(plan.get(5, TimeUnit.SECONDS))
                assertEquals(listOf(f.a, second), f.physicalOpens("plan"))
                assertEquals(setOf(f.a, second), f.task("plan").heldApps)
            } finally {
                f.end("independent")
                f.end("holder")
                f.end("plan")
            }
        }
    }

    @Test fun seventeenNewApplicationsAreRefusedBeforeAnyPhysicalDispatch() {
        Fixture().use { f ->
            val result = f.run("large", *f.apps.take(17).toTypedArray())
            assertTrue(result.isError)
            assertTrue(result.text.contains("16"))
            assertTrue(f.opened.isEmpty())
            assertTrue(f.task("large").heldApps.isEmpty())
            assertFalse(f.task("large").holdsUnknownApp)
            assertEquals(false, f.view("large")["backgroundSlot"])
        }
    }

    @Test fun theUnionWithExistingApplicationsIsCappedWithoutDroppingOldLeases() {
        Fixture().use { f ->
            val existing = f.apps.take(16)
            assertDone(f.run("full", *existing.toTypedArray()))
            assertEquals(existing, f.physicalOpens("full"))
            val refused = f.run("full", f.a, f.apps[16])
            assertTrue(refused.isError)
            assertTrue(refused.text.contains("16"))
            assertEquals(existing, f.physicalOpens("full"))
            assertEquals(existing.toSet(), f.task("full").heldApps)
            assertEquals(true, f.view("full")["backgroundSlot"])
            assertFalse(f.task("full").holdsUnknownApp)
        }
    }

    @Test fun cancellingAWaitingPlanLeavesNoPartialAppsOrScreenLease() {
        Fixture().use { f ->
            assertFalse(f.open("holder", f.b).isError)
            val waiting = f.waitForApp("cancelled", f.b)
            val plan = f.pool.submit<ToolOutput> { f.run("cancelled", f.a, f.b) }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                val cancelled = f.task("cancelled")
                assertTrue(f.sessions.stop(cancelled, checkNotNull(cancelled.tasks.activeOwner()), "cancel plan"))
                assertTrue(plan.get(5, TimeUnit.SECONDS).isError)
                assertTrue(cancelled.heldApps.isEmpty())
                assertFalse(cancelled.holdsUnknownApp)
                assertEquals(false, f.view("cancelled")["backgroundSlot"])
                assertTrue(f.physicalOpens("cancelled").isEmpty())
                assertFalse(f.open("independent", f.a).isError)
                assertEquals(setOf(f.b), f.task("holder").heldApps)
            } finally {
                f.end("holder")
                f.end("cancelled")
                f.end("independent")
            }
        }
    }

    @Test fun everyAttemptedOpenMustConfirmBeforeReturningTheBorrowedMain() {
        for (firstUnconfirmed in listOf(true, false)) Fixture().use { f ->
            val unconfirmed = if (firstUnconfirmed) f.a else f.b
            f.confirmed = { it != unconfirmed }
            assertDone(f.run("plan", f.a, f.b))
            assertEquals(setOf(f.a, f.b), f.task("plan").heldApps)
            assertFalse(f.task("plan").holdsUnknownApp)
            val waiting = f.waitForMain("next")
            val next = f.pool.submit<ToolOutput> { f.open("next", f.c) }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                assertTrue(f.physicalOpens("next").isEmpty())
                f.end("plan")
                assertFalse(next.get(5, TimeUnit.SECONDS).isError)
                assertEquals(listOf(f.c), f.physicalOpens("next"))
            } finally { f.end("plan"); f.end("next") }
        }
    }

    @Test fun rejectingThePlanApplicationListReturnsOnlyItsBorrowedMainBeforeTheTurnEnds() {
        Fixture().use { f ->
            f.policies = PhonePolicies(confirmMode = ConfirmMode.ASK)
            f.answer = { Decision.DENY }
            val result = f.run("cancelled", f.a)
            assertEquals(PlanOutcome.DENIED, result.nativePlanResult?.outcome)
            assertTrue(checkNotNull(result.nativePlanResult).steps.isEmpty())
            assertEquals(1, f.prompts.size)
            assertTrue(f.physicalOpens("cancelled").isEmpty())
            assertTrue(f.task("cancelled").tasks.snapshot().active)
            // A different known app isolates MAIN from the existing unknown-app exclusion.
            // Retain the plan's app/BG leases; only its new temporary MAIN borrowing ends.
            assertEquals(setOf(f.a), f.task("cancelled").heldApps)
            assertEquals(true, f.view("cancelled")["backgroundSlot"])
            val next = f.pool.submit<ToolOutput> { f.open("next", f.b) }
            try {
                assertFalse(next.get(5, TimeUnit.SECONDS).isError)
                assertEquals(listOf(f.b), f.physicalOpens("next"))
                assertTrue(f.task("cancelled").tasks.snapshot().active)
            } finally { f.end("cancelled"); f.end("next") }
        }
    }

    @Test fun rejectingThePlanApplicationListCannotReleaseMainAlreadyHeldByItsTask() {
        Fixture().use { f ->
            assertFalse(f.screen("holder").isError)
            f.policies = PhonePolicies(confirmMode = ConfirmMode.ASK)
            f.answer = { Decision.DENY }
            val result = f.run("holder", f.a)
            assertEquals(PlanOutcome.DENIED, result.nativePlanResult?.outcome)
            assertTrue(f.physicalOpens("holder").isEmpty())
            val waiting = f.waitForMain("next")
            val next = f.pool.submit<ToolOutput> { f.open("next", f.b) }
            try {
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                assertTrue(f.physicalOpens("next").isEmpty())
                f.end("holder")
                assertFalse(next.get(5, TimeUnit.SECONDS).isError)
            } finally { f.end("holder"); f.end("next") }
        }
    }

    @Test fun aConfirmedPlanReturnsMainOnlyAfterItsActualWorkerBodyDrains() {
        Fixture().use { f ->
            val receipts = AtomicInteger()
            val recorded = CountDownLatch(1)
            val exit = CountDownLatch(1)
            f.afterInvoke = {
                if (receipts.incrementAndGet() == 2) {
                    recorded.countDown()
                    awaitUninterruptibly(exit)
                }
            }
            val plan = f.pool.submit<ToolOutput> { f.run("plan", f.a, f.b) }
            try {
                assertTrue(recorded.await(5, TimeUnit.SECONDS))
                val original = f.task("plan")
                assertSame(original.backgroundWorker, original.activeWorker)
                assertNotSame(f.worker, original.activeWorker)
                val waiting = f.waitForMain("next")
                val next = f.pool.submit<ToolOutput> { f.open("next", f.c) }
                assertTrue(waiting.await(5, TimeUnit.SECONDS))
                assertTrue(f.physicalOpens("next").isEmpty())
                exit.countDown()
                assertDone(plan.get(5, TimeUnit.SECONDS))
                assertFalse(next.get(5, TimeUnit.SECONDS).isError)
                assertEquals(setOf(f.a, f.b), original.heldApps)
                assertFalse(original.holdsUnknownApp)
                assertFalse(original.resourcesReleased)
                assertEquals(true, f.view("plan")["backgroundSlot"])
            } finally {
                exit.countDown()
                f.end("plan")
                f.end("next")
            }
        }
    }
}
