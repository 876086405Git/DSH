package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import java.time.ZoneId

internal data class ModelStep(
    val tool: String,
    val label: String? = null,
    val occurrence: Int? = null,
    val args: Map<String, Any?> = emptyMap(),
    val expect: String? = null,
    val thinkMs: Long = 200,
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
        if (step.tool in setOf(PhoneToolCatalog.TAP, PhoneToolCatalog.TYPE, PhoneToolCatalog.SCROLL, PhoneToolCatalog.KEY)) {
            args["screen"] = checkNotNull(screenId) { "Model has not read a screen" }
        }
        step.label?.let { label ->
            val matches = visible.filterValues { it.contains(label) }.keys.toList()
            val id = if (step.occurrence == null) {
                check(matches.size == 1) { "Expected one visible '$label', got $matches" }
                matches.single()
            } else matches.getOrNull(step.occurrence) ?: error("Missing occurrence ${step.occurrence} of '$label'")
            args["id"] = id
        }
        return args
    }

    fun receive(output: ToolOutput, step: ModelStep) {
        check(!output.isError) { "${step.tool}: ${output.text}" }
        step.expect?.let { check(it in output.text) { "Expected '$it' after ${step.tool}: ${output.text}" } }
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
)

internal data class BenchmarkRow(
    val scenario: String,
    val modelCalls: Int,
    val screenReads: Int,
    val waitMs: Long,
    val outputChars: Long,
    val userWaitMs: Long,
    val elapsedMs: Long,
    val confirmations: Int,
) {
    fun tsv() = listOf(scenario, modelCalls, screenReads, waitMs, outputChars, userWaitMs, elapsedMs, confirmations).joinToString("\t")
}

internal object PhoneDeviceBenchmarks {
    fun run(scenario: BenchmarkScenario): BenchmarkRow {
        val clock = BenchmarkClock()
        val driver = ScriptedPhoneDriver(clock, scenario.initial, scenario.transitions)
        val tasks = PhoneTasks(clock = { clock.now })
        var confirmations = 0
        var userWait = 0L
        val gate = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision {
                val delay = scenario.confirmationDelays.getOrElse(confirmations++) { 0L }
                userWait += delay
                clock.advance(delay)
                return Decision.ALLOW_APP_FOR_TASK
            }
            override fun handoff(reason: String, timeoutMs: Long) = error("No handoff in this scenario")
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
            override fun gate() = gate
            override fun driver(screen: PhoneScreen) = driver.takeIf { screen == PhoneScreen.MAIN }
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "No background fixture"
            override fun system() = system
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) = error("Unexpected unavailable device")
            override fun sleep(ms: Long) = clock.waitFor(ms)
        }, tasks, ActionLog(clock = { clock.now }), worker)
        val model = ScriptedPhoneModel()
        try {
            for (step in scenario.model) {
                clock.advance(step.thinkMs)
                model.receive(core.call(step.tool, model.request(step)), step)
            }
            driver.assertFinished()
            check(confirmations >= scenario.confirmationDelays.size) { "An expected confirmation was not reached" }
            return BenchmarkRow(scenario.id, model.calls, driver.screenReads, clock.waitMs, model.outputChars,
                userWait, clock.now - 1, confirmations)
        } finally { worker.shutdown() }
    }

    fun report(rows: List<BenchmarkRow> = scenarios().map(::run)) = buildString {
        append("# phone-device-benchmark-v1\n")
        append("# Synthetic device; real PhoneCore, SafetyGate, ScreenFormat, ScreenDigest. UTF-16 output characters.\n")
        append("# Delays are fixture inputs, not device measurements. No wall-clock timings.\n")
        append("scenario\tmodel_calls\tscreen_reads\twait_ms\toutput_chars\tuser_wait_ms\telapsed_ms\tconfirmations\n")
        rows.sortedBy { it.scenario }.forEach { append(it.tsv()).append('\n') }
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
        )
    }
}

fun main() = print(PhoneDeviceBenchmarks.report())
