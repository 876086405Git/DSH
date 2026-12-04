package io.github.ccch1mneyyy.dsh_app.phone.benchmark

import io.github.ccch1mneyyy.dsh_app.phone.*
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CompletableFuture
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

class PhoneTaskBenchmarkPeerTest {
    @Test fun finishRetainsCompletedRepliesWhenTheInitialBackgroundReadIsStillDraining() {
        completeReportKeepsItsTimeLedger()
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "background-collect-one" }
        val fixture = PhoneBenchmarkFixture(scenario, BenchmarkWaitPolicy.RUNTIME)
        val workerNow = AtomicLong(1L)
        val actualTasks = AtomicReference<PhoneTasks>()
        val graceFinishedCount = AtomicLong(-1L)
        val worker = SerialWorker("phone-task-benchmark-report", workerNow::get) { finished ->
            graceFinishedCount.set(finished.count)
            false
        }
        val sessions = PhoneTaskSessions({ fixture.clock.now }, AtomicLong()::incrementAndGet,
            { tasks, _ -> actualTasks.set(tasks); fixture.createCore(tasks) }, fixture.tasks, fixture.core,
            createBackgroundWorker = { worker })
        val device = TaskBenchmarkDevice(scenario, TaskBenchmarkRpc(), fixture, sessions)
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val drained = CountDownLatch(1)
        var taskCall: CompletableFuture<Any?>? = null
        try {
            assertEquals(true, await(request(device, "operatorReady", mapOf("ready" to true))))
            val first = output(await(mcp(device, scenario.id, 1, "screen",
                mapOf("background" to true, "image" to false))))
            assertFalse(first["isError"] == true)
            val firstText = text(first)
            val firstScreen = checkNotNull(Regex("屏幕 (b[0-9]+)").find(firstText)).groupValues[1]
            assertEquals(206L, fixture.clock.now)
            val firstCaptureNodes = fixture.driver.captureNodes

            // The next main-model advance is 200 ms; the event belongs to its following capture.
            fixture.clock.schedule(201, accessibility = false) {
                entered.countDown()
                while (true) {
                    try { release.await(); break } catch (_: InterruptedException) { /* Still draining. */ }
                }
            }
            taskCall = mcp(device, scenario.id, 2, "task",
                mapOf("goal" to "Collect exactly one page from the background list."))
            assertTrue("initial background capture entered", entered.await(5, TimeUnit.SECONDS))
            worker.afterDrained(checkNotNull(actualTasks.get())) { drained.countDown() }
            assertEquals(1L, drained.count)
            workerNow.addAndGet(PhoneCore.budgetMs(PhoneToolCatalog.SCREEN) + 1)
            val stopped = output(await(taskCall))
            assertEquals(true, stopped["isError"])
            assertTrue(text(stopped).contains("这一步超时了"))
            assertEquals(1L, graceFinishedCount.get())
            assertEquals(1L, drained.count)

            // run.py records this remaining collect and proceeds to finish for this scenario.
            val next = await(request(device, "next")) as Map<*, *>
            assertEquals("collect", next["tool"])
            val nextArguments = next["arguments"] as Map<*, *>
            assertEquals(firstScreen, nextArguments["screen"])
            assertEquals(1L, number(nextArguments, "max_pages"))
            println("incompleteBenchmarkReport beforeFinish clock=${fixture.clock.now} drained=${drained.count == 0L}")
            val report = await(request(device, "finish")) as Map<*, *>
            assertEquals(1L, release.count)
            assertEquals(1L, drained.count)
            assertNull(report["time_accounting_ms"])
            assertNull(report["elapsed_ms"])
            assertEquals(false, report["timing_complete"])
            assertEquals(false, report["goal_verified"])
            assertNull(report["row"])
            val failures = report["assertion_failures"] as List<*>
            assertTrue(failures.contains("Original response checks: 1/2"))
            assertTrue(failures.contains("Incomplete benchmark time accounting"))
            assertEquals(2L, number(report, "main_script_calls"))
            assertEquals(0L, number(report, "fast_http_requests"))
            assertEquals(1L, number(report, "original_checks"))
            assertEquals(2L, number(report, "screen_reads"))
            assertEquals(0L, number(report, "dispatches"))
            assertEquals(firstCaptureNodes, number(report, "capture_nodes"))
            assertEquals(400L, number(report, "model_delay_ms"))
            assertEquals(406L, number(report, "device_clock_ms"))
            assertEquals(0L, number(report, "wait_ms"))
            assertEquals((firstText.length + text(stopped).length).toLong(), number(report, "main_output_chars"))
            assertEquals(firstText.length.toLong(), number(report, "native_output_chars"))
            val completed = (report["native_calls"] as List<*>).single() as Map<*, *>
            assertEquals("main", completed["source"])
            assertEquals("screen", completed["tool"])
            assertEquals(firstText, completed["text"])
            assertEquals(false, completed["is_error"])
            println("incompleteBenchmarkReport mainCalls=2 nativeCalls=1 timingComplete=false elapsed=null")
        } finally {
            release.countDown()
            try { device.close() } finally {
                try {
                    taskCall?.handle { _, _ -> Unit }?.get(5, TimeUnit.SECONDS)
                    actualTasks.get()?.let { owner ->
                        val cleanupDrained = CountDownLatch(1)
                        worker.afterDrained(owner) { cleanupDrained.countDown() }
                        assertTrue("original body drained", cleanupDrained.await(5, TimeUnit.SECONDS))
                    }
                } finally { worker.shutdown() }
            }
        }
    }

    private fun completeReportKeepsItsTimeLedger() {
        val scenario = PhoneDeviceBenchmarks.scenarios().single { it.id == "background-read" }
        TaskBenchmarkDevice(scenario, TaskBenchmarkRpc()).use { device ->
            await(request(device, "operatorReady", mapOf("ready" to true)))
            val first = output(await(mcp(device, scenario.id, 1, "screen",
                mapOf("background" to true, "image" to false))))
            assertFalse(first["isError"] == true)
            val report = await(request(device, "finish")) as Map<*, *>
            assertEquals(true, report["goal_verified"])
            assertEquals(true, report["timing_complete"])
            assertNotNull(report["row"])
            assertEquals(emptyList<String>(), report["assertion_failures"])
            assertEquals(1L, number(report, "main_script_calls"))
            assertEquals(0L, number(report, "fast_http_requests"))
            assertEquals(1L, number(report, "original_checks"))
            assertEquals(205L, number(report, "elapsed_ms"))
            assertEquals(205L, number(report, "device_clock_ms"))
            assertEquals(mapOf("main_model" to 200L, "fast_model" to 0L, "capture" to 5L,
                "dispatch" to 0L, "device_wait" to 0L, "user_wait" to 0L, "unallocated" to 0L),
                report["time_accounting_ms"])
            println("completeBenchmarkReport goalVerified=true timingComplete=true elapsed=205")
        }
    }

    private fun request(device: TaskBenchmarkDevice, method: String,
        args: Map<String, Any?> = emptyMap()): CompletableFuture<Any?> {
        val result = CompletableFuture<Any?>()
        val reply: (Any?, Throwable?) -> Unit = { value, error ->
            if (error == null) result.complete(value) else result.completeExceptionally(error)
            Unit
        }
        try { device.handle(method, args, reply) } catch (error: Throwable) { reply(null, error) }
        return result
    }

    private fun mcp(device: TaskBenchmarkDevice, scenario: String, sequence: Int,
        tool: String, arguments: Map<String, Any?>): CompletableFuture<Any?> {
        val message = mapOf("jsonrpc" to "2.0", "id" to sequence, "method" to "tools/call",
            "params" to mapOf("name" to tool, "arguments" to arguments, "_meta" to mapOf(
                "dsh-go/phone-caller" to mapOf("v" to 1, "sessionId" to "benchmark/$scenario",
                    "runId" to "task-route", "callId" to "main/$sequence", "runLifecycle" to 1))))
        return request(device, "mcp", mapOf("line" to Json.write(message), "think_ms" to 200L))
    }

    private fun await(result: CompletableFuture<Any?>): Any? = result.get(5, TimeUnit.SECONDS)
    private fun output(reply: Any?): Map<*, *> = (Json.parse(reply as String) as Map<*, *>)["result"] as Map<*, *>
    private fun text(output: Map<*, *>): String = (output["content"] as List<*>).filterIsInstance<Map<*, *>>()
        .filter { it["type"] == "text" }.joinToString("\n") { it["text"] as String }
    private fun number(value: Map<*, *>, key: String): Long = (value[key] as Number).toLong()
}
