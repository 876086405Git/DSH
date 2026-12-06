package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class PhoneCallerTest {
    @Test fun taskIsListedAndCallableOnlyWithAnExplicitOperatorModel() {
        var stored: String? = null
        val calls = mutableListOf<String>()
        val server = McpServer(PhoneToolCatalog.listJson(), { name, _, _ ->
            calls += name
            ToolOutput("ok")
        }, unavailableTool = { name ->
            if (name == PhoneToolCatalog.TASK && !PhoneToolCatalog.hasOperatorModel(stored)) PhoneOperatorBridge.unavailable() else null
        })
        fun result(method: String, name: String? = null): Map<*, *> {
            val wire = Json.write(mapOf("jsonrpc" to "2.0", "id" to 1, "method" to method,
                "params" to mapOf("name" to name)))
            return (Json.parse(server.handle(wire)!!) as Map<*, *>)["result"] as Map<*, *>
        }
        val capabilities = result("initialize")["capabilities"] as Map<*, *>
        assertEquals(true, (capabilities["tools"] as Map<*, *>)["listChanged"])
        val configured = """{"provider":"fixture","model":"fast"}"""
        for (selection in listOf(null, "bad json", """{"provider":"fixture"}""", configured, null)) {
            stored = selection
            val selected = selection == configured
            val listed = (result("tools/list")["tools"] as List<*>).map { (it as Map<*, *>)["name"] }
            assertEquals(if (selected) PhoneToolCatalog.names + PhoneToolCatalog.TASK else PhoneToolCatalog.names, listed)
            assertEquals(!selected, result("tools/call", "task")["isError"])
            assertEquals(false, result("tools/call", "run")["isError"])
        }
        assertEquals(listOf("run", "run", "run", "task", "run", "run"), calls)

        // A preference update between subscribing and snapshotting the first list is visible.
        val list = server.dispatch("""{"jsonrpc":"2.0","id":"l","method":"tools/list"}""") { stored = configured }
        val reply = Json.parse((list as McpServer.Dispatch.Reply).line) as Map<*, *>
        val listed = (reply["result"] as Map<*, *>)["tools"] as List<*>
        assertEquals(PhoneToolCatalog.TASK, (listed.last() as Map<*, *>)["name"])
    }

    @Test fun nativeInterjectionsDoNotChangeThePublicMcpReply() {
        val output = ToolOutput("unchanged text", isError = true, image = byteArrayOf(1, 2), imageMime = "image/png")
        assertTrue(output.nativeInterjections.isEmpty())
        val server = McpServer(emptyList(), { _, _, _ -> output })
        val request = request(1, caller("A"))
        val before = server.handle(request)
        output.nativeInterjections = listOf("private native value", "second\nline", "second\nline")
        assertEquals(before, server.handle(request))
        assertFalse(checkNotNull(before).contains("private native value"))
        assertEquals(setOf("content", "isError"), McpServer.toolResult(output).keys)
    }

    private fun request(id: Int, caller: Any?, includeCaller: Boolean = true, args: Map<String, Any?> = emptyMap(),
                        name: String = "screen"): String =
        Json.write(mapOf("jsonrpc" to "2.0", "id" to id, "method" to "tools/call", "params" to buildMap {
            put("name", name)
            put("arguments", args)
            if (includeCaller) put("_meta", mapOf(PhoneCaller.META_KEY to caller))
        }))

    private fun caller(session: String, run: String = "run-$session"): Map<String, Any?> =
        mapOf("v" to 1, "sessionId" to session, "runId" to run, "callId" to "call-$session")

    @Test fun dispatchKeepsEachCallerEvenWhenAnotherCallRunsFirst() {
        val seen = mutableListOf<PhoneCaller?>()
        val server = McpServer(emptyList(), { _, _, owner -> seen += owner; ToolOutput("ok") })
        val a = server.dispatch(request(1, caller("A"))) as McpServer.Dispatch.Call
        val b = server.dispatch(request(2, caller("B"))) as McpServer.Dispatch.Call
        b.run()
        a.run()
        assertEquals(listOf("B", "A"), seen.map { it?.sessionId })
        assertEquals(listOf("run-B", "run-A"), seen.map { it?.runId })
        assertEquals(PhoneCaller("A", "run-A", "call-A"), a.caller)
    }

    @Test fun legacyDoesNotBorrowIdentityFromArgumentsOrPreviousCall() {
        val seen = mutableListOf<PhoneCaller?>()
        val server = McpServer(emptyList(), { _, _, owner -> seen += owner; ToolOutput("ok") })
        server.handle(request(1, caller("A")))
        server.handle(request(2, null, includeCaller = false, args = mapOf(
            "sessionId" to "A", "_meta" to mapOf(PhoneCaller.META_KEY to caller("A")),
        )))
        assertEquals("A", seen[0]?.sessionId)
        assertNull(seen[1])
    }

    @Test fun safeDispatchSequenceDoesNotChangeCallerArgumentsOrPublicReply() {
        var calls = 0
        val args = mapOf("goal" to "same goal")
        val expected = PhoneCaller("A", "run-A", "call-A")
        val server = McpServer(emptyList(), { name, actual, owner ->
            calls++
            assertEquals(PhoneToolCatalog.TASK, name)
            assertEquals(args, actual)
            assertEquals(expected, owner)
            ToolOutput("ok")
        })
        val ordinary = server.handle(request(1, caller("A"), args = args, name = PhoneToolCatalog.TASK))
        for (seq in listOf(0L, 2L, 9_007_199_254_740_991L)) {
            val call = server.dispatch(request(1, caller("A") + ("dispatchSeq" to seq),
                args = args, name = PhoneToolCatalog.TASK)) as McpServer.Dispatch.Call
            assertEquals(seq, call.dispatchSeq)
            assertEquals(expected, call.caller)
            assertEquals(ordinary, call.run())
        }
        assertEquals(4, calls)
    }

    @Test fun invalidDispatchSequenceOnlyRemovesTheOptionalAssociation() {
        var calls = 0
        val server = McpServer(emptyList(), { name, args, owner ->
            calls++
            assertEquals(PhoneToolCatalog.TASK, name)
            assertEquals(mapOf("goal" to "same goal"), args)
            assertEquals(PhoneCaller("A", "run-A", "call-A"), owner)
            ToolOutput("ok")
        })
        val tokens = listOf("null", "false", "true", "\"0\"", "0.5", "1.0", "1e0", "-1",
            "9007199254740992", "9223372036854775807", "[]", "{}")
        for (token in tokens) {
            val wire = """
                {"jsonrpc":"2.0","id":1,"method":"tools/call","params":{
                  "name":"task","arguments":{"goal":"same goal"},"_meta":{
                    "${PhoneCaller.META_KEY}":{"v":1,"sessionId":"A","runId":"run-A","callId":"call-A","dispatchSeq":$token}
                  }
                }}
            """.trimIndent()
            val call = server.dispatch(wire) as McpServer.Dispatch.Call
            assertNull(token, call.dispatchSeq)
            assertEquals(McpServer.result(1L, McpServer.toolResult(ToolOutput("ok"))), call.run())
        }
        assertEquals(tokens.size, calls)
    }

    @Test fun dispatchSequenceRequiresPrivateCallerMetadataAndTheDirectTaskTool() {
        val server = McpServer(emptyList(), { _, _, _ -> ToolOutput("ok") })
        val context = caller("A") + mapOf("v" to 1L, "dispatchSeq" to 2L)
        val screen = server.dispatch(request(1, context)) as McpServer.Dispatch.Call
        assertNull(screen.dispatchSeq)
        assertEquals(PhoneCaller("A", "run-A", "call-A"), screen.caller)
        val arguments = mapOf("dispatchSeq" to 17L, "_meta" to mapOf(PhoneCaller.META_KEY to context))
        val legacy = server.dispatch(request(2, null, includeCaller = false, args = arguments,
            name = PhoneToolCatalog.TASK)) as McpServer.Dispatch.Call
        assertNull(legacy.caller)
        assertNull(legacy.dispatchSeq)
        assertEquals(arguments, legacy.args)
        val missing = server.dispatch(request(3, caller("A"), args = arguments,
            name = PhoneToolCatalog.TASK)) as McpServer.Dispatch.Call
        assertNull(missing.dispatchSeq)
        val attributed = server.dispatch(request(4, context, args = arguments,
            name = PhoneToolCatalog.TASK)) as McpServer.Dispatch.Call
        assertEquals(2L, attributed.dispatchSeq)
        assertEquals(missing.caller, attributed.caller)
        assertEquals(arguments, attributed.args)
        val topLevel = server.dispatch(Json.write(mapOf("jsonrpc" to "2.0", "id" to 5, "method" to "tools/call",
            "params" to mapOf("name" to PhoneToolCatalog.TASK, "arguments" to emptyMap<String, Any?>(),
                "_meta" to mapOf(PhoneCaller.META_KEY to caller("A"), "dispatchSeq" to 2L))))) as McpServer.Dispatch.Call
        assertNull(topLevel.dispatchSeq)
        assertEquals(missing.caller, topLevel.caller)
    }

    @Test fun malformedOrUnsupportedCallerNeverExecutesAndNeverBecomesLegacy() {
        var calls = 0
        val server = McpServer(emptyList(), { _, _, _ -> calls++; ToolOutput("ok") })
        val invalid = listOf(null, "A", caller("A") + ("v" to 2), caller(""),
            caller("A") + ("runId" to "x".repeat(257)), caller("A") + ("callId" to "x\ny"))
        for ((i, value) in invalid.withIndex()) {
            val reply = Json.parse(server.handle(request(i, value))!!) as Map<*, *>
            assertEquals(McpServer.INVALID_PARAMS.toLong(), (reply["error"] as Map<*, *>)["code"])
        }
        assertEquals(0, calls)
    }

    @Test fun capabilityReportsEnabledIsolationAndCatalogIsUnchanged() {
        val tools = listOf(mapOf("name" to "screen", "description" to "same catalog"))
        val server = McpServer(tools, { _, _, _ -> ToolOutput("ok") })
        fun result(method: String): Map<*, *> {
            val reply = server.handle(Json.write(mapOf("jsonrpc" to "2.0", "id" to 1, "method" to method)))!!
            return (Json.parse(reply) as Map<*, *>)["result"] as Map<*, *>
        }
        val capability = ((result("initialize")["capabilities"] as Map<*, *>)["experimental"] as Map<*, *>)[PhoneCaller.META_KEY] as Map<*, *>
        assertEquals(1L, capability["v"])
        assertEquals(1L, capability["taskIsolation"])
        assertEquals(1L, capability["parallelLimit"])
        assertEquals(mapOf("v" to 1L, "maxLimit" to 3L, "defaultLimit" to 1L), capability["backgroundParallelism"])
        assertEquals(tools, result("tools/list")["tools"])
        val callResult = server.handle(request(2, caller("A")))!!
        assertFalse(callResult.contains("run-A"))
        assertFalse(callResult.contains(PhoneCaller.META_KEY))
    }
    @Test fun runEndIsAPrivateAckRequestAndMalformedIdentityIsNotLegacy() {
        var calls = 0
        val server = McpServer(emptyList(), { _, _, _ -> calls++; ToolOutput("unexpected") })
        val params = mapOf("v" to 1, "sessionId" to "A", "runId" to "epoch:1")
        fun wire(value: Any?, id: Boolean = true) = Json.write(buildMap<String, Any?> {
            put("jsonrpc", "2.0"); if (id) put("id", 5); put("method", "dsh-go/phone-run-end"); put("params", value)
        })
        val end = server.dispatch(wire(params)) as McpServer.Dispatch.RunEnd
        assertEquals("A", end.sessionId); assertEquals("epoch:1", end.runId); assertEquals("unknown", end.completion)
        val ack = Json.parse(end.ack()) as Map<*, *>
        assertEquals(5L, ack["id"]); assertEquals(emptyMap<String, Any?>(), ack["result"])
        assertSame(McpServer.Dispatch.None, server.dispatch(wire(params, id = false)))
        for (bad in listOf(null, params + ("v" to 2), params + ("sessionId" to ""), params + ("runId" to "x\ny"), params + ("completion" to "success"), params + ("completion" to null), params + ("completion" to mapOf("kind" to "completed")))) {
            val reply = server.dispatch(wire(bad)) as McpServer.Dispatch.Reply
            assertEquals(McpServer.INVALID_PARAMS.toLong(), ((Json.parse(reply.line) as Map<*, *>)["error"] as Map<*, *>)["code"])
        }
        assertEquals(0, calls)
    }

    @Test fun onlyExactLifecycleIntegerEnablesModernAttribution() {
        val server = McpServer(emptyList(), { _, _, _ -> ToolOutput("ok") })
        val absent = server.dispatch(request(1, caller("A"))) as McpServer.Dispatch.Call
        assertEquals(0, absent.caller!!.runLifecycle)
        for (version in listOf(0, 1)) {
            val call = server.dispatch(request(2, caller("A") + ("runLifecycle" to version))) as McpServer.Dispatch.Call
            assertEquals(version, call.caller!!.runLifecycle)
        }
        // Preserve wire token types: Json.write normalizes the Double 1.0 to the valid integer 1.
        for (invalid in listOf("null", "false", "true", "\"1\"", "1.0", "2", "-1")) {
            val wire = """
                {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{
                  "name":"screen","arguments":{},"_meta":{
                    "${PhoneCaller.META_KEY}":{"v":1,"sessionId":"A","runId":"run-A","callId":"call-A","runLifecycle":$invalid}
                  }
                }}
            """.trimIndent()
            val reply = server.dispatch(wire) as McpServer.Dispatch.Reply
            assertEquals(McpServer.INVALID_PARAMS.toLong(), ((Json.parse(reply.line) as Map<*, *>)["error"] as Map<*, *>)["code"])
        }
    }

}
