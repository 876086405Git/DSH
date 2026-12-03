package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.benchmark.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.io.File
import java.time.ZoneId
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import org.junit.Assert.*
import org.junit.Test
import org.junit.rules.TemporaryFolder

/** Real session admission, Core receipts, host end, Runs drain and Service ticket creation.
 * Device IO and the task's Dart/model client are simulated; no trace or completion is supplied
 * by the fixture. A ticket is not yet a generated/accepted draft or a visible Flutter card. */
class PhoneSkillDraftLifecycleTest {
    @Test fun individualOpenTapTypeToolsProduceADraftTicketAfterTheHostTurnEnds() = Fixture().use { f ->
        val model = ScriptedPhoneModel()
        val steps = listOf(
            ModelStep(PhoneToolCatalog.OPEN, args = mapOf("app" to DeviceFrame.PACKAGE), expect = "Query"),
            ModelStep(PhoneToolCatalog.TAP, label = "Query", expect = "Query"),
            ModelStep(PhoneToolCatalog.TYPE, label = "Query", args = mapOf("text" to INPUT), expect = INPUT),
        )
        for (step in steps) model.receive(f.call(step.tool, model.request(step)), step)
        f.finishAndRequireTicket("individual")
    }

    @Test fun oneOpenTapTypeRunProducesADraftTicketAfterTheHostTurnEnds() = Fixture().use { f ->
        val output = f.call(PhoneToolCatalog.RUN, mapOf("screen" to "main", "steps" to f.steps))
        assertFalse(output.text, output.isError)
        assertEquals(PlanOutcome.DONE, checkNotNull(output.nativePlanResult).outcome)
        f.finishAndRequireTicket("run")
    }

    @Test fun aFastTaskOpenTapTypeProducesADraftTicketAfterTheHostTurnEnds() = Fixture().use { f ->
        val bridge = PhoneOperatorBridge({ f.clock.now })
        val started = CompletableFuture<Map<String, Any?>>()
        val completion = CompletableFuture<(Any?) -> Unit>()
        val cancellations = mutableListOf<String>()
        val client = object : PhoneOperatorBridge.Client {
            override fun start(arguments: Map<String, Any?>, complete: (Any?) -> Unit) {
                completion.complete(complete)
                started.complete(arguments)
            }
            override fun cancel(invocation: String) { cancellations += invocation }
        }
        bridge.attach(client)
        try {
            val call = f.dispatch(PhoneToolCatalog.TASK, mapOf("goal" to "Open Benchmark, focus Query, and enter the requested value."))
            val work = bridge.admit(call, f.sessions)
            val result = f.io.submit<String?> { work.run() }
            val request = started.get(5, TimeUnit.SECONDS)
            assertEquals(SESSION, request["sessionId"])
            assertEquals(RUN, request["runId"])
            assertEquals(true, request["supportsRun"])
            assertEquals(true, request["supportsPrelaunch"])
            val invocation = request["invocation"] as String
            fun step(name: String, args: Map<String, Any?>): ToolOutput {
                val reply = CompletableFuture<ToolOutput>()
                bridge.step(client, invocation, name, args) { reply.complete(it) }
                return reply.get(5, TimeUnit.SECONDS).also { assertFalse(it.text, it.isError) }
            }
            // The current Dart bridge performs apps/openPackage prelaunch, then _runOne sends
            // one model step per native RUN. Only that client/message boundary is substituted;
            // the native task bridge, its child admissions and every device action are real.
            assertTrue(step(PhoneToolCatalog.APPS, emptyMap()).text.contains(DeviceFrame.PACKAGE))
            val opened = step("openPackage", mapOf("app" to DeviceFrame.PACKAGE, "background" to false))
            assertEquals(DeviceFrame.PACKAGE, opened.openedPackage)
            for (action in f.steps.drop(1)) {
                val output = step(PhoneToolCatalog.RUN, mapOf("screen" to "main", "steps" to listOf(action)))
                assertEquals(PlanOutcome.DONE, checkNotNull(output.nativePlanResult).outcome)
            }
            completion.get(5, TimeUnit.SECONDS).invoke(mapOf("text" to "The requested input is visible.",
                "isError" to false, "continuationSteps" to listOf("open", "tap", "type")))
            val envelope = Json.parse(checkNotNull(result.get(5, TimeUnit.SECONDS))) as Map<*, *>
            val output = envelope["result"] as Map<*, *>
            assertEquals(false, output["isError"])
            assertTrue(cancellations.isEmpty())
            f.finishAndRequireTicket("task-native-bridge")
        } finally { bridge.detach(client) }
    }

    private class Fixture : AutoCloseable {
        private val folder = TemporaryFolder().also { it.create() }
        private val root = folder.newFolder("rootfs").also { check(File(it, "root/.dsh").mkdirs()) }
        private val store = PhoneSkillStore(root, folder.newFolder("private"),
            PhoneSkillValidation::clean, PhoneSkillValidation::redactLegacy)
        val clock = BenchmarkClock()
        private val ids = AtomicLong()
        private val calls = AtomicLong()
        private val trace = PhoneTaskTrace()
        private val runs = PhoneSkillRuns(trace)
        private val epoch = runs.epoch()
        private val worker = SerialWorker("draft-lifecycle-device", { clock.now }, { it.await(); true })
        val io = Executors.newSingleThreadExecutor()
        private var launches = 0
        private val device = ScriptedPhoneDriver(clock, frame(opened = false), listOf(
            DeviceTransition(PhoneToolCatalog.OPEN, next = frame(opened = true), readyMs = 0, eventsMs = listOf(0)),
            DeviceTransition(PhoneToolCatalog.TAP, QUERY_ID, frame(opened = true, focused = true)),
            DeviceTransition(PhoneToolCatalog.TYPE, QUERY_ID, frame(opened = true, focused = true, text = INPUT), typed = INPUT),
        ), BenchmarkWaitPolicy.RUNTIME)
        val steps = listOf(
            mapOf("do" to "open", "app" to DeviceFrame.PACKAGE, "expect" to mapOf("exists" to QUERY)),
            mapOf("do" to "tap", "on" to QUERY, "expect" to mapOf("changed" to true)),
            mapOf("do" to "type", "on" to QUERY, "text" to INPUT,
                "expect" to mapOf("text_equals" to mapOf("on" to QUERY, "text" to INPUT))),
        )
        private val app = AppEntry(DeviceFrame.LABEL, PhoneAppIdentity(DeviceFrame.PACKAGE, 10001))
        private val env = object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = PhonePolicies(autoDismissEnabled = false)
            override fun isLocked() = false
            override fun nowMs() = clock.now
            override fun sleep(ms: Long) = clock.waitFor(ms)
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest) = Decision.ALLOW_APP_FOR_TASK
                override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("Unexpected handoff")
                override fun status(text: String?) {}
            }
            override fun driver(screen: PhoneScreen) = device.takeIf { screen == PhoneScreen.MAIN }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "No background device in this main-screen task"
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) = error("Unexpected unavailable device")
            override fun onTaskStarted(owner: PhoneTasks.Owner) {} // Sessions alone starts the managed scope.
            override fun recordPlanRun(owner: PhoneTasks.Owner, plan: PhonePlan, result: PhonePlanResult,
                                       traceStart: Int?, traceEnd: Int?) =
                runs.recordPlan(owner, plan, result, traceStart, traceEnd)
            override fun system() = object : SystemApi {
                override fun apps() = listOf(app)
                override fun isInstalled(pkg: String) = pkg == DeviceFrame.PACKAGE
                override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> =
                    Either.Right(TestSystemLaunch(SystemTarget.Known(app), packageName = app.packageName))
                override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult {
                    check(dispatch.commitStart())
                    device.launch()
                    launches++
                    return SysResult(true, "Fixture open accepted.", plan.target)
                }
                override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("Unexpected URL")
                override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("Unexpected intent")
                override fun notify(title: String, text: String): SysResult = error("Unexpected notification")
                override fun clipboardSet(text: String): SysResult = error("Unexpected clipboard write")
                override fun clipboardGet(): SysResult = error("Unexpected clipboard read")
            }
        }
        private val legacy = PhoneTasks(clock = { clock.now }, idSource = ids::incrementAndGet)
        private fun core(tasks: PhoneTasks): PhoneCore {
            val observations = PhoneTaskObservations(tasks)
            val scoped = object : PhoneEnv by env {
                override fun driver(screen: PhoneScreen, owner: PhoneTasks.Owner): PhoneDriver? =
                    env.driver(screen)?.let { observations.bind(it, owner) }
            }
            return PhoneCore(scoped, tasks, ActionLog(clock = { clock.now }), worker, skillTrace = trace)
        }
        private var journal: String? = null
        val sessions = PhoneTaskSessions({ clock.now }, ids::incrementAndGet, { tasks, _ -> core(tasks) },
            legacy, core(legacy), startSkillScope = runs::start, completeSkillScope = runs::complete,
            journal = PhoneTaskJournal({ journal }, { journal = it; true }), recoveryReady = { true })
        private val service = PhoneSkillService(runs, { true }, {}, { true }, { "Draft a procedure from the completed task." }, {})
        private val server = McpServer(PhoneToolCatalog.listJson(), { _, _, _ -> error("Unexpected direct MCP handler") })

        fun dispatch(name: String, args: Map<String, Any?>): McpServer.Dispatch.Call {
            val number = calls.incrementAndGet()
            val context = mapOf("v" to 1, "sessionId" to SESSION, "runId" to RUN,
                "callId" to "call-$number", "runLifecycle" to 1)
            return server.dispatch(Json.write(mapOf("jsonrpc" to "2.0", "id" to number, "method" to "tools/call",
                "params" to mapOf("name" to name, "arguments" to args,
                    "_meta" to mapOf(PhoneCaller.META_KEY to context))))) as McpServer.Dispatch.Call
        }

        fun call(name: String, args: Map<String, Any?>): ToolOutput {
            var output: ToolOutput? = null
            dispatch(name, args).run { tool, arguments, caller ->
                sessions.run(sessions.admit(caller), tool, arguments).also { output = it }
            }
            return checkNotNull(output).also { assertFalse(it.text, it.isError) }
        }

        fun finishAndRequireTicket(route: String) {
            device.assertFinished()
            assertEquals(1, launches)
            assertEquals(3, device.actions)
            val record = sessions.all().single { it.sessionId == SESSION && it.runId == RUN }
            val owner = checkNotNull(record.tasks.activeOwner())
            val before = checkNotNull(trace.snapshot(owner))
            assertFalse(before.ended)
            assertEquals(EXPECTED_ACTIONS, before.steps.map { it.action })
            val args = mapOf("op" to "finish", "runLifecycle" to 1L, "sessionId" to SESSION,
                "runId" to RUN, "completion" to "completed", "observationComplete" to true, "draft" to true)
            // Same native finish ordering as PhoneControl.prepareSkillRpc: admit the exact
            // host end, settle the worker, then drain the run before entering the Store worker.
            val key = service.runKey(args)
            val ending = checkNotNull(sessions.admitSkillEnd(key.session, key.run, "completed") { runs.epoch() == epoch })
            assertEquals(PhoneTaskTrace.key(owner), PhoneTaskTrace.key(checkNotNull(ending.skillScope?.endOwner)))
            sessions.settleEnd(ending)
            val completed = checkNotNull(io.submit<PhoneSkillRuns.Drained?> { runs.awaitFinish(key, epoch) }
                .get(5, TimeUnit.SECONDS))
            assertFalse(record.tasks.isActive)
            assertNotNull(record.finished)
            assertEquals(PhoneTaskTrace.key(owner), completed.trace.owner)
            assertTrue(completed.trace.ended)
            assertTrue(completed.trace.eligible)
            assertTrue(completed.trace.canDraft)
            assertTrue(completed.trace.canLearn)
            assertEquals(EXPECTED_ACTIONS, completed.trace.steps.map { it.action })
            assertTrue(completed.trace.steps.all { it.receipt == PhoneTaskTrace.Receipt.RETURNED_OK })
            assertNull(completed.trace.gap)
            assertFalse(completed.trace.userIntervened)
            assertFalse(completed.trace.confirmationUnresolved)
            assertEquals("ok", completed.outcome)
            assertFalse(completed.ambiguous)
            assertNull(completed.followed)
            assertFalse(completed.replayOnly)
            val reply = io.submit<Map<String, Any?>> { service.engine(args, store, epoch, completed) }.get(5, TimeUnit.SECONDS)
            assertTrue("$route finish returned $reply", (reply["ticket"] as? String)?.isNotBlank() == true)
            assertTrue((reply["prompt"] as? String)?.contains("OPEN_APP") == true)
            println("DRAFT_LIFECYCLE route=$route actions=${completed.trace.steps.map { it.action }} " +
                "receipts=${completed.trace.steps.map { it.receipt }} ended=${completed.trace.ended} " +
                "eligible=${completed.trace.eligible} canLearn=${completed.trace.canLearn} gap=${completed.trace.gap} " +
                "outcome=${completed.outcome} coverage=${completed.planCoverageComplete} plans=${completed.plans.size} ticket=true")
        }

        override fun close() {
            sessions.retire()
            worker.shutdown()
            io.shutdownNow()
            folder.delete()
        }
    }

    private companion object {
        const val SESSION = "draft-lifecycle-chat"
        const val RUN = "draft-lifecycle-run"
        const val INPUT = "test"
        const val QUERY_ID = "${DeviceFrame.PACKAGE}:id/query"
        val QUERY = mapOf("view_id" to QUERY_ID)
        val EXPECTED_ACTIONS = listOf(PhoneTaskTrace.Action.OPEN_APP, PhoneTaskTrace.Action.TAP, PhoneTaskTrace.Action.TYPE)

        fun frame(opened: Boolean, focused: Boolean = false, text: String = ""): DeviceFrame {
            val field = if (opened) listOf(UiNode(ref = 1, className = "android.widget.EditText", text = text,
                desc = "Query", viewId = QUERY_ID, bounds = Box(0, 40, 350, 100),
                editable = true, clickable = true, focused = focused)) else emptyList()
            val labels = listOf(if (opened) "Files" else "Home", "Recent", "Storage", "Help").mapIndexed { index, label ->
                UiNode(ref = index + 10, className = "android.widget.TextView", text = label,
                    bounds = Box(0, 200 + index * 70, 350, 250 + index * 70))
            }
            return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null,
                DeviceFrame.DISPLAY, UiNode(bounds = DeviceFrame.DISPLAY, children = field + labels))), keyboard = focused)
        }
    }
}
