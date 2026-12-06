package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class SafetyGateSearchSubmitTest {
    private fun field(name: String? = null, id: String? = null, label: String = "") =
        TargetInfo("s1", 1, "输入框", label, "example.app", "Example", false, false, true,
            viewId = id, inputLabel = name)

    private fun gate(tasks: PhoneTasks = PhoneTasks().apply { begin(); approve("example.app") },
                     policies: PhonePolicies = PhonePolicies()) = SafetyGate({ policies }, tasks, { null })

    @Test fun systemSearchFactRemovesSubmitQuestionsAfterAppConsent() {
        val inputs = listOf(field("搜索地点"), field("Query"),
            field(id = "example.app:id/query"), field()).map { it.copy(isSearchField = true) }
        val gate = gate()
        val confirmations = inputs.count {
            gate.checkWrite(WriteKind.TYPE, it, it.packageName, it.appLabel,
                typed = "咖啡", submit = true) is SafetyGate.Verdict.Confirm
        }
        assertEquals(0, confirmations)
    }

    @Test fun messagesCommentsAndEnteredSearchWordsStillAsk() {
        val gate = gate()
        for (input in listOf(field("消息"), field("评论"), field("Search GIFs and type a message"),
            field("搜索地点"), field(id = "example.app:id/search_query"), field(label = "search for coffee"),
            field(id = "com.search.chat:id/message"), field("Comment", "example.app:id/research_comment"), field())) {
            val verdict = gate.checkWrite(WriteKind.TYPE, input, input.packageName, input.appLabel,
                typed = "搜索一下", submit = true)
            assertTrue(verdict is SafetyGate.Verdict.Confirm)
        }
    }

    @Test fun searchDoesNotSkipFirstAppOrEveryWriteConsent() {
        val search = field("搜索").copy(isSearchField = true)
        val unapproved = gate(PhoneTasks().apply { begin() })
        assertTrue(unapproved.checkWrite(WriteKind.TYPE, search, search.packageName, null,
            typed = "咖啡", submit = true) is SafetyGate.Verdict.Confirm)
        val everyWrite = gate(policies = PhonePolicies(confirmEveryWritePackages = listOf("example.app")))
        assertTrue(everyWrite.checkWrite(WriteKind.TYPE, search, search.packageName, null,
            typed = "咖啡", submit = true) is SafetyGate.Verdict.Confirm)
    }

    @Test fun searchDoesNotWaiveSecretOrDeniedApps() {
        val gate = gate()
        val secret = field("搜索验证码").copy(isSecretField = true)
        assertEquals("secret-field", (gate.checkWrite(WriteKind.TYPE, secret, "example.app", null,
            typed = "123456", submit = true) as SafetyGate.Verdict.Refuse).rule)
        assertEquals("deny-list", (gate.checkWrite(WriteKind.TYPE, field("搜索"), "com.icbc", null,
            typed = "咖啡", submit = true) as SafetyGate.Verdict.Refuse).rule)
    }
}
