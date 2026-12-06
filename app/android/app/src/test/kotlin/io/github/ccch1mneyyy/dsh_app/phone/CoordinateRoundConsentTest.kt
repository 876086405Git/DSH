package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class CoordinateRoundConsentTest {
    private class Fixture {
        val tasks = PhoneTasks()
        val owner = (tasks.begin() as PhoneTasks.Begin.Go).owner
        var policy = PhonePolicies()
        var decision = Decision.ALLOW_APP_FOR_TASK
        var asks = 0
        val gate = SafetyGate({ policy }, tasks, {
            object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision { asks++; return decision }
                override fun handoff(reason: String, timeoutMs: Long): HandoffResult = error("unused")
                override fun status(text: String?) = Unit
            }
        })
        fun resolve(verdict: SafetyGate.Verdict) = gate.resolve(verdict, SerialWorker.Scope(), owner)
        fun tap(pkg: String = "example.app", gesture: PhoneAction.CoordinateGesture = PhoneAction.CoordinateGesture.TAP,
                target: TargetInfo? = null): SafetyGate.Verdict = gate.checkWrite(WriteKind.TAP_XY, target, pkg, "Example",
            point = 10 to 20, coordinate = PhoneAction.TapXY("s1", 10, 20, gesture, 30, 40))
        fun approveApp(pkg: String = "example.app") {
            val target = TargetInfo("s1", 1, "按钮", "打开", pkg, "Example", false, false, false)
            assertTrue(resolve(gate.checkWrite(WriteKind.TAP, target, pkg, "Example")) is SafetyGate.Result.Go)
        }
    }

    @Test fun sameAppRoundConsentCoversUnknownTapButNotAnotherApp() {
        val f = Fixture()
        f.approveApp()
        assertSame(SafetyGate.Verdict.Allow, f.tap())
        assertTrue(f.tap("other.app") is SafetyGate.Verdict.Confirm)
        assertEquals(1, f.asks)
    }

    @Test fun ordinaryAllowOnceDoesNotBecomeAppRoundConsent() {
        val f = Fixture()
        f.decision = Decision.ALLOW_ONCE
        f.approveApp()
        assertFalse(f.tasks.isApproved("example.app"))
        assertTrue(f.tap() is SafetyGate.Verdict.Confirm)
    }

    @Test fun longAndSwipeStillAskOnEveryAttemptAfterAppRoundConsent() {
        for (gesture in listOf(PhoneAction.CoordinateGesture.LONG, PhoneAction.CoordinateGesture.SWIPE)) {
            val f = Fixture()
            f.approveApp()
            repeat(2) { assertTrue(f.resolve(f.tap(gesture = gesture)) is SafetyGate.Result.Go) }
            assertEquals(3, f.asks)
        }
    }

    @Test fun everyWritePackageStillAsksForEachCoordinateEvenWithAnOlderAppGrant() {
        val f = Fixture()
        f.approveApp()
        f.policy = PhonePolicies(confirmEveryWritePackages = listOf("example.app"))
        repeat(2) { assertTrue(f.resolve(f.tap()) is SafetyGate.Result.Go) }
        assertEquals(3, f.asks)
    }

    @Test fun sensitiveAndSecretTargetsKeepTheirExistingCoordinateRules() {
        val f = Fixture()
        f.approveApp()
        val sensitive = TargetInfo("s1", 2, "按钮", "立即支付", "example.app", "Example", false, false, false)
        repeat(2) { assertTrue(f.resolve(f.tap(target = sensitive)) is SafetyGate.Result.Go) }
        assertEquals(3, f.asks)
        val secret = TargetInfo("s1", 3, "输入框", "验证码", "example.app", "Example", false, true, true)
        assertEquals("secret-field", (f.tap(target = secret) as SafetyGate.Verdict.Refuse).rule)
    }

    @Test fun anOrdinaryVisualTargetDoesNotClearAnotherTargetsConfirmationWord() {
        val f = Fixture()
        val pkg = "example.app"
        f.tasks.approve(pkg)
        val ordinary = TargetInfo("s1", 1, "按钮", "打开", pkg, "Example", false, false, false)
        val visual = VisualTarget(VisualScope.Main(Any(), Any(), 1, pkg), ordinary)
        val action = PhoneAction.TapXY("s1", 10, 20)
        fun verdict(target: TargetInfo) = f.gate.checkWrite(WriteKind.TAP_XY, target, pkg, "Example",
            coordinate = action, visual = visual)

        assertSame(SafetyGate.Verdict.Allow, verdict(ordinary))
        val labeled = ordinary.copy(elementId = 2, label = "提交")
        assertEquals("sensitive:提交", (verdict(labeled) as SafetyGate.Verdict.Confirm).reason)
        val identified = ordinary.copy(elementId = 3, label = "", viewId = "$pkg:id/btn_submit")
        assertEquals("sensitive:submit", (verdict(identified) as SafetyGate.Verdict.Confirm).reason)
    }

    @Test fun aNewTaskDoesNotInheritCoordinateConsent() {
        val f = Fixture()
        f.approveApp()
        f.tasks.endTask(); f.tasks.begin()
        assertTrue(f.tap() is SafetyGate.Verdict.Confirm)
    }
}
