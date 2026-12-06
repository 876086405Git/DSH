package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/** Stdio replaces the platform transport; task admission and both native execution paths are real. */
internal class TaskBenchmarkRpc {
    private val nextId = AtomicLong()
    private val pending = ConcurrentHashMap<Long, CompletableFuture<Any?>>()

    @Synchronized private fun write(value: Map<String, Any?>) {
        println(Json.write(value))
        System.out.flush()
    }

    fun request(method: String, arguments: Any?): CompletableFuture<Any?> {
        val id = nextId.incrementAndGet()
        val result = CompletableFuture<Any?>()
        pending[id] = result
        write(mapOf("id" to id, "method" to method, "arguments" to arguments))
        return result
    }

    fun read(handle: (String, Map<String, Any?>, (Any?, Throwable?) -> Unit) -> Unit) {
        try {
            while (true) {
                val line = readlnOrNull() ?: break
                val message = Json.parse(line) as Map<*, *>
                val id = message["id"]
                if (message.containsKey("method")) {
                    @Suppress("UNCHECKED_CAST")
                    val arguments = message["arguments"] as? Map<String, Any?> ?: emptyMap()
                    val reply: (Any?, Throwable?) -> Unit = { result, error ->
                        write(if (error == null) mapOf("id" to id, "result" to result)
                            else mapOf("id" to id, "error" to (error.message ?: error.javaClass.simpleName)))
                    }
                    try { handle(message["method"] as String, arguments, reply) }
                    catch (error: Throwable) { reply(null, error) }
                } else {
                    val result = checkNotNull(pending.remove((id as Number).toLong()))
                    if (message.containsKey("error")) result.completeExceptionally(IllegalStateException(message["error"].toString()))
                    else result.complete(message["result"])
                }
            }
        } finally {
            pending.values.forEach { it.completeExceptionally(IllegalStateException("Benchmark transport closed")) }
            pending.clear()
        }
    }
}

internal class TaskBenchmarkDevice(
    private val scenario: BenchmarkScenario,
    private val rpc: TaskBenchmarkRpc,
    private val fixture: PhoneBenchmarkFixture = PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME),
    private val sessions: PhoneTaskSessions = PhoneTaskSessions({ fixture.clock.now }, AtomicLong()::incrementAndGet,
        { tasks, _ -> fixture.createCore(tasks) }, fixture.tasks, fixture.core),
) : AutoCloseable {
    private val mainPool = Executors.newSingleThreadExecutor()
    private val bridge = PhoneOperatorBridge(clock = { fixture.clock.now })
    private val original = ScriptedPhoneModel()
    private val mainModel = ScriptedPhoneModel()
    private val activeSteps = AtomicInteger()
    private val nativeCalls = mutableListOf<Map<String, Any?>>()
    private val assertionFailures = mutableListOf<String>()
    private var verified = 0
    private var mainCalls = 0
    private var fastRequests = 0
    private var mainChars = 0L
    private var nativeChars = 0L
    private var modelDelayMs = 0L
    private var concurrentModelDelay = false
    private val server = McpServer(PhoneToolCatalog.listJson(), { name, args, caller ->
        val result = sessions.run(sessions.admit(caller), name, args)
        recordNative(name, args, result, "main")
        result
    })
    private val client = object : PhoneOperatorBridge.Client {
        override fun start(arguments: Map<String, Any?>, complete: (Any?) -> Unit) {
            val initial = arguments["initialOutput"] as Map<*, *>
            recordNative("screen", emptyMap(), ToolOutput(initial["text"] as String, initial["isError"] as Boolean), "initial")
            rpc.request("operatorStart", arguments).whenComplete { value, error -> complete(if (error == null) value else null) }
        }
        override fun cancel(invocation: String) {
            rpc.request("operatorCancel", mapOf("invocation" to invocation))
        }
    }

    /** Keep the original response assertions; extra reads cannot consume an expected action. */
    @Synchronized private fun recordNative(name: String, args: Map<String, Any?>, output: ToolOutput, source: String) {
        val plan = output.nativePlanResult
        val rawStep = if (name == "run") (args["steps"] as List<*>).single() as Map<*, *> else null
        val action = rawStep?.get("do") ?: name
        val tool = if (action == "read") "screen" else action
        val checked = if (name == "run" && plan != null) ToolOutput(
            listOfNotNull(plan.message, plan.steps.singleOrNull()?.output, plan.screen).joinToString("\n"), output.isError)
            else output
        val expected = scenario.model.getOrNull(verified)
        val currentScreen = plan?.screen ?: output.text.takeIf { source == "main" && name == "screen" }
        val currentId = currentScreen?.let { Regex("^屏幕 ([sb][0-9]+)").find(it)?.groupValues?.get(1) }
        // A new slow-navigation strategy may poll while Loading. Preserve the
        // original final Search-results assertion; these reads do not satisfy it.
        val successfulRead = action == "read" && rawStep?.containsKey("expect") == false &&
            plan?.outcome == PlanOutcome.DONE && plan.steps.singleOrNull()?.completed == true ||
            source == "main" && name == "screen"
        val auxiliaryLoading = scenario.id == "slow-navigation" && verified == 2 &&
            expected?.tool == "screen" && expected.expect == "Search results" &&
            successfulRead && !output.isError &&
            currentId?.let { fixture.driver.runtimeFrame(it)?.complete } == true &&
            currentScreen.orEmpty().lines().any { it.trim().matches(Regex("\\[[0-9]+] 文本 Loading")) } &&
            "文本 Search results" !in currentScreen.orEmpty()
        try {
            if (auxiliaryLoading) {
                original.receive(checked, ModelStep("screen"))
            } else if (tool == expected?.tool) {
                original.receive(checked, checkNotNull(expected))
                verified++
            } else if (tool == "screen" || tool == "apps") {
                original.receive(checked, ModelStep(tool as String, expectError = checked.isError))
            } else {
                error("Unexpected $tool at original script boundary $verified")
            }
        } catch (error: Throwable) {
            assertionFailures += error.message ?: error.javaClass.simpleName
        }
        nativeChars += output.text.length
        nativeCalls += mapOf("source" to source, "tool" to name, "arguments" to args,
            "text" to output.text, "is_error" to output.isError, "output_chars" to output.text.length,
            "auxiliary_loading_observation" to auxiliaryLoading,
            "at_ms" to fixture.clock.now - 1, "plan_result" to plan?.toJson())
    }

    @Synchronized private fun advance(ms: Long, fast: Boolean): Map<String, Any?> {
        require(ms >= 0)
        if (fast) fastRequests++
        if (activeSteps.get() != 0) {
            // Preserve actual execution, but do not silently serialize model generation
            // with an overlapping native prelaunch and call that a complete timeline.
            concurrentModelDelay = true
            return mapOf("advanced" to false, "at_ms" to fixture.clock.now - 1)
        }
        fixture.clock.advance(ms, if (fast) "fast_model" else "main_model")
        modelDelayMs += ms
        return mapOf("advanced" to true, "at_ms" to fixture.clock.now - 1)
    }

    private fun callMcp(arguments: Map<String, Any?>): String? {
        val line = arguments["line"] as String
        val dispatch = server.dispatch(line)
        if (dispatch is McpServer.Dispatch.Call) {
            mainCalls++
            advance((arguments["think_ms"] as Number).toLong(), false)
        }
        val reply = when (dispatch) {
            is McpServer.Dispatch.Call -> if (dispatch.name == PhoneToolCatalog.TASK) bridge.admit(dispatch, sessions).run() else dispatch.run()
            is McpServer.Dispatch.Reply -> dispatch.line
            is McpServer.Dispatch.RunEnd -> {
                bridge.endRun(dispatch.sessionId, dispatch.runId)
                sessions.admitEnd(dispatch.sessionId, dispatch.runId, dispatch.completion)?.let(sessions::settleEnd)
                dispatch.ack()
            }
            else -> error("Unsupported benchmark MCP method")
        }
        if (dispatch is McpServer.Dispatch.Call && reply != null) {
            val result = (Json.parse(reply) as Map<*, *>)["result"] as? Map<*, *>
            if (result != null) {
                val text = (result["content"] as List<*>).filterIsInstance<Map<*, *>>()
                    .filter { it["type"] == "text" }.joinToString("\n") { it["text"] as String }
                val output = ToolOutput(text, result["isError"] == true)
                mainChars += text.length
                mainModel.receive(output, ModelStep(dispatch.name, expectError = output.isError))
            }
        }
        return reply
    }

    @Synchronized private fun finish(): Map<String, Any?> {
        val failures = assertionFailures.toMutableList()
        if (verified != scenario.model.size) failures += "Original response checks: $verified/${scenario.model.size}"
        val row = try { fixture.finish(mainCalls, mainChars) } catch (error: Throwable) {
            failures += error.message ?: error.javaClass.simpleName
            null
        }
        val timeAccounting = try { fixture.clock.timeTotals() } catch (error: IllegalStateException) {
            failures += error.message ?: error.javaClass.simpleName
            null
        }
        val timingComplete = !concurrentModelDelay && timeAccounting != null
        return mapOf("scenario" to scenario.id, "main_script_calls" to mainCalls, "fast_http_requests" to fastRequests,
            "main_output_chars" to mainChars, "native_output_chars" to nativeChars,
            "elapsed_ms" to (fixture.clock.now - 1).takeIf { timingComplete },
            "device_clock_ms" to fixture.clock.now - 1, "model_delay_ms" to modelDelayMs,
            "time_accounting_ms" to timeAccounting,
            "timing_complete" to timingComplete, "original_checks" to verified,
            "goal_verified" to (failures.isEmpty() && row != null), "assertion_failures" to failures,
            "screen_reads" to fixture.driver.screenReads, "capture_nodes" to fixture.driver.captureNodes,
            "dispatches" to fixture.driver.actions, "wait_ms" to fixture.clock.waitMs,
            "row" to row?.tsv(), "native_calls" to nativeCalls.toList())
    }

    fun handle(method: String, args: Map<String, Any?>, reply: (Any?, Throwable?) -> Unit) {
        when (method) {
            "mcp" -> mainPool.submit {
                try { reply(callMcp(args), null) } catch (error: Throwable) { reply(null, error) }
            }
            "operatorReady" -> {
                if (args["ready"] == false) bridge.detach(client) else bridge.attach(client)
                reply(true, null)
            }
            "operatorStep" -> {
                @Suppress("UNCHECKED_CAST")
                val arguments = args["arguments"] as Map<String, Any?>
                val name = args["name"] as String
                activeSteps.incrementAndGet()
                bridge.step(client, args["invocation"] as String, name, arguments) { output ->
                    activeSteps.decrementAndGet()
                    recordNative(name, arguments, output, "operator")
                    reply(PhoneOperatorBridge.output(output, name), null)
                }
            }
            "operatorAbort" -> reply(bridge.abort(client, args["invocation"] as String), null)
            "fastRequest" -> reply(advance((args["think_ms"] as Number).toLong(), true), null)
            "finish" -> reply(finish(), null)
            "next" -> {
                val step = scenario.model.getOrNull(verified)
                reply(step?.let { mapOf("tool" to it.tool, "arguments" to mainModel.request(it), "think_ms" to it.thinkMs) }, null)
            }
            else -> error("Unsupported benchmark peer method: $method")
        }
    }

    override fun close() {
        bridge.detach(client)
        sessions.stopAll("Benchmark transport closed")
        mainPool.shutdownNow()
        fixture.close()
    }
}

object PhoneTaskBenchmarkPeer {
    @JvmStatic fun main(args: Array<String>) {
        require(args.size in 1..2)
        var scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == args.first() }
        if (args.size == 2) {
            require(args[1] == "--hold-loading" && scenario.id == "slow-navigation")
            val transition = scenario.transitions.single()
            // Separate negative world: never reveal the final page. The original
            // Search-results assertion and every production budget remain intact.
            scenario = scenario.copy(transitions = listOf(transition.copy(next = checkNotNull(transition.during))))
        }
        val rpc = TaskBenchmarkRpc()
        TaskBenchmarkDevice(scenario, rpc).use { device -> rpc.read(device::handle) }
    }
}
