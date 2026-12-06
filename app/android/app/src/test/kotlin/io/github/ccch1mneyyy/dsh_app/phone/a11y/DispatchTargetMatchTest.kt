package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.*
import org.junit.Test

class DispatchTargetMatchTest {
    private val display = Box(0, 0, 400, 800)
    private val original = Box(10, 20, 110, 60)
    private val moved = Box(20, 40, 120, 80)
    private val other = Box(20, 140, 120, 180)
    private fun button(label: String = "Continue", bounds: Box = original, viewId: String = "target", ref: Int = 1) =
        UiNode(ref = ref, className = "android.widget.Button", text = label, clickable = true,
            viewId = viewId, bounds = bounds)
    private fun window(vararg nodes: UiNode, id: Int = 7) = listOf(UiWindow(id, WindowKind.APP, "example.app", null,
        display, UiNode(bounds = display, children = nodes.toList())))
    private fun target(windows: List<UiWindow>) = ScreenFormat.format(ScreenInput("s1", "Example", "example.app",
        400, 800, false, windows, captureComplete = windows.all { it.root != null })).elements.first()
    private fun match(old: ScreenElement, current: List<UiWindow>) = DispatchTargetMatch.resolve(
        old.dispatchIdentity, old.bounds, ScreenFormat.index(current),
        previousMatchCount = old.dispatchIdentityCount, previousComplete = old.dispatchCaptureComplete,
        currentComplete = current.all { it.root != null }, identity = { it.element.dispatchIdentity },
        bounds = { it.bounds }, exact = { it.fingerprint == old.fingerprint })

    @Test fun anIncompletePublishedFrameCannotFollowAMovedTarget() {
        val incomplete = window(button()) + UiWindow(8, WindowKind.APP, "example.app", null, display, null)
        val old = target(incomplete)
        assertFalse(old.dispatchCaptureComplete)
        val result = match(old, window(button(bounds = moved)))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true), result)
        assertTrue(DispatchTargetMatch.refusal(result, old.label).contains("当前屏幕不完整"))
    }

    @Test fun anIncompleteDispatchFrameCannotFollowAMovedTarget() {
        val current = window(button(bounds = moved)) + UiWindow(8, WindowKind.APP, "example.app", null, display, null)
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true), match(target(window(button())), current))
    }

    @Test fun incompleteFramesStillPermitAnExactTargetAndRefuseAnUnseenOne() {
        val gap = UiWindow(8, WindowKind.APP, "example.app", null, display, null)
        val old = target(window(button()) + gap)
        assertTrue(match(old, window(button()) + gap) is DispatchTargetMatch.Result.Found)
        assertEquals(DispatchTargetMatch.Result.Ambiguous(0, incomplete = true), match(old, listOf(gap)))
    }

    @Test fun aUniqueNativeIdentityUsesTheNewBounds() {
        val old = target(window(button()))
        val result = match(old, window(button(bounds = moved))) as DispatchTargetMatch.Result.Found
        assertEquals(moved, result.target.bounds)
        assertEquals(moved, result.target.element.bounds)
        assertEquals(old.dispatchIdentity, result.target.element.dispatchIdentity)
    }

    @Test fun theExactTargetWinsEvenWhenAnotherIdenticalTargetMoved() {
        val previous = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false,
            window(button(), button(bounds = other, ref = 2)), captureComplete = true)).elements
        val old = previous.first()
        val result = match(old, window(button(), button(bounds = moved, ref = 2))) as DispatchTargetMatch.Result.Found
        assertEquals(1, result.target.ref)
        assertEquals(original, result.target.bounds)
    }

    @Test fun aRemainingMovedDuplicateCannotStandInForTheMissingOriginal() {
        val original = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false,
            window(button(), button(bounds = other, ref = 2)), captureComplete = true)).elements
        val result = match(original.first(), window(button(bounds = moved, ref = 2)))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, previousCount = 2), result)
        assertTrue(DispatchTargetMatch.refusal(result, "Continue").contains("原屏有 2 个"))
    }

    @Test fun twoMovedIdenticalTargetsCannotChooseAnArbitraryCopy() {
        val old = target(window(button()))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(2),
            match(old, window(button(bounds = moved), button(bounds = other, ref = 2))))
    }

    @Test fun aDifferentLabelAtTheOldPositionPreventsFollowingAReorderedRow() {
        val old = target(window(button()))
        assertEquals(DispatchTargetMatch.Result.Replaced("Cancel"),
            match(old, window(button("Cancel", viewId = "cancel"), button(bounds = other, ref = 2))))
    }

    @Test fun nativeWindowViewIdAndRoleRemainPartOfTheIdentity() {
        val old = target(window(button()))
        val changed = listOf(window(button(bounds = moved), id = 8), window(button(bounds = moved, viewId = "other")),
            window(UiNode(ref = 1, text = "Continue", viewId = "target", bounds = moved)))
        assertTrue(changed.map { match(old, it) }.all { it == DispatchTargetMatch.Result.Missing })
    }

    @Test fun checkedStateAndTheFullUnclippedNameCannotBorrowAnIdentity() {
        fun switch(checked: Boolean, bounds: Box) = UiNode(ref = 1, className = "android.widget.Switch",
            text = "Choice", viewId = "choice", clickable = true, checkable = true, checked = checked, bounds = bounds)
        val checked = match(target(window(switch(false, original))), window(switch(true, moved)))
        val name = "x".repeat(80)
        val old = target(window(button(name + "A")))
        val new = target(window(button(name + "B", bounds = moved)))
        assertEquals(old.label, new.label)
        assertNotEquals(old.dispatchIdentity!!.label, new.dispatchIdentity!!.label)
        assertEquals(DispatchTargetMatch.Result.Missing, checked)
        assertEquals(DispatchTargetMatch.Result.Missing, match(old, window(button(name + "B", bounds = moved))))
    }

    @Test fun inputContentsAreNotTheIdentityOfItsNamedField() {
        fun field(value: String, bounds: Box) = UiNode(ref = 1, className = "android.widget.EditText",
            hint = "Search", text = value, viewId = "query", editable = true, bounds = bounds)
        val old = target(window(field("old contents", original)))
        val result = match(old, window(field("new contents", moved))) as DispatchTargetMatch.Result.Found
        assertEquals("new contents", result.target.element.value)
        assertEquals(old.dispatchIdentity, result.target.element.dispatchIdentity)
        assertNotEquals(old.fullText, result.target.fullText)
    }

    private fun list(className: String = "android.widget.ListView", bounds: Box = original, ref: Int = 1) =
        UiNode(ref = ref, className = className, desc = "Results", viewId = "results", scrollable = true,
            scroll = Scroll.FORWARD, bounds = bounds, children = listOf(UiNode(ref = ref + 1000,
                className = "android.widget.TextView", text = "Row",
                bounds = Box(bounds.left + 2, bounds.top + 2, bounds.right - 2, bounds.bottom - 2))))

    @Test fun aDifferentNativeListClassCannotBorrowTheOldListIdentity() {
        val old = target(window(list()))
        for (className in listOf("androidx.viewpager.widget.ViewPager", "androidx.recyclerview.widget.RecyclerView"))
            for (bounds in listOf(original, moved)) {
                val current = window(list(className, bounds))
                assertEquals(ElementKind.LIST, target(current).kind)
                assertEquals(old.role, target(current).role)
                assertEquals(DispatchTargetMatch.Result.Missing, match(old, current))
            }
    }

    @Test fun differentListClassesHaveIndependentCountsAndTheSameClassCanMove() {
        val old = target(window(list(), list("androidx.recyclerview.widget.RecyclerView", other, 2)))
        assertEquals(1, old.dispatchIdentityCount)
        val found = match(old, window(list(bounds = moved),
            list("androidx.recyclerview.widget.RecyclerView", other, 2))) as DispatchTargetMatch.Result.Found
        assertEquals(moved, found.target.bounds)
        assertEquals(old.dispatchIdentity, found.target.element.dispatchIdentity)
    }

    @Test fun nativeListClassesDoNotWeakenDuplicateOrIncompleteMovementRules() {
        val duplicate = target(window(list(), list(bounds = other, ref = 2)))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, previousCount = 2),
            match(duplicate, window(list(bounds = moved))))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(2), match(target(window(list())),
            window(list(bounds = moved), list(bounds = other, ref = 2))))
        val gap = UiWindow(8, WindowKind.APP, "example.app", null, display, null)
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true),
            match(target(window(list()) + gap), window(list(bounds = moved))))
        assertEquals(DispatchTargetMatch.Result.Ambiguous(1, incomplete = true),
            match(target(window(list())), window(list(bounds = moved)) + gap))
        assertTrue(match(duplicate, window(list(), list(bounds = moved, ref = 2)) + gap)
            is DispatchTargetMatch.Result.Found)
    }

    @Test fun unknownNativeListClassAndOrdinaryButtonClassKeepTheirExistingBehavior() {
        assertTrue(match(target(window(list(""))), window(list("", moved))) is DispatchTargetMatch.Result.Found)
        val old = target(window(button()))
        val custom = UiNode(ref = 1, className = "example.CustomButton", text = "Continue", clickable = true,
            viewId = "target", bounds = moved)
        assertTrue(match(old, window(custom)) is DispatchTargetMatch.Result.Found)
    }
}
