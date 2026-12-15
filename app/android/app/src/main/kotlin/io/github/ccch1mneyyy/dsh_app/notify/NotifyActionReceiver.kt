package io.github.ccch1mneyyy.dsh_app.notify

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Inline action buttons on chat and live activity notifications (not exported: only our own PendingIntents reach it). */
class NotifyActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext
        when (intent.action) {
            LiveActivity.ACTION_LIVE_STOP -> LiveActivity.receiveStop(app, intent)
            LiveActivity.ACTION_LIVE_APPROVAL -> LiveActivity.receiveApproval(app, intent)
            else -> ChatNotifier(app).receiveAction(intent)
        }
    }
}
