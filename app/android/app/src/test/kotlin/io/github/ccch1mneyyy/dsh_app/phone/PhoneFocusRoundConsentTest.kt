package io.github.ccch1mneyyy.dsh_app.phone

import java.time.ZoneId
import org.junit.Assert.*
import org.junit.Test

/** Real Core, reply commitment and gate; only the platform editor and user answers are faked. */
class PhoneFocusRoundConsentTest {
    private class Fixture : AutoCloseable {
        val tasks = PhoneTasks()
        var packageName = "example.app"
        var policy = PhonePolicies()
        var answer = Decision.ALLOW_APP_FOR_TASK
        var secret = false
        var locked = false
        var method = FocusInput.Method.INPUT_METHOD
        var beforeInput: () -> Unit = {}
        var token: FocusObservation? = null
        var reads = 0
        var inputs = 0
        var closes = 0
        val requests = mutableListOf<ConfirmRequest>()
        val driver = object : PhoneDriver {
            override val screen = PhoneScreen.MAIN
            override fun availability() = Availability(true)
            override fun foregroundPackage() = packageName
            override fun observe(detail: Boolean, image: Boolean): ScreenSnapshot {
                reads++
                return ScreenSnapshot("s1", "Input", "Example", packageName,
                    focus = FocusObservation(1).also { token = it })
            }
            override fun target(screenId: String, elementId: Int): TargetInfo? = null
            override fun perform(action: PhoneAction) = error("unused")
            override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
            override fun open(target: PhoneAppIdentity) = error("unused")
            override fun prepareFocusInput(screenId: String): Either<String, FocusInput> {
                if (token?.committed != true) return Either.Left("original reply not committed")
                return Either.Right(object : FocusInput {
                    override val method = this@Fixture.method
                    override val target = TargetInfo(screenId, 1, "输入框", "Search", packageName,
                        "Example", false, secret, true)
                    override fun perform(text: String, allowed: () -> Boolean): ActionResult {
                        beforeInput()
                        if (!allowed()) return ActionResult(false, "not admitted")
                        inputs++
                        return ActionResult(true, "inserted once")
                    }
                    override fun close() { closes++ }
                })
            }
        }
        val core = PhoneCore(object : PhoneEnv {
            override fun enabled() = true
            override fun policies() = policy
            override fun isLocked() = locked
            override fun gate() = object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { requests += request; return answer }
                override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("unused")
                override fun status(text: String?) = Unit
            }
            override fun driver(screen: PhoneScreen) = driver
            override fun a11yState() = A11yState.CONNECTED
            override fun backgroundUnavailable() = "unavailable"
            override fun system(): SystemApi = error("unused")
            override fun zone() = ZoneId.of("UTC")
            override fun notifyFix(kind: String) = Unit
            override fun sleep(ms: Long) = Unit
        }, tasks, ActionLog())
        fun read() {
            val commit = PhoneReplyCommit()
            val server = McpServer(emptyList(), { name, args, _ -> core.call(name, args) })
            val call = server.dispatch("""{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"screen","arguments":{"image":false}}}""") as McpServer.Dispatch.Call
            val work = PhoneCallWork({ call.runWithCommit(commit) { name, args, _ -> core.call(name, args) } },
                { 1L }, { "expired" }, commit)
            assertNotNull(work.run())
            assertTrue(checkNotNull(token).committed)
        }
        fun input() = core.call(PhoneCore.FOCUS_TEXT, mapOf("observation" to "s1", "text" to "hello"))
        override fun close() = core.worker.shutdown()
    }

    @Test fun roundConsentRemovesTheSecondFocusQuestionForBothInputMethods() {
        for (method in FocusInput.Method.entries) Fixture().use { f ->
            f.method = method
            repeat(2) { f.read(); val out = f.input(); assertFalse(out.text, out.isError) }
            assertEquals(1, f.requests.size)
            assertTrue(f.requests.single().allowRound)
            assertEquals(2, f.reads)
            assertEquals(2, f.inputs)
            assertEquals(2, f.closes)
        }
    }

    @Test fun allowOnceAndOtherAppsStillAskAgain() {
        Fixture().use { f ->
            f.answer = Decision.ALLOW_ONCE
            repeat(2) { f.read(); assertFalse(f.input().isError) }
            assertEquals(2, f.requests.size)
        }
        Fixture().use { f ->
            f.read(); assertFalse(f.input().isError)
            f.packageName = "other.app"
            f.read(); assertFalse(f.input().isError)
            assertEquals(listOf("example.app", "other.app"), f.requests.map { it.packageName })
        }
    }

    @Test fun everyWriteKeepsOnceOnlyConsentDespiteAnOlderAppGrant() {
        Fixture().use { f ->
            f.read(); assertFalse(f.input().isError)
            f.policy = PhonePolicies(confirmEveryWritePackages = listOf("example.app"))
            f.answer = Decision.ALLOW_ONCE
            repeat(2) { f.read(); assertFalse(f.input().isError) }
            assertEquals(3, f.requests.size)
            assertTrue(f.requests.drop(1).all { !it.allowRound })
        }
    }

    @Test fun appConsentDoesNotWaiveSecretOrLateDenyPolicy() {
        Fixture().use { f ->
            f.read(); assertFalse(f.input().isError)
            f.read(); f.secret = true
            assertTrue(f.input().isError)
            f.secret = false
            f.beforeInput = { f.policy = PhonePolicies(denyPackages = listOf("example.app")) }
            assertTrue(f.input().isError)
            assertEquals(1, f.inputs)
            assertEquals(1, f.requests.size)
            assertEquals(3, f.closes)
        }
    }

    @Test fun anAppGrantCannotPassALateEveryWriteRequirementWithoutThisActionsConsent() {
        Fixture().use { f ->
            f.read(); assertFalse(f.input().isError)
            f.read()
            f.beforeInput = { f.policy = PhonePolicies(confirmEveryWritePackages = listOf("example.app")) }
            assertTrue(f.input().isError)
            assertEquals(1, f.inputs)
            assertEquals(1, f.requests.size)
            assertEquals(2, f.closes)
        }
    }
}
