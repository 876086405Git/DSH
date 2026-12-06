package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class SensitiveWordsRegressionTest {
    @Test fun englishActionsMatchWholeWordsAndPhrasesWithoutAResourceId() {
        for (label in listOf("Send", "DELETE", "Buy now", "Submit", "Pay", "Publish", "Sign out", "Log out", "Place order")) {
            assertNotNull(label, SensitiveWords.confirmHit(label, null))
        }
        assertEquals("发送", SensitiveWords.confirmHit("发送", null))
        assertEquals("send", SensitiveWords.confirmHit("", "example.app:id/btnSend"))
    }

    @Test fun ordinaryProseAndEmbeddedWordFragmentsDoNotBecomeActions() {
        for (label in listOf("Buyer guide", "Paymentology", "Resend history", "Calling hours",
            "最近发送记录", "查看支付明细", "Your call history", "Open post history",
            "A guide showing how to buy supplies from local shops")) {
            assertNull(label, SensitiveWords.confirmHit(label, null))
        }
        assertNotNull(SensitiveWords.confirmHit("Delete all saved messages permanently", null))
    }

    @Test fun navigationAndReceivingControlsOverrideAmbiguousResourceIds() {
        for ((label, id) in listOf(
            "支付宝" to "pay_button", "购买记录" to "purchase_button", "订单记录" to "checkout_button",
            "发送验证码" to "btnSend", "获取验证码" to "btn_send", "清空搜索历史" to "btnDelete",
            "搜索历史" to "delete_button", "删除搜索记录" to "btnDelete",
            "领红包" to "send_hongbao", "拆红包" to "send_redpacket",
        )) {
            assertNull(label, SensitiveWords.confirmHit(label, "example.app:id/$id"))
        }
        for (label in listOf("同意并继续", "Clear search", "Agree and continue", "Receive red packet")) {
            assertNull(label, SensitiveWords.confirmHit(label, null))
        }
        for (id in listOf("cb_agree", "clear_button", "receiveRedpacket", "openHongbao")) {
            assertNull(id, SensitiveWords.confirmHit("", "example.app:id/$id"))
        }
    }

    @Test fun outgoingActionsStillMatchAtEitherLabelEdge() {
        for (label in listOf("立即支付", "发送", "确认删除", "提交订单", "转账", "发红包", "塞钱进红包",
            "确认发红包", "Send red packet", "支付宝付款", "删除搜索记录并注销")) {
            assertNotNull(label, SensitiveWords.confirmHit(label, null))
        }
        assertEquals("删除", SensitiveWords.confirmHit("删除照片", "example.app:id/iv_delete"))
        for (id in listOf("btnSend", "btnDelete", "payButton", "sendRedpacket", "send_hongbao")) {
            assertNotNull(id, SensitiveWords.confirmHit("", "example.app:id/$id"))
        }
    }

    @Test fun pricesCountsAndArrowsDoNotHideTheActionWord() {
        for ((label, word) in listOf(
            "确认支付 ¥23.50" to "支付", "立即购买 ¥99.00" to "购买", "立即付款（¥12）" to "付款",
            "¥23.50 确认支付" to "支付", "发送(3)" to "发送", "去付款 >" to "付款", "确认转账 100元" to "转账",
            "Place order \$12.99" to "place order",
        )) {
            assertEquals(label, word, SensitiveWords.confirmHit(label, null))
        }
        assertNull(SensitiveWords.confirmHit("领红包 >", null))
        assertNull(SensitiveWords.confirmHit("最近发送记录 12", null))
    }

    @Test fun moneyAndDeletionWordsInsideShortControlsStillAsk() {
        for ((label, word) in listOf(
            "确认删除照片" to "删除", "永久删除照片" to "删除", "确认支付 ¥10.00" to "支付", "一键清空" to "清空",
            "清空购物车" to "清空", "Confirm payment of \$10" to "payment", "Clear all data" to "clear all",
        )) {
            assertEquals(label, word, SensitiveWords.confirmHit(label, null))
        }
        for (label in listOf("查看支付明细", "我的购买记录", "Clear search")) {
            assertNull(label, SensitiveWords.confirmHit(label, null))
        }
        // An icon-only deletion control asks even under the common search-clear id.
        assertEquals("delete", SensitiveWords.confirmHit("", "example.app:id/iv_delete"))
    }

    @Test fun sharedSecretHintsKeepOtpCompatibilityWithoutHotpotFalsePositives() {
        for (hint in listOf("Verification code", "Passcode", "OTP", "Enter otp code", "One-time code", "验证码", "校验码")) {
            assertNotNull(hint, SensitiveWords.secretHit(hint, null, null))
        }
        assertNotNull(SensitiveWords.secretHit(null, "Security passcode", null))
        assertNotNull(SensitiveWords.secretHit(null, null, "example.app:id/smsCode"))
        assertNotNull(SensitiveWords.secretHit(null, null, "example.app:id/otp"))
        for (hint in listOf("hotpot search", "Hotpot", "Search", "order number")) {
            assertNull(hint, SensitiveWords.secretHit(hint, null, null))
        }
        assertNull(SensitiveWords.secretHit(null, null, "example.app:id/hotpotSearch"))
    }

    @Test fun automaticTapsKeepTheBroadRulesWithoutChangingExplicitActionConfirmation() {
        for (label in listOf("同意", "清空搜索历史", "领红包", "支付宝", "查看支付明细", "Your call history")) {
            assertNull(label, SensitiveWords.confirmHit(label, null))
            assertTrue(label, SensitiveWords.autoTapBlocked(label, null))
        }
        for (id in listOf("cb_agree", "btnClear", "receiveRedpacket")) {
            assertNull(id, SensitiveWords.confirmHit("", "example.app:id/$id"))
            assertTrue(id, SensitiveWords.autoTapBlocked("", "example.app:id/$id"))
        }
        for (label in listOf("发送", "支付", "授权", "确认删除")) {
            assertNotNull(label, SensitiveWords.confirmHit(label, null))
            assertTrue(label, SensitiveWords.autoTapBlocked(label, null))
        }
        for (label in listOf("Skip", "跳过", "以后再说", "A guide showing how to buy supplies from local shops"))
            assertFalse(label, SensitiveWords.autoTapBlocked(label, null))
    }
}
