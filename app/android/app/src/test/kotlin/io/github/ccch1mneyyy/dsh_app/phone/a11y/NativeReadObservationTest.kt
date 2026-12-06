package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class NativeReadObservationTest {
    private val box = Box(0, 0, 100, 100)
    private fun frame(text: String, hint: String? = null, complete: Boolean = false): RuntimeFrame {
        val leaf = SubtreeRead(0)
        val windows = listOf(UiWindow(1, WindowKind.APP, "example.app", null, box,
            UiNode(className = "Button", text = text, hint = hint, bounds = box, clickable = true,
                subtreeReadComplete = leaf.complete)))
        val formatted = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 100, 100, false, windows))
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Example", "example.app"),
            formatted, ScreenFormat.observationKeys(windows), complete)
    }

    @Test fun longValuesRetainFixedSizeEvidenceWithoutIgnoringTheirTail() {
        val prefix = "甲".repeat(100_000)
        val before = frame(prefix + "A")
        val current = frame(prefix + "B")
        assertEquals(before.snapshot.text, current.snapshot.text)
        for (observed in listOf(before, current)) {
            val value = observed.formatted.nativeRead!!.nodes.single().value!!
            assertEquals(64, value.own.length)
            assertEquals(64, value.subtree!!.length)
            assertFalse(value.own.contains("甲"))
        }
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Changed, current, before))
    }

    @Test fun completeFramesKeepTheirExistingObservationContract() {
        val before = frame("Continue", hint = "first", complete = true)
        val current = frame("Continue", hint = "second", complete = true)
        assertEquals(before.observationKeys, current.observationKeys)
        assertNotEquals(before.formatted.nativeRead!!.nodes.single().value!!.own,
            current.formatted.nativeRead!!.nodes.single().value!!.own)
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Changed, current, before))
    }

    @Test fun digestFieldsPreserveNullBoundariesAndNativeCodeUnits() {
        fun digest(vararg values: Any?) = NativeReadObservation.digestFields(values.toList())
        assertNotEquals(digest(null), digest("null"))
        assertNotEquals(digest("a|b", "c"), digest("a", "b|c"))
        assertNotEquals(digest("\uD800"), digest("\uD801"))
        assertEquals(digest("same", true), digest("same", true))
    }

    @Test fun onlyUsableKeysSeenOnceRetainTheirOriginalNodesAndOrder() {
        val first = NativeReadObservation.Key(1, "example.app", box, "Button", "first")
        val second = first.copy(window = 2)
        val duplicate = first.copy(viewId = "duplicate")
        val triple = first.copy(viewId = "triple")
        val keys = listOf(triple, first, duplicate, first.copy(packageName = " "),
            triple.copy(), second, duplicate.copy(), first.copy(bounds = Box(0, 0, 0, 1)), triple.copy())
        val nodes = keys.map { NativeReadObservation.Node(it, -1, true) }
        val observed = NativeReadObservation(nodes, emptyMap())
        val unique = observed.uniqueNodes()
        assertEquals(listOf(first, second), unique.keys.toList())
        assertSame(nodes[1], unique[first])
        assertSame(nodes[5], unique[second])
    }

    @Test fun onlyProcessedChildSlotsCloseASubtree() {
        assertTrue(SubtreeRead(0).complete)
        assertFalse(SubtreeRead(1).complete)
        assertFalse(SubtreeRead(-1).complete)
        val missing = SubtreeRead(2).apply { child(true); child(false) }
        assertFalse(missing.complete)
        val invisible = SubtreeRead(1).apply { child(true) }
        assertTrue(invisible.complete)
        val truncated = SubtreeRead(2).apply { child(true) }
        assertFalse(truncated.complete)
    }
}
