package io.github.ccch1mneyyy.dsh_app.phone.a11y

internal class InjectionWindow(private val uptimeMillis: () -> Long) {
    @Volatile private var touchUntil = 0L
    @Volatile private var notificationUntil = 0L

    @Synchronized fun mark(durationMs: Long, dispatch: Boolean = false) {
        val now = uptimeMillis()
        touchUntil = maxOf(touchUntil, now + durationMs + 400)
        // SystemUI can deliver a notification choice after the touch has finished.
        if (dispatch) notificationUntil = now + 5_000
    }

    fun active() = uptimeMillis() < touchUntil

    fun blocksNotificationChoice() = uptimeMillis() < maxOf(touchUntil, notificationUntil)
}
