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
    @Test fun scriptedKeyKeepsItsFreshChangedBaselineForLearning() {
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "keyboard-obscures" }
        PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME).use { fixture ->
            val output = fixture.core.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(
                mapOf("do" to "read"),
                mapOf("do" to "type", "on" to mapOf("text" to "Message", "role" to "input"), "text" to "hello"),
                mapOf("do" to "key", "key" to "back", "expect" to mapOf("changed" to true)),
                mapOf("do" to "tap", "on" to mapOf("text" to "Done")),
            )))
            val result = checkNotNull(output.nativePlanResult)
            assertEquals(output.text, PlanOutcome.DONE, result.outcome)
            assertEquals(PlanCondition.Changed, result.steps[2].satisfiedExpect)
            assertTrue(result.steps[2].observedPostconditions.toString(),
                PlanCondition.Changed in result.steps[2].observedPostconditions)
            assertTrue(output.text, "Completed" in output.text)
            assertEquals(3, fixture.finish(1, output.text.length.toLong()).dispatches)
        }
    }

    private class Fixture(worker: SerialWorker = SerialWorker("skill-core-test"),
                          private val clock: () -> Long = SerialWorker::now) : AutoCloseable {
        val tasks = PhoneTasks()
        var approve = true
        var confirmations = 0
        var onConfirm: () -> Unit = {}
        var field = TargetInfo("b1", 1, "按钮", "搜索", "example.app", "PRIVATE_APP", false, false, false)
        var result = ActionResult(true, "PRIVATE_RESULT", ScreenSnapshot("b2", "PRIVATE_SCREEN", "PRIVATE_APP", "example.app"))
        var perform: () -> Unit = {}
        var failRead = false
        var onCollect: (() -> CollectResult)? = null
        var writes = 0
        var opens = 0
        var mainDriver: PhoneDriver? = null
        var resolveSkill: ((String, Map<String, Any?>, PhoneTasks.Owner, (PhonePlan) -> Unit) -> Either<String, PhonePlan>)? = null
        var recordPlan: (PhoneTasks.Owner, PhonePlan, PhonePlanResult, Int?, Int?) -> Unit = { _, _, _, _, _ -> }
        var repairTarget: (PhoneTasks.Owner) -> PlanAction.Tap? = { null }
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
                onCollect?.invoke() ?: CollectResult(listOf("PRIVATE_CONTENT"), 1, "PRIVATE_REASON", result.screen)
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
                override fun confirm(request: ConfirmRequest): Decision {
                    confirmations++
                    onConfirm()
                    return if (approve) Decision.ALLOW_ONCE else Decision.DENY
                }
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
            override fun skillRepairTarget(owner: PhoneTasks.Owner) = repairTarget(owner)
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
            f.core.skillTrace.complete(f.tasks.activeOwner()!!, true)
            assertTrue(f.snapshot().confirmationUnresolved)
            assertNull(f.snapshot().textDraftSkip)
            assertFalse(f.snapshot().canLearn)
        }
    }

    @Test fun nativeHandoffContinuesAfterAFailedLastActionWithoutRecordingManualSteps() {
        Fixture().use { f ->
            assertFalse(f.tap().isError)
            f.result = f.result.copy(ok = false)
            assertTrue(f.tap().isError)
            assertFalse(f.core.call(PhoneToolCatalog.HANDOFF, mapOf("reason" to "PRIVATE_HANDOFF_REASON")).isError)
            f.core.skillTrace.complete(f.tasks.activeOwner()!!, true)
            val snapshot = f.snapshot()
            assertEquals(PhoneTaskTrace.Handoff(2, continued = true), snapshot.handoff)
            assertEquals(PhoneTaskTrace.Receipt.RETURNED_ERROR, snapshot.steps.last().receipt)
            assertNull(snapshot.gap)
            assertNull(snapshot.textDraftSkip)
            assertFalse(snapshot.canDraft)
            val prompt = PhoneSkillDrafter.prepare("Instructions", true, snapshot, emptyList())!!.prompt
            assertFalse(prompt.contains("PRIVATE_"))
            assertTrue(prompt.contains("\"handoff_after_observed_actions\":2"))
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

    @Test fun listPagingAllowsLaterTextEvidenceWithoutCreatingAReplayableRoute() {
        Fixture().use { f ->
            f.core.call(PhoneToolCatalog.COLLECT, mapOf("screen" to "b1", "list" to 1))
            assertEquals(PhoneTaskTrace.Gap.LIST_COLLECTION, f.snapshot().gap)
            f.tap()
            f.core.skillTrace.complete(f.tasks.activeOwner()!!, true)
            val snapshot = f.snapshot()
            assertEquals(1, snapshot.steps.size)
            assertNull(snapshot.textDraftSkip)
            assertFalse(snapshot.canDraft)
            assertFalse(snapshot.canLearn)
            assertFalse(snapshot.toString().contains("PRIVATE_CONTENT"))
        }
    }

    @Test fun refusedOrUncertainPagingStillBlocksTextDrafts() {
        for (result in listOf(
            { CollectResult(emptyList(), 0, "denied", null, rejection = CollectRejection.READ_REFUSED) },
            { CollectResult(emptyList(), 0, "timeout", null, deadlineReached = true) },
            { throw IllegalStateException("unconfirmed paging") },
        )) Fixture().use { f ->
            f.tap()
            f.onCollect = result
            assertTrue(f.core.call(PhoneToolCatalog.COLLECT, mapOf("screen" to "b1", "list" to 1)).isError)
            f.core.skillTrace.complete(f.tasks.activeOwner()!!, true)
            assertNotNull(f.snapshot().textDraftSkip)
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
                    // One type is below the executable-route learning threshold.
                    assertFalse(drained.trace.canLearn)
                    val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {})
                    assertNull(service.engine(mapOf("op" to "finish", "draft" to true,
                        "observationComplete" to true), source, epoch, drained)["ticket"])
                    val afterFinish = store()
                    assertEquals(1L, afterFinish.get(saved.document.name).status.uses)
                    assertEquals(listOf("ok"), afterFinish.get(saved.document.name).status.recent)
                    assertTrue(afterFinish.list().drafts.isEmpty())
                }
            }
        } finally { folder.delete() }
    }

    @Test fun aNaturallyGeneratedDraftReplaysANewInputAndScoresOnlyOnce() {
        naturallyGeneratedDraft(false)
    }

    @Test fun aNaturallyGeneratedDraftDoesNotAcceptAnErrorLabelAtTheLearnedResultId() {
        naturallyGeneratedDraft(false, failedResult = true)
    }

    @Test fun anInputNameWithAClippedEchoDoesNotRemainInTheSavedParameter() {
        naturallyGeneratedDraft(true)
    }

    @Test fun anUnrelatedClippedInputNameRemainsUsefulInTheSavedParameter() {
        naturallyGeneratedDraft(false, "Search the catalog for products available in the selected collection")
    }

    private fun naturallyGeneratedDraft(clippedInputName: Boolean, publicInputName: String = "Query",
        failedResult: Boolean = false) {
        val folder = TemporaryFolder()
        folder.create()
        try {
            val root = folder.newFolder("rootfs")
            File(root, "root/.dsh").mkdirs()
            val native = folder.newFolder("native")
            fun store() = PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
            val source = store()
            assertTrue(source.list().skills.isEmpty())
            assertTrue(source.list().drafts.isEmpty())
            val queryId = "${DeviceFrame.PACKAGE}:id/query"
            val searchId = "${DeviceFrame.PACKAGE}:id/search"
            val resultId = "${DeviceFrame.PACKAGE}:id/result"
            val detailId = "${DeviceFrame.PACKAGE}:id/" + if (failedResult) "status" else "detail"
            val trainingLabel = if (failedResult) "Saved" else "12 results"
            val replayLabel = if (failedResult) "Save failed" else "3 results"
            val oldInput = if (clippedInputName) "abcdefghijklmnopqrstuvwxyz".repeat(3) else "first-private-query-37"
            val newInput = "second-private-query-37"
            val inputName = if (clippedInputName) "Query: $oldInput" else publicInputName
            val displayedInputName = ScreenFormat.clip(inputName, ScreenFormat.LABEL_CAP)
            val query = mapOf("view_id" to queryId)
            val resultSelector = mapOf("view_id" to resultId)
            val detailSelector = mapOf("view_id" to detailId)
            fun frame(input: String, page: Int): DeviceFrame {
                val controls = when (page) {
                    0 -> listOf(
                        UiNode(ref = 1, className = "android.widget.EditText", text = input, desc = inputName,
                            viewId = queryId, bounds = Box(0, 20, 300, 80), editable = true, clickable = true),
                        UiNode(ref = 2, className = "android.widget.Button", text = "Search", viewId = searchId,
                            bounds = Box(0, 100, 300, 150), clickable = true))
                    1 -> listOf(UiNode(ref = 3, className = "android.widget.Button", text = "Open result",
                        viewId = resultId, bounds = Box(0, 200, 300, 250), clickable = true))
                    else -> listOf(UiNode(ref = 4, className = "android.widget.TextView",
                        text = if (input == oldInput) trainingLabel else replayLabel,
                        viewId = detailId, bounds = Box(0, 300, 300, 350)))
                }
                val labels = listOf("Catalog", "Recent searches", "Suggestions", "Help").mapIndexed { index, label ->
                    UiNode(ref = index + 10, className = "android.widget.TextView", text = label,
                        bounds = Box(0, 400 + index * 50, 300, 440 + index * 50))
                }
                return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
                    DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = controls + labels))))
            }
            val clock = BenchmarkClock()
            fun device(input: String) = ScriptedPhoneDriver(clock, frame("", 0), listOf(
                DeviceTransition(PhoneToolCatalog.TYPE, queryId, frame(input, 0), typed = input),
                DeviceTransition(PhoneToolCatalog.TAP, searchId, frame(input, 1)),
                DeviceTransition(PhoneToolCatalog.TAP, resultId, frame(input, 2))), BenchmarkWaitPolicy.RUNTIME)
            fun measurements(device: ScriptedPhoneDriver) = listOf(device.actions.toLong(),
                device.screenReads.toLong(), device.captureNodes, clock.waitMs, clock.now)
            val steps = listOf(
                mapOf("do" to "type", "on" to query, "text" to oldInput,
                    "expect" to mapOf("text_equals" to mapOf("on" to query, "text" to oldInput))),
                mapOf("do" to "tap", "on" to mapOf("view_id" to searchId),
                    "expect" to mapOf("exists" to resultSelector)),
                mapOf("do" to "tap", "on" to resultSelector) +
                    if (failedResult) emptyMap() else mapOf("expect" to mapOf("exists" to detailSelector)))
            val expectedActions = listOf(PhoneTaskTrace.Action.TYPE, PhoneTaskTrace.Action.TAP, PhoneTaskTrace.Action.TAP)
            val detailExpected = PlanCondition.Exists(PlanSelector.Literal(viewId = detailId))
            Fixture(SerialWorker("skill-generated-replay", { clock.now }, { it.await(); true }), { clock.now }).use { f ->
                val runs = PhoneSkillRuns(f.core.skillTrace)
                val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {})
                val trainingDevice = device(oldInput)
                f.mainDriver = trainingDevice
                val trainingKey = PhoneSkillRuns.Key("chat", "learn-query")
                val trainingOwner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                val epoch = checkNotNull(runs.start(trainingOwner, trainingKey.session, trainingKey.run))
                var nativeCalls = 0
                val ranges = mutableListOf<Pair<Int?, Int?>>()
                f.recordPlan = { owner, plan, result, start, end ->
                    nativeCalls++
                    ranges += start to end
                    runs.recordPlan(owner, plan, result, start, end)
                }
                PhoneSkillPlanResolverTest.Worker(source).use { worker ->
                    f.resolveSkill = { name, params, owner, accept ->
                        PhoneSkillPlanResolver.resolve(name, params, owner, runs, worker, accept)
                    }
                    fun onWorker(work: () -> Map<String, Any?>): Map<String, Any?> {
                        val reply = CompletableFuture<Map<String, Any?>>()
                        worker.complete { current ->
                            try { check(current); reply.complete(work()) }
                            catch (failure: Throwable) { reply.completeExceptionally(failure) }
                        }
                        return reply.get(5, TimeUnit.SECONDS)
                    }
                    val trained = f.core.call(PhoneToolCatalog.RUN, mapOf("steps" to steps), trainingOwner)
                    assertFalse(trained.text, trained.isError)
                    assertTrue(trained.text, trainingLabel in trained.text)
                    val trainingResult = checkNotNull(trained.nativePlanResult)
                    assertEquals(PlanOutcome.DONE, trainingResult.outcome)
                    assertEquals(3, trainingResult.steps.size)
                    assertTrue(trainingResult.steps.all { it.completed && !it.skipped })
                    assertEquals(PlanCondition.TextEquals(PlanSelector.Literal(viewId = queryId), oldInput),
                        trainingResult.steps.first().satisfiedExpect)
                    assertEquals(PlanSelector.Literal(viewId = queryId), trainingResult.steps.first().resolved)
                    assertEquals(displayedInputName, trainingResult.steps.first().inputLabel)
                    assertEquals(if (failedResult) null else detailExpected,
                        trainingResult.steps.last().satisfiedExpect)
                    trainingDevice.assertFinished()
                    assertEquals(3, trainingDevice.actions)
                    assertEquals(1, nativeCalls)
                    assertEquals(listOf(0 to 3), ranges)
                    assertEquals(0, worker.prepares.get())
                    assertEquals(0, worker.completions.get())

                    // Task-end is driven through the real APIs; the Android task controller is outside this fixture.
                    assertTrue(runs.complete(trainingOwner, epoch, "completed"))
                    assertTrue(f.tasks.finish(trainingOwner.taskId))
                    val training = checkNotNull(runs.awaitFinish(trainingKey, epoch))
                    assertNull(runs.awaitFinish(trainingKey, epoch))
                    assertEquals(PhoneSkillOrigin(trainingKey.session, trainingOwner.taskId), training.from)
                    assertTrue(training.trace.canLearn)
                    assertTrue(training.trace.canDraft)
                    assertNull(training.trace.gap)
                    assertEquals(expectedActions, training.trace.steps.map { it.action })
                    assertTrue(training.trace.steps.all { it.receipt == PhoneTaskTrace.Receipt.RETURNED_OK })
                    assertEquals("ok", training.outcome)
                    assertTrue(training.planCoverageComplete)
                    assertFalse(training.replayOnly)
                    assertNull(training.followed)
                    assertNull(training.plans.single().rejection)
                    assertNotNull(training.plans.single().script)
                    val trainingCost = measurements(trainingDevice)
                    println("NATURAL_QUERY failed_result=$failedResult phase=training " +
                        "actions_reads_nodes_wait_clock=$trainingCost last_wait_ms=${trainingResult.steps.last().waitMs}")
                    val offer = onWorker { service.engine(mapOf("op" to "finish", "draft" to true,
                        "observationComplete" to true), source, epoch, training) }
                    val ticket = offer["ticket"] as String
                    assertTrue((offer["prompt"] as String).isNotBlank())
                    assertFalse((offer["prompt"] as String).contains(oldInput))
                    assertTrue(source.list().skills.isEmpty())
                    assertTrue(source.list().drafts.isEmpty())
                    assertEquals(trainingCost, measurements(trainingDevice))

                    // Only the prose response is controlled. Service supplies the script from the real run.
                    val document = PhoneSkillDocument("phone-generated-query", "Search catalog", "Open a search result",
                        "When searching the catalog", listOf(DeviceFrame.PACKAGE),
                        PhoneSkillDocument.englishHeadings.mapValues { "Enter the query, search, and open the result." }, true)
                    val response = document.render("trial", "learned", null)
                        .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
                    assertTrue(onWorker { service.engine(mapOf("op" to "offer", "ticket" to ticket,
                        "response" to response), source, epoch, null) }.isEmpty())
                    assertNull(runs.take(ticket, epoch))
                    val draft = source.list().drafts.single()
                    assertTrue(source.list().skills.isEmpty())
                    val generated = PhoneSkillScript.parse(checkNotNull(draft.script))
                    val parameterName = generated.parameters.single().name
                    val parameter = mapOf("parameter" to parameterName)
                    assertEquals(3, generated.steps.size)
                    assertEquals(parameter, generated.steps.first()["text"])
                    assertEquals(mapOf("text_equals" to mapOf("on" to query, "text" to parameter)),
                        generated.steps.first()["expect"])
                    val template = Json.write(generated.toMap())
                    assertFalse(template.contains(oldInput))
                    assertFalse(draft.body.contains(oldInput))
                    assertEquals(trainingCost, measurements(trainingDevice))
                    val accepted = onWorker { service.ui("skills.accept", mapOf("draftId" to draft.id), source) }
                    assertEquals(draft.document.name, accepted["name"])
                    val saved = store().get(draft.document.name)
                    assertEquals(template, Json.write(saved.script))
                    assertEquals(0L, saved.status.uses)
                    assertTrue(store().list().drafts.isEmpty())
                    assertEquals(trainingCost, measurements(trainingDevice))
                    val savedParameter = PhoneSkillScript.parse(checkNotNull(saved.script)).parameters.single()
                    val sourceFacts = trainingResult.steps.flatMap { it.clippedSources }
                    val labelFacts = trainingResult.steps.flatMap { it.inputLabelSources }
                    println("inputLabelSource clipped=$clippedInputName native=${Json.write(displayedInputName)} " +
                        "stored=${Json.write(savedParameter.label)} training=$trainingCost nativeCalls=$nativeCalls " +
                        "globalFacts=${sourceFacts.size} labelFacts=${labelFacts.size} " +
                        "work=${labelFacts.sumOf { it.work.toLong() }} retained=${labelFacts.sumOf { it.retainedBytes.toLong() }}")
                    assertTrue(sourceFacts.isEmpty())
                    assertEquals(if (clippedInputName) "" else displayedInputName, savedParameter.label)

                    val replayDevice = device(newInput)
                    f.mainDriver = replayDevice
                    val replayKey = PhoneSkillRuns.Key("chat", "replay-query")
                    val replayOwner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                    assertNotEquals(trainingOwner, replayOwner)
                    assertNotEquals(trainingOwner.taskId, replayOwner.taskId)
                    assertEquals(epoch, checkNotNull(runs.start(replayOwner, replayKey.session, replayKey.run)))
                    val preparedBefore = worker.prepares.get()
                    val settledBefore = worker.completions.get()
                    val replayed = f.core.call(PhoneToolCatalog.RUN,
                        mapOf("skill" to saved.document.name, "params" to mapOf(parameterName to newInput)), replayOwner)
                    worker.drained()
                    val replayStatus = store().get(saved.document.name).status
                    println("NATURAL_QUERY failed_result=$failedResult phase=replay " +
                        "actions_reads_nodes_wait_clock=${measurements(replayDevice)} " +
                        "last_wait_ms=${replayed.nativePlanResult?.steps?.last()?.waitMs} " +
                        "outcome=${replayed.nativePlanResult?.outcome} uses=${replayStatus.uses} recent=${replayStatus.recent}")
                    assertTrue(replayed.text, replayLabel in replayed.text)
                    assertFalse(replayed.text, trainingLabel in replayed.text)
                    val replayResult = checkNotNull(replayed.nativePlanResult)
                    assertEquals(replayed.text, if (failedResult) PlanOutcome.EXPECT_FAILED else PlanOutcome.DONE, replayResult.outcome)
                    if (failedResult) assertTrue(replayed.text, replayed.isError) else assertFalse(replayed.text, replayed.isError)
                    assertEquals(3, replayResult.steps.size)
                    assertTrue(replayResult.steps.all { it.completed && !it.skipped })
                    assertEquals(PlanCondition.TextEquals(PlanSelector.Literal(viewId = queryId), newInput),
                        replayResult.steps.first().satisfiedExpect)
                    assertEquals(if (failedResult) null else detailExpected, replayResult.steps.last().satisfiedExpect)
                    replayDevice.assertFinished() // DeviceTransition also checks the actual Type.text, not only the post-frame.
                    assertEquals(3, replayDevice.actions)
                    assertEquals(2, nativeCalls) // Native plan calls, not provider/model round trips.
                    assertEquals(listOf(0 to 3, 0 to 3), ranges)
                    assertEquals(preparedBefore + 1, worker.prepares.get())
                    assertEquals(settledBefore + 1, worker.completions.get())
                    assertTrue(worker.failures.toString(), worker.failures.isEmpty())
                    val persisted = store().get(saved.document.name)
                    assertEquals(1L, persisted.status.uses)
                    val expectedScore = if (failedResult) "miss" else "ok"
                    assertEquals(listOf(expectedScore), persisted.status.recent)
                    assertEquals(template, Json.write(persisted.script))

                    assertTrue(runs.complete(replayOwner, epoch, "completed"))
                    assertTrue(f.tasks.finish(replayOwner.taskId))
                    val replay = checkNotNull(runs.awaitFinish(replayKey, epoch))
                    assertNull(runs.awaitFinish(replayKey, epoch))
                    assertEquals(PhoneSkillOrigin(replayKey.session, replayOwner.taskId), replay.from)
                    assertTrue(replay.trace.canLearn) // Three real actions: no-draft cannot be explained by an ineligible trace.
                    assertTrue(replay.trace.canDraft)
                    assertEquals(expectedActions, replay.trace.steps.map { it.action })
                    assertTrue(replay.trace.steps.all { it.receipt == PhoneTaskTrace.Receipt.RETURNED_OK })
                    assertTrue(replay.planCoverageComplete)
                    assertEquals(if (failedResult) PhoneSkillScriptCompiler.Reason.UNSUCCESSFUL_RUN else null,
                        replay.plans.single().rejection)
                    assertTrue(replay.replayOnly)
                    assertFalse(replay.hasNaturalUse)
                    val replayCost = measurements(replayDevice)
                    val replayFinish = onWorker { service.engine(mapOf("op" to "finish", "draft" to true,
                        "observationComplete" to true), source, epoch, replay) }
                    assertNull(replayFinish["ticket"])
                    assertEquals(replayCost, measurements(replayDevice))
                    assertEquals(trainingCost.take(3), measurements(trainingDevice).take(3))
                    val afterFinish = store()
                    val finalSaved = afterFinish.get(saved.document.name)
                    assertEquals(1L, finalSaved.status.uses)
                    assertEquals(listOf(expectedScore), finalSaved.status.recent)
                    assertEquals(template, Json.write(finalSaved.script))
                    assertEquals(saved.document, finalSaved.document)
                    assertEquals(saved.history, finalSaved.history)
                    assertTrue(afterFinish.list().drafts.isEmpty())
                    for (value in listOf(oldInput, newInput)) {
                        assertFalse(Json.write(finalSaved.script).contains(value))
                        assertFalse(finalSaved.body.contains(value))
                    }
                    assertTrue(worker.failures.toString(), worker.failures.isEmpty())
                }
            }
        } finally { folder.delete() }
    }

    @Test fun anInputNameSourceDoesNotBroadenAnotherCallsAmbiguousSelector() {
        val folder = TemporaryFolder()
        folder.create()
        try {
            val root = folder.newFolder("rootfs")
            File(root, "root/.dsh").mkdirs()
            val native = folder.newFolder("native")
            fun store() = PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
            val source = store()
            val firstId = "${DeviceFrame.PACKAGE}:id/first"
            val nextId = "${DeviceFrame.PACKAGE}:id/next"
            val sharedId = "${DeviceFrame.PACKAGE}:id/shared"
            val destinationId = "${DeviceFrame.PACKAGE}:id/destination"
            val oldValue = "abcdefghijklmnopqrstuvwxyz".repeat(3)
            val inputName = "Query: $oldValue"
            val display = ScreenFormat.clip(inputName, ScreenFormat.LABEL_CAP)
            val first = mapOf("view_id" to firstId)
            val second = mapOf("view_id" to sharedId, "text" to display)
            fun frame(page: Int, firstValue: String = "", secondValue: String = ""): DeviceFrame {
                val controls = if (page == 0) listOf(
                    UiNode(ref = 1, className = "android.widget.EditText", desc = inputName, text = firstValue,
                        viewId = firstId, editable = true, clickable = true, bounds = Box(0, 20, 300, 80)),
                    UiNode(ref = 2, className = "android.widget.Button", text = "Continue", viewId = nextId,
                        clickable = true, bounds = Box(0, 100, 300, 150)),
                ) else listOf(
                    UiNode(ref = 3, className = "android.widget.EditText", text = secondValue,
                        desc = if (secondValue.isEmpty()) inputName else "Query", viewId = sharedId,
                        editable = true, clickable = true, bounds = Box(0, 20, 300, 80)),
                    UiNode(ref = 4, className = "android.widget.EditText", desc = "Other field", viewId = sharedId,
                        editable = true, clickable = true, bounds = Box(0, 100, 300, 160)),
                    UiNode(ref = 5, className = "android.widget.TextView", text = "Destination", viewId = destinationId,
                        bounds = Box(0, 200, 300, 250)),
                )
                val labels = listOf("Catalog", "Recent searches", "Suggestions", "Help").mapIndexed { index, label ->
                    UiNode(ref = index + 10, className = "android.widget.TextView", text = label,
                        bounds = Box(0, 300 + index * 50, 300, 340 + index * 50))
                }
                return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
                    DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = controls + labels))))
            }
            val clock = BenchmarkClock()
            fun device(firstValue: String, secondValue: String) = ScriptedPhoneDriver(clock, frame(0), listOf(
                DeviceTransition(PhoneToolCatalog.TYPE, firstId, frame(0, firstValue), typed = firstValue),
                DeviceTransition(PhoneToolCatalog.TAP, nextId, frame(1)),
                DeviceTransition(PhoneToolCatalog.TYPE, sharedId, frame(1, secondValue = secondValue), typed = secondValue),
            ), BenchmarkWaitPolicy.RUNTIME)
            val actions = listOf(
                mapOf("do" to "type", "on" to first, "text" to oldValue,
                    "expect" to mapOf("text_equals" to mapOf("on" to first, "text" to oldValue))),
                mapOf("do" to "tap", "on" to mapOf("view_id" to nextId),
                    "expect" to mapOf("exists" to mapOf("view_id" to destinationId))),
                mapOf("do" to "type", "on" to second, "text" to "secondary-private-937",
                    "expect" to mapOf("text_equals" to mapOf("on" to mapOf("view_id" to sharedId, "index" to 0),
                        "text" to "secondary-private-937"))),
            )
            Fixture(SerialWorker("skill-name-cross-call", { clock.now }, { it.await(); true }), { clock.now }).use { f ->
                val runs = PhoneSkillRuns(f.core.skillTrace)
                val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {})
                val trainingDevice = device(oldValue, "secondary-private-937")
                f.mainDriver = trainingDevice
                val key = PhoneSkillRuns.Key("chat", "learn-two-fields")
                val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                val epoch = checkNotNull(runs.start(owner, key.session, key.run))
                val results = mutableListOf<PhonePlanResult>()
                val ranges = mutableListOf<Pair<Int?, Int?>>()
                f.recordPlan = { current, plan, result, start, end ->
                    results += result
                    ranges += start to end
                    runs.recordPlan(current, plan, result, start, end)
                }
                // Separate actual calls prevent the navigation step from learning a next-input postcondition.
                for (action in actions) {
                    val output = f.core.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(action)), owner)
                    assertFalse(output.text, output.isError)
                    assertEquals(PlanOutcome.DONE, checkNotNull(output.nativePlanResult).outcome)
                }
                trainingDevice.assertFinished()
                assertEquals(3, trainingDevice.actions)
                assertEquals(listOf(0 to 1, 1 to 2, 2 to 3), ranges)
                assertEquals(PlanSelector.Literal(viewId = sharedId, text = display), results.last().steps.single().resolved)
                assertTrue(results.last().steps.single().projectionConflicts.isEmpty())
                assertTrue(results.all { it.steps.all { step -> step.postconditionClippedSources.isEmpty() } })
                assertTrue(runs.complete(owner, epoch, "completed"))
                assertTrue(f.tasks.finish(owner.taskId))
                val training = checkNotNull(runs.awaitFinish(key, epoch))
                assertTrue(training.trace.canLearn)
                assertTrue(training.trace.canDraft)
                assertNull(training.trace.gap)
                assertTrue(training.planCoverageComplete)
                assertEquals(listOf(PhoneTaskTrace.Action.TYPE, PhoneTaskTrace.Action.TAP, PhoneTaskTrace.Action.TYPE),
                    training.trace.steps.map { it.action })
                assertTrue(training.trace.steps.all { it.receipt == PhoneTaskTrace.Receipt.RETURNED_OK })
                assertTrue(training.plans.map { it.rejection }.toString(),
                    training.plans.all { it.rejection == null && it.script != null })
                PhoneSkillPlanResolverTest.Worker(source).use { worker ->
                    f.resolveSkill = { name, params, current, accept ->
                        PhoneSkillPlanResolver.resolve(name, params, current, runs, worker, accept)
                    }
                    fun onWorker(work: () -> Map<String, Any?>): Map<String, Any?> {
                        val reply = CompletableFuture<Map<String, Any?>>()
                        worker.complete { current ->
                            try { check(current); reply.complete(work()) }
                            catch (failure: Throwable) { reply.completeExceptionally(failure) }
                        }
                        return reply.get(5, TimeUnit.SECONDS)
                    }
                    val offer = onWorker { service.engine(mapOf("op" to "finish", "draft" to true,
                        "observationComplete" to true), source, epoch, training) }
                    val document = PhoneSkillDocument("phone-two-fields", "Two fields", "Enter two fields",
                        "When entering two fields", listOf(DeviceFrame.PACKAGE),
                        PhoneSkillDocument.englishHeadings.mapValues { "Enter a value, continue, and enter the next value." }, true)
                    val response = document.render("trial", "learned", null)
                        .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
                    assertTrue(onWorker { service.engine(mapOf("op" to "offer", "ticket" to offer["ticket"],
                        "response" to response), source, epoch, null) }.isEmpty())
                    val draft = source.list().drafts.single()
                    assertNotNull(draft.script)
                    onWorker { service.ui("skills.accept", mapOf("draftId" to draft.id), source) }
                    val saved = store().get(draft.document.name)
                    assertEquals(Json.write(draft.script), Json.write(saved.script))
                    val script = PhoneSkillScript.parse(checkNotNull(saved.script))
                    assertEquals(2, script.parameters.size)
                    val firstName = (script.steps.first()["text"] as Map<*, *>)["parameter"] as String
                    val secondName = (script.steps.last()["text"] as Map<*, *>)["parameter"] as String
                    println("inputNameCrossCall sources=${results.map { it.steps.single().clippedSources.size }} " +
                        "labelSources=${results.map { it.steps.single().inputLabelSources.size }} " +
                        "savedTarget=${Json.write(script.steps.last()["on"])} " +
                        "training=[${trainingDevice.actions},${trainingDevice.screenReads},${trainingDevice.captureNodes},${clock.waitMs},${clock.now}]")
                    assertEquals(second, script.steps.last()["on"])
                    assertTrue(script.parameters.all { it.label.isEmpty() })
                    val replayDevice = device("new primary", "new destination")
                    f.mainDriver = replayDevice
                    val replayKey = PhoneSkillRuns.Key("chat", "replay-two-fields")
                    val replayOwner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                    assertEquals(epoch, checkNotNull(runs.start(replayOwner, replayKey.session, replayKey.run)))
                    val replayed = f.core.call(PhoneToolCatalog.RUN, mapOf("skill" to saved.document.name,
                        "params" to mapOf(firstName to "new primary", secondName to "new destination")), replayOwner)
                    worker.drained()
                    val actual = checkNotNull(replayed.nativePlanResult)
                    val accounted = store().get(saved.document.name).status
                    println("inputNameCrossCall replay=${actual.outcome} stoppedAt=${actual.stoppedAt} " +
                        "actions=${replayDevice.actions} uses=${accounted.uses} recent=${accounted.recent}")
                    assertEquals(replayed.text, PlanOutcome.DONE, actual.outcome)
                    replayDevice.assertFinished()
                    assertEquals(3, replayDevice.actions)
                    assertEquals(1L, accounted.uses)
                    assertEquals(listOf("ok"), accounted.recent)
                    assertTrue(worker.failures.toString(), worker.failures.isEmpty())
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
            assertNull(f.finish(drained)["ticket"])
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

    @Test fun aNumberedRecoveryRegionMayAddObservedLocatorFields() {
        for (role in listOf(null, "list")) RepairFixture(regionRole = role, regionLabel = "Main actions").use { f ->
            val failed = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, failed.outcome)
            val screenId = checkNotNull(Regex("^屏幕 ([sb][0-9]+)").find(checkNotNull(failed.screen))).groupValues[1]
            val screen = checkNotNull(f.device.runtimeFrame(screenId)).formatted
            val region = screen.elements.single { it.viewId == f.id("main_actions") }
            val missed = f.script.bind(emptyMap()).steps.last()
            val wanted = (missed.action as PlanAction.Tap).on as PlanSelector.Literal
            val numbered = wanted.copy(within = PlanSelector.Id(screenId, region.id))
            val steps = f.recovery.dropLast(1) + (f.recovery.last() + ("on" to numbered.toJson()))
            val recovered = f.invoke(mapOf("steps" to steps))
            assertEquals(PlanOutcome.DONE, recovered.outcome)
            val actual = checkNotNull(recovered.steps.last().resolved)
            val originalRegion = wanted.within as PlanSelector.Literal
            val observedRegion = actual.within as PlanSelector.Literal
            assertEquals(wanted.copy(within = observedRegion), actual)
            assertEquals(originalRegion.viewId, observedRegion.viewId)
            assertNull(originalRegion.text)
            assertEquals("Main actions", observedRegion.text)
            assertEquals("list", observedRegion.role)
            assertNotEquals(originalRegion, observedRegion)
            assertEquals(missed.expect, recovered.steps.last().satisfiedExpect)
            val drained = f.drain()
            assertNotNull(drained.repair)
            val cost = listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs)
            assertEquals(mapOf("draftSkipped" to "followed"), f.finish(drained))
            assertEquals(cost, listOf(f.device.actions.toLong(), f.device.screenReads.toLong(), f.clock.now, f.clock.waitMs))
            val saved = f.reopen().get(f.saved.document.name)
            assertEquals(2, PhoneSkillScript.parse(checkNotNull(saved.script)).revision)
            assertEquals(1, saved.history.size)
            assertFalse(saved.status.needsRelearn)
            assertEquals(3, f.device.actions)
            assertEquals(2, f.calls.size)

            f.device.afterUser(f.initial)
            val nextOwner = (f.fixture.tasks.begin() as PhoneTasks.Begin.Go).owner
            f.runs.start(nextOwner, "chat", "numbered-region-replay")
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("skill" to f.saved.document.name), nextOwner).outcome)
            f.worker.drained()
            f.device.assertFinished()
            assertEquals(6, f.device.actions)
            assertEquals(3, f.calls.size)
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
            assertNull(f.finish(drained)["ticket"])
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

    @Test fun aNumberedRecoveryDoesNotRepairAnAmbiguousDeclaredRegionAtDispatch() {
        RepairFixture(regionLabel = "Main actions", ambiguousRecoveryRegion = true).use { f ->
            val missed = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, missed.outcome)
            val recovered = f.invoke(mapOf("steps" to f.numberedRecovery(missed)))
            assertEquals(PlanOutcome.DONE, recovered.outcome)
            assertEquals(3, f.device.actions)
            assertEquals(3, f.fixture.confirmations)
            assertTrue(f.regionAddedAfterResolution)
            val drained = f.drain()
            assertNull(drained.repair)
            assertEquals(mapOf("draftSkipped" to "followed"), f.finish(drained))
            val saved = f.reopen().get(f.saved.document.name)
            assertEquals(1, PhoneSkillScript.parse(checkNotNull(saved.script)).revision)
            assertTrue(saved.history.isEmpty())
        }
    }

    @Test fun aNumberedRecoveryKeepsTheProvenDeclaredRegionWhenItsObservedLabelChanges() {
        RepairFixture(regionLabel = "12 results", replayRegionLabel = "13 results").use { f ->
            val missed = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, missed.outcome)
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("steps" to f.numberedRecovery(missed))).outcome)
            val drained = f.drain()
            assertNotNull(drained.repair)
            assertEquals(mapOf("draftSkipped" to "followed"), f.finish(drained))
            f.device.afterUser(f.replayInitial)
            val owner = (f.fixture.tasks.begin() as PhoneTasks.Begin.Go).owner
            f.runs.start(owner, "chat", "changed-region-label-replay")
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("skill" to f.saved.document.name), owner).outcome)
            f.worker.drained()
            f.device.assertFinished()
            assertEquals(6, f.device.actions)
            assertEquals(6, f.fixture.confirmations)
            val saved = PhoneSkillScript.parse(checkNotNull(f.reopen().get(f.saved.document.name).script))
            val originalRegion = ((f.script.bind(emptyMap()).steps.last().action as PlanAction.Tap).on as PlanSelector.Literal).within
            val savedRegion = ((saved.bind(emptyMap()).steps.last().action as PlanAction.Tap).on as PlanSelector.Literal).within
            assertEquals(originalRegion, savedRegion)
        }
    }

    @Test fun repairKeepsTheOutsideResultWhenTheListShowsADifferentPageOnReplay() {
        RepairFixture(completionRows = "Page 2" to "Page 3").use { f ->
            val miss = f.invoke(mapOf("skill" to f.saved.document.name))
            assertEquals(PlanOutcome.NOT_FOUND, miss.outcome)
            val corrected = f.invoke(mapOf("steps" to f.numberedRecovery(miss)))
            assertEquals(PlanOutcome.DONE, corrected.outcome)
            val receipt = corrected.steps.last()
            val ordinary = receipt.observedPostconditions.filterIsInstance<PlanCondition.Exists>()
            val row = ordinary.single { (it.selector as? PlanSelector.Literal)?.text == "Page 2" }
            assertNull((row.selector as PlanSelector.Literal).within)
            val savedStatus = ordinary.single { (it.selector as? PlanSelector.Literal)?.text == "Saved" }
            val drained = f.drain()
            assertEquals(mapOf("draftSkipped" to "followed"), f.finish(drained))
            val repaired = PhoneSkillScript.parse(checkNotNull(f.reopen().get(f.saved.document.name).script))
            assertEquals(PlanCondition.AllOf(listOf(PlanCondition.App(DeviceFrame.PACKAGE), savedStatus)),
                repaired.bind(emptyMap()).steps.last().expect)

            f.device.afterUser(f.replayInitial)
            val owner = (f.fixture.tasks.begin() as PhoneTasks.Begin.Go).owner
            f.runs.start(owner, "chat", "changed-page-replay")
            assertEquals(PlanOutcome.DONE, f.invoke(mapOf("skill" to f.saved.document.name), owner).outcome)
            f.worker.drained()
            f.device.assertFinished()
            assertEquals(6, f.device.actions)
            assertEquals(6, f.fixture.confirmations)
        }
    }

    @Test fun anAmbiguousOrMissingAfterRegionKeepsIndependentEvidence() {
        RepairFixture().use { f ->
            fun capture(frame: DeviceFrame): RuntimeFrame {
                f.device.afterUser(frame)
                return checkNotNull(f.device.runtimeFrame(f.device.observe(false, false).id))
            }
            val before = capture(f.initial)
            val after = capture(f.frame("Complete", duplicateRegion = true, completionRow = "Page 2"))
            val region = PlanSelector.Literal(viewId = f.id("main_actions"))
            assertTrue(PhoneSelector.resolve(region, after.formatted) is SelectorResolution.Ambiguous)
            fun retained(anchor: PlanSelector.Literal) = PhoneSkillPostconditions.observe(
                PlanAction.Tap(region), null, null, before, after, anchor).let { observed ->
                observed.facts.filterIndexed { i, _ -> i !in observed.repairRegionFacts }
            }
            val all = PhoneSkillPostconditions.observe(PlanAction.Tap(region), null, null, before, after)
            val outside = retained(region)
            assertTrue(all.any { it is PlanCondition.Exists && (it.selector as? PlanSelector.Literal)?.text == "Page 2" })
            assertTrue(outside.any { it is PlanCondition.Exists && (it.selector as? PlanSelector.Literal)?.text == "Saved" })
            assertFalse(outside.any { it is PlanCondition.Exists && (it.selector as? PlanSelector.Literal)?.text in setOf("Page 2", "Continue") })
            assertTrue(PlanCondition.Changed in outside)
            assertEquals(all, retained(region.copy(viewId = f.id("missing_region"))))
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
            assertNull(f.finish(drained)["ticket"])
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
                assertNull(f.finish(drained)["ticket"])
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
            assertNull(f.finish(drained)["ticket"])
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
            val reply = f.finish(drained)
            assertEquals(mapOf("draftSkipped" to "repair"), reply)
            assertNull(reply["ticket"])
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

    @Test fun aNewClippedPostconditionUsesItsOwnAfterCaptureBeforeRecording() {
        val input = "x".repeat(400)
        val queryId = "${DeviceFrame.PACKAGE}:id/query"
        fun frame(typed: Boolean, saved: Boolean): DeviceFrame {
            val controls = listOf(
                UiNode(ref = 1, className = "android.widget.EditText", text = if (typed) input else "", desc = "Query",
                    viewId = queryId, bounds = Box(0, 20, 300, 80), editable = true, clickable = true),
                UiNode(ref = 2, className = "android.widget.Button", text = "Search",
                    bounds = Box(0, 100, 300, 150), clickable = true),
            ) + if (saved) listOf(UiNode(ref = 3, className = "android.widget.TextView", text = "Saved: $input",
                bounds = Box(0, 200, 300, 250))) else emptyList()
            val labels = listOf("Catalog", "Recent searches", "Suggestions", "Help").mapIndexed { index, label ->
                UiNode(ref = index + 10, className = "android.widget.TextView", text = label,
                    bounds = Box(0, 400 + index * 50, 300, 440 + index * 50))
            }
            return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
                DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = controls + labels))))
        }
        val clock = BenchmarkClock()
        val device = ScriptedPhoneDriver(clock, frame(false, false), listOf(
            DeviceTransition(PhoneToolCatalog.TAP, queryId, frame(false, false), readyMs = 0, eventsMs = listOf(0)),
            DeviceTransition(PhoneToolCatalog.TYPE, queryId, frame(true, false), readyMs = 0, eventsMs = listOf(0), typed = input),
            DeviceTransition(PhoneToolCatalog.TAP, null, frame(true, true), readyMs = 0, eventsMs = listOf(0)),
        ), BenchmarkWaitPolicy.RUNTIME)
        Fixture(SerialWorker("skill-postcondition-source", { clock.now }, { it.await(); true }), { clock.now }).use { f ->
            f.mainDriver = device
            val runs = PhoneSkillRuns(f.core.skillTrace)
            val key = PhoneSkillRuns.Key("chat", "postcondition-source")
            val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
            val epoch = checkNotNull(runs.start(owner, key.session, key.run))
            val calls = mutableListOf<PhoneSkillScriptCompiler.Run>()
            f.recordPlan = { actualOwner, plan, result, start, end ->
                calls += PhoneSkillScriptCompiler.Run(plan, result)
                runs.recordPlan(actualOwner, plan, result, start, end)
            }
            val app = mapOf("app" to DeviceFrame.PACKAGE)
            val returned = f.core.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(
                mapOf("do" to "tap", "on" to mapOf("view_id" to queryId), "expect" to app),
                mapOf("do" to "type", "on" to mapOf("view_id" to queryId), "text" to input, "expect" to app),
                mapOf("do" to "tap", "on" to mapOf("text" to "Search", "role" to "button"), "expect" to app),
            )), owner)
            assertFalse(returned.text, returned.isError)
            assertEquals(PlanOutcome.DONE, returned.nativePlanResult?.outcome)
            assertEquals(3, device.actions)
            device.assertFinished()
            val actual = calls.single().result.steps.last()
            val display = "Saved: " + "x".repeat(52) + "…"
            assertEquals(listOf(PlanCondition.Exists(PlanSelector.Literal(text = display, role = "text")),
                PlanCondition.Changed), actual.observedPostconditions)
            assertTrue(actual.clippedSources.isEmpty()) // Search is ordinary; no dispatch witness can explain the after label.
            val counters = listOf(device.actions.toLong(), device.screenReads.toLong(), device.captureNodes, clock.waitMs, clock.now)
            println("POSTCONDITION_SOURCE actions_reads_nodes_wait_clock=$counters")
            assertTrue(runs.complete(owner, epoch, "completed"))
            assertTrue(f.tasks.finish(owner.taskId))
            val completed = checkNotNull(runs.awaitFinish(key, epoch))
            assertTrue(completed.trace.canLearn)
            assertTrue(completed.planCoverageComplete)
            val prepared = completed.plans.single()
            assertNull(prepared.rejection)
            val script = checkNotNull(prepared.script)
            val expected = PlanCondition.AllOf(listOf(PlanCondition.App(DeviceFrame.PACKAGE), PlanCondition.Changed))
            assertEquals(Json.write(script.toMap()), expected,
                script.bind(mapOf(script.parameters.single().name to "replacement")).steps.last().expect)
            val direct = PhoneSkillScriptCompiler.compile(completed.trace, calls)
            assertTrue(direct.toString(), direct is PhoneSkillScriptCompiler.Result.Ready)
            assertEquals(expected, (direct as PhoneSkillScriptCompiler.Result.Ready).script
                .bind(mapOf(direct.script.parameters.single().name to "replacement")).steps.last().expect)
            assertEquals(counters,
                listOf(device.actions.toLong(), device.screenReads.toLong(), device.captureNodes, clock.waitMs, clock.now))
        }
    }

    @Test fun aClippedResultEchoOnlyKeepsAnUnambiguousActionSelector() = clippedResultEcho("")

    @Test fun aPrefixClippedBeforeDispatchUsesOnlyItsVerifiedCompleteInputSuffix() = clippedResultEcho("Saved ")

    private fun clippedResultEcho(prefix: String) {
        for (duplicate in listOf(false, true)) {
            val input = "orchard path ".repeat(30).trim()
            val displayed = prefix + input
            val clipped = ScreenFormat.clip(displayed, ScreenFormat.LABEL_CAP)
            val queryId = "${DeviceFrame.PACKAGE}:id/query"
            val searchId = "${DeviceFrame.PACKAGE}:id/search"
            val resultId = "${DeviceFrame.PACKAGE}:id/result"
            fun frame(page: Int): DeviceFrame {
                val controls = when (page) {
                    0 -> listOf(UiNode(ref = 1, className = "android.widget.EditText", desc = "Query",
                        viewId = queryId, bounds = Box(0, 20, 300, 80), editable = true, clickable = true),
                        UiNode(ref = 2, className = "android.widget.Button", text = "Search", viewId = searchId,
                            bounds = Box(0, 100, 300, 150), clickable = true))
                    1 -> listOf(UiNode(ref = 3, className = "android.widget.Button", text = displayed,
                        viewId = resultId, bounds = Box(0, 200, 300, 250), clickable = true)) +
                        if (duplicate) listOf(UiNode(ref = 4, className = "android.widget.Button", text = "Another result",
                            viewId = resultId, bounds = Box(0, 260, 300, 310), clickable = true)) else emptyList()
                    else -> listOf(UiNode(ref = 5, className = "android.widget.TextView", text = "Result details",
                        bounds = Box(0, 320, 300, 370)))
                }
                val labels = listOf("Catalog", "Recent searches", "Suggestions", "Help").mapIndexed { index, label ->
                    UiNode(ref = index + 10, className = "android.widget.TextView", text = label,
                        bounds = Box(0, 400 + index * 50, 300, 440 + index * 50))
                }
                return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
                    DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = controls + labels))))
            }
            val resultFrame = frame(1)
            val formatted = ScreenFormat.format(ScreenInput("s0", DeviceFrame.LABEL, DeviceFrame.PACKAGE,
                400, 800, false, resultFrame.windows))
            val full = PlanSelector.Literal(text = clipped, viewId = resultId, role = "button")
            assertTrue(PhoneSelector.resolve(full, formatted) is SelectorResolution.Found)
            val projected = PhoneSelector.resolve(full.copy(text = null), formatted)
            assertEquals(duplicate, projected is SelectorResolution.Ambiguous)
            val clock = BenchmarkClock()
            val device = ScriptedPhoneDriver(clock, frame(0), listOf(
                DeviceTransition(PhoneToolCatalog.TYPE, queryId, frame(0), readyMs = 0, eventsMs = listOf(0), typed = input),
                DeviceTransition(PhoneToolCatalog.TAP, searchId, resultFrame, readyMs = 0, eventsMs = listOf(0)),
                DeviceTransition(PhoneToolCatalog.TAP, resultId, frame(2), readyMs = 0, eventsMs = listOf(0))),
                BenchmarkWaitPolicy.RUNTIME)
            Fixture(SerialWorker("skill-clipped-selector", { clock.now }, { it.await(); true }), { clock.now }).use { f ->
                val runs = PhoneSkillRuns(f.core.skillTrace)
                f.mainDriver = device
                val key = PhoneSkillRuns.Key("chat", "clipped-selector")
                val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                val epoch = checkNotNull(runs.start(owner, key.session, key.run))
                val calls = mutableListOf<PhoneSkillScriptCompiler.Run>()
                f.recordPlan = { actualOwner, plan, result, start, end ->
                    calls += PhoneSkillScriptCompiler.Run(plan, result, result.steps.associate { step ->
                        step.step to PhoneSkillScriptCompiler.Observation(step.packageAfter, step.satisfiedExpect)
                    })
                    runs.recordPlan(actualOwner, plan, result, start, end)
                }
                val expected = mapOf("app" to DeviceFrame.PACKAGE)
                val returned = f.core.call(PhoneToolCatalog.RUN, mapOf("steps" to listOf(
                    mapOf("do" to "type", "on" to mapOf("view_id" to queryId), "text" to input, "expect" to expected),
                    mapOf("do" to "tap", "on" to mapOf("view_id" to searchId), "expect" to expected),
                    mapOf("do" to "tap", "on" to full.toJson(), "expect" to expected))), owner)
                assertFalse(returned.text, returned.isError)
                assertEquals(PlanOutcome.DONE, returned.nativePlanResult?.outcome)
                assertEquals(3, device.actions)
                device.assertFinished()
                val counters = listOf(device.actions.toLong(), device.screenReads.toLong(), device.captureNodes, clock.waitMs, clock.now)
                println("CLIPPED_SELECTOR duplicate=$duplicate actions_reads_nodes_wait_clock=$counters")
                assertTrue(runs.complete(owner, epoch, "completed"))
                assertTrue(f.tasks.finish(owner.taskId))
                val completed = checkNotNull(runs.awaitFinish(key, epoch))
                assertTrue(completed.trace.canDraft)
                assertTrue(completed.planCoverageComplete)
                val prepared = completed.plans.single()
                val direct = PhoneSkillScriptCompiler.compile(completed.trace, calls)
                if (duplicate) {
                    assertNull(prepared.script)
                    assertEquals(PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION, prepared.rejection)
                    assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.MISSING_RESOLUTION), direct)
                } else {
                    assertNull(prepared.rejection)
                    val script = checkNotNull(prepared.script)
                    assertFalse(script.toMap().toString().contains(clipped))
                    assertTrue(direct is PhoneSkillScriptCompiler.Result.Ready)
                    val action = script.bind(mapOf(script.parameters.single().name to "new query")).steps.last().action as PlanAction.Tap
                    assertTrue(PhoneSelector.resolve(action.on, formatted) is SelectorResolution.Found)
                }
                val folder = TemporaryFolder()
                folder.create()
                try {
                    val root = folder.newFolder("rootfs")
                    File(root, "root/.dsh").mkdirs()
                    val native = folder.newFolder("native")
                    fun store() = PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
                    val document = PhoneSkillDocument("phone-clipped-query", "Search catalog", "Open a search result",
                        "When searching the catalog", listOf(DeviceFrame.PACKAGE),
                        PhoneSkillDocument.englishHeadings.mapValues { "Enter a query, search, and open a result." }, true)
                    val source = store()
                    val draft = source.putDraft(document, PhoneSkillOrigin(key.session, owner.taskId), script = prepared.script?.toMap())
                    source.accept(draft.id)
                    val saved = store().get(document.name)
                    assertEquals(!duplicate, saved.script != null)
                    assertFalse(saved.body.contains(input))
                    assertFalse(saved.script?.toString().orEmpty().contains(clipped))
                } finally { folder.delete() }
                assertEquals(counters,
                    listOf(device.actions.toLong(), device.screenReads.toLong(), device.captureNodes, clock.waitMs, clock.now))
            }
        }
    }

    @Test fun aDisplayNormalizedInputEchoLeavesOnlyTheDocumentDraft() =
        normalizedInputEcho("elm  orbit", "elm orbit")

    @Test fun anUnmaskedOrderEchoLeavesOnlyTheDocumentDraft() {
        for (input in listOf("4111  1111  1111  1111", "4111\u200B  1111  1111  1111")) {
            assertEquals("«银行卡 ****1111»", ScreenFormat.clean(input))
            normalizedInputEcho(input, "订单 4111 1111 1111 1111", "订单 ")
        }
    }

    private fun normalizedInputEcho(input: String, displayed: String, prefix: String = "") {
        val folder = TemporaryFolder()
        folder.create()
        try {
            val root = folder.newFolder("rootfs")
            File(root, "root/.dsh").mkdirs()
            val native = folder.newFolder("native")
            fun store() = PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
            val source = store()
            val queryId = "${DeviceFrame.PACKAGE}:id/query"
            val searchId = "${DeviceFrame.PACKAGE}:id/search"
            val resultId = "${DeviceFrame.PACKAGE}:id/result"
            val detailId = "${DeviceFrame.PACKAGE}:id/detail"
            val query = mapOf("view_id" to queryId)
            fun frame(value: String, page: Int): DeviceFrame {
                val controls = when (page) {
                    0 -> listOf(
                        UiNode(ref = 1, className = "android.widget.EditText", text = value, desc = "Query",
                            viewId = queryId, bounds = Box(0, 20, 300, 80), editable = true, clickable = true),
                        UiNode(ref = 2, className = "android.widget.Button", text = "Search", viewId = searchId,
                            bounds = Box(0, 100, 300, 150), clickable = true))
                    1 -> listOf(UiNode(ref = 3, className = "android.widget.Button", text = "Open result",
                        viewId = resultId, bounds = Box(0, 200, 300, 250), clickable = true))
                    else -> listOf(UiNode(ref = 4, className = "android.widget.TextView", text = "Result details",
                        viewId = detailId, bounds = Box(0, 300, 300, 350)))
                }
                val labels = listOf("Catalog", "Recent searches", "Suggestions", "Help").mapIndexed { index, label ->
                    UiNode(ref = index + 10, className = "android.widget.TextView", text = label,
                        bounds = Box(0, 400 + index * 50, 300, 440 + index * 50))
                }
                return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
                    DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = controls + labels))))
            }
            val typedFrame = frame(prefix + input, 0)
            assertEquals(prefix + input, typedFrame.windows.single().root!!.children.first().text)
            val formatted = ScreenFormat.format(ScreenInput("s0", DeviceFrame.LABEL, DeviceFrame.PACKAGE,
                400, 800, false, typedFrame.windows))
            assertEquals(displayed, formatted.elements.single { it.viewId == queryId }.value)
            val clock = BenchmarkClock()
            val device = ScriptedPhoneDriver(clock, frame("", 0), listOf(
                DeviceTransition(PhoneToolCatalog.TYPE, queryId, typedFrame, typed = input),
                DeviceTransition(PhoneToolCatalog.TAP, searchId, frame(input, 1)),
                DeviceTransition(PhoneToolCatalog.TAP, resultId, frame(input, 2))), BenchmarkWaitPolicy.RUNTIME)
            val expected = PlanCondition.TextEquals(PlanSelector.Literal(viewId = queryId), displayed)
            val steps = listOf(
                mapOf("do" to "type", "on" to query, "text" to input,
                    "expect" to mapOf("text_equals" to mapOf("on" to query, "text" to displayed))),
                mapOf("do" to "tap", "on" to mapOf("view_id" to searchId),
                    "expect" to mapOf("exists" to mapOf("view_id" to resultId))),
                mapOf("do" to "tap", "on" to mapOf("view_id" to resultId),
                    "expect" to mapOf("exists" to mapOf("view_id" to detailId))))
            Fixture(SerialWorker("skill-normalized-input", { clock.now }, { it.await(); true }), { clock.now }).use { f ->
                val runs = PhoneSkillRuns(f.core.skillTrace)
                val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure" }, {})
                f.mainDriver = device
                val key = PhoneSkillRuns.Key("chat", "normalized-input")
                val owner = (f.tasks.begin() as PhoneTasks.Begin.Go).owner
                val epoch = checkNotNull(runs.start(owner, key.session, key.run))
                val calls = mutableListOf<PhoneSkillScriptCompiler.Run>()
                val ranges = mutableListOf<Pair<Int?, Int?>>()
                f.recordPlan = { actualOwner, plan, result, start, end ->
                    calls += PhoneSkillScriptCompiler.Run(plan, result, result.steps.associate { step ->
                        step.step to PhoneSkillScriptCompiler.Observation(step.packageAfter, step.satisfiedExpect,
                            inputLabel = step.inputLabel)
                    })
                    ranges += start to end
                    runs.recordPlan(actualOwner, plan, result, start, end)
                }
                val returned = f.core.call(PhoneToolCatalog.RUN, mapOf("steps" to steps), owner)
                assertFalse(returned.text, returned.isError)
                val result = checkNotNull(returned.nativePlanResult)
                assertEquals(PlanOutcome.DONE, result.outcome)
                assertEquals(3, result.steps.size)
                assertTrue(result.steps.all { it.completed && !it.skipped })
                assertEquals(expected, result.steps.first().satisfiedExpect)
                assertEquals(PlanCondition.Exists(PlanSelector.Literal(viewId = detailId)),
                    result.steps.last().satisfiedExpect)
                device.assertFinished() // The real dispatch also checks the unmodified Type.text.
                assertEquals(3, device.actions)
                assertEquals(input, (calls.single().plan.steps.first().action as PlanAction.Type).text)
                assertEquals(listOf(0 to 3), ranges)
                assertTrue(runs.complete(owner, epoch, "completed"))
                assertTrue(f.tasks.finish(owner.taskId))
                val completed = checkNotNull(runs.awaitFinish(key, epoch))
                assertNull(runs.awaitFinish(key, epoch))
                assertTrue(completed.trace.canLearn)
                assertTrue(completed.trace.canDraft)
                assertNull(completed.trace.gap)
                assertEquals(listOf(PhoneTaskTrace.Action.TYPE, PhoneTaskTrace.Action.TAP, PhoneTaskTrace.Action.TAP),
                    completed.trace.steps.map { it.action })
                assertTrue(completed.trace.steps.all { it.receipt == PhoneTaskTrace.Receipt.RETURNED_OK })
                assertTrue(completed.planCoverageComplete)
                assertEquals("ok", completed.outcome)
                assertFalse(completed.replayOnly)
                assertNull(completed.followed)
                val direct = PhoneSkillScriptCompiler.compile(completed.trace, calls)
                val cost = listOf(device.actions.toLong(), device.screenReads.toLong(), device.captureNodes,
                    clock.waitMs, clock.now)
                val offer = service.engine(mapOf("op" to "finish", "draft" to true,
                    "observationComplete" to true), source, epoch, completed)
                val ticket = offer["ticket"] as String
                assertTrue((offer["prompt"] as String).isNotBlank())
                assertFalse((offer["prompt"] as String).contains(input))
                assertFalse((offer["prompt"] as String).contains(displayed))
                val document = PhoneSkillDocument("phone-normalized-query", "Search catalog", "Open a search result",
                    "When searching the catalog", listOf(DeviceFrame.PACKAGE),
                    PhoneSkillDocument.englishHeadings.mapValues { "Enter a query, search, and open the result." }, true)
                val response = document.render("trial", "learned", null)
                    .replace("state: trial\ndisable-model-invocation: true\nuser-invocable: false\n", "")
                assertTrue(service.engine(mapOf("op" to "offer", "ticket" to ticket, "response" to response),
                    source, epoch, null).isEmpty())
                assertNull(runs.take(ticket, epoch))
                val draft = source.list().drafts.single()
                assertTrue(source.list().skills.isEmpty())
                val accepted = service.ui("skills.accept", mapOf("draftId" to draft.id), source)
                assertEquals(document.name, accepted["name"])
                val saved = store().get(document.name)
                assertTrue(store().list().drafts.isEmpty())
                assertEquals(0L, saved.status.uses)
                assertFalse(saved.body.contains(input))
                assertFalse(saved.body.contains(displayed))
                assertEquals(cost, listOf(device.actions.toLong(), device.screenReads.toLong(), device.captureNodes,
                    clock.waitMs, clock.now))
                // Reach acceptance and reopen before checking the privacy result; prose remains usable.
                assertNull(saved.script)
                assertNull(draft.script)
                assertEquals(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL, completed.plans.single().rejection)
                assertEquals(PhoneSkillScriptCompiler.Result.Rejected(PhoneSkillScriptCompiler.Reason.PRIVATE_LITERAL), direct)
            }
        } finally { folder.delete() }
    }

    private enum class TargetMatch { SAME, LABEL, REGION, VIEW_ID, UNANCHORED }

    /** The device describes both executions. All results, tracing and scoring still come from Core. */
    private class RepairFixture(prefix: Boolean = true, prefixCount: Int = if (prefix) 1 else 0,
                                private val targetMatch: TargetMatch = TargetMatch.SAME,
                                registerRead: Boolean = true, coordinateNavigation: Boolean = false,
                                regionRole: String? = "list", private val regionLabel: String? = null,
                                private val ambiguousRecoveryRegion: Boolean = false,
                                private val replayRegionLabel: String? = regionLabel,
                                private val completionRows: Pair<String, String>? = null) : AutoCloseable {
        private val folder = TemporaryFolder().apply { create() }
        val root = folder.newFolder("rootfs").also { File(it, "root/.dsh").mkdirs() }
        private val native = folder.newFolder("native")
        fun reopen() = PhoneSkillStore(root, native, PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
        val store = reopen()
        fun id(label: String) = "${DeviceFrame.PACKAGE}:id/${label.lowercase()}"
        fun guest(file: String) = File(root, "root/.dsh/skills/${saved.document.name}/$file")
        private val terminalLabel = if (prefix) "Second" else "Third"
        private val region = PlanSelector.Literal(viewId = id("main_actions"), role = regionRole)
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
        fun frame(label: String, regionLabel: String? = this.regionLabel, duplicateRegion: Boolean = false,
                  completionRow: String? = null): DeviceFrame {
            val selected = selector(label)
            val secondary = (selected.within as? PlanSelector.Literal)?.viewId == id("secondary_actions")
            val button = UiNode(ref = 1, className = "android.widget.Button", text = completionRow ?: selected.text ?: label,
                viewId = selected.viewId, bounds = if (secondary) Box(0, 520, 300, 580) else Box(0, 20, 300, 80),
                clickable = true)
            val navigation = listOf("Navigation", "Overview", "Options", "Help").mapIndexed { index, text ->
                UiNode(ref = index + 2, className = "android.widget.TextView", text = text,
                    bounds = Box(0, 100 + index * 50, 300, 140 + index * 50))
            }
            val children = if (targetMatch == TargetMatch.UNANCHORED) listOf(button) + navigation else {
                val primary = UiNode(ref = 100, className = "android.widget.ListView", viewId = id("main_actions"), desc = regionLabel,
                    bounds = Box(0, 0, 400, 400), scrollable = true,
                    children = (if (secondary) emptyList() else listOf(button)) + navigation)
                if (duplicateRegion) listOf(primary,
                    UiNode(ref = 200, className = "android.widget.ListView", viewId = id("main_actions"), desc = "Other actions",
                        bounds = Box(0, 500, 400, 800), scrollable = true,
                        children = listOf(UiNode(ref = 201, className = "android.widget.Button", text = "Continue",
                            viewId = id("Missing"), bounds = Box(0, 520, 300, 580), clickable = true))))
                else if (!secondary) listOf(primary) else listOf(primary,
                    UiNode(ref = 200, className = "android.widget.ListView", viewId = id("secondary_actions"),
                        bounds = Box(0, 500, 400, 800), scrollable = true, children = listOf(button)))
            }
            val outside = if (completionRow == null) emptyList() else listOf(
                UiNode(ref = 300, className = "android.widget.TextView", text = "Saved",
                    bounds = Box(0, 600, 300, 650)))
            return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE,
                null, DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = children + outside))))
        }
        fun tap(label: String, expect: Map<String, Any?> = mapOf("app" to DeviceFrame.PACKAGE)) =
            mapOf("do" to "tap", "on" to selector(label).toJson(), "expect" to expect)
        private val prefixLabels = List(prefixCount) { if (it == 0) "Start" else "Start${it + 1}" }
        private val terminalExpect = if (completionRows == null) mapOf("exists" to mapOf("view_id" to id("Complete")))
            else mapOf("app" to DeviceFrame.PACKAGE)
        val recovery = (if (prefix) listOf("First", "Second") else listOf("First", "Second", "Third")).mapIndexed { i, label ->
            tap(label, if (i == (if (prefix) 1 else 2)) terminalExpect
                else mapOf("app" to DeviceFrame.PACKAGE))
        }
        val script = PhoneSkillScript.parse(mapOf("version" to 1, "revision" to 1,
            "parameters" to emptyList<Any>(), "apps" to listOf(mapOf("package" to DeviceFrame.PACKAGE)),
            "steps" to prefixLabels.map { tap(it) } + tap("Missing", if (targetMatch == TargetMatch.UNANCHORED)
                mapOf("app" to DeviceFrame.PACKAGE) else terminalExpect)))
        val saved = store.accept(store.putDraft(PhoneSkillDocument("phone-navigation", "Navigation", "Open the destination",
            "When navigating", listOf(DeviceFrame.PACKAGE),
            PhoneSkillDocument.englishHeadings.mapValues { "Open the destination and check its page." }, true),
            PhoneSkillOrigin("chat", 1), script = script.toMap()).id)
        val clock = BenchmarkClock()
        val initial = frame(prefixLabels.firstOrNull() ?: "First")
        val replayInitial = frame(prefixLabels.firstOrNull() ?: "First", replayRegionLabel)
        private val route = prefixLabels + if (prefix) listOf("First", "Second", "Complete")
            else listOf("First", "Second", "Third", "Complete")
        private fun transitions(regionLabel: String?, completionRow: String?) = route.zipWithNext().map { (from, to) ->
            DeviceTransition(PhoneToolCatalog.TAP, selector(from).viewId,
                frame(to, regionLabel, completionRow = completionRow.takeIf { to == "Complete" }), readyMs = 0, eventsMs = listOf(0))
        }
        val device = ScriptedPhoneDriver(clock, initial,
            transitions(regionLabel, completionRows?.first) + transitions(replayRegionLabel, completionRows?.second), BenchmarkWaitPolicy.RUNTIME)
        val coordinateDispatches = mutableListOf<PhoneAction>()
        val coordinateAdmissions = mutableListOf<Boolean>()
        var coordinateClaims = 0
            private set
        val coordinateSourceChecks = mutableListOf<Set<String>>()
        // Device contract only: Core must convert this target and apply its ordinary coordinate
        // confirmation. The same simulated device supplies the resulting page and wait receipt.
        private val coordinateDevice = object : PhoneDriver by device {
            override fun resolveTarget(screenId: String, elementId: Int): Either<ActionResult, TargetInfo> =
                super<PhoneDriver>.resolveTarget(screenId, elementId)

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
        var regionAddedAfterResolution = false
            private set
        init {
            fixture.mainDriver = if (coordinateNavigation) coordinateDevice else device
            fixture.repairTarget = runs::repairTarget
            fixture.onConfirm = {
                if (ambiguousRecoveryRegion && fixture.confirmations == route.size - 1) {
                    // This device event happens after the interpreter resolved its unique public
                    // region and before the driver's real final target capture.
                    val next = frame(terminalLabel, regionLabel, duplicateRegion = true)
                    val formatted = ScreenFormat.format(ScreenInput("s0", DeviceFrame.LABEL, DeviceFrame.PACKAGE,
                        400, 800, false, next.windows))
                    check(formatted.elements.count { it.kind == ElementKind.LIST && it.viewId == id("main_actions") } == 2)
                    check(PhoneSelector.resolve(region, formatted) is SelectorResolution.Ambiguous)
                    device.afterUser(next)
                    regionAddedAfterResolution = true
                }
            }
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
        fun numberedRecovery(missed: PhonePlanResult): List<Map<String, Any?>> {
            val screenId = checkNotNull(Regex("^屏幕 ([sb][0-9]+)").find(checkNotNull(missed.screen))).groupValues[1]
            val screen = checkNotNull(device.runtimeFrame(screenId)).formatted
            val region = screen.elements.single { it.viewId == id("main_actions") }
            val wanted = (script.bind(emptyMap()).steps.last().action as PlanAction.Tap).on as PlanSelector.Literal
            val numbered = wanted.copy(within = PlanSelector.Id(screenId, region.id))
            return recovery.dropLast(1) + (recovery.last() + ("on" to numbered.toJson()))
        }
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
