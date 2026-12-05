package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class NativeNotificationScrollTest {
    private val system = ProtectedPages.SYSTEM_UI
    private val own = "example.own"
    private val area = Box(0, 0, 400, 800)
    private val first = Box(0, 80, 400, 150)
    private val second = Box(0, 170, 400, 240)

    private fun row(ref: Int, box: Box, child: UiNode) =
        UiNode(ref = ref, packageName = system, scrollable = true, bounds = box,
            viewId = "com.android.systemui:id/expandableNotificationRow", children = listOf(child))
    private fun list(ref: Int, vararg children: UiNode, pkg: String? = system, scrollable: Boolean = true) =
        UiNode(ref = ref, packageName = pkg, scrollable = scrollable, bounds = area, children = children.toList())
    private fun window(id: Int, root: UiNode) = UiWindow(id, WindowKind.SYSTEM, system, null, area, root)
    private fun allows(windows: List<UiWindow>, ref: Int) =
        ProtectedPages.nativeNotificationListAllowsScroll(windows, own, ref, area)

    @Test fun listCanMoveMultipleOwnedRowsWithoutActingOnARowOrItsControl() {
        val part = UiNode(ref = 3, bounds = first, packageName = system, scrollable = true, notificationMarker = true)
        val other = UiNode(ref = 5, bounds = second, packageName = own)
        val windows = listOf(window(1, list(1, row(2, first, part), row(4, second, other))))
        assertTrue(ProtectedPages.ownNotificationIn(windows, own, area))
        assertTrue(allows(windows, 1))
        assertFalse(allows(windows, 2))
        assertFalse(allows(windows, 3))
        assertFalse(allows(windows, 5))
    }

    @Test fun centreCoveredByAnOwnedRowAllowsOnlyTheContainingNativeList() {
        val centre = Box(0, 350, 400, 450)
        val marker = UiNode(ref = 3, bounds = centre, packageName = own)
        val moving = window(1, list(1, row(2, centre, marker)))
        fun blocked(ref: Int, nativeScroll: Boolean, windows: List<UiWindow> = listOf(moving)) =
            ProtectedPages.ownNotificationBlocksTarget(windows, own, ref, area, nativeScroll)

        assertFalse(blocked(1, true))
        assertTrue(blocked(1, false))
        assertTrue(blocked(2, true))
        assertTrue(blocked(3, true))
        val overlay = window(2, row(4, centre, UiNode(bounds = centre, packageName = own)))
        assertTrue(blocked(1, true, listOf(moving, overlay)))
    }

    @Test fun overlappingRowFromAnotherWindowAndUnattachedMarkersStayProtected() {
        val child = UiNode(bounds = first, notificationMarker = true)
        val moving = window(1, list(1, row(2, first, child)))
        val separate = window(2, row(3, second, UiNode(bounds = second, packageName = own)))
        assertFalse(allows(listOf(moving, separate), 1))
        assertFalse(allows(listOf(window(1, list(1, row(2, first, child), UiNode(bounds = second, packageName = own)))), 1))
    }

    @Test fun onlyAFullyReadFullScreenShadeCanCoverAnOmittedWindow() {
        val root = UiNode(bounds = area, subtreeReadComplete = true)
        fun covers(bounds: Box = area, tree: UiNode? = root, kind: WindowKind = WindowKind.SYSTEM,
                   pkg: String = system, receiverId: Int = 7): Boolean =
            ProtectedPages.completeFullScreenShade(listOf(UiWindow(7, kind, pkg, null, bounds, tree)), receiverId, area)

        assertTrue(covers())
        assertFalse(covers(bounds = Box(0, 0, 400, 799)))
        assertFalse(covers(tree = UiNode(bounds = area, subtreeReadComplete = false)))
        assertFalse(covers(tree = null))
        assertFalse(covers(receiverId = 8))
        assertFalse(covers(kind = WindowKind.APP))
        assertFalse(covers(pkg = own))
        assertFalse(ProtectedPages.completeFullScreenShade(listOf(window(7, root), window(8, root)), 7, area))
    }

    @Test fun onlyATrustedScrollableNotificationContainerCanMoveRows() {
        val r = row(2, first, UiNode(bounds = first, packageName = own))
        assertFalse(allows(listOf(window(1, list(1, r, pkg = "other.app"))), 1))
        assertFalse(allows(listOf(window(1, list(1, r, scrollable = false))), 1))
        assertFalse(allows(listOf(window(1, list(1, UiNode(text = "Notification list", bounds = area)))), 1))
        assertFalse(allows(listOf(window(1, list(1, r))), 99))
    }
}
