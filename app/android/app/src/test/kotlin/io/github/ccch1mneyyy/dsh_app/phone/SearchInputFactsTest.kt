package io.github.ccch1mneyyy.dsh_app.phone

import org.junit.Assert.*
import org.junit.Test

class SearchInputFactsTest {
    @Test fun nativeWidgetClassesAndBoundImeIdentifySearch() {
        for (name in listOf("android.widget.SearchView", "android.widget.SearchView\$SearchAutoComplete",
            "androidx.appcompat.widget.SearchView", "androidx.appcompat.widget.SearchView\$SearchAutoComplete",
            "android.support.v7.widget.SearchView", "android.support.v7.widget.SearchView\$SearchAutoComplete")) {
            assertTrue(name, SafetyRules.isSearchInput(name))
        }
        assertTrue(SafetyRules.isSearchInput("android.widget.EditText", imeSearch = true))
        assertFalse(SafetyRules.isSearchInput("android.widget.EditText"))
        assertFalse(SafetyRules.isSearchInput("com.example.SearchView"))
        assertFalse(SafetyRules.isSearchInput(null))
    }

    @Test fun nativeSearchFactSkipsSubmitButNotSecretPolicy() {
        val tasks = PhoneTasks().apply { begin(); approve("example.app") }
        val gate = SafetyGate({ PhonePolicies() }, tasks, { null })
        val target = TargetInfo("s1", 1, "输入框", "", "example.app", null,
            false, false, true, isSearchField = true)
        assertSame(SafetyGate.Verdict.Allow, gate.checkWrite(WriteKind.TYPE, target, target.packageName,
            null, typed = "coffee", submit = true))
        assertTrue(gate.checkWrite(WriteKind.TYPE, target.copy(isPassword = true), target.packageName,
            null, typed = "secret", submit = true) is SafetyGate.Verdict.Refuse)
        assertTrue(gate.checkWrite(WriteKind.TYPE, target.copy(isSearchField = false), target.packageName,
            null, typed = "search for coffee", submit = true) is SafetyGate.Verdict.Confirm)
    }

    @Test fun searchWordsAndResourceNamesCannotCreateASystemSearchFact() {
        val tasks = PhoneTasks().apply { begin(); approve("example.app") }
        val gate = SafetyGate({ PhonePolicies() }, tasks, { null })
        for (label in listOf("搜索地点", "Search nearby", "Search GIFs and type a message", "Research notes")) {
            for (id in listOf("search_field", "searchField", "etSearch", "SEARCH_INPUT", "research_comment")) {
                val target = TargetInfo("s1", 1, "输入框", label, "example.app", null,
                    false, false, true, viewId = "example.app:id/$id", inputLabel = label)
                val verdict = gate.checkWrite(WriteKind.TYPE, target, target.packageName, null,
                    typed = "coffee", submit = true)
                assertEquals("$label/$id", "submit", (verdict as SafetyGate.Verdict.Confirm).reason)
            }
        }
    }
}
