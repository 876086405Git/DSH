package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class SafetyGateActionLabelsTest {
    private class Fixture {
        var time = 0L
        var questions = 0
        val tasks = PhoneTasks(clock = { time }).apply { begin(); approve("example.app") }
        val scope = SerialWorker.Scope { time }
        val gate = SafetyGate({ PhonePolicies() }, tasks, {
            object : UserGate {
                override fun confirm(request: ConfirmRequest): Decision {
                    questions++
                    time += 1_000L
                    return Decision.ALLOW_ONCE
                }
                override fun handoff(reason: String, timeoutMs: Long) = error("unexpected handoff")
                override fun status(text: String?) {}
            }
        })

        fun tap(label: String, id: String? = null): SafetyGate.Verdict {
            val target = TargetInfo("s1", 1, "按钮", label, "example.app", "Example", false, false, false,
                viewId = id?.let { "example.app:id/$it" })
            val verdict = gate.checkWrite(WriteKind.TAP, target, "example.app", "Example")
            assertTrue(gate.resolve(verdict, scope) is SafetyGate.Result.Go)
            return verdict
        }
    }

    @Test fun approvedAppDoesNotAskAgainForNavigationSearchOrConsentControls() {
        val f = Fixture()
        for ((label, id) in listOf(
            "支付宝" to "pay_button", "领红包" to "receiveHongbao", "拆红包" to "openRedpacket",
            "购买记录" to "purchaseHistory", "订单记录" to "orderHistory",
            "清空搜索历史" to "iv_delete", "同意并继续" to "cb_agree", "发送验证码" to "btnSend",
            "获取验证码" to "btnGetCode", "搜索历史" to "searchHistory", "删除搜索记录" to "btnDelete",
            "" to "cb_agree", "Clear search" to "btnClear",
            "Agree and continue" to "cbAgree", "" to "receiveRedpacket",
        )) {
            assertSame(label, SafetyGate.Verdict.Allow, f.tap(label, id))
        }
        assertEquals(0, f.questions)
        assertEquals(0L, f.scope.waited.get())
    }

    @Test fun outgoingActionsStillAskAndChargeOnlyTheFakeUserWait() {
        val f = Fixture()
        for ((label, id) in listOf(
            "立即支付" to null, "发送" to null, "确认删除" to null, "提交订单" to null, "转账" to null,
            "发红包" to null, "塞钱进红包" to null, "删除照片" to "iv_delete",
            "" to "btnSend", "" to "btnDelete", "" to "iv_delete", "清空" to "btnClear",
        )) {
            val verdict = f.tap(label, id) as SafetyGate.Verdict.Confirm
            assertTrue(label, verdict.reason.startsWith("sensitive:"))
        }
        assertEquals(12, f.questions)
        assertEquals(12_000L, f.scope.waited.get())
    }

    @Test fun excludedLabelsDoNotLiftSecretFieldsDenyListsOrWechatRules() {
        val tasks = PhoneTasks().apply { begin(); approve("example.app"); approve("com.tencent.mm") }
        val gate = SafetyGate({ PhonePolicies() }, tasks, { null })
        val target = TargetInfo("s1", 1, "按钮", "发送验证码", "example.app", "Example", false, false, false)
        fun write(pkg: String, t: TargetInfo = target) = gate.checkWrite(WriteKind.TAP, t, pkg, null)
        assertEquals("secret-field", (write("example.app", target.copy(isEditable = true, isSecretField = true))
            as SafetyGate.Verdict.Refuse).rule)
        assertEquals("deny-list", (write(SafetyRules.DEFAULT_DENY.first()) as SafetyGate.Verdict.Refuse).rule)
        assertEquals("own-app", (write(SafetyRules.OWN_PACKAGE) as SafetyGate.Verdict.Refuse).rule)
        assertTrue(write("com.tencent.mm") is SafetyGate.Verdict.Confirm)
    }
}
