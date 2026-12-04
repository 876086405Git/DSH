package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import io.github.ccch1mneyyy.dsh_app.phone.runtime.*
import org.junit.Assert.*
import org.junit.Test

class BackgroundPartialConditionsTest {
    private val screen = Box(0, 0, 400, 800)
    private val area = Box(0, 0, 400, 160)
    private val target = Box(20, 20, 380, 70)
    private val selector = PlanSelector.Literal(text = "Loading")
    private data class Sample(val frame: RuntimeFrame, val bytes: ByteArray)

    /** Already-copied child-slot outcomes, fed through the same tracker/codec/runtime adapter. */
    private fun sample(text: String?, regionRead: Boolean = true, count: Int? = null,
                       window: Int = 27, metadata: Boolean = true, scoped: Boolean = false,
                       moved: Boolean = false): Sample {
        fun closed(vararg children: Boolean) = SubtreeRead(children.size).apply { children.forEach(::child) }.complete
        val builder = NativeReadObservation.Builder()
        fun key(bounds: Box, type: String, id: String? = null) = NativeReadObservation.Key(window,
            "example.app", bounds, type, id)
        val root = builder.add(key(screen, "Layout", "root"), -1, closed(regionRead, false))
        val children = (if (text == null) 0 else 1) + (if (moved) 1 else 0)
        val regionSlots = SubtreeRead(children + if (regionRead) 0 else 1).apply { repeat(children) { child(true) } }
        val region = builder.add(key(area, "Layout", "status"), root, regionSlots.complete)
        val elementNodes = mutableListOf<Int>()
        val elements = mutableListOf<Element>()
        if (scoped) {
            elementNodes += region
            elements += Element(1, "列表", "Status", Region.TOP, packageName = "example.app",
                viewId = "status", isScrollable = true)
        }
        fun element(raw: String, bounds: Box, parent: Int) {
            elementNodes += builder.add(key(bounds, "Text"), parent, closed())
            elements += Element(elements.size + 1, "文本", BackgroundTree.label(raw, "", false, false, false),
                Region.TOP, indent = if (scoped && parent == region) 1 else 0, packageName = "example.app")
        }
        if (text != null) element(text, target, region)
        if (moved) element("Loading", Box(20, 80, 380, 130), region)
        val tail = builder.add(key(Box(0, 160, 400, 800), "Layout", "tail"), root, SubtreeRead(2).apply { child(true) }.complete)
        element("prefix", Box(20, 200, 380, 250), tail)
        val emitted = count ?: elements.size
        val bytes = checkNotNull(BackgroundReadObservation.encodePrefix(builder, elementNodes, emitted))
        val visible = elements.take(emitted)
        val facts = visible.map { BackgroundRuntime.Fact(it, false, false, false) }
        val public = BackgroundTree.render("b1", "Example", true, false, visible, true, false,
            overflow = elements.size - emitted, treeComplete = false)
        val frame = BackgroundRuntime.frame(ScreenSnapshot("b1", public, "Example", "example.app"), facts,
            false, elements.size - emitted, true, false,
            nativeRead = if (metadata) BackgroundReadObservation.decode(bytes, emitted) else null)
        return Sample(frame, bytes)
    }

    @Test fun realNativeWindowAndOwnValuesSurviveTheOptionalWire() {
        val before = sample("Loading")
        val after = sample("Ready")
        assertEquals(0, after.frame.formatted.elements.first().windowId) // Existing local grouping is unchanged.
        assertEquals(setOf(27), after.frame.formatted.nativeRead!!.nodes.map { it.key.window }.toSet())
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Changed, after.frame, before.frame))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Changed,
            sample("Ready", window = 28).frame, before.frame))
        assertFalse(after.bytes.toString(Charsets.UTF_8).contains("Ready"))
        assertTrue(after.frame.formatted.nativeRead!!.nodes.mapNotNull { it.value }.all { it.own.length == 64 })
    }

    @Test fun aClosedOriginalRegionCannotProveUnscopedGoneOnAPartialBackgroundFrame() {
        val before = sample("Loading").frame
        val after = sample(null).frame
        assertFalse(after.complete)
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(selector), after, before))
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(selector),
            sample(null, regionRead = false).frame, before))
    }

    @Test fun compactOmissionCannotProveUnscopedAbsence() {
        val before = sample("Loading").frame
        val omittedTarget = sample("Loading", count = 0).frame
        assertTrue(omittedTarget.formatted.elements.isEmpty())
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(selector), omittedTarget, before))
        val unrelatedOmission = sample(null, count = 0).frame
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(selector), unrelatedOmission, before))
    }

    @Test fun aCompleteExplicitScopeCanProveGoneDespiteAnUnreadOrOmittedSibling() {
        val before = sample("Loading", scoped = true).frame
        val scopedSelector = selector.copy(within = PlanSelector.Literal(viewId = "status", role = "list"))
        for (count in listOf(null, 1)) {
            val after = sample(null, count = count, scoped = true).frame
            assertFalse(after.complete)
            assertTrue(PhoneSelector.resolve(scopedSelector.within!!, after.formatted) is SelectorResolution.Found)
            assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Gone(scopedSelector), after, before))
            assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(scopedSelector),
                sample(null, regionRead = false, count = count, scoped = true).frame, before))
        }
    }

    @Test fun aMatchingRowMovedBeyondTheWirePrefixIsNotGoneFromItsList() {
        val before = sample("Loading", scoped = true).frame
        val scopedSelector = selector.copy(within = PlanSelector.Literal(viewId = "status", role = "list"))
        val after = sample("Ready", count = 2, scoped = true, moved = true).frame
        assertTrue(after.formatted.hidden > 0)
        assertTrue(PhoneSelector.resolve(scopedSelector.within!!, after.formatted) is SelectorResolution.Found)
        assertTrue(PhoneSelector.resolve(PlanSelector.Literal(text = "Ready"), after.formatted) is SelectorResolution.Found)
        assertEquals(SelectorResolution.NotFound, PhoneSelector.resolve(scopedSelector, after.formatted))
        assertTrue(PhoneSelector.resolve(scopedSelector,
            sample("Ready", scoped = true, moved = true).frame.formatted) is SelectorResolution.Found)
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Gone(scopedSelector), after, before))
    }

    @Test fun oldOrMalformedMetadataLeavesExistingVisibleFactsUsable() {
        val before = sample("Loading").frame
        val old = sample("Ready", metadata = false).frame
        assertEquals(ConditionCheck.Pending, RuntimeConditions.check(PlanCondition.Changed, old, before))
        assertEquals(ConditionCheck.Met, RuntimeConditions.check(PlanCondition.Exists(PlanSelector.Literal(text = "Ready")), old, null))
        val bytes = sample("Ready").bytes
        assertNull(BackgroundReadObservation.decode(bytes, 1))
        assertNull(BackgroundReadObservation.decode(byteArrayOf(0xC3.toByte(), 0x28), 0))
        assertNull(BackgroundReadObservation.decode(null, 0))
    }

    @Test fun malformedParentsOrOutputMappingsCannotBecomeCoverageEvidence() {
        val value = Json.parse(sample("Ready").bytes.toString(Charsets.UTF_8)) as List<*>
        val rows = (value[2] as List<*>).map { (it as List<*>).toMutableList() }.toMutableList()
        rows[0][0] = 0L // A cycle is not a traversal parent.
        assertNull(BackgroundReadObservation.decode(Json.write(listOf(value[0], value[1], rows, value[3])).toByteArray(), 2))
        assertNull(BackgroundReadObservation.decode(Json.write(listOf(value[0], value[1], value[2], listOf(2, 2))).toByteArray(), 2))
    }

    @Test fun repeatedNativeNamesHaveBoundedWireCostAtTheExistingNodeBudget() {
        val builder = NativeReadObservation.Builder()
        val rootRead = SubtreeRead(599).apply { repeat(599) { child(true) } }
        builder.add(NativeReadObservation.Key(27, "example.app", screen, "android.widget.FrameLayout", "example.app:id/list"),
            -1, rootRead.complete)
        for (index in 1 until 600) builder.add(NativeReadObservation.Key(27, "example.app",
            Box(0, index, 100, index + 1), "android.widget.TextView", "example.app:id/row"), 0, SubtreeRead(0).complete)
        val bytes = checkNotNull(BackgroundReadObservation.encodePrefix(builder, (1 until 600).toList(), 120))
        assertTrue(bytes.size < 64 * 1024)
        val decoded = checkNotNull(BackgroundReadObservation.decode(bytes, 120))
        assertEquals(600, decoded.nodes.size)
        assertEquals(120, decoded.elements.size)
        assertFalse(decoded.nodes[0].outputComplete)
        assertTrue(decoded.nodes[1].outputComplete)
        assertFalse(decoded.nodes[121].outputComplete)
    }
}
