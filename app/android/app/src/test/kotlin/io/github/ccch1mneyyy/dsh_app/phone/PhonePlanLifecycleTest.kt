package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import io.github.ccch1mneyyy.dsh_app.phone.skills.*
import io.github.ccch1mneyyy.dsh_app.phone.trace.PhoneTrace
import io.github.ccch1mneyyy.dsh_app.phone.trace.PhoneTraceStore
import java.io.File
import java.time.ZoneId
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Real preparation, Sessions admission, Core and SerialWorker; device services are fixtures. */
class PhonePlanLifecycleTest {
    @get:Rule val folder = TemporaryFolder()
    private data class Recorded(val owner: PhoneTasks.Owner, val plan: PhonePlan, val result: PhonePlanResult,
                                val start: Int?, val end: Int?)
    private class Fixture(recordCalls: Boolean = false) : AutoCloseable {
        val time = AtomicLong(1_000)
        val clockLock = Any()
        fun now(): Long = synchronized(clockLock) { time.get() }
        private val ids = AtomicLong()
        private val captures = AtomicLong()
        val trace = PhoneTaskTrace()
        private val encodedCalls = AtomicReference<String?>()
        val callStore = PhoneTraceStore(encodedCalls::get, { encodedCalls.set(it); true })
        val callStored = CountDownLatch(1)
        private val callTrace = if (recordCalls) PhoneTrace(::now, {
            check(callStore.append(it))
            callStored.countDown()
        }) else null
        val worker = SerialWorker("plan-lifecycle", ::now) { false }
        val pool = Executors.newCachedThreadPool()
        val finished = CopyOnWriteArrayList<PhonePlanResult>()
        val recorded = CopyOnWriteArrayList<Recorded>()
        val resolved = AtomicInteger()
        val reads = AtomicInteger()
        val actions = AtomicInteger()
        val collections = AtomicInteger()
        @Volatile var collectionItems: List<String>? = null
        @Volatile var afterCollect: () -> Unit = {}
        @Volatile var beforeObserve: () -> Unit = {}
        @Volatile var beforeLog: () -> Unit = {}
        @Volatile var prepareLaunch: () -> Unit = {}
        @Volatile var backgroundFailure: String? = null
        @Volatile var changed: () -> Unit = {}
        @Volatile var resolve: (PhoneTasks.Owner) -> Either<String, PhonePlan> = { Either.Right(plan()) }
        @Volatile var resolvePrepared: ((PhoneTasks.Owner, (PhonePlan) -> Unit) -> Either<String, PhonePlan>)? = null
        fun plan(action: PlanAction = PlanAction.Read, screen: PhoneScreen = PhoneScreen.MAIN): PhonePlan {
            return plan(listOf(action), screen)
        }
        fun plan(actions: List<PlanAction>, screen: PhoneScreen): PhonePlan {
            val invocation = PlanInvocation()
            invocation.attach(finish = finished::add)
            return PhonePlan(actions.map(::PlanStep), screen).attachInvocation(invocation)
        }
        private fun core(tasks: PhoneTasks): PhoneCore {
            callTrace?.let { recorder -> tasks.addListener { recorder.state(tasks, it) } }
            val ledger = PhoneTaskObservations(tasks)
            val drivers = PhoneScreen.entries.associateWith { screen -> object : PhoneDriver {
                override val screen = screen
                private var frame: RuntimeFrame? = null
                override fun availability() = Availability(true)
                override fun foregroundPackage() = "sample.app"
                override fun open(target: PhoneAppIdentity): ActionResult = error("unused")
                private fun capture(): ScreenSnapshot {
                    val id = "${screen.prefix}${captures.incrementAndGet()}"
                    val bounds = Box(0, 0, 400, 800)
                    val nodes = listOf(UiNode(ref = 1, className = "android.widget.Button", text = "Next",
                        clickable = true, bounds = Box(0, 20, 300, 80))) + if (collectionItems == null) emptyList() else
                        listOf(UiNode(ref = 2, className = "androidx.recyclerview.widget.RecyclerView", text = "Rows",
                            scrollable = true, bounds = Box(0, 100, 400, 700),
                            children = listOf(UiNode(ref = 3, text = "List row", bounds = Box(0, 120, 300, 180)))))
                    val formatted = ScreenFormat.format(ScreenInput(id, "Sample", "sample.app", 400, 800, false,
                        listOf(UiWindow(1, WindowKind.APP, "sample.app", null, bounds, UiNode(bounds = bounds,
                            children = nodes)))))
                    val snapshot = ScreenSnapshot(id, formatted.text, "Sample", "sample.app", readPackages = setOf("sample.app"))
                    frame = RuntimeFrame(snapshot, formatted, formatted.elements.map { it.observationKey }, complete = true)
                    return snapshot
                }
                override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                    reads.incrementAndGet()
                    beforeObserve()
                    return capture()
                }
                override fun runtimeFrame(screenId: String) = frame?.takeIf { it.snapshot.id == screenId }
                override fun target(screenId: String, elementId: Int): TargetInfo? {
                    val el = runtimeFrame(screenId)?.formatted?.element(elementId) ?: return null
                    return TargetInfo(screenId, el.id, el.role, el.label, "sample.app", "Sample", false, false, false, el.viewId)
                }
                override fun perform(action: PhoneAction): ActionResult {
                    actions.incrementAndGet()
                    return ActionResult(true, "returned", capture())
                }
                override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult {
                    collections.incrementAndGet()
                    val items = checkNotNull(collectionItems)
                    afterCollect()
                    return CollectResult(items, 1, "end", capture(), readPackages = setOf("sample.app"))
                }
            } }
            return PhoneCore(object : PhoneEnv {
                override fun enabled() = true
                override fun policies() = PhonePolicies()
                override fun isLocked() = false
                override fun driver(screen: PhoneScreen) = drivers.getValue(screen)
                override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner) = ledger.bind(drivers.getValue(screen), owner)
                override fun gate() = object : UserGate {
                    override fun confirm(request: ConfirmRequest) = Decision.ALLOW_ONCE
                    override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
                    override fun status(text: String?) {}
                }
                override fun a11yState() = A11yState.CONNECTED
                override fun backgroundUnavailable() = "unavailable"
                override fun notifyFix(kind: String) {}
                override fun zone() = ZoneId.of("UTC")
                override fun nowMs() = now()
                override fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner): Either<String, PhonePlan> {
                    resolved.incrementAndGet()
                    return resolve(owner)
                }
                override fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner,
                                              onPrepared: (PhonePlan) -> Unit): Either<String, PhonePlan> =
                    resolvePrepared?.invoke(owner, onPrepared) ?: super<PhoneEnv>.resolvePlanSkill(name, params, owner, onPrepared)
                override fun recordPlanRun(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult,
                                           traceStart: Int?, traceEnd: Int?) {
                    recorded += Recorded(owner, plan, result, traceStart, traceEnd)
                }
                override fun system() = object : SystemApi {
                    override fun apps() = listOf(AppEntry("Sample", PhoneAppIdentity("sample.app", 10123)))
                    override fun isInstalled(pkg: String) = true
                    override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> {
                        prepareLaunch()
                        return Either.Right(TestSystemLaunch(SystemTarget.Known(app)))
                    }
                    override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("unused")
                    override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("unused")
                    override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult = error("unused")
                    override fun notify(title: String, text: String): SysResult = error("unused")
                    override fun clipboardSet(text: String): SysResult = error("unused")
                    override fun clipboardGet(): SysResult = error("unused")
                }
            }, tasks, ActionLog(clock = { beforeLog(); time.get() }), worker, skillTrace = trace)
        }
        val tasks = PhoneTasks(clock = ::now, idSource = ids::incrementAndGet)
        val core = core(tasks)
        val sessions = PhoneTaskSessions(::now, ids::incrementAndGet, { task, _ -> core(task) }, tasks, core,
            { changed() }, startSkillScope = { owner, _, _ -> trace.start(owner); 0L },
            completeSkillScope = { _, _, _ -> recordCalls },
            prepareBackground = { _, _ -> backgroundFailure }, trace = callTrace)
        fun admission(session: String) = sessions.admit(PhoneCaller(session, "run", "call", runLifecycle = 1))
        fun run(session: String) = sessions.run(admission(session), PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"))
        fun task(session: String) = sessions.all().single { it.sessionId == session }
        fun direct() = core.call(PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"))
        fun drained(task: PhoneTasks = tasks) {
            val latch = CountDownLatch(1)
            worker.afterDrained(task) { latch.countDown() }
            assertTrue(latch.await(5, TimeUnit.SECONDS))
        }
        override fun close() { pool.shutdownNow(); worker.shutdown() }
    }

    private class OriginalWorker(private val store: PhoneSkillStore) : PhoneSkillPlanResolver.Worker, AutoCloseable {
        val executor = Executors.newSingleThreadExecutor { Thread(it, "original-skill-worker") }
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val completed = CountDownLatch(1)
        val prepares = AtomicInteger()
        val completions = AtomicInteger()
        val threads = CopyOnWriteArrayList<String>()
        val failures = CopyOnWriteArrayList<Throwable>()
        override fun prepare(work: (PhoneSkillStore) -> Either<String, PhonePlan>): CompletableFuture<Either<String, PhonePlan>> {
            prepares.incrementAndGet()
            val result = CompletableFuture<Either<String, PhonePlan>>()
            executor.execute {
                entered.countDown()
                try {
                    check(release.await(5, TimeUnit.SECONDS))
                    result.complete(work(store))
                } catch (failure: Throwable) { failures += failure; result.completeExceptionally(failure) }
            }
            return result
        }
        override fun complete(work: (Boolean) -> Unit) {
            executor.execute {
                threads += Thread.currentThread().name
                completions.incrementAndGet()
                try { work(true) } catch (failure: Throwable) { failures += failure }
                finally { completed.countDown() }
            }
        }
        override fun close() { release.countDown(); executor.shutdownNow() }
    }

    private fun store(): PhoneSkillStore {
        val root = File(folder.root, "rootfs")
        File(root, "root/.dsh").mkdirs()
        return PhoneSkillStore(root, File(folder.root, "native"), PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy).also { store ->
            val document = PhoneSkillDocument("phone-test", "Test", "Read a page", "When reading a page", listOf("sample.app"),
                PhoneSkillDocument.englishHeadings.mapValues { "Read the current page." }, true)
            val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1, "parameters" to emptyList<Any>(),
                "apps" to listOf(mapOf("package" to "sample.app")), "steps" to listOf(mapOf("do" to "read"))))
            store.accept(store.putDraft(document, PhoneSkillOrigin("test", 1), script = script.toMap()).id)
        }
    }

    @Test fun threeArgumentResolverStillPreparesOnceAndClosesTheExactNativePlan() {
        Fixture().use { f ->
            val plan = f.plan(PlanAction.Tap(PlanSelector.Literal(text = "Next")))
            f.resolve = { Either.Right(plan) }
            val output = f.direct()
            assertEquals(PlanOutcome.DONE, output.nativePlanResult?.outcome)
            assertEquals(1, f.resolved.get())
            assertEquals(1, f.actions.get())
            assertEquals(listOf(PlanOutcome.DONE), f.finished.map { it.outcome })
            val record = f.recorded.single()
            assertSame(plan, record.plan)
            assertEquals(f.tasks.snapshot().id, record.owner.taskId)
            assertEquals(0, record.start)
            assertEquals(1, record.end)
            assertSame(output.nativePlanResult, record.result)
        }
    }

    @Test fun refusalDuringOutputSettlementUsesOneNativeResultForTheCallerAndSkill() {
        Fixture().use { f ->
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val prepared = (f.core.prepareCall(PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"), owner) as Either.Right).value
            val completion = checkNotNull(prepared.planCompletion)
            var deliveries = 0
            f.beforeLog = {
                deliveries++
                assertTrue(f.recorded.isEmpty())
                assertTrue(f.finished.isEmpty())
                assertFalse(completion.sourceReadDenied)
                completion.markSourceReadDenied()
            }

            val output = f.core.call(prepared, f.worker, remainingMs = { 0L })
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(1, deliveries)
            assertTrue(output.isError)
            assertEquals(PlanOutcome.TIMEOUT, result.outcome)
            assertEquals(1, result.stoppedAt)
            assertTrue(result.sourceReadDenied)
            assertSame(result, f.recorded.single().result)
            assertSame(result, f.finished.single())
            assertEquals(0, f.reads.get())
            assertEquals(0, f.actions.get())
            assertFalse(output.text.contains("sourceReadDenied"))
            assertFalse(Json.write(McpServer.toolResult(output)).contains("source_read_denied"))
            prepared.closePlan(PlanOutcome.DONE)
            assertEquals(1, f.recorded.size)
            assertEquals(1, f.finished.size)
        }
    }

    private fun collectionAtOutputBoundary(retire: Boolean, replace: Boolean = false, refuse: Boolean = false) {
        for (screen in PhoneScreen.entries) for (tail in listOf(null, "Next", "Missing")) Fixture().use { f ->
            val item = "private collected row for ${screen.name}"
            f.collectionItems = listOf(item)
            val actions = listOf(PlanAction.Collect(PlanSelector.Literal(role = "列表"), maxPages = 1)) +
                listOfNotNull(tail?.let { PlanAction.Tap(PlanSelector.Literal(text = it)) })
            val plan = f.plan(actions, screen)
            f.resolve = { Either.Right(plan) }
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val prepared = (f.core.prepareCall(PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"), owner) as Either.Right).value
            val completion = checkNotNull(prepared.planCompletion)
            var deliveries = 0
            var replacement: PhoneTasks.Owner? = null
            val caller = Thread.currentThread()
            f.beforeLog = beforeOutput@{
                // Per-step logs run on the worker; only the caller settles the final output.
                if (Thread.currentThread() !== caller) return@beforeOutput
                deliveries++
                assertEquals(1, f.collections.get())
                assertEquals(if (tail == "Next") 1 else 0, f.actions.get())
                assertTrue(f.recorded.isEmpty())
                assertTrue(f.finished.isEmpty())
                if (retire) {
                    f.tasks.endTask()
                    if (replace) replacement = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                }
                if (refuse) completion.markSourceReadDenied()
            }

            val output = f.core.call(prepared, f.worker)
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(1, deliveries)
            assertEquals(if (tail == "Missing") PlanOutcome.NOT_FOUND else PlanOutcome.DONE, result.outcome)
            assertEquals(tail == "Missing", output.isError)
            assertEquals(if (tail == "Missing") 2 else null, result.stoppedAt)
            assertEquals(listOf("collect") + if (tail == null) emptyList() else listOf("tap"), result.steps.map { it.action })
            assertTrue(result.steps.all { it.completed })
            assertEquals(1, f.collections.get())
            assertEquals(if (tail == "Next") 1 else 0, f.actions.get())
            assertEquals(1, f.reads.get())
            assertSame(plan, f.recorded.single().plan)
            assertSame(result, f.recorded.single().result)
            assertSame(result, f.finished.single())
            assertEquals(refuse, result.sourceReadDenied)
            if (tail == "Next") assertEquals("returned", result.message)
            assertEquals(!retire, f.tasks.isCurrent(owner))
            replacement?.let { assertTrue(f.tasks.isCurrent(it)); assertNotEquals(owner.taskId, it.taskId) }
            if (retire) {
                assertFalse("retired collection reached model text", output.text.contains(item))
                assertFalse(Json.write(McpServer.toolResult(output)).contains(item))
                assertFalse("retired collection reached native result", Json.write(result.toJson()).contains(item))
                assertTrue(result.steps.all { it.output == null })
                assertNull(result.screen)
            } else {
                assertTrue(output.text.contains(item))
                assertTrue(Json.write(McpServer.toolResult(output)).contains(item))
                assertTrue(checkNotNull(result.steps.first().output).contains(item))
                assertNotNull(result.screen)
            }
            prepared.closePlan(PlanOutcome.STOPPED)
            assertEquals(1, f.recorded.size)
            assertEquals(1, f.finished.size)
        }
    }

    @Test fun completedCollectionsRemainVisibleForTheirCurrentOwner() = collectionAtOutputBoundary(retire = false)

    @Test fun completedCollectionsDoNotOutliveTheirOwnerAtOutput() {
        collectionAtOutputBoundary(retire = true)
        collectionAtOutputBoundary(retire = true, replace = true)
    }

    @Test fun sourceRefusalSettlementCannotRestoreRetiredCollectionBodies() =
        collectionAtOutputBoundary(retire = true, replace = true, refuse = true)

    @Test fun aShorterCollectedBodyCannotLeaveTheNextCollectionsPrivateSuffix() {
        for (screen in PhoneScreen.entries) for (retire in listOf(false, true)) Fixture().use { f ->
            val first = "private collection prefix"
            val suffix = " private collection suffix"
            f.collectionItems = listOf(first)
            f.afterCollect = { f.collectionItems = listOf(first + suffix) }
            val collect = PlanAction.Collect(PlanSelector.Literal(role = "列表"), maxPages = 1)
            val plan = f.plan(listOf(collect, collect), screen)
            f.resolve = { Either.Right(plan) }
            val caller = Thread.currentThread()
            var deliveries = 0
            f.beforeLog = beforeOutput@{
                if (Thread.currentThread() !== caller) return@beforeOutput
                deliveries++
                assertEquals(2, f.collections.get())
                if (retire) f.tasks.endTask()
            }

            val output = f.direct()
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(1, deliveries)
            assertFalse(output.isError)
            assertEquals(PlanOutcome.DONE, result.outcome)
            assertEquals(listOf("collect", "collect"), result.steps.map { it.action })
            assertTrue(result.steps.all { it.completed })
            assertEquals(0, f.actions.get())
            assertSame(result, f.recorded.single().result)
            assertSame(result, f.finished.single())
            if (retire) {
                assertFalse(output.text.contains(first))
                assertFalse(output.text.contains(suffix))
                val native = Json.write(result.toJson())
                assertFalse(native.contains(first))
                assertFalse(native.contains(suffix))
                assertNull(result.screen)
            } else {
                val shorter = checkNotNull(result.steps.first().output)
                val longer = checkNotNull(result.steps.last().output)
                assertTrue(longer.startsWith(shorter))
                assertNotEquals(shorter, longer)
                assertEquals(longer, result.message)
                assertTrue(output.text.contains(longer))
            }
        }
    }

    @Test fun consecutiveCoreCallsCaptureTheirOwnTraceIntervalsIncludingAReadOnlyCall() {
        Fixture().use { f ->
            var call = 0
            f.resolve = {
                Either.Right(f.plan(if (call++ == 1) PlanAction.Read else PlanAction.Tap(PlanSelector.Literal(text = "Next"))))
            }
            val outputs = List(3) { f.direct() }
            assertTrue(outputs.all { it.nativePlanResult?.outcome == PlanOutcome.DONE })
            assertEquals(listOf(0, 1, 1), f.recorded.map { it.start })
            assertEquals(listOf(1, 1, 2), f.recorded.map { it.end })
            assertEquals(1, f.recorded.map { it.owner.taskId }.distinct().size)
            f.recorded.zip(outputs).forEach { (record, output) -> assertSame(output.nativePlanResult, record.result) }
            assertEquals(3, f.recorded.map { it.plan.invocation }.distinct().size)
            assertEquals(3, f.finished.size)
            assertEquals(2, f.actions.get())
        }
    }

    @Test fun failureAfterReadyButBeforePreparedCallStillClosesOnce() {
        for (session in listOf(false, true)) Fixture().use { f ->
            f.resolve = { Either.Right(f.plan(PlanAction.Open(OpenTarget.App("sample.app")))) }
            f.prepareLaunch = { throw IllegalStateException("package preparation failed") }
            val output = if (session) f.run("plan") else f.direct()
            assertTrue(output.isError)
            if (session) assertNull(output.nativePlanResult) else {
                assertEquals(PlanOutcome.STOPPED, output.nativePlanResult?.outcome)
                assertSame(output.nativePlanResult, f.recorded.single().result)
                assertSame(output.nativePlanResult, f.finished.single())
            }
            assertEquals(listOf(PlanOutcome.STOPPED), f.finished.map { it.outcome })
            assertEquals(1, f.recorded.size)
            assertEquals(0, f.reads.get())
            assertEquals(0, f.actions.get())
        }
    }

    @Test fun backgroundPreparationRefusalClosesBeforeTheDeviceWorker() {
        Fixture().use { f ->
            f.resolve = { Either.Right(f.plan(screen = PhoneScreen.BACKGROUND)) }
            f.backgroundFailure = "background unavailable"
            assertTrue(f.run("plan").isError)
            assertEquals(listOf(PlanOutcome.STOPPED), f.finished.map { it.outcome })
            assertEquals(1, f.recorded.size)
            assertEquals(0, f.reads.get())
        }
    }

    @Test fun deadlineAfterPreparationClosesWithoutADeviceDispatch() {
        Fixture().use { f ->
            f.resolve = { f.time.addAndGet(PhoneCore.MAX_TOTAL_MS + 1); Either.Right(f.plan()) }
            assertTrue(f.run("plan").isError)
            assertEquals(listOf(PlanOutcome.TIMEOUT), f.finished.map { it.outcome })
            assertEquals(0, f.reads.get())
            assertEquals(1, f.recorded.size)
        }
    }

    @Test fun aDeadlineDetectedAtWorkerDispatchWithoutExpiryKeepsItsNativeTimeout() {
        Fixture().use { f ->
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val call = (f.core.prepareCall(PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"), owner) as Either.Right).value
            val checks = AtomicInteger()
            val output = f.core.call(call, f.worker,
                remainingMs = { if (checks.getAndIncrement() == 0) 1_000L else 0L })
            val native = checkNotNull(output.nativePlanResult)
            assertEquals(PlanOutcome.TIMEOUT, native.outcome)
            assertEquals(1, native.stoppedAt)
            assertEquals("这一步尚未开始执行就已超时。", native.message)
            assertTrue(output.text.contains(checkNotNull(native.message)))
            assertSame(native, f.recorded.single().result)
            assertSame(native, f.finished.single())
            assertEquals(2, checks.get())
            assertEquals(0, f.reads.get())
            assertEquals(0, f.actions.get())
        }
    }

    @Test fun aStoppedWorkerAtTheDispatchGuardDoesNotBecomeATimeout() {
        Fixture().use { f ->
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val call = (f.core.prepareCall(PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"), owner) as Either.Right).value
            val checks = AtomicInteger()
            val output = f.core.call(call, f.worker, remainingMs = {
                if (checks.getAndIncrement() == 0) 1_000L else {
                    Thread.currentThread().interrupt()
                    0L
                }
            })
            val native = checkNotNull(output.nativePlanResult)
            assertEquals(PlanOutcome.STOPPED, native.outcome)
            assertSame(native, f.recorded.single().result)
            assertSame(native, f.finished.single())
            assertEquals(0, f.reads.get())
            assertEquals(0, f.actions.get())
        }
    }

    @Test fun stoppingDuringARealScreenLeaseWaitClosesThePreparedPlanOnce() {
        Fixture().use { f ->
            assertFalse(f.sessions.run(f.admission("holder"), PhoneToolCatalog.SCREEN, emptyMap()).isError)
            val waiting = CountDownLatch(1)
            f.changed = {
                if (f.sessions.snapshot().any { it["sessionId"] == "plan" && it["waitingForScreen"] == "main" }) waiting.countDown()
            }
            val result = f.pool.submit<ToolOutput> { f.run("plan") }
            assertTrue(waiting.await(5, TimeUnit.SECONDS))
            assertTrue(f.sessions.stop(f.task("plan"), "stop"))
            assertTrue(result.get(5, TimeUnit.SECONDS).isError)
            assertEquals(1, f.reads.get())
            assertEquals(listOf(PlanOutcome.STOPPED), f.finished.map { it.outcome })
            assertEquals(1, f.recorded.size)
            assertTrue(f.task("plan").heldApps.isEmpty())
        }
    }

    @Test fun aCompletedPreparationCannotInterruptItsCallersNextWork() {
        Fixture().use { f ->
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val prepared = CountDownLatch(1)
            val release = CountDownLatch(1)
            val nextWork = f.pool.submit<Boolean> {
                val call = (f.core.prepareCall(PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"), owner) as Either.Right).value
                prepared.countDown()
                try { release.await(5, TimeUnit.SECONDS) && !Thread.currentThread().isInterrupted }
                catch (_: InterruptedException) { false }
                finally { call.closePlan() }
            }
            try {
                assertTrue(prepared.await(5, TimeUnit.SECONDS))
                assertTrue(f.tasks.stopIfCurrent(owner, "after preparation"))
                release.countDown()
                assertTrue(nextWork.get(5, TimeUnit.SECONDS))
                assertEquals(listOf(PlanOutcome.STOPPED), f.finished.map { it.outcome })
            } finally { release.countDown() }
        }
    }

    private fun awaitUninterruptibly(latch: CountDownLatch) {
        var interrupted = false
        try {
            while (true) try { check(latch.await(5, TimeUnit.SECONDS)); return }
            catch (_: InterruptedException) { interrupted = true }
        } finally { if (interrupted) Thread.currentThread().interrupt() }
    }

    @Test fun directTimeoutBeforeLateReadyFreezesTimeoutInsteadOfLateStopOrDone() {
        Fixture().use { f ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            f.resolve = {
                entered.countDown()
                awaitUninterruptibly(release)
                Either.Right(f.plan())
            }
            val result = f.pool.submit<ToolOutput> { f.direct() }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                f.time.addAndGet(PhoneCore.MAX_TOTAL_MS + 1)
                assertEquals(PlanOutcome.TIMEOUT, result.get(5, TimeUnit.SECONDS).nativePlanResult?.outcome)
                assertTrue(f.recorded.isEmpty())
                release.countDown()
                f.drained()
                assertEquals(listOf(PlanOutcome.TIMEOUT), f.finished.map { it.outcome })
                assertEquals(1, f.recorded.size)
                assertEquals(f.recorded.single().start, f.recorded.single().end)
                assertEquals(0, f.reads.get())
            } finally { release.countDown() }
        }
    }

    @Test fun aLateBodyCannotReplaceTheResultAlreadyReturnedByTheOuterDeadline() {
        Fixture().use { f ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            f.beforeObserve = { entered.countDown(); awaitUninterruptibly(release) }
            val result = f.pool.submit<ToolOutput> { f.direct() }
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                f.time.addAndGet(PhoneCore.MAX_TOTAL_MS + 1)
                assertEquals(PlanOutcome.TIMEOUT, result.get(5, TimeUnit.SECONDS).nativePlanResult?.outcome)
                assertEquals(listOf(PlanOutcome.TIMEOUT), f.finished.map { it.outcome })
                release.countDown()
                f.drained()
                assertEquals(1, f.recorded.size)
                assertEquals(listOf(PlanOutcome.TIMEOUT), f.finished.map { it.outcome })
                assertEquals(1, f.reads.get())
            } finally { release.countDown() }
        }
    }

    @Test fun expiryAfterTheWorkerObservedCallerInterruptionCannotReplaceStopped() {
        Fixture(recordCalls = true).use { f ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            val reasserted = CountDownLatch(1)
            val classificationGate = Any()
            val paused = AtomicInteger()
            f.beforeObserve = { entered.countDown(); awaitUninterruptibly(release) }
            val admission = f.admission("interrupted-before-expiry")
            val task = checkNotNull(admission.task)
            val returned = AtomicReference<ToolOutput?>()
            val work = PhoneCallWork(
                {
                    val output = f.sessions.run(admission, PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"))
                    returned.set(output)
                    Json.write(McpServer.toolResult(output))
                },
                { f.sessions.remainingMs(admission) },
                { Json.write(McpServer.toolResult(f.sessions.expire(admission))) },
            )
            val response = java.util.concurrent.FutureTask<String?> { work.run() }
            val runner = object : Thread(response, "interrupted-before-expiry") {
                override fun interrupt() {
                    super.interrupt()
                    if (Thread.currentThread() === this && paused.compareAndSet(0, 1)) {
                        // SerialWorker has caught the caller's interruption and restored its flag.
                        reasserted.countDown()
                        synchronized(classificationGate) { }
                    }
                }
            }
            runner.start()
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                synchronized(classificationGate) {
                    assertTrue(f.sessions.remainingMs(admission) > 0)
                    runner.interrupt()
                    assertTrue(reasserted.await(5, TimeUnit.SECONDS))
                    assertTrue(runner.isInterrupted)
                    assertNull(admission.expiredAt)
                    assertTrue(f.recorded.isEmpty())
                    assertTrue(f.finished.isEmpty())
                    // The outer deadline now wins its transport reply, after the worker observed STOP.
                    f.time.set(f.sessions.deadlineMs(admission) + 1)
                    val expired = checkNotNull(work.expire())
                    assertTrue(expired, expired.contains("总期限已到"))
                }
                assertNull(response.get(5, TimeUnit.SECONDS))
                val native = checkNotNull(returned.get()?.nativePlanResult)
                assertEquals(PlanOutcome.STOPPED, native.outcome)
                assertEquals(1, native.stoppedAt)
                assertSame(native, f.recorded.single().result)
                assertSame(native, f.finished.single())
                assertEquals(1, f.reads.get())
                assertEquals(0, f.actions.get())
                assertEquals(1L, release.count)
                assertTrue(f.sessions.isBusy(task))
                assertTrue(task.running)
                assertFalse(task.resourcesReleased)

                f.sessions.settleEnd(checkNotNull(f.sessions.admitEnd("interrupted-before-expiry", "run")))
                assertTrue(f.sessions.isBusy(task))
                assertFalse(task.resourcesReleased)
                assertEquals(1L, f.callStored.count)
                release.countDown()
                f.drained(task.tasks)
                assertTrue(f.callStored.await(5, TimeUnit.SECONDS))
                assertFalse(f.sessions.isBusy(task))
                assertTrue(task.resourcesReleased)
                assertSame(native, f.recorded.single().result)
                assertSame(native, f.finished.single())
                val calls = f.callStore.all().single()["calls"] as List<*>
                assertEquals("stopped", (calls.single() as Map<*, *>)["outcome"])
                assertNull(work.expire())
            } finally {
                release.countDown()
                runner.interrupt()
                runner.join(5_000)
                f.drained(task.tasks)
                assertFalse(runner.isAlive)
            }
        }
    }

    private enum class Interruption { DEADLINE, EARLY_EXPIRY, EARLY_EXPIRY_DELAYED, EARLY_EXPIRY_REPEATED, CALLER, CALLER_DELAYED }

    private fun interruptedAdmissionKeepsItsTerminalUntilDrain(interruption: Interruption) {
        Fixture(recordCalls = true).use { f ->
            val entered = CountDownLatch(1)
            val release = CountDownLatch(1)
            f.beforeObserve = { entered.countDown(); awaitUninterruptibly(release) }
            val admission = f.admission("deadline")
            val task = checkNotNull(admission.task)
            val returned = AtomicReference<ToolOutput?>()
            val runner = AtomicReference<Thread?>()
            val work = PhoneCallWork(
                {
                    runner.set(Thread.currentThread())
                    val output = f.sessions.run(admission, PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"))
                    returned.set(output)
                    Json.write(McpServer.toolResult(output))
                },
                { f.sessions.remainingMs(admission) },
                { Json.write(McpServer.toolResult(f.sessions.expire(admission))) },
            )
            val response = f.pool.submit<String?> { work.run() }
            val expiredDeadline = interruption == Interruption.DEADLINE
            val expected = if (expiredDeadline) PlanOutcome.TIMEOUT else PlanOutcome.STOPPED
            try {
                assertTrue(entered.await(5, TimeUnit.SECONDS))
                if (expiredDeadline) synchronized(f.clockLock) {
                    // Expiry wins before the worker's next budget observation, with one shared clock.
                    f.time.set(f.sessions.deadlineMs(admission))
                    val deadline = checkNotNull(work.expire())
                    assertTrue(deadline, deadline.contains("总期限已到"))
                } else if (interruption == Interruption.EARLY_EXPIRY) {
                    // Bridge cancellation uses expire too; its stop flag is not a clock fact.
                    assertTrue(f.now() < f.sessions.deadlineMs(admission))
                    f.sessions.expire(admission)
                    assertEquals(0L, f.sessions.remainingMs(admission))
                    assertTrue(f.now() < f.sessions.deadlineMs(admission))
                } else if (interruption == Interruption.EARLY_EXPIRY_DELAYED ||
                    interruption == Interruption.EARLY_EXPIRY_REPEATED) synchronized(f.clockLock) {
                    // The same thread may reenter the clock while expiry records its first cause.
                    assertTrue(f.now() < f.sessions.deadlineMs(admission))
                    f.sessions.expire(admission)
                    assertEquals(0L, f.sessions.remainingMs(admission))
                    // Keep the runner's classification clock behind this controlled boundary.
                    f.time.set(f.sessions.deadlineMs(admission) + 1)
                    if (interruption == Interruption.EARLY_EXPIRY_REPEATED) f.sessions.expire(admission)
                } else if (interruption == Interruption.CALLER_DELAYED) synchronized(f.clockLock) {
                    assertTrue(f.sessions.remainingMs(admission) > 0)
                    checkNotNull(runner.get()).interrupt()
                    // Cancellation precedes the deadline; classification resumes only after it.
                    f.time.set(f.sessions.deadlineMs(admission) + 1)
                } else {
                    assertTrue(f.sessions.remainingMs(admission) > 0)
                    checkNotNull(runner.get()).interrupt()
                }
                val reply = response.get(5, TimeUnit.SECONDS)
                if (expiredDeadline) assertNull(reply) else assertNotNull(reply)
                assertEquals(1L, release.count)
                assertTrue(f.sessions.isBusy(task))
                assertTrue(task.running)
                assertFalse(task.resourcesReleased)
                val native = checkNotNull(returned.get()?.nativePlanResult)
                assertEquals(expected, native.outcome)
                assertEquals(1, native.stoppedAt)
                assertEquals(listOf(expected), f.finished.map { it.outcome })
                assertSame(native, f.recorded.single().result)
                assertEquals(1, f.reads.get())
                assertEquals(0, f.actions.get())

                // A later expiry cannot replace an already committed ordinary stop either.
                f.time.set(f.sessions.deadlineMs(admission) + 1)
                assertNull(work.expire())
                f.sessions.settleEnd(checkNotNull(f.sessions.admitEnd("deadline", "run")))
                assertTrue(f.sessions.isBusy(task))
                assertFalse(task.resourcesReleased)
                assertEquals(1L, f.callStored.count)
                release.countDown()
                f.drained(task.tasks)
                assertTrue(f.callStored.await(5, TimeUnit.SECONDS))
                assertFalse(f.sessions.isBusy(task))
                assertTrue(task.resourcesReleased)
                assertEquals(listOf(expected), f.finished.map { it.outcome })
                assertSame(native, f.recorded.single().result)
                val calls = f.callStore.all().single()["calls"] as List<*>
                assertEquals(if (expiredDeadline) "error" else "stopped", (calls.single() as Map<*, *>)["outcome"])
                assertNull(work.expire())
            } finally {
                release.countDown()
                f.drained(task.tasks)
            }
        }
    }

    @Test fun admissionDeadlineDuringReadKeepsTimeoutUntilTheOriginalBodyDrains() {
        interruptedAdmissionKeepsItsTerminalUntilDrain(Interruption.DEADLINE)
    }

    @Test fun ordinaryCallerInterruptionBeforeDeadlineKeepsStoppedAfterLateDrain() {
        interruptedAdmissionKeepsItsTerminalUntilDrain(Interruption.CALLER)
    }

    @Test fun callerInterruptionClassifiedAfterDeadlineStillKeepsStopped() {
        interruptedAdmissionKeepsItsTerminalUntilDrain(Interruption.CALLER_DELAYED)
    }

    @Test fun earlyAdmissionExpiryKeepsStoppedUntilAndAfterTheActualDeadline() {
        interruptedAdmissionKeepsItsTerminalUntilDrain(Interruption.EARLY_EXPIRY)
    }

    @Test fun earlyExpiryClassifiedAfterTheDeadlineStillKeepsStopped() {
        interruptedAdmissionKeepsItsTerminalUntilDrain(Interruption.EARLY_EXPIRY_DELAYED)
    }

    @Test fun aRepeatedLateExpiryCannotReplaceAnEarlierCancellation() {
        interruptedAdmissionKeepsItsTerminalUntilDrain(Interruption.EARLY_EXPIRY_REPEATED)
    }

    @Test fun anAlreadyDeliveredPlanCannotBeReclassifiedByALateAdmissionDeadline() {
        Fixture().use { f ->
            val admission = f.admission("completed")
            val returned = AtomicReference<ToolOutput?>()
            val work = PhoneCallWork(
                {
                    val output = f.sessions.run(admission, PhoneToolCatalog.RUN, mapOf("skill" to "phone-test"))
                    returned.set(output)
                    Json.write(McpServer.toolResult(output))
                },
                { f.sessions.remainingMs(admission) },
                { Json.write(McpServer.toolResult(f.sessions.expire(admission))) },
            )
            assertNotNull(work.run())
            val native = checkNotNull(returned.get()?.nativePlanResult)
            assertEquals(PlanOutcome.DONE, native.outcome)
            f.time.set(f.sessions.deadlineMs(admission) + 1)
            assertNull(work.expire())
            f.sessions.expire(admission)
            assertEquals(listOf(PlanOutcome.DONE), f.finished.map { it.outcome })
            assertSame(native, f.recorded.single().result)
            assertEquals(1, f.reads.get())
            assertEquals(0, f.actions.get())
        }
    }

    @Test fun sessionStopInterruptsPreparationAndLateReadyReturnsToItsOriginalWorker() {
        Fixture().use { f -> OriginalWorker(store()).use { original ->
            val runs = PhoneSkillRuns(f.trace)
            f.resolvePrepared = { owner, accept -> PhoneSkillPlanResolver.resolve("phone-test", emptyMap(), owner, runs, original, accept) }
            val returned = CountDownLatch(1)
            val result = f.pool.submit<ToolOutput> { try { f.run("plan") } finally { returned.countDown() } }
            try {
                assertTrue(original.entered.await(5, TimeUnit.SECONDS))
                assertNull(f.task("plan").activeWorker)
                assertTrue(f.sessions.stop(f.task("plan"), "stop preparing"))
                assertTrue("stop must leave the pending store read without waiting for it", returned.await(2, TimeUnit.SECONDS))
                assertTrue(result.get(5, TimeUnit.SECONDS).isError)
                assertTrue(f.recorded.isEmpty())
                original.release.countDown()
                assertTrue(original.completed.await(5, TimeUnit.SECONDS))
                assertEquals(listOf(PlanOutcome.STOPPED), f.recorded.map { it.result.outcome })
                assertEquals(1, original.prepares.get())
                assertEquals(1, original.completions.get())
                assertEquals(listOf("original-skill-worker"), original.threads)
                assertTrue(original.failures.toString(), original.failures.isEmpty())
                assertEquals(0, f.reads.get())
            } finally { original.release.countDown(); result.get(5, TimeUnit.SECONDS) }
        } }
    }

    @Test fun sessionsUsesTheProductionPreparedCallbackAndRecordsTheActualResultOnce() {
        val saved = store()
        Fixture().use { f -> OriginalWorker(saved).use { original ->
            val runs = PhoneSkillRuns(f.trace)
            f.resolvePrepared = { owner, accept -> PhoneSkillPlanResolver.resolve("phone-test", emptyMap(), owner, runs, original, accept) }
            original.release.countDown()
            val output = f.run("plan")
            assertEquals(PlanOutcome.DONE, output.nativePlanResult?.outcome)
            assertTrue(original.completed.await(5, TimeUnit.SECONDS))
            assertSame(output.nativePlanResult, f.recorded.single().result)
            assertEquals(1, original.prepares.get())
            assertEquals(1, original.completions.get())
            assertEquals(1, f.reads.get())
            assertEquals(1L, saved.get("phone-test").status.uses)
            assertEquals(listOf("ok"), saved.get("phone-test").status.recent)
            assertTrue(original.failures.toString(), original.failures.isEmpty())
        } }
    }

    @Test fun admissionExpiryDuringPreparationKeepsTimeoutForTheLateReady() {
        val saved = store()
        Fixture().use { f -> OriginalWorker(saved).use { original ->
            val runs = PhoneSkillRuns(f.trace)
            f.resolvePrepared = { owner, accept -> PhoneSkillPlanResolver.resolve("phone-test", emptyMap(), owner, runs, original, accept) }
            val admission = f.admission("plan")
            val result = f.pool.submit<ToolOutput> { f.sessions.run(admission, PhoneToolCatalog.RUN, mapOf("skill" to "phone-test")) }
            try {
                assertTrue(original.entered.await(5, TimeUnit.SECONDS))
                f.sessions.expire(admission)
                val output = result.get(5, TimeUnit.SECONDS)
                assertTrue(output.isError)
                assertEquals(PlanOutcome.TIMEOUT, output.nativePlanResult?.outcome)
                assertTrue(output.text, output.text.contains("总期限已到"))
                assertFalse(output.text, output.text.contains(PhoneTasks.STOPPED_MESSAGE))
                original.release.countDown()
                assertTrue(original.completed.await(5, TimeUnit.SECONDS))
                assertEquals(listOf(PlanOutcome.TIMEOUT), f.recorded.map { it.result.outcome })
                assertEquals(1, original.completions.get())
                assertTrue(original.failures.toString(), original.failures.isEmpty())
                assertEquals(listOf("void"), saved.get("phone-test").status.recent)
                assertEquals(1L, saved.get("phone-test").status.uses)
                assertEquals(0, f.reads.get())
            } finally { original.release.countDown() }
        } }
    }
}
