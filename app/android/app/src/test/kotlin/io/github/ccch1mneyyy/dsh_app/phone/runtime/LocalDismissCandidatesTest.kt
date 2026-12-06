package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.*
import org.junit.Assert.*
import org.junit.Test

class LocalDismissCandidatesTest {
    private val bounds = Box(0, 0, 400, 800)
    private fun button(label: String, y: Int = 10, viewId: String? = null, description: String? = null,
                       clickable: Boolean = true, checkable: Boolean = false, role: String? = null,
                       editable: Boolean = false, password: Boolean = false, enabled: Boolean = true) = UiNode(
        text = label, className = "android.widget.Button", bounds = Box(10, y, 200, y + 30),
        clickable = clickable, checkable = checkable, roleHint = role, editable = editable,
        password = password, desc = description, viewId = viewId, enabled = enabled)

    private fun frame(vararg nodes: UiNode, secure: Boolean = false, secret: Boolean = false,
                      secondWindow: UiNode? = null): RuntimeFrame {
        val windows = listOfNotNull(UiWindow(1, WindowKind.APP, "example.app", null, bounds,
            UiNode(bounds = bounds, children = nodes.toList())), secondWindow?.let {
            UiWindow(2, WindowKind.APP, "example.app", null, bounds, it)
        })
        val formatted = ScreenFormat.format(ScreenInput("s1", "Example", "example.app", 400, 800, false, windows))
        return RuntimeFrame(ScreenSnapshot("s1", formatted.text, "Example", "example.app", secure = secure),
            formatted, emptyList(), true, hasSecretFields = secret)
    }

    @Test fun onlyTheEightCompleteLiteralNamesMatch() {
        for (label in listOf("跳过", "以后再说", "我知道了", "暂不升级", "Skip", "Not now", "Got it", "Remind me later")) {
            val current = frame(button(label))
            assertEquals(label, current.formatted.elements.single().label)
            assertSame(current.formatted.elements.single(), LocalDismissCandidates.find(current))
        }
        for (label in listOf("跳过广告", "我知道了并同意", "不要跳过", "skip", "SKIP", "确定", "关闭", "取消", "以后再说。")) {
            assertNull(label, LocalDismissCandidates.find(frame(button(label))))
        }
    }

    @Test fun textInputsListsAndCheckableControlsAreNotDismissalButtons() {
        assertNull(LocalDismissCandidates.find(frame(button("跳过", clickable = false))))
        assertNull(LocalDismissCandidates.find(frame(button("跳过", editable = true, description = "跳过"))))
        assertNull(LocalDismissCandidates.find(frame(button("跳过", checkable = true))))
        assertNull(LocalDismissCandidates.find(frame(UiNode(bounds = bounds, desc = "跳过", clickable = true,
            scrollable = true, children = listOf(button("ordinary"))))))
        for (role in listOf("switch", "checkbox", "radio"))
            assertNull(role, LocalDismissCandidates.find(frame(button("跳过", role = role))))
    }

    @Test fun sameOrDifferentDismissalNamesCannotChooseTheFirstMatch() {
        assertNull(LocalDismissCandidates.find(frame(button("跳过"), button("跳过", 100))))
        assertNull(LocalDismissCandidates.find(frame(button("跳过"), button("我知道了", 100))))
        assertNull(LocalDismissCandidates.find(frame(button("跳过"), secondWindow = button("跳过", 100))))
    }

    @Test fun unrelatedPageTextDoesNotCreateAnotherActionCandidate() {
        val current = frame(button("跳过"), button("普通内容", 100), button("跳过", 200, clickable = false))
        assertEquals(1, LocalDismissCandidates.find(current)?.id)
    }

    @Test fun anIncompleteCaptureCannotProveTheDisplayedCandidateIsUnique() {
        val complete = frame(button("Skip"))
        assertNotNull(LocalDismissCandidates.find(complete))
        assertNull(LocalDismissCandidates.find(complete.copy(complete = false)))
    }

    @Test fun aClippedFormatCannotProveTheDisplayedCandidateIsUnique() {
        val current = frame(button("Skip"), *List(100) { index ->
            button("Detail $index " + "x".repeat(55), 100 + index * 4)
        }.toTypedArray(), button("Got it", 600))
        assertTrue(current.complete)
        assertTrue(current.formatted.hidden > 0)
        assertEquals("Skip", current.formatted.elements.first().label)
        assertNull(LocalDismissCandidates.find(current))
    }

    @Test fun disabledControlsCannotEndTheWaitBeforeTheyBecomeAvailable() {
        val disabled = frame(button("Skip", enabled = false))
        assertTrue(disabled.snapshot.text.contains("不可用"))
        assertFalse(disabled.formatted.elements.single().enabled)
        assertNull(LocalDismissCandidates.find(disabled))
        assertNotNull(LocalDismissCandidates.find(frame(button("Skip"))))
    }

    @Test fun sensitiveViewIdsAndDescriptionsNeverReceiveAnAutomaticTap() {
        for (id in listOf("example.app:id/btn_authorize", "example.app:id/payButton", "example.app:id/et_pwd"))
            assertNull(id, LocalDismissCandidates.find(frame(button("我知道了", viewId = id))))
        for (description in listOf("同意", "支付", "verification code"))
            assertNull(description, LocalDismissCandidates.find(frame(button("跳过", description = description))))
        assertNotNull(LocalDismissCandidates.find(frame(button("跳过", viewId = "example.app:id/buyer_hint"))))
    }

    @Test fun descriptionClippingCannotHideTheNativeSensitiveVerdict() {
        val current = frame(button("Skip", description = "x".repeat(1000) + " 支付"))
        val element = current.formatted.elements.single()
        assertFalse(element.description.orEmpty().contains("支付"))
        assertFalse(element.nativeDismissAllowed)
        assertNull(element.sensitiveWord)
        assertNull(LocalDismissCandidates.find(current))
    }

    @Test fun aSecretOrProtectedCaptureCannotYieldADismissal() {
        assertNull(LocalDismissCandidates.find(frame(button("跳过"), secure = true)))
        val hidden = frame(button("跳过")).let { it.copy(snapshot = it.snapshot.copy(hidden = true)) }
        assertNull(LocalDismissCandidates.find(hidden))
        assertNull(LocalDismissCandidates.find(frame(button("跳过"), secret = true)))
        assertNull(LocalDismissCandidates.find(frame(button("跳过", password = true))))
    }

    @Test fun sensitiveMergedContentIsNotHiddenByAShortButtonName() {
        val node = UiNode(text = "跳过", className = "android.widget.Button", clickable = true, bounds = bounds,
            children = listOf(UiNode(scrollable = true, bounds = Box(10, 20, 200, 100),
                children = listOf(UiNode(text = "同意", bounds = Box(10, 20, 200, 50))))))
        val current = frame(node)
        assertEquals("跳过", current.formatted.elements.first().label)
        assertNull(LocalDismissCandidates.find(current))
    }
}
