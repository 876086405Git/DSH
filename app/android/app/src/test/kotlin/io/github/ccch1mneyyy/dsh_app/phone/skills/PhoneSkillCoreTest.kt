package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import java.io.File
import java.time.ZoneId
import java.util.concurrent.*
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Real Core, worker and safety boundary with contract fakes; no Android stubs or log parsing. */
class PhoneSkillCoreTest {
    private class Fixture(worker: SerialWorker = SerialWorker("skill-core-test"),
                          private val clock: () -> Long = SerialWorker::now) : AutoCloseable {
        val tasks = PhoneTasks()
        var approve = true
        var field = TargetInfo("b1", 1, "按钮", "搜索", "example.app", "PRIVATE_APP", false, false, false)
        var result = ActionResult(true, "PRIVATE_RESULT", ScreenSnapshot("b2", "PRIVATE_SCREEN", "PRIVATE_APP", "example.app"))
        var perform: () -> Unit = {}
        var failRead = false
        var writes = 0
        var opens = 0
        var mainDriver: PhoneDriver? = null
        var resolveSkill: ((String, Map<String, Any?>, PhoneTasks.Owner, (PhonePlan) -> Unit) -> Either<String, PhonePlan>)? = null
        var recordPlan: (PhoneTasks.Owner, PhonePlan, PhonePlanResult, Int?, Int?) -> Unit = { _, _, _, _, _ -> }
        val driver = object : PhoneDriver {
            override val screen = PhoneScreen.BACKGROUND
            override fun availability() = Availability(true)
            override fun foregroundPackage() = "example.app"
            override fun target(screenId: String, elementId: Int) = field
            override fun perform(action: PhoneAction): ActionResult { writes++; perform(); return result }
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                if (failRead) throw IllegalStateException("PRIVATE_READ_FAILURE")
                return result.screen!!
            }
            override fun open(target: PhoneAppIdentity): ActionResult { opens++; return result }
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) =
                CollectResult(listOf("PRIVATE_CONTENT"), 1, "PRIVATE_REASON", result.screen)
        }
        val system = object : SystemApi {
            override fun apps() = listOf(AppEntry("PRIVATE_APP", PhoneAppIdentity("example.app", 10123)))
            override fun isInstalled(pkg: String) = true
            override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = Either.Right(TestSystemLaunch(SystemTarget.Known(app)))
            override fun prepareUrl(url: String): Either<String, SystemLaunch> = Either.Right(TestSystemLaunch(SystemTarget.UserChoice, "url"))
            override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> =
                Either.Right(TestSystemLaunch(SystemTarget.UserChoice, "intent", spec))
            override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult {
                check(dispatch.commitStart())
                if ((plan as TestSystemLaunch).kind == "app") opens++
                return SysResult(true, "PRIVATE_RESULT", plan.target)
            }
            override fun notify(title: String, text: String) = SysResult(true, "PRIVATE_RESULT")
            override fun clipboardSet(text: String) = SysResult(true, "PRIVATE_RESULT")
            override fun clipboardGet() = SysResult(true, "PRIVATE_CLIPBOARD")
        }
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = PhonePolicies(confirmMode = ConfirmMode.ASK)
            override fun isLocked() = false
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest) = if (approve) Decision.ALLOW_ONCE else Decision.DENY
                override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.CONTINUE
                override fun status(text: String?) {}
            }
            override fun driver(screen: PhoneScreen) = if (screen == PhoneScreen.BACKGROUND) driver else mainDriver
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "unavailable"
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) {}
            override fun sleep(ms: Long) {}
            override fun nowMs() = clock()
            override fun system() = system
            override fun resolvePlanSkill(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner,
                                          onPrepared: (PhonePlan) -> Unit): Either<String, PhonePlan> =
                resolveSkill?.invoke(name, params, owner, onPrepared)
                    ?: super<PhoneEnv>.resolvePlanSkill(name, params, owner, onPrepared)
            override fun recordPlanRun(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult,
                                       traceStart: Int?, traceEnd: Int?) = recordPlan(owner, plan, result, traceStart, traceEnd)
        }, tasks, ActionLog(), worker)
        fun tap() = core.call(PhoneToolCatalog.TAP, mapOf("screen" to "b1", "id" to 1))
        fun snapshot() = core.skillTrace.snapshot(tasks.activeOwner()!!)!!
        override fun close() { core.worker.shutdown() }
    }

    @Test fun safetyRefusalProducesNoCalledActionAndSuccessIsNotTaskCompletion() {
        Fixture().use { f ->
            f.approve = false; assertTrue(f.tap().isError)
            assertEquals(0, f.writes); assertTrue(f.snapshot().steps.isEmpty())
            assertFalse(f.snapshot().userIntervened) // Ambiguous driver denial is not a person's choice.
            f.approve = true; assertFalse(f.tap().isError)
            val snapshot = f.snapshot()
            assertEquals(1, f.writes)
            assertEquals(PhoneTaskTrace.Receipt.RETURNED_OK, snapshot.steps.single().receipt)
            assertTrue(snapshot.steps.single().postObservationAvailable)
            assertFalse(snapshot.canDraft)
        }
    }

    @Test fun actualTypeArgumentsAndResultScreenNeverEnterTraceOrDraft() {
        Fixture().use { f ->
            f.field = f.field.copy(role = "输入框", label = "张三", isEditable = true)
            assertFalse(f.core.call(PhoneToolCatalog.TYPE,
                mapOf("screen" to "b1", "id" to 1, "text" to "PRIVATE_INPUT https://example.com/?secret=foo")).isError)
            val owner = f.tasks.activeOwner()!!
            f.core.skillTrace.complete(owner, true)
            val trace = f.core.skillTrace.snapshot(owner)!!
            val result = PhoneSkillDraft.render(trace, NAME, true) as PhoneSkillDraft.Ready
            assertFalse(result.markdown.contains("PRIVATE_")); assertFalse(result.markdown.contains("张三"))
            assertFalse(trace.toString().contains("PRIVATE_")); assertTrue(result.markdown.contains("{{input_1}}"))
        }
    }

    @Test fun backgroundAndMainAppOpenHaveRealProducerBoundaries() {
        for (background in listOf(true, false)) Fixture().use { f ->
            assertFalse(f.core.call(PhoneToolCatalog.OPEN, mapOf("app" to "example.app", "background" to background)).isError)
            assertEquals(1, f.opens)
            val step = f.snapshot().steps.single()
            assertEquals(PhoneTaskTrace.Action.OPEN_APP, step.action)
            assertEquals(if (background) PhoneScreen.BACKGROUND else PhoneScreen.MAIN, step.screen)
            assertEquals(PhoneTaskTrace.Receipt.RETURNED_OK, step.receipt)
        }
    }

    @Test fun readsDoNotInventGapsButUnrepresentedEffectsDo() {
        Fixture().use { f ->
            f.core.call(PhoneToolCatalog.APPS, emptyMap())
            f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true))
            f.core.call(PhoneToolCatalog.CLIPBOARD, mapOf("get" to true))
            f.tap(); assertNull(f.snapshot().gap)
            f.core.call(PhoneToolCatalog.COLLECT, mapOf("screen" to "b1", "list" to 1))
            assertEquals(PhoneTaskTrace.Gap.UNSUPPORTED_EFFECT, f.snapshot().gap)
        }
        for ((tool, args) in listOf(
            PhoneToolCatalog.NOTIFY to mapOf("title" to "PRIVATE_TITLE", "text" to "PRIVATE_BODY"),
            PhoneToolCatalog.CLIPBOARD to mapOf("set" to "PRIVATE_CLIPBOARD"),
            PhoneToolCatalog.OPEN to mapOf("url" to "https://example.com/PRIVATE_URL"))) Fixture().use { f ->
            f.core.call(tool, args)
            assertEquals(PhoneTaskTrace.Gap.UNSUPPORTED_EFFECT, f.snapshot().gap)
            assertFalse(f.snapshot().toString().contains("PRIVATE_"))
        }
    }

    @Test fun thrownDriverAndExplicitStaleCannotBecomeAnAcceptedRoute() {
        Fixture().use { f ->
            f.perform = { throw IllegalStateException("PRIVATE_THROWABLE") }
            assertTrue(f.tap().isError)
            assertEquals(PhoneTaskTrace.Receipt.UNCERTAIN, f.snapshot().steps.single().receipt)
            assertEquals(PhoneTaskTrace.Gap.UNCERTAIN_RESULT, f.snapshot().gap)
            assertFalse(f.snapshot().toString().contains("PRIVATE_"))
        }
        Fixture().use { f ->
            f.result = f.result.copy(ok = false, staleSnapshot = true)
            assertTrue(f.tap().isError)
            assertEquals(PhoneTaskTrace.Receipt.STALE_REJECTED, f.snapshot().steps.single().receipt)
            assertEquals(1, f.writes)
        }
    }

    @Test fun aPureReadExceptionDoesNotClaimAnUncertainWrite() {
        Fixture().use { f ->
            f.tap(); f.failRead = true
            assertTrue(f.core.call(PhoneToolCatalog.SCREEN, mapOf("background" to true)).isError)
            assertNull(f.snapshot().gap)
            assertEquals(PhoneTaskTrace.Receipt.RETURNED_OK, f.snapshot().steps.single().receipt)
        }
    }

    @Test fun actualCoreTimeoutCannotBeWashedAwayByALateDriverReturn() {
        val clock = AtomicLong(1000)
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val worker = SerialWorker("skill-timeout", clock::get) { false }
        // Force one real Future timeout at a controlled clock; no sleeping or Android stubs.
        val original = object : ThreadPoolExecutor(1, 1, 0, TimeUnit.MILLISECONDS, LinkedBlockingQueue<Runnable>()) {
            override fun <T> newTaskFor(callable: Callable<T>): RunnableFuture<T> = object : FutureTask<T>(callable) {
                override fun get(timeout: Long, unit: TimeUnit): T {
                    assertTrue(entered.await(5, TimeUnit.SECONDS))
                    clock.set(1_000_000)
                    throw TimeoutException("controlled deadline")
                }
            }
        }
        val field = SerialWorker::class.java.getDeclaredField("executor").apply { isAccessible = true }
        (field.get(worker) as ExecutorService).shutdownNow()
        field.set(worker, original)
        Fixture(worker).use { f ->
            f.perform = {
                entered.countDown()
                while (release.count != 0L) {
                    try { release.await() } catch (_: InterruptedException) { /* controlled late driver */ }
                }
            }
            try {
                assertTrue(f.tap().isError)
                assertEquals(PhoneTaskTrace.Gap.UNCERTAIN_RESULT, f.snapshot().gap)
                release.countDown()
                assertTrue(original.awaitTermination(5, TimeUnit.SECONDS))
                assertEquals(PhoneTaskTrace.Receipt.RETURNED_OK, f.snapshot().steps.single().receipt)
                assertEquals(PhoneTaskTrace.Gap.UNCERTAIN_RESULT, f.snapshot().gap)
                val owner = f.tasks.activeOwner()!!
                f.core.skillTrace.complete(owner, true)
                assertFalse(f.core.skillTrace.snapshot(owner)!!.canDraft)
            } finally {
                release.countDown()
                original.shutdownNow()
            }
        }
    }

    @Test fun completionDuringAnActualDriverCallRejectsItsLateResult() {
        Fixture().use { f ->
            var captured: PhoneTasks.Owner? = null
            f.perform = {
                val owner = f.tasks.activeOwner()!!; captured = owner
                f.core.skillTrace.complete(owner, false)
                f.tasks.stop("stop")
            }
            f.tap()
            val trace = f.core.skillTrace.snapshot(captured!!)!!
            assertTrue(trace.ended); assertFalse(trace.canDraft)
            assertEquals(PhoneTaskTrace.Receipt.CALLED, trace.steps.single().receipt)
            assertEquals(PhoneTaskTrace.Gap.UNCERTAIN_RESULT, trace.gap)
        }
    }

    @Test fun parameterizedSkillChecksItsActualPostconditionAndPersistsOneOutcome() {
        val folder = TemporaryFolder()
        folder.create()
        try {
            val root = folder.newFolder("rootfs")
            File(root, "root/.dsh").mkdirs()
            val native = folder.newFolder("native")
            fun store() = PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
            val queryId = "${DeviceFrame.PACKAGE}:id/query"
            val input = "new query from this invocation"
            val parameter = mapOf("parameter" to "query")
            val selector = mapOf("view_id" to queryId)
            val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1,
                "parameters" to listOf(mapOf("name" to "query", "label" to "Query")),
                "apps" to listOf(mapOf("package" to DeviceFrame.PACKAGE)),
                "steps" to listOf(mapOf("do" to "type", "on" to selector, "text" to parameter,
                    "expect" to mapOf("text_equals" to mapOf("on" to selector, "text" to parameter))))))
            val document = PhoneSkillDocument("phone-query", "Query", "Enter a query", "When entering a query",
                listOf(DeviceFrame.PACKAGE), PhoneSkillDocument.englishHeadings.mapValues { "Enter the query and check the input." }, true)
            val source = store()
            val saved = source.accept(source.putDraft(document, PhoneSkillOrigin("chat", 1), script = script.toMap()).id)
            val template = Json.write(saved.script)
            fun frame(text: String) = DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE,
                null, DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children =
                    listOf(UiNode(ref = 1, className = "android.widget.EditText", text = text, desc = "Query",
                        viewId = queryId, bounds = Box(0, 20, 300, 80), editable = true, clickable = true)) +
                    listOf("Search", "Recent searches", "Suggestions", "Help").mapIndexed { index, label ->
                        UiNode(ref = index + 2, className = "android.widget.TextView", text = label,
                            bounds = Box(0, 100 + index * 50, 300, 140 + index * 50))
                    }))))
            val clock = BenchmarkClock()
            val device = ScriptedPhoneDriver(clock, frame(""), listOf(
                DeviceTransition(PhoneToolCatalog.TYPE, queryId, frame(input), typed = input)), BenchmarkWaitPolicy.RUNTIME)
            Fixture(SerialWorker("skill-core-replay", { clock.now }, { it.await(); true }), { clock.now }).use { f ->
                f.mainDriver = device
                val runs = PhoneSkillRuns(f.core.skillTrace)
                val key = PhoneSkillRuns.Key("chat", "query-run")
                val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                val epoch = runs.start(owner, key.session, key.run)!!
                PhoneSkillPlanResolverTest.Worker(source).use { worker ->
                    f.resolveSkill = { name, params, actualOwner, accept ->
                        PhoneSkillPlanResolver.resolve(name, params, actualOwner, runs, worker, accept)
                    }
                    f.recordPlan = runs::recordPlan
                    val output = f.core.call(PhoneToolCatalog.RUN,
                        mapOf("skill" to saved.document.name, "params" to mapOf("query" to input)), owner)
                    assertFalse(output.text, output.isError)
                    val result = checkNotNull(output.nativePlanResult)
                    assertEquals(PlanOutcome.DONE, result.outcome)
                    val step = result.steps.single()
                    assertTrue(step.completed)
                    assertEquals(DeviceFrame.PACKAGE, step.packageAfter)
                    assertEquals(PlanCondition.TextEquals(PlanSelector.Literal(viewId = queryId), input), step.satisfiedExpect)
                    device.assertFinished()
                    assertEquals(1, device.actions)
                    worker.drained()
                    assertEquals(1, worker.prepares.get())
                    assertEquals(1, worker.completions.get())
                    assertTrue(worker.failures.toString(), worker.failures.isEmpty())
                    val persisted = store().get(saved.document.name)
                    assertEquals(1L, persisted.status.uses)
                    assertEquals(listOf("ok"), persisted.status.recent)
                    assertEquals(template, Json.write(persisted.script))
                    assertEquals(parameter, PhoneSkillScript.parse(checkNotNull(persisted.script)).steps.single()["text"])
                    assertFalse(Json.write(persisted.script).contains(input))
                    assertFalse(persisted.body.contains(input))

                    // Drive the actual run APIs; Android's task-end callback is outside this test.
                    assertTrue(runs.complete(owner, epoch, "completed"))
                    val drained = checkNotNull(runs.awaitFinish(key, epoch))
                    assertEquals(PhoneSkillOrigin(key.session, owner.taskId), drained.from)
                    assertEquals(PhoneTaskTrace.Action.TYPE, drained.trace.steps.single().action)
                    assertEquals("ok", drained.outcome)
                    assertTrue(drained.planCoverageComplete)
                    val recorded = drained.plans.single()
                    assertEquals(PlanOutcome.DONE, recorded.result.outcome)
                    assertEquals("type", recorded.result.steps.single().action)
                    assertNull(recorded.rejection)
                    assertNotNull(recorded.script)
                    assertTrue(drained.replayOnly)
                    assertFalse(drained.hasNaturalUse)
                    assertNull(runs.awaitFinish(key, epoch))
                    // One type is below the learning threshold, independently of replay coverage.
                    assertFalse(drained.trace.canLearn)
                    val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {})
                    assertTrue(service.engine(mapOf("op" to "finish", "draft" to true,
                        "observationComplete" to true), source, epoch, drained).isEmpty())
                    val afterFinish = store()
                    assertEquals(1L, afterFinish.get(saved.document.name).status.uses)
                    assertEquals(listOf("ok"), afterFinish.get(saved.document.name).status.recent)
                    assertTrue(afterFinish.list().drafts.isEmpty())
                }
            }
        } finally { folder.delete() }
    }

    private companion object { const val NAME = "phone-task-0123456789abcdef0123456789abcdef" }
}
