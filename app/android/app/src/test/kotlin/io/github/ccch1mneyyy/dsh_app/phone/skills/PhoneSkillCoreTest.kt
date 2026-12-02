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

    @Test fun aMissingTerminalTapIsRepairedAfterRealRecoveryWithoutRepeatingEffects() {
        for (prefix in listOf(true, false)) RepairFixture(prefix).use { f ->
            val failed = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, failed.outcome)
            assertEquals(if (prefix) 2 else 1, failed.stoppedAt)
            assertNull(failed.steps.last().resolved)
            assertEquals(if (prefix) 1 else 0, f.device.actions)
            f.worker.drained()
            assertTrue(f.reopen().get(f.saved.document.name).status.needsRelearn)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.recovery)).outcome)
            val drained = f.drain()
            assertTrue(drained.trace.canLearn)
            assertTrue(drained.planCoverageComplete)
            assertTrue(drained.hasNaturalUse)
            assertFalse(drained.replayOnly)
            assertEquals(listOf(PlanOutcome.NOT_FOUND, PlanOutcome.DONE), drained.plans.map { it.result.outcome })
            assertNull(f.runs.awaitFinish(f.key, f.epoch))
            val beforeFinish = listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs)
            assertTrue(f.finish(drained).isEmpty())
            assertEquals(beforeFinish,
                listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs))
            assertEquals(2, f.calls.size) // Native plan calls, not model/provider round trips.
            val persisted = f.reopen().get(f.saved.document.name)
            val repaired = PhoneSkillScript.parse(checkNotNull(persisted.script))
            assertEquals(2, repaired.revision)
            assertTrue(repaired.parameters.isEmpty())
            assertEquals(f.script.steps.take(if (prefix) 1 else 0), repaired.steps.take(if (prefix) 1 else 0))
            assertEquals(f.saved.document, persisted.document)
            assertEquals(f.saved.source, persisted.source)
            assertEquals(f.saved.from, persisted.from)
            assertEquals(f.saved.status.record("miss").record("ok"), persisted.status)
            assertFalse(persisted.status.needsRelearn)
            assertEquals(1, persisted.history.size)
            assertNotEquals(f.saved.readFingerprint, persisted.readFingerprint)
            assertTrue(f.reopen().list().drafts.isEmpty())

            f.device.afterUser(f.initial)
            val nextOwner = (f.fixture.tasks.begin() as PhoneTasks.Begin.Go).owner
            f.runs.start(nextOwner, "chat", "repaired-replay")
            val replayed = f.invoke(mapOf("skill" to f.saved.document.name), nextOwner)
            assertEquals(PlanOutcome.DONE, replayed.outcome)
            assertEquals(PlanCondition.Exists(PlanSelector.Literal(viewId = f.id("Complete"))),
                replayed.steps.last().satisfiedExpect)
            f.worker.drained()
            f.device.assertFinished()
            assertEquals(3, f.calls.size)
            assertEquals(6, f.device.actions)
            assertEquals(listOf("miss", "ok", "ok"), f.reopen().get(f.saved.document.name).status.recent)
            val restored = f.reopen().restore(f.saved.document.name)
            assertEquals(Json.write(f.script.toMap()), Json.write(restored.script))
            assertEquals(f.saved.document, restored.document)
        }
    }

    @Test fun aReadOnlyRecoveryCannotUseThreePrefixActionsToReplaceTheMissingTap() {
        RepairFixture(prefixCount = 3).use { f ->
            val failed = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, failed.outcome)
            assertEquals(4, failed.stoppedAt)
            assertNull(failed.steps.last().resolved)
            assertEquals(3, f.device.actions)
            val read = f.invoke(mapOf("steps" to listOf(mapOf("do" to "read"))))
            assertEquals(PlanOutcome.DONE, read.outcome)
            assertEquals(3, f.device.actions)
            assertEquals(listOf(0 to 3, 3 to 3), f.ranges)
            val drained = f.drain()
            assertTrue(drained.trace.canLearn)
            assertTrue(drained.planCoverageComplete)
            assertTrue(drained.replayOnly)
            assertFalse(drained.hasNaturalUse)
            val beforeFinish = listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs)
            assertTrue(f.finish(drained).isEmpty())
            assertEquals(beforeFinish,
                listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs))
            val saved = f.reopen().get(f.saved.document.name)
            assertEquals(Json.write(f.script.toMap()), Json.write(saved.script))
            assertEquals(1, PhoneSkillScript.parse(checkNotNull(saved.script)).revision)
            assertEquals(f.saved.status.record("miss").copy(needsRelearn = true), saved.status)
            assertTrue(saved.status.needsRelearn)
            assertTrue(saved.history.isEmpty())
            assertTrue(f.reopen().list().drafts.isEmpty())
        }
    }

    @Test fun successfulRecoveryTapsStillQualifyWhenFollowedByARead() {
        RepairFixture().use { f ->
            assertEquals(PlanOutcome.NOT_FOUND, f.invoke(mapOf("skill" to f.saved.document.name)).outcome)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.recovery)).outcome)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to listOf(mapOf("do" to "read")))).outcome)
            assertEquals(listOf(0 to 1, 1 to 3, 3 to 3), f.ranges)
            val drained = f.drain()
            assertTrue(drained.trace.canLearn)
            assertTrue(drained.planCoverageComplete)
            assertTrue(drained.hasNaturalUse)
            val beforeFinish = listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs)
            assertTrue(f.finish(drained).isEmpty())
            assertEquals(beforeFinish,
                listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs))
            val saved = f.reopen().get(f.saved.document.name)
            val repaired = PhoneSkillScript.parse(checkNotNull(saved.script))
            assertEquals(2, repaired.revision)
            assertEquals(f.script.steps.take(1), repaired.steps.take(1))
            assertEquals(listOf("tap", "tap", "tap", "read"), repaired.bind(emptyMap()).steps.map { it.action.name })
            assertEquals(3, f.device.actions)
            assertEquals(3, f.calls.size) // Native plans, not provider/model requests.
            assertEquals(f.saved.status.record("miss").record("ok"), saved.status)
            assertFalse(saved.status.needsRelearn)
            assertEquals(1, saved.history.size)
            assertTrue(f.reopen().list().drafts.isEmpty())
        }
    }

    @Test fun recoveryNeedsOneScriptCompleteCoverageAndSuccessfulTaskCompletion() {
        for (boundary in listOf("coverage", "second-script", "task-failed", "learning-disabled", "draft-disabled")) RepairFixture().use { f ->
            assertEquals(PlanOutcome.NOT_FOUND, f.invoke(mapOf("skill" to f.saved.document.name)).outcome)
            if (boundary == "coverage") f.fixture.recordPlan = { owner, plan, result, _, end ->
                f.runs.recordPlan(owner, plan, result, null, end)
            }
            if (boundary == "second-script")
                assertEquals(PlanOutcome.NOT_FOUND, f.invoke(mapOf("skill" to f.saved.document.name)).outcome)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.recovery)).outcome)
            val drained = f.drain(if (boundary == "task-failed") "failed" else "completed")
            if (boundary != "task-failed") assertTrue(drained.trace.canLearn)
            if (boundary == "coverage") assertFalse(drained.planCoverageComplete)
            f.finish(drained, learning = boundary != "learning-disabled", draft = boundary != "draft-disabled")
            val saved = f.reopen().get(f.saved.document.name)
            assertEquals(Json.write(f.script.toMap()), Json.write(saved.script))
            assertTrue(saved.history.isEmpty())
            assertTrue(f.reopen().list().drafts.isEmpty())
            assertEquals(3, f.device.actions)
        }
    }

    @Test fun aCompletedTapOnAnotherControlDoesNotRepairTheMissingTarget() {
        for (mismatch in listOf(TargetMatch.LABEL, TargetMatch.REGION, TargetMatch.VIEW_ID)) {
            RepairFixture(targetMatch = mismatch).use { f ->
                val failed = f.invoke(mapOf("skill" to f.saved.document.name))
                assertEquals(PlanOutcome.NOT_FOUND, failed.outcome)
                assertNull(failed.steps.last().resolved)
                assertEquals(1, f.device.actions)
                val recovered = f.invoke(mapOf("steps" to f.recovery))
                assertEquals(PlanOutcome.DONE, recovered.outcome)
                val original = f.script.bind(emptyMap()).steps.last()
                val wanted = (original.action as PlanAction.Tap).on as PlanSelector.Literal
                val actual = recovered.steps.last().resolved as PlanSelector.Literal
                assertEquals(wanted.role, actual.role)
                assertEquals(original.expect, recovered.steps.last().satisfiedExpect)
                when (mismatch) {
                    TargetMatch.LABEL -> {
                        assertNotEquals(wanted.text, actual.text)
                        assertEquals(wanted.viewId, actual.viewId)
                        assertEquals(wanted.within, actual.within)
                    }
                    TargetMatch.REGION -> {
                        assertEquals(wanted.text, actual.text)
                        assertEquals(wanted.viewId, actual.viewId)
                        assertNotEquals(wanted.within, actual.within)
                    }
                    TargetMatch.VIEW_ID -> {
                        assertEquals(wanted.text, actual.text)
                        assertEquals(wanted.within, actual.within)
                        assertNotEquals(wanted.viewId, actual.viewId)
                    }
                    else -> error("Not a target mismatch")
                }
                val drained = f.drain()
                assertTrue(drained.trace.canLearn)
                assertTrue(drained.planCoverageComplete)
                assertTrue(drained.hasNaturalUse)
                assertEquals(3, f.device.actions)
                val beforeFinish = listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs)
                assertTrue(f.finish(drained).isEmpty())
                assertEquals(beforeFinish,
                    listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs))
                val saved = f.reopen().get(f.saved.document.name)
                assertEquals(Json.write(f.script.toMap()), Json.write(saved.script))
                assertEquals(1, PhoneSkillScript.parse(checkNotNull(saved.script)).revision)
                assertEquals(f.saved.status.record("miss").record("ok").copy(needsRelearn = true), saved.status)
                assertTrue(saved.status.needsRelearn)
                assertTrue(saved.history.isEmpty())
                assertTrue(f.reopen().list().drafts.isEmpty())
                assertEquals(2, f.calls.size)
            }
        }
    }

    @Test fun theOriginalUnanchoredRecoveryDoesNotEstablishTheMissingTargetsIntent() {
        RepairFixture(targetMatch = TargetMatch.UNANCHORED).use { f ->
            val original = (f.script.bind(emptyMap()).steps.last().action as PlanAction.Tap).on
            assertEquals(PlanSelector.Literal(viewId = f.id("Missing")), original)
            assertEquals(listOf(f.tap("First"), f.tap("Second",
                mapOf("exists" to mapOf("view_id" to f.id("Complete"))))), f.recovery)
            val failed = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, failed.outcome)
            assertNull(failed.steps.last().resolved)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.recovery)).outcome)
            val drained = f.drain()
            assertTrue(drained.trace.canLearn)
            assertTrue(drained.planCoverageComplete)
            assertTrue(drained.hasNaturalUse)
            val beforeFinish = listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs)
            assertTrue(f.finish(drained).isEmpty())
            assertEquals(beforeFinish,
                listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs))
            val saved = f.reopen().get(f.saved.document.name)
            assertEquals(Json.write(f.script.toMap()), Json.write(saved.script))
            assertEquals(f.saved.status.record("miss").record("ok").copy(needsRelearn = true), saved.status)
            assertTrue(saved.status.needsRelearn)
            assertTrue(saved.history.isEmpty())
            assertTrue(f.reopen().list().drafts.isEmpty())
            assertEquals(3, f.device.actions)
        }
    }

    @Test fun aDispatchedStaleTapIsNotMistakenForAMissingUnsentTap() {
        RepairFixture(false).use { f ->
            f.device.afterUser(f.frame("Missing"))
            var dispatches = 0
            f.fixture.mainDriver = object : PhoneDriver by f.device {
                override fun perform(action: PhoneAction, allowed: () -> Boolean,
                    coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                    actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult {
                    dispatches++
                    return if (dispatches == 1) ActionResult(false, "Target became stale", staleSnapshot = true)
                    else f.device.perform(action, allowed, coordinateAdmission, actionSourcesAllowed)
                }
            }
            val stale = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, stale.outcome)
            assertNotNull(stale.steps.single().resolved)
            assertEquals(1, dispatches)
            f.device.afterUser(f.initial)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.recovery)).outcome)
            val drained = f.drain()
            assertEquals(PhoneTaskTrace.Receipt.STALE_REJECTED, drained.trace.steps.first().receipt)
            f.finish(drained)
            assertEquals(1, PhoneSkillScript.parse(checkNotNull(f.reopen().get(f.saved.document.name).script)).revision)
            assertEquals(4, dispatches)
        }
    }

    @Test fun aForeignBodyOrScriptEditSurvivesSuccessfulRecovery() {
        for (file in listOf("SKILL.md", "script.json")) RepairFixture().use { f ->
            f.invoke(mapOf("skill" to f.saved.document.name))
            f.worker.drained()
            f.invoke(mapOf("steps" to f.recovery))
            val drained = f.drain()
            f.guest(file).writeText("Edited outside the running task")
            f.finish(drained)
            assertEquals("Edited outside the running task", f.guest(file).readText())
            val saved = f.reopen().get(f.saved.document.name)
            assertEquals(Json.write(f.script.toMap()), Json.write(saved.script))
            assertTrue(saved.history.isEmpty())
        }
    }

    @Test fun uncertainOriginalAccountingCannotAuthorizeARepairEvenAfterItsMirrorIsFixed() {
        RepairFixture().use { f ->
            val mirror = f.guest(".state.json")
            assertTrue(mirror.delete())
            assertTrue(mirror.mkdir())
            File(mirror, "foreign").writeText("keep")
            assertEquals(PlanOutcome.NOT_FOUND, f.invoke(mapOf("skill" to f.saved.document.name)).outcome)
            f.worker.drained()
            // Native status publication precedes the derived mirror failure in Store.commit.
            assertEquals(listOf("miss"), f.reopen().get(f.saved.document.name).status.recent)
            assertTrue(f.worker.failures.isEmpty()) // Ready reports accounting uncertainty, not a retry.
            assertTrue(File(mirror, "foreign").delete())
            assertTrue(mirror.delete())
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.recovery)).outcome)
            f.finish(f.drain())
            val saved = f.reopen().get(f.saved.document.name)
            assertEquals(listOf("miss", "ok"), saved.status.recent)
            assertEquals(Json.write(f.script.toMap()), Json.write(saved.script))
            assertTrue(saved.history.isEmpty())
        }
    }

    @Test fun retiringTheRunEpochRejectsItsAlreadyDrainedRepair() {
        RepairFixture().use { f ->
            f.invoke(mapOf("skill" to f.saved.document.name))
            f.invoke(mapOf("steps" to f.recovery))
            val drained = f.drain()
            f.runs.retire()
            try { f.finish(drained); fail("The retired origin must not write") }
            catch (failure: ExecutionException) {
                assertEquals("changed", (failure.cause as PhoneSkillProblem).code)
            }
            assertEquals(Json.write(f.script.toMap()), Json.write(f.reopen().get(f.saved.document.name).script))
            assertTrue(f.reopen().get(f.saved.document.name).history.isEmpty())
        }
    }

    @Test fun aDeclinedRepairStillOffersAnUnscriptedDraftWithoutScoringAgain() {
        RepairFixture(registerRead = false, coordinateNavigation = true).use { f ->
            val missed = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, missed.outcome)
            assertNull(missed.steps.last().resolved)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.recovery)).outcome)
            val drained = f.drain()
            f.worker.drained()
            assertNull(drained.followed)
            assertFalse(drained.replayOnly)
            val repair = checkNotNull(drained.repair)
            assertTrue(repair.use.accountingConfirmed)
            assertEquals(listOf(PhoneTaskTrace.Action.TAP, PhoneTaskTrace.Action.TAP_XY, PhoneTaskTrace.Action.TAP),
                drained.trace.steps.map { it.action })
            assertEquals(1, f.coordinateDispatches.count { it is PhoneAction.TapXY })
            assertEquals(listOf(false), f.coordinateAdmissions) // This fixture has no TaskDriver wrapper.
            assertEquals(1, f.coordinateClaims)
            assertEquals(listOf(setOf(DeviceFrame.PACKAGE)), f.coordinateSourceChecks)
            val writes = f.fixture.core.log.toMaps(20).filter { it["tool"] == PhoneToolCatalog.TAP }.asReversed()
            assertEquals(3, writes.size)
            assertEquals("confirmed", writes[1]["decision"])
            assertTrue(drained.trace.canLearn)
            assertFalse(drained.trace.canDraft)
            assertNull(PhoneSkillScriptCompiler.compileRepair(drained.trace, repair.original, repair.plans, emptyList()))

            val original = f.reopen().get(f.saved.document.name)
            assertEquals(Json.write(f.script.toMap()), Json.write(original.script))
            assertEquals(1, PhoneSkillScript.parse(checkNotNull(original.script)).revision)
            assertTrue(original.history.isEmpty())
            assertEquals(1L, original.status.uses)
            assertEquals(listOf("miss"), original.status.recent)
            assertTrue(original.status.needsRelearn)
            val deviceBefore = listOf(f.device.actions.toLong(), f.device.screenReads.toLong(),
                f.device.captureNodes, f.clock.waitMs, f.clock.now)
            val reply = f.finish(drained)
            assertTrue(reply["ticket"] is String)
            assertTrue(reply["prompt"] is String)
            assertTrue(f.reopen().list().drafts.isEmpty())

            val proposed = f.saved.document.copy(name = "phone-recovery-proposal")
            val response = proposed.render("trial", "learned", null)
                .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
            f.offer(reply["ticket"] as String, response)
            val draft = f.reopen().list().drafts.single()
            assertEquals(proposed, draft.document)
            assertEquals("new", draft.kind)
            assertEquals(drained.from, draft.from)
            assertNull(draft.script)
            assertEquals(original, f.reopen().get(f.saved.document.name))
            assertEquals(deviceBefore, listOf(f.device.actions.toLong(), f.device.screenReads.toLong(),
                f.device.captureNodes, f.clock.waitMs, f.clock.now))
            assertEquals(2, f.calls.size)
            assertTrue(f.worker.failures.toString(), f.worker.failures.isEmpty())
        }
    }

    @Test fun aRecoveryWithoutRegisteredSkillReadStillRepairsWhenItCompiles() {
        RepairFixture(registerRead = false).use { f ->
            assertEquals(PlanOutcome.NOT_FOUND, f.invoke(mapOf("skill" to f.saved.document.name)).outcome)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.recovery)).outcome)
            val drained = f.drain()
            f.worker.drained()
            assertNull(drained.followed)
            assertFalse(drained.replayOnly)
            val repair = checkNotNull(drained.repair)
            assertTrue(repair.use.accountingConfirmed)
            assertTrue(drained.trace.canDraft)
            assertNotNull(PhoneSkillScriptCompiler.compileRepair(drained.trace, repair.original, repair.plans, emptyList()))
            val deviceBefore = listOf(f.device.actions.toLong(), f.device.screenReads.toLong(),
                f.device.captureNodes, f.clock.waitMs, f.clock.now)
            assertTrue(f.finish(drained).isEmpty())
            val repaired = f.reopen().get(f.saved.document.name)
            assertEquals(2, PhoneSkillScript.parse(checkNotNull(repaired.script)).revision)
            assertEquals(1, repaired.history.size)
            assertEquals(f.saved.status.record("miss"), repaired.status)
            assertFalse(repaired.status.needsRelearn)
            assertTrue(f.reopen().list().drafts.isEmpty())
            assertEquals(deviceBefore, listOf(f.device.actions.toLong(), f.device.screenReads.toLong(),
                f.device.captureNodes, f.clock.waitMs, f.clock.now))
            assertEquals(2, f.calls.size)
            assertTrue(f.worker.failures.toString(), f.worker.failures.isEmpty())
        }
    }

    private enum class TargetMatch { SAME, LABEL, REGION, VIEW_ID, UNANCHORED }

    /** The device describes both executions. All results, tracing and scoring still come from Core. */
    private class RepairFixture(prefix: Boolean = true, prefixCount: Int = if (prefix) 1 else 0,
                                private val targetMatch: TargetMatch = TargetMatch.SAME,
                                registerRead: Boolean = true, coordinateNavigation: Boolean = false) : AutoCloseable {
        private val folder = TemporaryFolder().apply { create() }
        val root = folder.newFolder("rootfs").also { File(it, "root/.dsh").mkdirs() }
        private val native = folder.newFolder("native")
        fun reopen() = PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
        val store = reopen()
        fun id(label: String) = "${DeviceFrame.PACKAGE}:id/${label.lowercase()}"
        fun guest(file: String) = File(root, "root/.dsh/skills/${saved.document.name}/$file")
        private val terminalLabel = if (prefix) "Second" else "Third"
        private val region = PlanSelector.Literal(viewId = id("main_actions"), role = "list")
        private val originalTarget = PlanSelector.Literal(text = "Continue", viewId = id("Missing"),
            role = "button", within = region)
        private fun selector(label: String): PlanSelector.Literal = when {
            targetMatch == TargetMatch.UNANCHORED -> PlanSelector.Literal(viewId = id(label))
            label == "Missing" -> originalTarget
            label == terminalLabel -> when (targetMatch) {
                TargetMatch.LABEL -> originalTarget.copy(text = "Help")
                TargetMatch.REGION -> originalTarget.copy(within = region.copy(viewId = id("secondary_actions")))
                TargetMatch.VIEW_ID -> originalTarget.copy(viewId = id("other_continue"))
                else -> originalTarget
            }
            else -> PlanSelector.Literal(viewId = id(label))
        }
        fun frame(label: String): DeviceFrame {
            val selected = selector(label)
            val secondary = (selected.within as? PlanSelector.Literal)?.viewId == id("secondary_actions")
            val button = UiNode(ref = 1, className = "android.widget.Button", text = selected.text ?: label,
                viewId = selected.viewId, bounds = if (secondary) Box(0, 520, 300, 580) else Box(0, 20, 300, 80),
                clickable = true)
            val navigation = listOf("Navigation", "Overview", "Options", "Help").mapIndexed { index, text ->
                UiNode(ref = index + 2, className = "android.widget.TextView", text = text,
                    bounds = Box(0, 100 + index * 50, 300, 140 + index * 50))
            }
            val children = if (targetMatch == TargetMatch.UNANCHORED) listOf(button) + navigation else {
                val primary = UiNode(ref = 100, className = "android.widget.ListView", viewId = id("main_actions"),
                    bounds = Box(0, 0, 400, 400), scrollable = true,
                    children = (if (secondary) emptyList() else listOf(button)) + navigation)
                if (!secondary) listOf(primary) else listOf(primary,
                    UiNode(ref = 200, className = "android.widget.ListView", viewId = id("secondary_actions"),
                        bounds = Box(0, 500, 400, 800), scrollable = true, children = listOf(button)))
            }
            return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE,
                null, DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = children))))
        }
        fun tap(label: String, expect: Map<String, Any?> = mapOf("app" to DeviceFrame.PACKAGE)) =
            mapOf("do" to "tap", "on" to selector(label).toJson(), "expect" to expect)
        private val prefixLabels = List(prefixCount) { if (it == 0) "Start" else "Start${it + 1}" }
        val recovery = (if (prefix) listOf("First", "Second") else listOf("First", "Second", "Third")).mapIndexed { i, label ->
            tap(label, if (i == (if (prefix) 1 else 2)) mapOf("exists" to mapOf("view_id" to id("Complete")))
                else mapOf("app" to DeviceFrame.PACKAGE))
        }
        val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1,
            "parameters" to emptyList<Any>(), "apps" to listOf(mapOf("package" to DeviceFrame.PACKAGE)),
            "steps" to prefixLabels.map { tap(it) } + tap("Missing", if (targetMatch == TargetMatch.UNANCHORED)
                mapOf("app" to DeviceFrame.PACKAGE) else mapOf("exists" to mapOf("view_id" to id("Complete"))))))
        val saved = store.accept(store.putDraft(PhoneSkillDocument("phone-navigation", "Navigation", "Open the destination",
            "When navigating", listOf(DeviceFrame.PACKAGE),
            PhoneSkillDocument.englishHeadings.mapValues { "Open the destination and check its page." }, true),
            PhoneSkillOrigin("chat", 1), script = script.toMap()).id)
        val clock = BenchmarkClock()
        val initial = frame(prefixLabels.firstOrNull() ?: "First")
        private val route = prefixLabels + if (prefix) listOf("First", "Second", "Complete")
            else listOf("First", "Second", "Third", "Complete")
        private val transitions = route.zipWithNext().map { (from, to) ->
            DeviceTransition(PhoneToolCatalog.TAP, selector(from).viewId, frame(to), readyMs = 0, eventsMs = listOf(0))
        }
        val device = ScriptedPhoneDriver(clock, initial, transitions + transitions, BenchmarkWaitPolicy.RUNTIME)
        val coordinateDispatches = mutableListOf<PhoneAction>()
        val coordinateAdmissions = mutableListOf<Boolean>()
        var coordinateClaims = 0
            private set
        val coordinateSourceChecks = mutableListOf<Set<String>>()
        // Device contract only: Core must convert this target and apply its ordinary coordinate
        // confirmation. The same simulated device supplies the resulting page and wait receipt.
        private val coordinateDevice = object : PhoneDriver by device {
            override fun target(screenId: String, elementId: Int): TargetInfo? {
                val target = device.target(screenId, elementId) ?: return null
                if (target.viewId != id("First")) return target
                val element = device.runtimeFrame(screenId)?.formatted?.element(elementId) ?: return null
                val bounds = element.bounds
                return target.copy(role = "文字区域",
                    coordinate = (bounds.left + bounds.right) / 2 to (bounds.top + bounds.bottom) / 2)
            }

            override fun perform(action: PhoneAction, allowed: () -> Boolean,
                                 coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                                 actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult {
                coordinateDispatches += action
                val deviceAction = if (action is PhoneAction.TapXY) {
                    check(action.gesture == PhoneAction.CoordinateGesture.TAP)
                    val captured = checkNotNull(device.runtimeFrame(action.screenId))
                    val element = captured.formatted.elements.single { it.viewId == id("First") }
                    val bounds = element.bounds
                    check(action.x == (bounds.left + bounds.right) / 2 && action.y == (bounds.top + bounds.bottom) / 2)
                    val sources = captured.snapshot.readPackages + listOfNotNull(captured.snapshot.packageName)
                    coordinateSourceChecks += sources
                    if (!actionSourcesAllowed(sources)) return ActionResult(false, "Fixture source not admitted")
                    val admission = coordinateAdmission ?: { claim: () -> Boolean -> allowed() && claim() }
                    coordinateAdmissions += coordinateAdmission != null
                    val admitted = admission {
                        coordinateClaims++
                        allowed()
                    }
                    if (!admitted) return ActionResult(false, "Fixture coordinate not admitted")
                    PhoneAction.Tap(action.screenId, element.id)
                } else action
                // The claim above is memory-only; device IO follows it and cannot claim twice.
                return device.perform(deviceAction, allowed, null, actionSourcesAllowed)
            }
        }
        val fixture = Fixture(SerialWorker("skill-terminal-repair", { clock.now }, { it.await(); true }), { clock.now })
        val runs = PhoneSkillRuns(fixture.core.skillTrace)
        val key = PhoneSkillRuns.Key("chat", "terminal-repair")
        val owner = (fixture.tasks.begin() as PhoneTasks.Begin.Go).owner
        val epoch = runs.start(owner, key.session, key.run)!!
        val worker = PhoneSkillPlanResolverTest.Worker(store)
        val calls = mutableListOf<PhonePlanResult>()
        val ranges = mutableListOf<Pair<Int?, Int?>>()
        init {
            fixture.mainDriver = if (coordinateNavigation) coordinateDevice else device
            if (registerRead) runs.readSaved(key, listOf(saved), epoch)
            fixture.resolveSkill = { name, params, actualOwner, accept ->
                PhoneSkillPlanResolver.resolve(name, params, actualOwner, runs, worker, accept)
            }
            fixture.recordPlan = { actualOwner, plan, result, start, end ->
                calls += result
                ranges += start to end
                runs.recordPlan(actualOwner, plan, result, start, end)
            }
        }
        fun invoke(args: Map<String, Any?>, actualOwner: PhoneTasks.Owner = owner): PhonePlanResult =
            checkNotNull(fixture.core.call(PhoneToolCatalog.RUN, args, actualOwner).nativePlanResult)
        fun drain(completion: String = "completed"): PhoneSkillRuns.Drained {
            check(runs.complete(owner, epoch, completion))
            fixture.tasks.finish(owner.taskId)
            return checkNotNull(runs.awaitFinish(key, epoch))
        }
        fun finish(drained: PhoneSkillRuns.Drained, learning: Boolean = true, draft: Boolean = true): Map<String, Any?> {
            val reply = CompletableFuture<Map<String, Any?>>()
            worker.complete { current ->
                try {
                    check(current)
                    reply.complete(PhoneSkillService(runs, { learning }, {}, { true }, { "Draft a procedure" }, {}).engine(
                        mapOf("op" to "finish", "draft" to draft, "observationComplete" to true), store, epoch, drained))
                } catch (failure: Throwable) { reply.completeExceptionally(failure) }
            }
            return reply.get(5, TimeUnit.SECONDS)
        }
        fun offer(ticket: String, response: String) {
            val reply = CompletableFuture<Unit>()
            worker.complete { current ->
                try {
                    check(current)
                    PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {}).engine(
                        mapOf("op" to "offer", "ticket" to ticket, "response" to response), store, epoch, null)
                    reply.complete(Unit)
                } catch (failure: Throwable) { reply.completeExceptionally(failure) }
            }
            reply.get(5, TimeUnit.SECONDS)
        }
        override fun close() { worker.close(); fixture.close(); folder.delete() }
    }

    private companion object { const val NAME = "phone-task-0123456789abcdef0123456789abcdef" }
}
