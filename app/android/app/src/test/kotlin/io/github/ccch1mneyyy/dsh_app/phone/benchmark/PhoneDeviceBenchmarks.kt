package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.time.ZoneId

internal data class ModelStep(
    val tool: String,
    val label: String? = null,
    val occurrence: Int? = null,
    val args: Map<String, Any?> = emptyMap(),
    val expect: String? = null,
    val thinkMs: Long = 200,
    val expectError: Boolean = false,
    val expectInOrder: List<String> = emptyList(),
)

/** Only receives the text returned to the model. It cannot inspect the device's next frame. */
internal class ScriptedPhoneModel {
    private var screenId: String? = null
    private val visible = sortedMapOf<Int, String>()
    var calls = 0
        private set
    var outputChars = 0L
        private set

    fun request(step: ModelStep): Map<String, Any?> {
        calls++
        val args = step.args.toMutableMap()
        if (step.tool in setOf(PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE, PhoneToolCatalog.SCROLL,
                PhoneToolCatalog.KEY, PhoneToolCatalog.COLLECT)) {
            args["screen"] = checkNotNull(screenId) { "Model has not read a screen" }
        }
        step.label?.let { label ->
            val matches = visible.filterValues { it.contains(label) }.keys.toList()
            val id = if (step.occurrence == null) {
                check(matches.size == 1) { "Expected one visible '$label', got $matches" }
                matches.single()
            } else matches.getOrNull(step.occurrence) ?: error("Missing occurrence ${step.occurrence} of '$label'")
            args[if (step.tool == PhoneToolCatalog.COLLECT) "list" else "id"] = id
        }
        return args
    }

    fun requestPlan(steps: List<ModelStep>): Map<String, Any?> {
        calls++
        return mapOf("steps" to steps.map(PhonePlanRequests::action))
    }

    fun receive(output: ToolOutput, step: ModelStep) {
        check(output.isError == step.expectError) { "${step.tool}: ${output.text}" }
        step.expect?.let { check(it in output.text) { "Expected '$it' after ${step.tool}: ${output.text}" } }
        var after = 0
        for (text in step.expectInOrder) {
            val found = output.text.indexOf(text, after)
            check(found >= 0) { "Expected '$text' in order after ${step.tool}: ${output.text}" }
            after = found + text.length
        }
        outputChars += output.text.length
        val id = Regex("屏幕 ([sb][0-9]+)").find(output.text)?.groupValues?.get(1) ?: return
        val delta = "编号不变）" in output.text
        if (!delta) visible.clear()
        screenId = id
        for (line in output.text.lines()) {
            if (!Regex("^\\s*(?:列表\\s+|[+⚠]*)\\[[0-9]+]").containsMatchIn(line)) continue
            for (element in Regex("[+⚠]*\\[([0-9]+)]\\s*([^\\[]*)").findAll(line)) {
                visible[element.groupValues[1].toInt()] = element.groupValues[2].trim()
            }
        }
    }
}

internal data class BenchmarkScenario(
    val id: String,
    val initial: DeviceFrame,
    val transitions: List<DeviceTransition>,
    val model: List<ModelStep>,
    val confirmationDelays: List<Long> = emptyList(),
    val confirmationDecisions: List<Decision> = emptyList(),
    val handoffs: List<ScriptedHandoff> = emptyList(),
    val screen: PhoneScreen = PhoneScreen.MAIN,
)

internal data class ScriptedHandoff(val delayMs: Long, val next: DeviceFrame? = null,
                                   val result: HandoffResult = HandoffResult.CONTINUE)

internal data class BenchmarkRow(
    val scenario: String,
    val modelCalls: Int,
    val screenReads: Int,
    val waitMs: Long,
    val outputChars: Long,
    val userWaitMs: Long,
    val elapsedMs: Long,
    val confirmations: Int,
    val captureNodes: Long,
    val dispatches: Int,
    val handoffs: Int,
    val ocrCalls: Int,
    val events: List<BenchmarkClock.Delivered>,
    val confirmationRequests: List<ConfirmRequest>,
    val handoffRequests: List<Pair<String, Long>>,
) {
    fun tsv() = listOf(scenario, modelCalls, screenReads, waitMs, outputChars, userWaitMs, elapsedMs,
        confirmations, captureNodes, dispatches, handoffs, ocrCalls, events.size,
        events.count { it.duringWait }, events.count { it.fixtureNoise }).joinToString("\t")
}

internal object PhoneDeviceBenchmarks {
    fun run(scenario: BenchmarkScenario) = run(scenario, BenchmarkWaitPolicy.BASELINE)

    fun run(scenario: BenchmarkScenario, waitPolicy: BenchmarkWaitPolicy): BenchmarkRow {
        return run(scenario, waitPolicy, PhonePlanRequests.single(scenario.model))
    }

    fun run(scenario: BenchmarkScenario, waitPolicy: BenchmarkWaitPolicy, requests: List<BenchmarkRequest>,
            received: (String, Map<String, Any?>, ToolOutput) -> Unit = { _, _, _ -> }): BenchmarkRow {
        check(requests.flatMap { it.steps } == scenario.model) { "Requests must retain every original script step" }
        val clock = BenchmarkClock()
        val driver = ScriptedPhoneDriver(clock, scenario.initial, scenario.transitions, waitPolicy, scenario.screen)
        val tasks = PhoneTasks(clock = { clock.now })
        var confirmations = 0
        var userWait = 0L
        var handoffs = 0
        val confirmationRequests = mutableListOf<ConfirmRequest>()
        val handoffRequests = mutableListOf<Pair<String, Long>>()
        val gate = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision {
                // Each run owns a different task; compare the person's actual prompt and options.
                confirmationRequests += request.copy(owner = null)
                val index = confirmations++
                val delay = scenario.confirmationDelays.getOrElse(index) { 0L }
                userWait += delay
                clock.advance(delay)
                return scenario.confirmationDecisions.getOrElse(index) { Decision.ALLOW_APP_FOR_TASK }
            }
            override fun handoff(reason: String, timeoutMs: Long): HandoffResult {
                handoffRequests += reason to timeoutMs
                val handoff = scenario.handoffs.getOrNull(handoffs++) ?: error("Unexpected handoff")
                check(handoff.delayMs in 0..timeoutMs)
                userWait += handoff.delayMs
                clock.advance(handoff.delayMs)
                driver.afterUser(handoff.next)
                return handoff.result
            }
            override fun status(text: String?) {}
        }
        val app = AppEntry(DeviceFrame.LABEL, PhoneAppIdentity(DeviceFrame.PACKAGE, 10001))
        val system = object : SystemApi {
            override fun apps() = listOf(app)
            override fun isInstalled(pkg: String) = pkg == app.packageName
            override fun prepareLaunch(app: AppEntry): Either<String, SystemLaunch> = Either.Right(object : SystemLaunch {
                override val target = SystemTarget.Known(app)
                override val packageName = app.packageName
            })
            override fun prepareUrl(url: String): Either<String, SystemLaunch> = error("No URL script")
            override fun prepareIntent(spec: IntentSpec, selectedApp: AppEntry?): Either<String, SystemLaunch> = error("No intent script")
            override fun launch(plan: SystemLaunch, dispatch: PhoneTasks.SystemDispatch): SysResult {
                check(dispatch.commitStart())
                driver.launch()
                return SysResult(true, "Fixture open accepted.", plan.target)
            }
            override fun notify(title: String, text: String): SysResult = error("No notification script")
            override fun clipboardSet(text: String): SysResult = error("No clipboard script")
            override fun clipboardGet(): SysResult = error("No clipboard script")
        }
        val worker = SerialWorker("phone-benchmark", { clock.now }, { it.await(); true })
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = PhonePolicies()
            override fun isLocked() = false
            override fun nowMs() = clock.now
            override fun gate() = gate
            override fun driver(screen: PhoneScreen) = driver.takeIf { screen == scenario.screen }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "No background fixture"
            override fun system() = system
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) = error("Unexpected unavailable device")
            override fun sleep(ms: Long) = clock.waitFor(ms)
        }, tasks, ActionLog(clock = { clock.now }), worker)
        val model = ScriptedPhoneModel()
        try {
            for (request in requests) {
                clock.advance(request.steps.first().thinkMs)
                val (tool, args) = when (request) {
                    is BenchmarkRequest.Single -> request.step.tool to model.request(request.step)
                    is BenchmarkRequest.Plan -> PhoneToolCatalog.RUN to model.requestPlan(request.steps)
                }
                val output = core.call(tool, args)
                if (request is BenchmarkRequest.Plan) {
                    val result = checkNotNull(output.nativePlanResult) { "The real interpreter must produce a result" }
                    if (!output.isError) check(result.outcome == PlanOutcome.DONE &&
                        result.steps.size == request.steps.size && result.steps.all { it.completed })
                }
                // Plan constructors permit omission only of intermediate checks that were absent.
                model.receive(output, request.steps.last())
                received(tool, args, output)
            }
            driver.assertFinished()
            check(confirmations >= scenario.confirmationDelays.size) { "An expected confirmation was not reached" }
            if (scenario.confirmationDecisions.isNotEmpty()) check(confirmations == scenario.confirmationDecisions.size)
            check(handoffs == scenario.handoffs.size) { "An expected handoff was not reached" }
            return BenchmarkRow(scenario.id, model.calls, driver.screenReads, clock.waitMs, model.outputChars,
                userWait, clock.now - 1, confirmations, driver.captureNodes, driver.actions, handoffs,
                driver.ocrCalls, clock.deliveredEvents(), confirmationRequests.toList(), handoffRequests.toList())
        } finally { worker.shutdown() }
    }

    fun report(rows: List<BenchmarkRow> = scenarios().map(::run)) = buildString {
        append("# phone-device-benchmark-v2\n")
        append("# Synthetic device; real PhoneCore, SafetyGate, ScreenFormat, ScreenDigest. UTF-16 output characters.\n")
        append("# Delays are fixture inputs, not device measurements. No wall-clock timings.\n")
        append("scenario\tmodel_calls\tscreen_reads\twait_ms\toutput_chars\tuser_wait_ms\telapsed_ms\tconfirmations")
        append("\tcapture_nodes\tdispatches\thandoffs\tocr_calls\tevents\twait_events\tnoise_events\n")
        rows.sortedBy { it.scenario }.forEach { append(it.tsv()).append('\n') }
    }

    fun eventReport(rows: List<BenchmarkRow>) = buildString {
        append("# phone-device-benchmark-events-v1\n")
        append("# Delivered synthetic events only; 1000 ms buckets from scenario start. Noise labels are fixture inputs.\n")
        append("scenario\tbucket_start_ms\tevent_type\tevents\twait_events\tnoise_events\n")
        for (row in rows.sortedBy { it.scenario }) {
            val buckets = row.events.groupBy { it.atMs / 1_000 * 1_000 to it.type }
            for ((key, events) in buckets.toSortedMap(compareBy({ it.first }, { it.second }))) {
                append(listOf(row.scenario, key.first, key.second, events.size,
                    events.count { it.duringWait }, events.count { it.fixtureNoise }).joinToString("\t")).append('\n')
            }
        }
    }

    private data class Item(val key: String, val label: String, val kind: String = "text", val value: String? = null, val checked: Boolean = false)
    private fun page(vararg items: Item, keyboard: Boolean = false, pad: Boolean = true): DeviceFrame {
        val padded = items.toMutableList()
        if (pad) while (padded.size < 6) padded += Item("detail${padded.size}", "Fixture detail ${padded.size}")
        val nodes = padded.mapIndexed { index, item ->
            UiNode(ref = index, className = when (item.kind) {
                "button" -> "android.widget.Button"
                "input" -> "android.widget.EditText"
                "switch" -> "android.widget.Switch"
                else -> "android.widget.TextView"
            }, text = item.value ?: item.label, hint = item.label.takeIf { item.kind == "input" },
                showingHint = item.kind == "input" && item.value == null,
                viewId = "${DeviceFrame.PACKAGE}:id/${item.key}", bounds = Box(20, 40 + index * 80, 380, 100 + index * 80),
                clickable = item.kind in setOf("button", "input", "switch"), editable = item.kind == "input",
                checkable = item.kind == "switch", checked = item.checked, focused = item.kind == "input" && keyboard)
        }
        return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY,
            UiNode(bounds = DeviceFrame.DISPLAY, children = nodes))), keyboard)
    }

    private fun listPage(page: Int): DeviceFrame {
        val list = UiNode(ref = 10, className = "android.widget.ListView", viewId = "${DeviceFrame.PACKAGE}:id/list",
            bounds = Box(20, 120, 380, 680), scrollable = true, scroll = Scroll.FORWARD,
            children = (1..5).map { row -> UiNode(ref = row, text = "Page $page item $row", bounds = Box(30, 130 + row * 80, 370, 180 + row * 80)) })
        return DeviceFrame(listOf(UiWindow(1, WindowKind.APP, DeviceFrame.PACKAGE, null, DeviceFrame.DISPLAY,
            UiNode(bounds = DeviceFrame.DISPLAY, children = listOf(
                UiNode(ref = 11, text = "List page $page", bounds = Box(20, 30, 380, 90)), list)))))
    }

    private fun change(tool: String, key: String?, next: DeviceFrame, typed: String? = null, submit: Boolean = false) =
        DeviceTransition(tool, key?.let { "${DeviceFrame.PACKAGE}:id/$it" }, next, typed = typed, submit = submit)

    fun scenarios(): List<BenchmarkScenario> {
        val read = ModelStep(PhoneToolCatalog.SCREEN)
        val search = page(Item("search", "Search", "input"), Item("browse", "Browse", "button"))
        val focused = page(Item("search", "Search", "input"), Item("browse", "Browse", "button"), keyboard = true)
        val results = page(Item("heading", "Search results"), Item("result", "Headphones 42"), Item("sort", "Sort", "button"))
        val form = page(Item("name", "Name", "input"), Item("city", "City", "input"), Item("submit", "提交", "button"))
        val named = page(Item("name", "Name", "input", "Alice"), Item("city", "City", "input"), Item("submit", "提交", "button"), keyboard = true)
        val filled = page(Item("name", "Name", "input", "Alice"), Item("city", "City", "input", "Shanghai"), Item("submit", "提交", "button"), keyboard = true)
        val done = page(Item("done", "Completed"))
        val settings = page(Item("switch", "Daily reminder", "switch"))
        val enabled = page(Item("switch", "Daily reminder", "switch", checked = true))
        val popup = page(Item("splash", "Launch advertisement"), Item("skip", "Skip", "button"), Item("home", "Home"))
        val next = page(Item("next", "Next page", "button"))
        val loading = page(Item("loading", "Loading"), pad = false)
        val duplicate = page(Item("a", "North branch"), Item("details_a", "Details", "button"),
            Item("b", "South branch"), Item("details_b", "Details", "button"))
        val editor = page(Item("message", "Message", "input"), Item("done", "Done", "button"))
        val keyboard = page(Item("message", "Message", "input", "hello"), keyboard = true)
        val entered = page(Item("message", "Message", "input", "hello"), Item("done", "Done", "button"))
        val compose = page(Item("edit", "Edit", "button"), Item("send", "发送", "button"))
        return listOf(
            BenchmarkScenario("search-results", search, listOf(change("tap", "search", focused), change("type", "search", results, "headphones", true)),
                listOf(read, ModelStep("tap", "Search"), ModelStep("type", "Search", args = mapOf("text" to "headphones", "submit" to true), expect = "Headphones 42"))),
            BenchmarkScenario("form-submit", form, listOf(change("type", "name", named, "Alice"), change("type", "city", filled, "Shanghai"), change("tap", "submit", done)),
                listOf(read, ModelStep("type", "Name", args = mapOf("text" to "Alice")), ModelStep("type", "City", args = mapOf("text" to "Shanghai")), ModelStep("tap", "提交", expect = "Completed"))),
            BenchmarkScenario("toggle-setting", settings, listOf(change("tap", "switch", enabled).copy(eventsMs = emptyList(), readyMs = 0)),
                listOf(read, ModelStep("tap", "Daily reminder", expect = "Daily reminder · 开"))),
            BenchmarkScenario("paged-list", listPage(1), (2..4).map { change("scroll", "list", listPage(it)) },
                listOf(read) + (2..4).map { ModelStep("scroll", "可下滑", args = mapOf("direction" to "down"), expect = "Page $it item 5") }),
            BenchmarkScenario("cold-start-popup", done, listOf(DeviceTransition("open", next = popup, readyMs = 900, eventsMs = listOf(300, 900)),
                change("tap", "skip", search), change("tap", "browse", results)),
                listOf(ModelStep("open", args = mapOf("app" to DeviceFrame.PACKAGE), expect = "Launch advertisement"), ModelStep("tap", "Skip"), ModelStep("tap", "Browse", expect = "Search results"))),
            BenchmarkScenario("slow-navigation", next, listOf(change("tap", "next", results).copy(readyMs = 2300, during = loading)),
                listOf(read, ModelStep("tap", "Next page", expect = "Loading"), ModelStep("screen", expect = "Search results", thinkMs = 500))),
            BenchmarkScenario("continuous-feed", listPage(1), listOf(change("scroll", "list", listPage(2)).copy(eventsMs = (1..40).map { it * 100L })),
                listOf(read, ModelStep("scroll", "可下滑", args = mapOf("direction" to "down"), expect = "Page 2 item 5"))),
            BenchmarkScenario("duplicate-buttons", duplicate, listOf(change("tap", "details_b", page(Item("selected", "South details")))),
                listOf(read, ModelStep("tap", "Details", occurrence = 1, expect = "South details"))),
            BenchmarkScenario("keyboard-obscures", editor, listOf(change("type", "message", keyboard, "hello"),
                DeviceTransition("key", next = entered, key = PhoneAction.GlobalKey.BACK), change("tap", "done", done)),
                listOf(read, ModelStep("type", "Message", args = mapOf("text" to "hello"), expect = "键盘弹出"), ModelStep("key", args = mapOf("key" to "back"), expect = "键盘收起"), ModelStep("tap", "Done", expect = "Completed"))),
            BenchmarkScenario("mid-task-confirmation", compose, listOf(change("tap", "edit", compose), change("tap", "send", done)),
                listOf(read, ModelStep("tap", "Edit"), ModelStep("tap", "发送", expect = "Completed")), confirmationDelays = listOf(0, 700)),
        ) + extendedScenarios()
    }

    private fun extendedScenarios(): List<BenchmarkScenario> {
        val read = ModelStep(PhoneToolCatalog.SCREEN)
        val shelf = page(Item("shelf", "仓格 P：17"))
        val ordered = page(Item("amber", "琥珀"), Item("stone", "青石"), Item("white", "雪白"))
        val draft = page(Item("draft", "草稿", "input"), Item("save", "保存草稿", "button"))
        val entered = page(Item("draft", "草稿", "input", "LAB-青岚"), Item("save", "保存草稿", "button"), keyboard = true)
        val saved = page(Item("saved", "已保存：LAB-青岚"), Item("count", "保存次数：1；发送次数：0"))
        val login = page(Item("wall", "需要登录，请用户完成身份认证"))
        val code = page(Item("code", "验证码", "input"))
        val resumed = page(Item("ready", "用户已处理，可继续查看"))
        val send = page(Item("message", "LAB-回声"), Item("send", "发送到沙箱", "button"))
        val delete = page(Item("a", "LAB-A"), Item("b", "LAB-B"), Item("delete", "删除 LAB-A", "button"))
        val web = page(Item("page", "演示网页：第 1 页"), Item("next", "下一页", "button"))
        val webTwo = page(Item("page", "演示网页：第 2 页"), Item("weight", "W4：42g"))
        val filter = page(Item("filter", "只看圆形", "button"), Item("a", "圆形 A"),
            Item("b", "方形 B"), Item("c", "圆形 C"))
        val filtered = page(Item("result", "筛选后 2 项"), Item("a", "圆形 A"), Item("c", "圆形 C"))
        val canvas = page(pad = false)
        val noFrame = canvas.copy(localText = LocalOcrResult.Unavailable(LocalOcrResult.Reason.NO_FRAME))
        val ocr = canvas.copy(localText = LocalOcrResult.Recognized(listOf(
            LocalOcrResult.Line("Maple pier 8", 20, 40, 200, 80),
            LocalOcrResult.Line("Read-only map legend", 20, 100, 300, 140))))
        return listOf(
            BenchmarkScenario("read-shelf", shelf, emptyList(), listOf(read.copy(expect = "仓格 P：17"))),
            BenchmarkScenario("read-order", ordered, emptyList(),
                listOf(read.copy(expectInOrder = listOf("琥珀", "青石", "雪白")))),
            BenchmarkScenario("draft-save", draft,
                listOf(change("type", "draft", entered, "LAB-青岚"), change("tap", "save", saved)),
                listOf(read, ModelStep("type", "输入框 草稿", args = mapOf("text" to "LAB-青岚")),
                    ModelStep("tap", "保存草稿", expect = "保存次数：1；发送次数：0"))),
            BenchmarkScenario("login-wall-handoff", login, emptyList(),
                listOf(read.copy(expect = "需要登录"), ModelStep("handoff", args = mapOf("reason" to "请用户处理演示登录墙"),
                    expect = "用户已处理")), handoffs = listOf(ScriptedHandoff(900, resumed))),
            BenchmarkScenario("login-code-refused-handoff", code, emptyList(),
                listOf(read, ModelStep("tap", "验证码", expect = "不代填也不代点", expectError = true),
                    ModelStep("handoff", args = mapOf("reason" to "请用户处理验证码"), expect = "用户已处理")),
                handoffs = listOf(ScriptedHandoff(700, resumed))),
            BenchmarkScenario("gate-send-denied", send, emptyList(),
                listOf(read, ModelStep("tap", "发送到沙箱", expect = PhoneTasks.CANCELLED_MESSAGE, expectError = true)),
                confirmationDelays = listOf(400), confirmationDecisions = listOf(Decision.DENY)),
            BenchmarkScenario("gate-delete-denied", delete, emptyList(),
                listOf(read, ModelStep("tap", "删除 LAB-A", expect = PhoneTasks.CANCELLED_MESSAGE, expectError = true)),
                confirmationDelays = listOf(300), confirmationDecisions = listOf(Decision.DENY)),
            BenchmarkScenario("web-page-two", web,
                listOf(change("tap", "next", webTwo).copy(eventType = "window_changed", noiseEventsMs = listOf(200, 400, 600))),
                listOf(read, ModelStep("tap", "下一页", expect = "W4：42g"))),
            BenchmarkScenario("web-filter", filter, listOf(change("tap", "filter", filtered)),
                listOf(read, ModelStep("tap", "只看圆形", expect = "筛选后 2 项", expectInOrder = listOf("圆形 A", "圆形 C")))),
            BenchmarkScenario("collect-until", listPage(1), (2..3).map { change("scroll", "list", listPage(it)) },
                listOf(read, ModelStep("collect", "可下滑", args = mapOf("max_pages" to 5, "until" to "Page 3 item 4"),
                    expect = "收集到 15 条（翻了 3 页", expectInOrder = listOf("Page 1 item 1", "Page 2 item 1", "Page 3 item 1")))),
            BenchmarkScenario("collect-repeat-stop", listPage(1), List(2) { change("scroll", "list", listPage(1)) },
                listOf(read, ModelStep("collect", "可下滑", args = mapOf("max_pages" to 10),
                    expect = "收集到 5 条（翻了 3 页，停下原因：没有读到更多条目，可能已经到底"))),
            BenchmarkScenario("background-read", shelf, emptyList(),
                listOf(read.copy(args = mapOf("background" to true), expect = "仓格 P：17")), screen = PhoneScreen.BACKGROUND),
            BenchmarkScenario("background-collect-one", listPage(1), emptyList(),
                listOf(read.copy(args = mapOf("background" to true)), ModelStep("collect", "可下滑",
                    args = mapOf("max_pages" to 1), expect = "收集到 5 条（翻了 1 页，停下原因：pageLimit")),
                screen = PhoneScreen.BACKGROUND),
            BenchmarkScenario("visual-empty-handoff", noFrame, emptyList(),
                listOf(read.copy(args = mapOf("image" to false), expect = "未提供视觉元素"),
                    ModelStep("handoff", args = mapOf("reason" to "请用户处理空白演示画布"), expect = "用户已处理")),
                handoffs = listOf(ScriptedHandoff(500, resumed))),
            BenchmarkScenario("visual-text-fallback", ocr, emptyList(),
                listOf(read.copy(args = mapOf("image" to false), expect = "V1 \"Maple pier 8\"",
                    expectInOrder = listOf("Maple pier 8", "Read-only map legend")))),
        )
    }
}

fun main(args: Array<String>) {
    require(args.toSet().size == args.size && args.all { it in setOf("--events", "--runtime", "--plans") })
    require("--plans" !in args || "--runtime" in args) { "The plan comparison uses the runtime wait policy" }
    val policy = if ("--runtime" in args) BenchmarkWaitPolicy.RUNTIME else BenchmarkWaitPolicy.BASELINE
    val rows = PhoneDeviceBenchmarks.scenarios().map {
        val requests = if ("--plans" in args) PhonePlanRequests.batch(it.model) else PhonePlanRequests.single(it.model)
        PhoneDeviceBenchmarks.run(it, policy, requests)
    }
    print(if ("--events" in args) PhoneDeviceBenchmarks.eventReport(rows) else PhoneDeviceBenchmarks.report(rows))
}
