package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.Assert.*
import org.junit.Test

class PhoneSkillPageKnowledgeTest {
    private val first = mapOf("view_id" to "example:id/search", "role" to "input")
    private val second = mapOf("text" to "Results", "role" to "list")
    private fun exists(selector: Map<String, Any?>) = mapOf("exists" to selector)
    private fun all(vararg conditions: Any?) = mapOf("all" to conditions.toList())

    @Test fun oneConjunctionKeepsItsPositiveFeaturesAndDeduplicatesOrder() {
        val group = PhoneSkillPageKnowledge.project("main",
            all(exists(first), all(exists(second), exists(first)), mapOf("app" to "example.shop")))!!
        assertEquals("main", group.screen)
        assertEquals(setOf(first, second), group.selectors.toSet())
        assertEquals(group, PhoneSkillPageKnowledge.project("main", all(exists(second), exists(first))))
    }

    @Test fun alternativesDoNotBecomeObservedConjuncts() {
        val any = mapOf("any" to listOf(exists(second), exists(mapOf("text" to "Unobserved"))))
        assertNull(PhoneSkillPageKnowledge.project("main", any))
        assertNull(PhoneSkillPageKnowledge.project("main", all(exists(first), any)))
        val group = PhoneSkillPageKnowledge.project("main", all(exists(first), exists(second), any))!!
        assertEquals(setOf(first, second), group.selectors.toSet())
        assertFalse(Json.write(group.toMap()).contains("Unobserved"))
    }

    @Test fun projectionDropsReferencesAndScopeWithoutMovingAncestorAttributes() {
        val scoped = mapOf("text" to mapOf("parameter" to "query"), "view_id" to "example:id/search", "role" to "input",
            "in" to mapOf("text" to "Private ancestor", "view_id" to "example:id/parent"), "index" to 5)
        val group = PhoneSkillPageKnowledge.project("background", all(exists(scoped), exists(second)))!!
        assertEquals("background", group.screen)
        assertEquals(setOf(first, second), group.selectors.toSet())
        val encoded = Json.write(group.toMap())
        for (discarded in listOf("parameter", "query", "ancestor", "parent", "index", "\"in\""))
            assertFalse(discarded, encoded.contains(discarded))
    }

    @Test fun emptyOrSingleProjectionsCannotBeCombinedAcrossSteps() {
        val empty = exists(mapOf("text" to mapOf("parameter" to "query"), "index" to 0,
            "in" to mapOf("text" to "Ancestor")))
        assertNull(PhoneSkillPageKnowledge.project("main", all(empty, exists(first))))
        assertNull(PhoneSkillPageKnowledge.project("main", all(exists(first), exists(first))))
        assertNull(PhoneSkillPageKnowledge.project("main", exists(first)))
        assertNull(PhoneSkillPageKnowledge.project("main", all(exists(first))))
        assertNull(PhoneSkillPageKnowledge.project("main", all(exists(second))))
    }

    @Test fun otherConditionsAndActionTargetsSupplyNoPositiveGroup() {
        val condition = all(exists(first), mapOf("gone" to second),
            mapOf("text_equals" to mapOf("on" to second, "text" to "Results")), mapOf("changed" to true))
        assertNull(PhoneSkillPageKnowledge.project("main", condition))
        assertNull(PhoneSkillPageKnowledge.project("main", mapOf("on" to first, "expect" to all(exists(first), exists(second)))))
    }

    @Test fun thePrivateFormatRoundTripsTheSetWithoutParameterObjects() {
        val group = PhoneSkillPageKnowledge.project("main", all(exists(first), exists(second)))!!
        val document = PhoneSkillPageKnowledge.document(mapOf("example.shop" to listOf(group, group)))
        val decoded = PhoneSkillPageKnowledge.decode(Json.parseStrict(Json.write(document)))
        assertEquals(PhoneSkillPageKnowledge.Knowledge(mapOf("example.shop" to listOf(group))), decoded)
    }
}
