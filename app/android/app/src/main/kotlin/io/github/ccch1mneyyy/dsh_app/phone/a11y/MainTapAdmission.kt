package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.ActionResult
import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.runtime.LocalDismissCandidates
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame

/** Admission shared by the node, ancestor and coordinate exits of a numbered tap. */
internal class MainTapAdmission<N : Any>(
    private val localDismiss: Boolean,
    private val target: ScreenElement,
    private val nativeTarget: N,
    private val originalSources: Set<String>,
    private val withCapture: ((RuntimeFrame, N?) -> Boolean) -> Boolean,
    private val allowed: (Set<String>) -> Boolean,
) {
    fun permits(dispatchNode: N?): Boolean {
        if (!localDismiss) return allowed(originalSources)
        return withCapture { frame, native ->
            val current = LocalDismissCandidates.find(frame)
            current != null && current.fingerprint == target.fingerprint && current.packageName == target.packageName &&
                native != null && native == nativeTarget && (dispatchNode == null || dispatchNode == native) &&
                allowed(frame.snapshot.readPackages + listOfNotNull(frame.snapshot.packageName))
        }
    }
}

/** A rejected tap can carry only the fresh capture that actually rejected dispatch. */
internal fun undispatchedMainTap(long: Boolean, refusalScreen: ScreenSnapshot?): ActionResult {
    // l10n:keep-begin native tap refusal
    val action = if (long) "长按" else "点击"
    val next = if (refusalScreen == null) "本次未取得新读屏，请先用 screen 读取当前屏幕后重新选择。"
        else "请按本次读屏重新选择。"
    return ActionResult(false, "这次${action}没有发出。$next", refusalScreen).beforeWrite()
    // l10n:keep-end
}
