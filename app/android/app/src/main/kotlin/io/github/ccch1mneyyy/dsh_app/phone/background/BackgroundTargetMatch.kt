package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.a11y.Box
import io.github.ccch1mneyyy.dsh_app.phone.a11y.DispatchTargetMatch
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ElementKind
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhoneSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector
import io.github.ccch1mneyyy.dsh_app.phone.runtime.SelectorResolution

/** Ordinary native element identities. These fields never grant screenshot coordinates. */
internal object BackgroundTargetMatch {
    const val VERSION = 2
    data class Native(val windowId: Int, val bounds: ElementBounds, val checked: Boolean?, val labelHash: String,
                      val identityCount: Int, val complete: Boolean, val className: String)
    data class Reference(val identity: DispatchTargetMatch.Identity, val bounds: Box)

    fun native(count: Int, value: (String) -> Any?): List<Native>? {
        if (value(Proto.ELEMENT_MATCH_VERSION) != VERSION || count < 0) return null
        val windows = (value(Proto.A_WINDOW_ID) as? IntArray)?.takeIf { it.size == count } ?: return null
        val bounds = (value(Proto.A_NATIVE_BOUNDS) as? IntArray)?.takeIf { it.size.toLong() == count.toLong() * 4 } ?: return null
        val checked = (value(Proto.A_CHECKED) as? IntArray)?.takeIf { it.size == count && it.all { state -> state in -1..1 } } ?: return null
        val labels = (value(Proto.A_LABEL_HASH) as? Array<*>)?.takeIf { it.size == count && it.all { hash -> hash is String } } ?: return null
        val counts = (value(Proto.A_MATCH_COUNT) as? IntArray)?.takeIf { it.size == count && it.all { matches -> matches > 0 } } ?: return null
        val classes = (value(Proto.A_CLASS_NAME) as? Array<*>)?.takeIf { it.size == count && it.all { name -> name is String } } ?: return null
        return List(count) { index -> Native(windows[index],
            ElementBounds(bounds[index * 4], bounds[index * 4 + 1], bounds[index * 4 + 2], bounds[index * 4 + 3]),
            checked[index].takeUnless { it == -1 }?.let { it == 1 }, labels[index] as String, counts[index],
            value(Proto.TREE_COMPLETE) == true, classes[index] as String) }
    }

    fun identityCounts(elements: List<Element>): IntArray {
        val identities = elements.map { checkNotNull(reference(it)).identity }
        val counts = identities.groupingBy { it }.eachCount()
        return IntArray(elements.size) { counts.getValue(identities[it]) }
    }

    fun reference(element: Element): Reference? {
        val window = element.nativeWindowId ?: return null
        val bounds = element.nativeBounds ?: return null
        val labelHash = element.nativeLabelHash ?: return null
        return Reference(DispatchTargetMatch.Identity(window,
            when { element.isEditable -> ElementKind.INPUT; element.isScrollable -> ElementKind.LIST; else -> ElementKind.ITEM },
            element.role, element.viewId, element.label, element.nativeChecked, labelHash,
            listClassName = element.nativeClassName.orEmpty().takeIf { !element.isEditable && element.isScrollable }),
            Box(bounds.left, bounds.top, bounds.right, bounds.bottom))
    }

    /** The old three fields remain usable by peers that do not transmit native identities. */
    fun request(element: Element, original: List<Element>): Map<String, Any?> = linkedMapOf<String, Any?>(
        Proto.ELEMENT to element.id, Proto.EXPECT_ROLE to element.role, Proto.EXPECT_LABEL to element.label,
    ).apply {
        element.viewId?.let { put(Proto.EXPECT_VIEW_ID, it) }
        reference(element)?.let { native ->
            put(Proto.ELEMENT_MATCH_VERSION, VERSION)
            put(Proto.EXPECT_WINDOW_ID, native.identity.windowId)
            put(Proto.EXPECT_KIND, native.identity.kind.name)
            native.identity.listClassName?.let { put(Proto.EXPECT_CLASS_NAME, it) }
            put(Proto.EXPECT_CHECKED, native.identity.checked?.let { if (it) 1 else 0 } ?: -1)
            put(Proto.EXPECT_MATCH_COUNT, element.nativeIdentityCount ?: original.count { reference(it)?.identity == native.identity })
            put(Proto.EXPECT_LABEL_HASH, native.identity.labelHash)
            put(Proto.EXPECT_CAPTURE_COMPLETE, if (element.nativeCaptureComplete) 1 else 0)
            put(Proto.EXPECT_BOUNDS, with(native.bounds) { intArrayOf(left, top, right, bottom) })
        }
    }

    fun expected(value: (String) -> Any?): Reference? {
        if (value(Proto.ELEMENT_MATCH_VERSION) != VERSION) return null
        val window = value(Proto.EXPECT_WINDOW_ID) as? Int ?: return null
        val bounds = (value(Proto.EXPECT_BOUNDS) as? IntArray)?.takeIf { it.size == 4 } ?: return null
        val kind = ElementKind.entries.firstOrNull { it.name == value(Proto.EXPECT_KIND) } ?: return null
        val className = if (kind == ElementKind.LIST) value(Proto.EXPECT_CLASS_NAME) as? String ?: return null else null
        val checked = (value(Proto.EXPECT_CHECKED) as? Int)?.takeIf { it in -1..1 } ?: return null
        val role = value(Proto.EXPECT_ROLE) as? String ?: return null
        val label = value(Proto.EXPECT_LABEL) as? String ?: return null
        val labelHash = value(Proto.EXPECT_LABEL_HASH) as? String ?: return null
        return Reference(DispatchTargetMatch.Identity(window, kind, role, value(Proto.EXPECT_VIEW_ID) as? String,
            label, checked.takeUnless { it == -1 }?.let { it == 1 }, labelHash, className), Box(bounds[0], bounds[1], bounds[2], bounds[3]))
    }

    fun resolve(value: (String) -> Any?, current: List<Element>, complete: Boolean): DispatchTargetMatch.Result<Element> {
        if (value(Proto.ELEMENT_MATCH_VERSION) != null) {
            val previous = expected(value) ?: return DispatchTargetMatch.Result.Missing
            val native = current.filter { reference(it) != null }
            return DispatchTargetMatch.resolve(previous.identity, previous.bounds, native,
                previousMatchCount = value(Proto.EXPECT_MATCH_COUNT) as? Int ?: 0,
                previousComplete = value(Proto.EXPECT_CAPTURE_COMPLETE) == 1, currentComplete = complete,
                identity = { reference(it)?.identity }, bounds = { checkNotNull(reference(it)).bounds },
                exact = { reference(it) == previous })
        }
        val index = value(Proto.ELEMENT) as? Int ?: return DispatchTargetMatch.Result.Missing
        val candidate = current.getOrNull(index - 1) ?: return DispatchTargetMatch.Result.Missing
        val role = value(Proto.EXPECT_ROLE) as? String
        val label = value(Proto.EXPECT_LABEL) as? String
        val viewId = value(Proto.EXPECT_VIEW_ID) as? String
        return if ((role == null || role == candidate.role) && (label == null || label == candidate.label) &&
            (viewId == null || viewId == candidate.viewId)) DispatchTargetMatch.Result.Found(candidate)
        else DispatchTargetMatch.Result.Missing
    }

    /** Record only the actual matched fact in this complete output, never the request's old index. */
    fun canonical(selected: Element, facts: List<BackgroundRuntime.Fact>, packageName: String,
                  complete: Boolean, omitted: Int): Element {
        if (facts.getOrNull(selected.id - 1)?.element != selected) return selected
        val frame = BackgroundRuntime.frame(ScreenSnapshot("b0", "", null, packageName), facts, complete, omitted, null, null)
        if (!frame.complete || !frame.targetComplete || frame.formatted.hidden != 0) return selected
        val bound = PhoneSelector.resolve(PlanSelector.Id(frame.snapshot.id, selected.id),
            frame.formatted, frame.snapshot.id) as? SelectorResolution.Found ?: return selected
        if (bound.element.id != selected.id) return selected
        return selected.copy(selectorRecordable = bound.recordable, selectorResolved = bound.resolved,
            selectorResolvedRecordable = bound.recordable)
    }

    fun literal(selector: PlanSelector.Literal, facts: List<BackgroundRuntime.Fact>, packageName: String,
                complete: Boolean, omitted: Int): DispatchTargetMatch.Result<Element> {
        val frame = BackgroundRuntime.frame(ScreenSnapshot("b0", "", null, packageName), facts, complete, omitted, null, null)
        val covered = frame.complete && frame.formatted.hidden == 0
        return when (val selected = PhoneSelector.resolve(selector, frame.formatted, complete = covered)) {
            is SelectorResolution.Found -> {
                val bound = PhoneSelector.resolve(PlanSelector.Id(frame.snapshot.id, selected.element.id),
                    frame.formatted, frame.snapshot.id) as SelectorResolution.Found
                DispatchTargetMatch.Result.Found(facts[selected.element.id - 1].element.copy(
                    selectorRecordable = selected.recordable, selectorResolved = bound.resolved,
                    selectorResolvedRecordable = bound.recordable))
            }
            is SelectorResolution.Ambiguous -> DispatchTargetMatch.Result.Ambiguous(selected.candidates.size,
                selected.candidates, incomplete = !covered)
            SelectorResolution.NotFound -> DispatchTargetMatch.Result.Missing
        }
    }
}
