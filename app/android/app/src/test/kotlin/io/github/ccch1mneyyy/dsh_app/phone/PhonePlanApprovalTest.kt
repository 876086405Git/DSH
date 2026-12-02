package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class PhonePlanApprovalTest {
    private class Fixture {
        val tasks = PhoneTasks().apply { begin() }
        val owner = checkNotNull(tasks.activeOwner())
        var policies = PhonePolicies()
        var answer: (ConfirmRequest) -> Decision = { Decision.ALLOW_APP_FOR_TASK }
        val prompts = mutableListOf<ConfirmRequest>()
        val safety = SafetyGate({ policies }, tasks, {
            object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { prompts += request; return answer(request) }
                override fun handoff(reason: String, timeoutMs: Long) = HandoffResult.STOP
                override fun status(text: String?) {}
            }
        })
        fun resolve(verdict: SafetyGate.Verdict) = safety.resolve(verdict, SerialWorker.Scope(), owner)
        fun write(pkg: String, label: String = "打开") = safety.checkWrite(WriteKind.TAP,
            TargetInfo("s1", 1, "按钮", label, pkg, "Example", false, false, false), pkg, "Example")
    }

    @Test fun appSetGrantUsesTheExistingLedgerWithoutGrantingSensitiveReasons() {
        val f = Fixture()
        val apps = linkedMapOf("one.app" to "Same name", "two.app" to "Same name", "three.app" to "Third")
        assertTrue(f.resolve(f.safety.checkPlanApps(apps)) is SafetyGate.Result.Go)
        val prompt = f.prompts.single()
        assertEquals(apps.keys, prompt.appPackages)
        for (pkg in apps.keys) {
            assertTrue(prompt.sentence.contains(pkg))
            assertTrue(f.tasks.isApproved(pkg))
            assertSame(SafetyGate.Verdict.Allow, f.write(pkg))
            assertTrue(f.write(pkg, "发送") is SafetyGate.Verdict.Confirm)
            assertTrue(f.safety.checkWrite(WriteKind.TYPE, null, pkg, "Example", typed = "hello", submit = true)
                is SafetyGate.Verdict.Confirm)
            assertFalse(f.tasks.hasGrant(pkg, "submit"))
        }
        assertSame(SafetyGate.Verdict.Allow, f.safety.checkPlanApps(apps))
        f.tasks.endTask(); f.tasks.begin()
        assertTrue(apps.keys.none(f.tasks::isApproved))
    }

    @Test fun existingExemptionsAndNonFirstAppQuestionsAreNotRepeated() {
        val f = Fixture()
        f.tasks.approve("approved.app")
        f.policies = f.policies.copy(alwaysAllowEnabled = true, alwaysAllowPackages = listOf("always.app"))
        val apps = listOf("approved.app", "always.app", "com.tencent.mm", "com.icbc",
            "com.android.settings", SafetyRules.OWN_PACKAGE).associateWith { it }
        assertSame(SafetyGate.Verdict.Allow, f.safety.checkPlanApps(apps))
        assertTrue(f.prompts.isEmpty())
        assertTrue(f.write("com.tencent.mm") is SafetyGate.Verdict.Confirm)
        assertTrue(f.write("com.icbc") is SafetyGate.Verdict.Refuse)
    }

    @Test fun taskAndAlwaysModesKeepTheirOriginalActionWaiverMeaning() {
        for (mode in listOf(ConfirmMode.TASK, ConfirmMode.ALWAYS)) {
            val f = Fixture()
            f.policies = f.policies.copy(confirmMode = mode)
            assertTrue(f.resolve(f.write("example.app")) is SafetyGate.Result.Go)
            assertEquals(if (mode == ConfirmMode.TASK) 1 else 0, f.prompts.size)
            assertSame(SafetyGate.Verdict.Allow, f.write("other.app", "发送"))
            assertTrue(f.write("com.icbc") is SafetyGate.Verdict.Refuse)
            assertSame(SafetyGate.Verdict.Allow, f.safety.checkPlanApps(mapOf("new.app" to "New")))
        }
    }

    @Test fun taskModePlanApprovalGrantsOnlyTheDisplayedApplications() {
        val f = Fixture()
        f.policies = f.policies.copy(confirmMode = ConfirmMode.TASK)
        val apps = linkedMapOf("one.app" to "One", "two.app" to "Two")
        assertTrue(f.resolve(f.safety.checkPlanApps(apps)) is SafetyGate.Result.Go)
        assertEquals(1, f.prompts.size)
        assertEquals(apps.keys, f.prompts.single().appPackages)
        assertTrue(apps.keys.all(f.tasks::isApproved))
        assertFalse(f.tasks.isWaived)
        assertSame(SafetyGate.Verdict.Allow, f.write("one.app"))
        assertTrue(f.write("one.app", "发送") is SafetyGate.Verdict.Confirm)
        assertTrue(f.write("other.app") is SafetyGate.Verdict.Confirm)
        assertTrue(f.write("other.app", "发送") is SafetyGate.Verdict.Confirm)
    }

    @Test fun allowOnceNeverCreatesAnApplicationGrant() {
        val f = Fixture()
        f.answer = { Decision.ALLOW_ONCE }
        repeat(2) {
            assertTrue(f.resolve(f.write("example.app")) is SafetyGate.Result.Go)
            assertFalse(f.tasks.isApproved("example.app"))
        }
        val batch = f.safety.checkPlanApps(mapOf("one.app" to "One", "two.app" to "Two"))
        assertEquals("denied", (f.resolve(batch) as SafetyGate.Result.No).decision)
        assertFalse(f.tasks.isApproved("one.app"))
        assertFalse(f.tasks.isApproved("two.app"))
        val request = f.prompts.last()
        val content = PromptContent(PromptKind.NATIVE_CONFIRM, request.sentence, request)
        assertEquals(listOf(PromptChoice.ALLOW_APP, PromptChoice.REJECT), content.choices)
        assertEquals(listOf(PromptChoice.OPEN, PromptChoice.REJECT), content.notificationChoices)
    }

    @Test fun aLateBatchAnswerCannotAuthorizeTheReplacementTask() {
        val f = Fixture()
        f.answer = { f.tasks.endTask(); f.tasks.begin(); Decision.ALLOW_APP_FOR_TASK }
        val result = f.resolve(f.safety.checkPlanApps(mapOf("one.app" to "One", "two.app" to "Two")))
        assertEquals("stopped", (result as SafetyGate.Result.No).decision)
        assertFalse(f.tasks.isApproved("one.app"))
        assertFalse(f.tasks.isApproved("two.app"))
    }

    @Test fun changingPerWritePolicyDuringTheQuestionDoesNotApproveThatApp() {
        val f = Fixture()
        f.answer = {
            f.policies = f.policies.copy(confirmEveryWritePackages = listOf("one.app"), denyPackages = listOf("two.app"))
            Decision.ALLOW_APP_FOR_TASK
        }
        assertTrue(f.resolve(f.safety.checkPlanApps(mapOf("one.app" to "One", "two.app" to "Two"))) is SafetyGate.Result.Go)
        assertFalse(f.tasks.isApproved("one.app"))
        assertEquals("every-write", (f.write("one.app") as SafetyGate.Verdict.Confirm).reason)
        assertTrue(f.write("two.app") is SafetyGate.Verdict.Refuse)
    }
}
