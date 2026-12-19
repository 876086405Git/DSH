package io.github.ccch1mneyyy.dsh_app.root

import android.app.Activity
import android.app.Dialog
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.Window
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.AppVisibility
import io.github.ccch1mneyyy.dsh_app.phone.PromptInputPolicy
import io.github.ccch1mneyyy.dsh_app.phone.a11y.injectGuard
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Independent high-risk native confirmation card for UID 0 requests.
 *
 * Completely decoupled from PhoneControl / accessibility tasks, while reusing [injectGuard]
 * and [PromptInputPolicy] so phone-control accessibility can never self-approve a root prompt.
 * Enforces FLAG_SECURE, filterTouchesWhenObscured, 600ms arming delay, and immediate rejection
 * when the screen is off or locked.
 */
class RootConfirmation(
    private val app: Context,
    private val main: Handler = Handler(Looper.getMainLooper()),
    private val lockedProvider: () -> Boolean = { defaultIsLocked(app) },
) {
    enum class Outcome { ALLOWED, DENIED, LOCKED, TIMEOUT, CANCELLED, UNAVAILABLE }

    data class Request(
        val client: String,
        val detail: String,
        val timeoutMs: Long = DEFAULT_TIMEOUT_MS,
    )

    private class Pending(
        val request: Request,
        val deadlineElapsed: Long,
        val answer: CompletableFuture<Outcome> = CompletableFuture(),
    ) {
        val finished = AtomicBoolean(false)
        var dialog: Dialog? = null
        var countdown: Runnable? = null

        fun complete(outcome: Outcome) {
            if (finished.compareAndSet(false, true)) {
                answer.complete(outcome)
            }
        }
    }

    private val queueGuard = Any()
    @Volatile private var activity: Activity? = null
    // Only accessed on the main thread.
    private var active: Pending? = null

    fun attachActivity(next: Activity?) {
        activity = next
        main.post {
            val current = active ?: return@post
            if (next != null && current.dialog == null && !current.finished.get()) {
                tryShowDialogOnMain(current, next)
            } else if (next == null && current.dialog != null) {
                dismissDialogOnly(current)
            }
        }
    }

    fun onActivityResumed(resumed: Activity) {
        activity = resumed
        main.post {
            val current = active ?: return@post
            if (current.dialog == null && !current.finished.get()) {
                tryShowDialogOnMain(current, resumed)
            }
        }
    }

    fun confirm(request: Request, stillWanted: () -> Boolean = { true }): Outcome {
        if (Looper.myLooper() == Looper.getMainLooper()) return Outcome.UNAVAILABLE
        if (lockedProvider()) return Outcome.LOCKED
        if (!stillWanted()) return Outcome.CANCELLED

        val timeoutMs = request.timeoutMs.coerceIn(5_000L, MAX_TIMEOUT_MS)
        val pending = Pending(request, SystemClock.elapsedRealtime() + timeoutMs)

        synchronized(queueGuard) {
            if (lockedProvider()) return Outcome.LOCKED
            if (!stillWanted()) return Outcome.CANCELLED
            main.post { startOnMain(pending, stillWanted) }

            return try {
                val deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(timeoutMs + 500L)
                while (!pending.answer.isDone) {
                    if (lockedProvider()) {
                        pending.complete(Outcome.LOCKED)
                        break
                    }
                    if (!stillWanted()) {
                        pending.complete(Outcome.CANCELLED)
                        break
                    }
                    val remaining = deadline - System.nanoTime()
                    if (remaining <= 0L) {
                        pending.complete(Outcome.TIMEOUT)
                        break
                    }
                    try {
                        return pending.answer.get(minOf(remaining, TimeUnit.MILLISECONDS.toNanos(250L)), TimeUnit.NANOSECONDS)
                    } catch (_: java.util.concurrent.TimeoutException) {
                        // Re-check lock / caller cancellation periodically while waiting.
                    }
                }
                pending.answer.getNow(Outcome.TIMEOUT)
            } catch (_: InterruptedException) {
                pending.complete(Outcome.CANCELLED)
                Thread.currentThread().interrupt()
                Outcome.CANCELLED
            } finally {
                pending.complete(Outcome.CANCELLED)
                main.post { cleanupOnMain(pending) }
            }
        }
    }

    fun cancelAll() {
        main.post {
            val current = active ?: return@post
            current.complete(Outcome.CANCELLED)
            cleanupOnMain(current)
        }
    }

    private fun startOnMain(pending: Pending, stillWanted: () -> Boolean) {
        if (pending.finished.get()) return
        if (lockedProvider()) {
            pending.complete(Outcome.LOCKED)
            return
        }
        if (!stillWanted()) {
            pending.complete(Outcome.CANCELLED)
            return
        }
        active?.let {
            it.complete(Outcome.CANCELLED)
            cleanupOnMain(it)
        }
        active = pending
        val host = activity
        if (host != null && isUsableForeground(host)) {
            tryShowDialogOnMain(pending, host)
        } else {
            postBackgroundNotification(pending.request.client)
            // Poll briefly in case the user taps the notification and resumes MainActivity.
            val poll = object : Runnable {
                override fun run() {
                    if (pending.finished.get() || active !== pending) return
                    if (lockedProvider()) {
                        pending.complete(Outcome.LOCKED)
                        cleanupOnMain(pending)
                        return
                    }
                    if (!stillWanted()) {
                        pending.complete(Outcome.CANCELLED)
                        cleanupOnMain(pending)
                        return
                    }
                    val nextHost = activity ?: MainActivity.current?.get()
                    if (nextHost != null && isUsableForeground(nextHost) && pending.dialog == null) {
                        tryShowDialogOnMain(pending, nextHost)
                        return
                    }
                    if (SystemClock.elapsedRealtime() >= pending.deadlineElapsed) {
                        pending.complete(Outcome.TIMEOUT)
                        cleanupOnMain(pending)
                        return
                    }
                    main.postDelayed(this, 200L)
                }
            }
            main.postDelayed(poll, 200L)
        }
    }

    private fun tryShowDialogOnMain(pending: Pending, host: Activity) {
        if (pending.finished.get() || active !== pending) return
        if (!isUsableForeground(host)) return
        cancelBackgroundNotification()
        val dialog = Dialog(host)
        try {
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
            dialog.setContentView(buildCard(host, pending))
            dialog.setCanceledOnTouchOutside(false)
            dialog.setOnCancelListener {
                pending.complete(Outcome.DENIED)
                cleanupOnMain(pending)
            }
            dialog.window?.apply {
                setBackgroundDrawableResource(android.R.color.transparent)
                addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
            dialog.show()
            dialog.window?.setLayout(
                minOf(host.resources.displayMetrics.widthPixels - dp(host, 24), dp(host, 472)),
                WindowManager.LayoutParams.WRAP_CONTENT,
            )
            pending.dialog = dialog
        } catch (_: Exception) {
            runCatching { dialog.dismiss() }
            pending.complete(Outcome.UNAVAILABLE)
            cleanupOnMain(pending)
        }
    }

    private fun buildCard(ctx: Context, pending: Pending): View {
        val dark = ctx.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val bg = if (dark) 0xFF232730.toInt() else 0xFFFBFCFF.toInt()
        val ink = if (dark) 0xFFE6E9F0.toInt() else 0xFF1E232E.toInt()
        val danger = if (dark) 0xFFE57373.toInt() else 0xFFC62828.toInt()
        val onDanger = if (dark) 0xFF1F0808.toInt() else Color.WHITE

        val card = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(ctx, 18), dp(ctx, 16), dp(ctx, 18), dp(ctx, 16))
            background = GradientDrawable().apply {
                setColor(bg)
                cornerRadius = dp(ctx, 20).toFloat()
            }
            filterTouchesWhenObscured = true
        }
        card.addView(
            TextView(ctx).apply {
                text = AppStrings.get(ctx, R.string.root_confirm_title)
                textSize = 15f
                setTextColor(danger)
                typeface = Typeface.DEFAULT_BOLD
                setPadding(0, 0, 0, dp(ctx, 8))
            },
        )

        val content = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        content.addView(
            TextView(ctx).apply {
                text = pending.request.detail.take(8192)
                textSize = 15f
                setTextColor(ink)
                setLineSpacing(0f, 1.2f)
                setPadding(0, 0, 0, dp(ctx, 12))
            },
        )
        val remainingView = TextView(ctx).apply {
            textSize = 12f
            setTextColor(ink)
            setPadding(0, 0, 0, dp(ctx, 12))
        }
        content.addView(remainingView)

        val tick = object : Runnable {
            override fun run() {
                if (pending.finished.get()) return
                val remMs = (pending.deadlineElapsed - SystemClock.elapsedRealtime()).coerceAtLeast(0L)
                remainingView.text = AppStrings.get(ctx, R.string.root_confirm_remaining, ((remMs + 999L) / 1000L).toInt())
                if (remMs > 0L) main.postDelayed(this, 500L)
            }
        }
        pending.countdown = tick
        tick.run()

        val armedAt = SystemClock.elapsedRealtime() + ARM_DELAY_MS
        val live = { !pending.finished.get() && active === pending && !lockedProvider() }

        val allowButton = GuardedButton(ctx, armedAt, live).apply {
            text = AppStrings.get(ctx, R.string.root_confirm_allow_once)
            textSize = 15f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(onDanger)
            minimumHeight = dp(ctx, 48)
            minimumWidth = dp(ctx, 48)
            setPadding(dp(ctx, 16), dp(ctx, 10), dp(ctx, 16), dp(ctx, 10))
            background = RippleDrawable(
                ColorStateList.valueOf(0x33FFFFFF),
                GradientDrawable().apply {
                    cornerRadius = dp(ctx, 14).toFloat()
                    setColor(danger)
                },
                null,
            )
            setOnClickListener {
                pending.complete(Outcome.ALLOWED)
                cleanupOnMain(pending)
            }
        }
        val denyButton = GuardedButton(ctx, armedAt, live).apply {
            text = AppStrings.get(ctx, R.string.root_confirm_reject)
            textSize = 15f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(ink)
            minimumHeight = dp(ctx, 48)
            minimumWidth = dp(ctx, 48)
            setPadding(dp(ctx, 16), dp(ctx, 10), dp(ctx, 16), dp(ctx, 10))
            background = RippleDrawable(
                ColorStateList.valueOf(if (dark) 0x22FFFFFF else 0x22000000),
                GradientDrawable().apply {
                    cornerRadius = dp(ctx, 14).toFloat()
                    setColor(bg)
                    setStroke(dp(ctx, 1), ink)
                },
                null,
            )
            setOnClickListener {
                pending.complete(Outcome.DENIED)
                cleanupOnMain(pending)
            }
        }
        val lp = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT,
        ).apply { topMargin = dp(ctx, 8) }
        content.addView(allowButton, lp)
        content.addView(denyButton, LinearLayout.LayoutParams(lp))

        val maxH = (ctx.resources.displayMetrics.heightPixels * 0.72).toInt().coerceAtLeast(dp(ctx, 80))
        card.addView(
            object : ScrollView(ctx) {
                override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                    val limit = minOf(
                        maxH,
                        if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.UNSPECIFIED) maxH
                        else MeasureSpec.getSize(heightMeasureSpec),
                    )
                    super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(limit, MeasureSpec.AT_MOST))
                }
            }.apply {
                addView(content)
                isFillViewport = false
            },
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT),
        )
        return card
    }

    private fun postBackgroundNotification(client: String) {
        val nm = app.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        if (!nm.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_CONFIRM,
                    AppStrings.get(app, R.string.root_confirm_channel),
                    NotificationManager.IMPORTANCE_HIGH,
                ),
            )
        }
        val intent = Intent(app, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pi = PendingIntent.getActivity(
            app,
            NOTIFY_CONFIRM_ID,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(app, CHANNEL_CONFIRM)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(app)
        }
        nm.notify(
            NOTIFY_CONFIRM_ID,
            builder.setSmallIcon(R.drawable.ic_stat_dsh)
                .setContentTitle(AppStrings.get(app, R.string.root_confirm_notify_title))
                .setContentText(AppStrings.get(app, R.string.root_confirm_notify_text, client))
                .setContentIntent(pi)
                .setAutoCancel(true)
                .build(),
        )
    }

    private fun cancelBackgroundNotification() {
        runCatching {
            val nm = app.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            nm.cancel(NOTIFY_CONFIRM_ID)
        }
    }

    private fun dismissDialogOnly(pending: Pending) {
        pending.countdown?.let { main.removeCallbacks(it) }
        pending.countdown = null
        pending.dialog?.let { runCatching { it.dismiss() } }
        pending.dialog = null
    }

    private fun cleanupOnMain(pending: Pending) {
        dismissDialogOnly(pending)
        if (active === pending) {
            active = null
            cancelBackgroundNotification()
        }
    }

    private fun isUsableForeground(host: Activity): Boolean =
        !host.isFinishing && !host.isDestroyed && (AppVisibility.isResumed(host) || MainActivity.inForeground)

    private fun dp(ctx: Context, value: Int) = (ctx.resources.displayMetrics.density * value).toInt()

    private class GuardedButton(
        ctx: Context,
        private val armedAt: Long,
        private val live: () -> Boolean,
    ) : TextView(ctx) {
        private val a11y = ctx.getSystemService(AccessibilityManager::class.java)
        private var rejected = false

        init {
            filterTouchesWhenObscured = true
            isClickable = true
            isFocusable = true
            gravity = Gravity.CENTER
        }

        override fun dispatchTouchEvent(event: MotionEvent): Boolean {
            if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                val obscured = event.flags and (
                    MotionEvent.FLAG_WINDOW_IS_OBSCURED or MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED
                ) != 0
                rejected = !PromptInputPolicy.allows(
                    SystemClock.elapsedRealtime(),
                    armedAt,
                    live(),
                    injectGuard.active(),
                    obscured,
                )
            }
            if (rejected) {
                if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) {
                    isPressed = false
                }
                return true
            }
            return super.dispatchTouchEvent(event)
        }

        override fun performClick(): Boolean {
            if (!PromptInputPolicy.allows(SystemClock.elapsedRealtime(), armedAt, live(), injectGuard.active(), false)) {
                return false
            }
            return super.performClick()
        }

        override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
            if ((action == AccessibilityNodeInfo.ACTION_CLICK || action == AccessibilityNodeInfo.ACTION_LONG_CLICK) &&
                (!live() || SystemClock.elapsedRealtime() < armedAt || injectGuard.active() || !a11y.isTouchExplorationEnabled)
            ) {
                return false
            }
            return super.performAccessibilityAction(action, arguments)
        }
    }

    companion object {
        const val ARM_DELAY_MS = 600L
        const val DEFAULT_TIMEOUT_MS = 90_000L
        const val MAX_TIMEOUT_MS = 120_000L
        private const val CHANNEL_CONFIRM = "dsh-root-confirm"
        private const val NOTIFY_CONFIRM_ID = 4201

        fun defaultIsLocked(context: Context): Boolean {
            val km = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
            val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            return (km?.isKeyguardLocked == true) || (pm != null && !pm.isInteractive)
        }
    }
}
