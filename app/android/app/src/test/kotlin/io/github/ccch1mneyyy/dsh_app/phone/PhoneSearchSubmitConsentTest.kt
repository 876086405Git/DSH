package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.background.Reasons
import java.time.ZoneId
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

/** Real Core/Gate/Tasks; inspect the fact delivered to the native driver, not a parallel policy. */
class PhoneSearchSubmitConsentTest {
    private val tasks = PhoneTasks()
    private var policies = PhonePolicies()
    private var asked = 0
    private var duringPerform: (PhoneAction.Type) -> Unit = {}
    private var field = TargetInfo("s1", 1, "输入框", "Entry", "example.app", "Example",
        false, false, true, viewId = "example.app:id/editor", inputLabel = "Entry", isSearchField = true)
    private val actions = mutableListOf<PhoneAction.Type>()
    private val driver = object : PhoneDriver {
        override val screen = PhoneScreen.MAIN
        override fun availability() = Availability(true)
        override fun foregroundPackage() = "example.app"
        override fun observe(detail: Boolean, image: Boolean) = ScreenSnapshot("s1", "screen", "Example", "example.app")
        override fun target(screenId: String, elementId: Int) = field
        override fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?) = error("unused")
        override fun perform(action: PhoneAction): ActionResult {
            actions += action as PhoneAction.Type
            duringPerform(action)
            return ActionResult(true, "done")
        }
        override fun open(target: PhoneAppIdentity) = error("unused")
    }
    private val core = PhoneCore(object : PhoneEnv {
        override fun enabled() = true
        override fun policies() = policies
        override fun isLocked() = false
        override fun gate() = object : UserGate {
            override fun confirm(request: ConfirmRequest): Decision { asked++; return Decision.ALLOW_ONCE }
            override fun handoff(reason: String, timeoutMs: Long) = error("unused")
            override fun status(text: String?) {}
        }
        override fun driver(screen: PhoneScreen) = driver.takeIf { screen == PhoneScreen.MAIN }
        override fun a11yState() = A11yState.CONNECTED
        override fun backgroundUnavailable() = "unavailable"
        override fun zone() = ZoneId.of("UTC")
        override fun notifyFix(kind: String) {}
        override fun sleep(ms: Long) {}
        override fun system(): SystemApi = error("unused")
    }, tasks, ActionLog())

    @After fun close() = core.worker.shutdown()

    private fun submit(expectedSearchFact: Boolean, expectedQuestions: Int, submit: Boolean = true) {
        val result = core.call(PhoneToolCatalog.TYPE,
            mapOf("screen" to "s1", "id" to 1, "text" to "coffee", "submit" to submit))
        assertFalse(result.toString(), result.isError)
        assertEquals(expectedQuestions, asked)
        assertEquals(1, actions.size)
        assertEquals(expectedSearchFact, actions.single().requiresSearchSubmit?.invoke() == true)
    }

    @Test fun appApprovalAloneDoesNotAuthorizeAnOrdinarySubmit() {
        tasks.begin(); tasks.approve("example.app")
        submit(expectedSearchFact = true, expectedQuestions = 0)
    }

    @Test fun firstAppConfirmationAlreadyCoversThisInputAndSubmit() {
        submit(expectedSearchFact = false, expectedQuestions = 1)
    }

    @Test fun aConfirmedOrdinaryCommentDoesNotNeedToBecomeSearch() {
        tasks.begin(); tasks.approve("example.app")
        field = field.copy(isSearchField = false)
        submit(expectedSearchFact = false, expectedQuestions = 1)
    }

    @Test fun textWithoutSubmitDoesNotDependOnSearch() {
        tasks.begin(); tasks.approve("example.app")
        submit(expectedSearchFact = false, expectedQuestions = 0, submit = false)
    }

    @Test fun aGlobalWaiverDoesNotDependOnSearch() {
        policies = policies.copy(confirmMode = ConfirmMode.ALWAYS)
        submit(expectedSearchFact = false, expectedQuestions = 0)
    }

    @Test fun anExistingTaskWaiverDoesNotDependOnSearch() {
        policies = policies.copy(confirmMode = ConfirmMode.TASK)
        tasks.begin(); tasks.waive()
        submit(expectedSearchFact = false, expectedQuestions = 0)
    }

    @Test fun anExistingSubmitRoundGrantDoesNotDependOnSearch() {
        val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
        tasks.confirmIfCurrent(owner, "example.app", grant = PhoneTasks.grantKey("example.app", "submit"))
        submit(expectedSearchFact = false, expectedQuestions = 0)
    }

    @Test fun anExplicitAlwaysAllowedAppDoesNotDependOnSearch() {
        policies = policies.copy(alwaysAllowEnabled = true, alwaysAllowPackages = listOf("example.app"))
        submit(expectedSearchFact = false, expectedQuestions = 0)
    }

    @Test fun withdrawingAGlobalWaiverWhileTheDriverRunsRequiresTheFreshSearchFact() {
        tasks.begin(); tasks.approve("example.app")
        policies = policies.copy(confirmMode = ConfirmMode.ALWAYS)
        duringPerform = { action ->
            assertEquals(false, action.requiresSearchSubmit?.invoke())
            policies = policies.copy(confirmMode = ConfirmMode.ASK)
            assertEquals(true, action.requiresSearchSubmit?.invoke())
        }
        submit(expectedSearchFact = true, expectedQuestions = 0)
    }

    @Test fun aNewGlobalWaiverWhileTheDriverRunsCanAuthorizeAnOrdinarySubmit() {
        tasks.begin(); tasks.approve("example.app")
        duringPerform = { action ->
            assertEquals(true, action.requiresSearchSubmit?.invoke())
            policies = policies.copy(confirmMode = ConfirmMode.ALWAYS)
            assertEquals(false, action.requiresSearchSubmit?.invoke())
        }
        submit(expectedSearchFact = false, expectedQuestions = 0)
    }

    @Test fun aSearchChangeReceiptDistinguishesBeforeAndAfterTextEntry() {
        val before = Reasons.of("textSearchChanged", null, textAccepted = false)
        assertTrue(before.contains("未输入或提交"))
        val after = Reasons.of("textSearchChanged", null, textAccepted = true)
        assertTrue(after.contains("已接受文字请求"))
        assertTrue(after.contains("未发起键盘提交"))
        assertFalse(after.contains("未输入"))
        assertTrue(after.contains("不要自动重复输入或提交"))
    }
}
