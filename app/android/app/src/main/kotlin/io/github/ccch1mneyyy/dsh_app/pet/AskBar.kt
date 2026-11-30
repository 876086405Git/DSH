package io.github.ccch1mneyyy.dsh_app.pet

import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.text.Editable
import android.text.InputFilter
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.WindowInsets
import android.view.animation.DecelerateInterpolator
import android.view.animation.LinearInterpolator
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import kotlin.math.PI
import kotlin.math.sin

/**
 * Where 问一句 sends, as Dart answers `askTarget` (docs/design/pets.md §2.7): the conversation the
 * pet stands for when it has one and it is idle ([current]), else a new chat on the host in use
 * ([fresh]); [problem] when nothing can be sent there (the engine is off, no host); whether the
 * offline voice model can take a recording ([voice]); for the resident companion, her
 * conversation's latest messages (the copy on this phone, her screen lines in it), oldest
 * first ([recent]).
 */
data class AskTarget(
    val current: AskChat?,
    val fresh: AskChat?,
    val problem: String?,
    val voice: String,
    val offer: Long? = null,
    val recent: List<AskLine> = emptyList(),
) {
    /** One conversation (null [sessionId]: a new one) and its one line, 「修复登录 · 本机」. */
    data class AskChat(val sessionId: String?, val host: String?, val line: String)

    /** One message shown above the input: the person's ([user]) or hers. */
    data class AskLine(val user: Boolean, val text: String)

    /** Where a send goes: [fresh] when asked for (「新对话」) or when there is no [current]. */
    fun chat(wantFresh: Boolean): AskChat? = if (wantFresh || current == null) fresh else current

    /** The 「新对话」 switch shows: there is a conversation to switch away from. */
    val canSwitch: Boolean get() = current != null && fresh != null

    companion object {
        const val VOICE_READY = "ready"
        const val VOICE_MISSING = "missing"
        const val VOICE_OFF = "off"
        private const val MAX_LINE = 40
        private const val MAX_RECENT = 40
        const val MAX_RECENT_TEXT = 4_000

        fun fromMap(raw: Any?): AskTarget? {
            val m = raw as? Map<*, *> ?: return null
            fun chat(c: Any?): AskChat? {
                val map = c as? Map<*, *> ?: return null
                return AskChat(
                    PetPush.clean(map["sessionId"] as? String, 300),
                    (map["host"] as? String)?.takeIf { it.length <= 2_000 },
                    PetPush.clean(map["line"] as? String, MAX_LINE) ?: return null,
                )
            }
            return AskTarget(
                offer = (m["offer"] as? Number)?.toLong(),
                current = chat(m["current"])?.takeIf { it.sessionId != null },
                fresh = chat(m["fresh"])?.copy(sessionId = null),
                problem = PetPush.clean(m["problem"] as? String, MAX_LINE),
                voice = (m["voice"] as? String)?.takeIf { it == VOICE_READY || it == VOICE_MISSING } ?: VOICE_OFF,
                recent = (m["recent"] as? List<*>).orEmpty().mapNotNull { r ->
                    val row = r as? Map<*, *> ?: return@mapNotNull null
                    val role = row["role"] as? String
                    if (role != "user" && role != "assistant") return@mapNotNull null
                    AskLine(role == "user", PetPush.cleanLines(row["text"] as? String, MAX_RECENT_TEXT) ?: return@mapNotNull null)
                }.takeLast(MAX_RECENT),
            )
        }
    }
}

/** Where the bar goes: beside the docked pet, towards the middle, at its height; above the keyboard. */
object AskPlace {
    /** What is left beside the pet's picture [pet] on [side], within [min]…[max] and the screen. */
    fun width(pet: ScreenRect, side: Side, area: SafeArea, gap: Int, margin: Int, min: Int, max: Int): Int {
        val room = if (side == Side.RIGHT) pet.left - gap - (area.left + margin) else area.screenW - area.right - margin - (pet.right + gap)
        val full = area.screenW - area.left - area.right - 2 * margin
        return room.coerceIn(min, max).coerceAtMost(full)
    }

    fun beside(pet: ScreenRect, side: Side, w: Int, h: Int, area: SafeArea, gap: Int, margin: Int): WindowPos {
        val x = if (side == Side.RIGHT) pet.left - gap - w else pet.right + gap
        return WindowPos(
            x.coerceIn(EdgeSnap.minX(area, margin), EdgeSnap.maxX(area, w, margin)),
            (pet.centerY - h / 2).coerceIn(EdgeSnap.minY(area, margin), EdgeSnap.maxY(area, h, margin)),
        )
    }

    /** IME insets describe overlap with this small window, not the keyboard's full screen height. */
    fun lift(y: Int, screenY: Int, overlap: Int, gap: Int, area: SafeArea, margin: Int): Int =
        if (overlap <= 0) screenY else minOf(y, screenY - overlap - gap).coerceAtLeast(EdgeSnap.minY(area, margin))

}

/**
 * 问一句's input bar (docs/design/pets.md §2.7): the target in one line with a 「新对话」 switch, the
 * text, hold-to-talk and send, a status line for what can't be done. A window of its own that
 * takes focus while it is open, so the keyboard comes; a touch outside or back closes it.
 *
 * For the resident [companion] it is her chat: her name and 去小屋 on top, her conversation over
 * the input (hers on the left, the person's on the right, newest at the bottom, scrolled back for
 * more). It stays open after a send: the person's words go in at once, then her reply as she
 * says it ([herLine]).
 */
@SuppressLint("ViewConstructor", "ClickableViewAccessibility")
internal class AskBarView(
    context: Context,
    private val listener: Listener,
    private val companion: Boolean = false,
    /** Whether things may move: the typing dots, a new line coming in. */
    private val motion: Boolean = true,
) : LinearLayout(context) {
    interface Listener {
        fun onSend(text: String)
        fun onSwitch()

        /** Pressed ([down]) and let go, or slid off ([cancelled]). */
        fun onMic(down: Boolean, cancelled: Boolean)
        fun onDraft(text: String)
        fun onClose()

        /** The keyboard covers this much of the bar's bottom, px, and whether it is up at all. */
        fun onIme(overlap: Int, visible: Boolean)

        /** 去小屋, on her chat. */
        fun onOpenRoom()
    }

    private val palette = OverlayPalette.of(context)
    private val card = BubbleBackground(
        palette,
        radius = context.dp(22f).toFloat(),
        tailW = 0f,
        tailH = 0f,
        strokeW = context.dp(1f).coerceAtLeast(1).toFloat(),
        shade = context.dp(SHADE_DP).toFloat(),
    ).apply { tail = null }

    /** The room round the card for its shadow, on every side: the window is this much larger. */
    val shadePx: Int get() = card.shade.toInt()

    private val target = TextView(context).apply {
        if (companion) {
            textSize = 15f
            setTextColor(palette.ink)
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        } else {
            textSize = 12f
            setTextColor(palette.muted)
        }
        maxLines = 1
        ellipsize = TextUtils.TruncateAt.END
    }
    private val switch = pill(AppStrings.get(context, R.string.pet_new_chat)) { listener.onSwitch() }.apply {
        visibility = GONE
    }
    private val room = pill(AppStrings.get(context, R.string.pet_wheel_room)) { listener.onOpenRoom() }.apply {
        visibility = if (companion) VISIBLE else GONE
        setTextColor(palette.onTonal)
        background = GradientDrawable().apply { cornerRadius = context.dp(14f).toFloat(); setColor(palette.tonal) }
    }
    val input: EditText = object : EditText(context) {
        // Back with the keyboard up closes the bar at once, as phone control's input does.
        override fun onKeyPreIme(keyCode: Int, event: KeyEvent?): Boolean {
            if (keyCode == KeyEvent.KEYCODE_BACK && event?.action == KeyEvent.ACTION_UP) {
                listener.onClose()
                return true
            }
            return super.onKeyPreIme(keyCode, event)
        }
    }.apply {
        textSize = 15f
        setTextColor(palette.ink)
        setHintTextColor(palette.muted)
        hint = AppStrings.get(context, if (companion) R.string.pet_companion_hint else R.string.pet_ask_hint)
        background = GradientDrawable().apply { cornerRadius = context.dp(20f).toFloat(); setColor(palette.field) }
        minHeight = context.dp(40f)
        setPadding(context.dp(14f), context.dp(9f), context.dp(14f), context.dp(9f))
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
        imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        maxLines = 4
        filters = arrayOf(InputFilter.LengthFilter(MAX_TEXT))
        setOnEditorActionListener { _, action, _ ->
            if (action == EditorInfo.IME_ACTION_SEND) {
                send()
                true
            } else {
                false
            }
        }
    }
    private val mic = key(R.drawable.ic_pet_mic, AppStrings.get(context, R.string.pet_ask_hold_to_talk))
    private val sendKey = key(R.drawable.ic_pet_send, AppStrings.get(context, R.string.pet_ask_send)).apply {
        setOnClickListener { send() }
    }
    private val status = TextView(context).apply {
        textSize = 12f
        setTextColor(palette.muted)
        visibility = GONE
    }

    /** Her conversation, newest at the bottom: her chat only. */
    private val log = LinearLayout(context).apply { orientation = VERTICAL }
    private val scroll = object : ScrollView(context) {
        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) =
            super.onMeasure(widthMeasureSpec, MeasureSpec.makeMeasureSpec(logCap(), MeasureSpec.AT_MOST))
    }.apply {
        isFocusable = false
        isVerticalScrollBarEnabled = false
        isVerticalFadingEdgeEnabled = true
        setFadingEdgeLength(context.dp(18f))
        overScrollMode = OVER_SCROLL_NEVER
        visibility = GONE
        addView(log, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT))
    }

    /** Her lines still coming in, by the id Dart gave them: a growing reply changes in place. */
    private val live = HashMap<String, TextView>()
    private var lastFromUser: Boolean? = null
    private var typing: View? = null
    private var beforeTyping: Boolean? = null
    private val typingTimeout = Runnable { setTyping(false) }

    /** At the newest line: what comes in keeps it in view. Scrolled back, the place is kept. */
    private var followEnd = true
    private var blocked = false
    private var busy = false
    private var listening = false

    init {
        orientation = VERTICAL
        val s = shadePx
        val pad = context.dp(14f)
        setPadding(s + pad, s + context.dp(if (companion) 12f else 10f), s + pad, s + pad)
        background = card
        val head = LinearLayout(context).apply { orientation = HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        head.addView(target, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        head.addView(switch, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { marginStart = context.dp(8f) })
        head.addView(room, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { marginStart = context.dp(8f) })
        addView(head, LayoutParams(LayoutParams.MATCH_PARENT, context.dp(if (companion) 32f else 28f)))
        addView(scroll, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { topMargin = context.dp(8f) })
        val row = LinearLayout(context).apply { orientation = HORIZONTAL; gravity = Gravity.BOTTOM }
        row.addView(input, LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        val size = context.dp(40f)
        row.addView(mic, LayoutParams(size, size).apply { marginStart = context.dp(8f) })
        row.addView(sendKey, LayoutParams(size, size).apply { marginStart = context.dp(8f) })
        addView(row, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { topMargin = context.dp(if (companion) 10f else 6f) })
        addView(status, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { topMargin = context.dp(6f) })
        input.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) = Unit
            override fun afterTextChanged(s: Editable?) {
                refreshKeys()
                listener.onDraft(s?.toString().orEmpty())
            }
        })
        mic.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    v.isPressed = true
                    listener.onMic(down = true, cancelled = false)
                }
                MotionEvent.ACTION_UP -> {
                    v.isPressed = false
                    val inside = e.x >= 0 && e.y >= 0 && e.x <= v.width && e.y <= v.height
                    listener.onMic(down = false, cancelled = !inside)
                }
                MotionEvent.ACTION_CANCEL -> {
                    v.isPressed = false
                    listener.onMic(down = false, cancelled = true)
                }
            }
            true
        }
        scroll.setOnScrollChangeListener { _, _, _, _, _ -> followEnd = !scroll.canScrollVertically(1) }
        val keepEnd = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> if (followEnd) scroll.scrollTo(0, log.height) }
        log.addOnLayoutChangeListener(keepEnd)
        scroll.addOnLayoutChangeListener(keepEnd)
        if (Build.VERSION.SDK_INT >= 30) {
            setOnApplyWindowInsetsListener { _, insets ->
                listener.onIme(insets.getInsets(WindowInsets.Type.ime()).bottom, insets.isVisible(WindowInsets.Type.ime()))
                insets
            }
        }
        setSwitch(on = false, shown = false)
        refreshKeys()
    }

    /** Her conversation is at most this tall, and within [logLimit]. */
    private fun logCap(): Int =
        minOf(context.dp(320f), (resources.displayMetrics.heightPixels * 0.32f).toInt(), logLimit ?: Int.MAX_VALUE)

    /**
     * How tall her conversation may be while the keyboard leaves only so much room above it: it
     * gives way so the input stays in view. Null once the keyboard is down.
     */
    var logLimit: Int? = null
        set(value) {
            if (field == value) return
            field = value
            scroll.requestLayout()
        }

    /** Her conversation's height as laid out. */
    val logHeight: Int get() = if (scroll.visibility == GONE) 0 else scroll.height

    private fun pill(label: String, onTap: () -> Unit) = TextView(context).apply {
        text = label
        textSize = 12f
        gravity = Gravity.CENTER
        minHeight = context.dp(28f)
        setPadding(context.dp(12f), 0, context.dp(12f), 0)
        isClickable = true
        isFocusable = false
        setOnClickListener { onTap() }
    }

    private fun key(icon: Int, label: String) = ImageView(context).apply {
        setImageResource(icon)
        scaleType = ImageView.ScaleType.CENTER
        contentDescription = label
        isClickable = true
        isFocusable = true
    }

    /** The target's line, and the switch: [on] when 「新对话」 is chosen. */
    fun setTarget(line: String?, switchShown: Boolean, on: Boolean) {
        target.text = line ?: ""
        setSwitch(on, switchShown)
    }

    /**
     * Her conversation as it is kept, oldest first; [fade] brings it in. Empty hides it. It was
     * read as the chat opened, so what came here since (what the person sent, her replies as
     * they came) stays under it; a reply of hers kept just in time goes on as that line.
     */
    fun setRecent(lines: List<AskTarget.AskLine>, fade: Boolean) {
        val waiting = typing != null
        setTyping(false)
        val keys = live.entries.associate { (key, view) -> view to key }
        val since = (0 until log.childCount).mapNotNull { log.getChildAt(it) as? TextView }
            .map { Triple(it.tag == true, keys[it], it.text.toString()) }
        log.removeAllViews()
        live.clear()
        lastFromUser = null
        val hers = ArrayList<Pair<String, TextView>>()
        for (line in lines) add(line.user, line.text, animate = false).also { if (!line.user) hers += line.text to it }
        for ((user, key, text) in since) {
            // Its ids are the overlay's, not the kept ones: the same words of hers are the same line.
            val kept = if (user) -1 else hers.indexOfLast { it.first == text }
            val view = if (kept >= 0) hers.removeAt(kept).second else add(user, text, animate = false)
            if (key != null) live[key] = view
        }
        scroll.visibility = if (log.childCount == 0) GONE else VISIBLE
        if (waiting) setTyping(true)
        followEnd = true
        if (fade && lines.isNotEmpty()) {
            scroll.alpha = 0f
            scroll.animate().alpha(1f).setDuration(160).start()
        }
    }

    /** Her words for [key] (one reply, as it grows): changed in place when already shown, else a new line. */
    fun herLine(key: String, text: String) {
        val shown = live[key]
        if (shown != null) {
            if (shown.text.toString() != text) shown.text = text
            return
        }
        setTyping(false)
        live[key] = add(user = false, text = text, animate = motion)
    }

    fun hasLine(key: String) = key in live

    /** What the person just sent, at once (scrolled to, wherever they were reading); she is about to answer. */
    fun userLine(text: String) {
        setTyping(false)
        add(user = true, text = text, animate = motion)
        followEnd = true
        setTyping(true)
    }

    /**
     * Three dots in her place while she thinks. Her first words take their place; a turn that
     * never answers here (it failed, see the notification) takes them away after [TYPING_MS].
     */
    private fun setTyping(on: Boolean) {
        removeCallbacks(typingTimeout)
        typing?.let {
            log.removeView(it)
            typing = null
            lastFromUser = beforeTyping
            if (log.childCount == 0) scroll.visibility = GONE
        }
        if (!on) return
        beforeTyping = lastFromUser
        val holder = FrameLayout(context).apply {
            background = shape(user = false)
            setPadding(context.dp(14f), context.dp(13f), context.dp(14f), context.dp(13f))
            contentDescription = AppStrings.get(context, R.string.pet_companion_typing)
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_YES
            addView(TypingDots(context, palette.muted, motion))
        }
        place(holder, user = false, animate = motion)
        typing = holder
        postDelayed(typingTimeout, TYPING_MS)
    }

    private fun add(user: Boolean, text: String, animate: Boolean): TextView {
        val bubble = TextView(context).apply {
            this.text = text
            textSize = 14.5f
            setLineSpacing(0f, 1.2f)
            setTextColor(if (user) palette.onTonal else palette.ink)
            setPadding(context.dp(12f), context.dp(8f), context.dp(12f), context.dp(8f))
            background = shape(user)
            tag = user
        }
        place(bubble, user, animate)
        return bubble
    }

    /** Hers along the start, the person's along the end; the speaker's corner is tighter, as in a messenger. */
    private fun shape(user: Boolean) = GradientDrawable().apply {
        val r = context.dp(16f).toFloat()
        val t = context.dp(5f).toFloat()
        cornerRadii = if (user) floatArrayOf(r, r, r, r, t, t, r, r) else floatArrayOf(r, r, r, r, r, r, t, t)
        setColor(if (user) palette.tonal else palette.field)
    }

    private fun place(v: View, user: Boolean, animate: Boolean) {
        val lp = LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply {
            gravity = if (user) Gravity.END else Gravity.START
            // Close within one speaker's run, apart where the other one starts.
            topMargin = when (lastFromUser) {
                null -> 0
                user -> context.dp(4f)
                else -> context.dp(10f)
            }
            if (user) marginStart = context.dp(44f) else marginEnd = context.dp(44f)
        }
        log.addView(v, lp)
        lastFromUser = user
        scroll.visibility = VISIBLE
        if (animate) {
            v.alpha = 0f
            v.translationY = context.dp(6f).toFloat()
            v.animate().alpha(1f).translationY(0f).setDuration(200).setInterpolator(DecelerateInterpolator()).start()
        }
    }

    private fun setSwitch(on: Boolean, shown: Boolean) {
        switch.visibility = if (shown) VISIBLE else GONE
        switch.isSelected = on
        switch.setTextColor(if (on) palette.onTonal else palette.ink)
        switch.background = GradientDrawable().apply {
            cornerRadius = context.dp(14f).toFloat()
            setColor(if (on) palette.tonal else palette.surfaceTop)
            if (!on) setStroke(context.dp(1f).coerceAtLeast(1), palette.stroke)
        }
    }

    /** One line under the input; [error] in the danger tone. Null hides it. */
    fun setStatus(text: String?, error: Boolean = false) {
        status.text = text
        status.setTextColor(if (error) palette.danger else palette.muted)
        status.visibility = if (text == null) GONE else VISIBLE
    }

    /**
     * [problem]: nothing can be sent now; [sending]: a send is on its way. Her chat keeps its input
     * (and the keyboard) while a send goes: only the send key waits.
     */
    fun setState(problem: Boolean = blocked, sending: Boolean = busy, listening: Boolean = this.listening) {
        blocked = problem
        busy = sending
        this.listening = listening
        input.isEnabled = !sending || companion
        refreshKeys()
    }

    private fun refreshKeys() {
        val can = AskBarView.canSend(input.text?.toString(), blocked, busy, listening)
        sendKey.isEnabled = can
        sendKey.alpha = if (can) 1f else 0.4f
        sendKey.background = circle(if (can) palette.accent else palette.field)
        sendKey.imageTintList = ColorStateList.valueOf(if (can) palette.onAccent else palette.muted)
        mic.background = circle(if (listening) palette.accent else palette.field)
        mic.imageTintList = ColorStateList.valueOf(if (listening) palette.onAccent else palette.ink)
        mic.isEnabled = !busy
    }

    private fun circle(color: Int) = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(color) }

    /** Puts [words] in at the cursor (a recording's text), with a space between Latin words. */
    fun insert(words: String) {
        if (words.isEmpty()) return
        val e = input.text ?: return
        val at = input.selectionEnd.coerceIn(0, e.length)
        val before = if (at > 0) e[at - 1] else ' '
        val lead = if (at > 0 && !before.isWhitespace() && before.code < 0x2E80 && words.first().code < 0x2E80) " " else ""
        e.insert(at, lead + words)
    }

    private fun send() {
        val text = input.text?.toString() ?: return
        if (canSend(text, blocked, busy, listening)) listener.onSend(text.trim())
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_BACK) {
            if (event.action == KeyEvent.ACTION_UP) listener.onClose()
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        val s = shadePx
        // The shadow round the card is this window's, but to the person it is outside the card.
        val offCard = event.x < s || event.y < s || event.x > width - s || event.y > height - s
        if (event.actionMasked == MotionEvent.ACTION_OUTSIDE || event.actionMasked == MotionEvent.ACTION_DOWN && offCard) {
            listener.onClose()
            return true
        }
        return super.dispatchTouchEvent(event)
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(typingTimeout)
        super.onDetachedFromWindow()
    }

    /** The window's size at [width] (the card and its shadow). */
    fun measureFor(width: Int): Pair<Int, Int> {
        measure(
            MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
        )
        return measuredWidth to measuredHeight
    }

    companion object {
        const val MAX_TEXT = 4_000

        /** The panel's shadow falls this far round it. */
        const val SHADE_DP = 10f

        /** The typing dots go if no word of hers has come by then. */
        private const val TYPING_MS = 90_000L

        /** Something typed, nothing in the way, nothing on its way, not recording. */
        fun canSend(text: String?, problem: Boolean, sending: Boolean, listening: Boolean): Boolean =
            !text.isNullOrBlank() && !problem && !sending && !listening
    }
}

/** Three dots that rise in turn while she is about to answer; held still without motion. */
@SuppressLint("ViewConstructor")
private class TypingDots(context: Context, color: Int, private val motion: Boolean) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color }
    private val r = context.dp(3f).toFloat()
    private val step = context.dp(9f).toFloat()
    private var phase = 0f
    private var spin: ValueAnimator? = null

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) =
        setMeasuredDimension((2 * step + 2 * r).toInt() + 1, (2 * r).toInt() + 1)

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (!motion) return
        spin = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 1_200L
            repeatCount = ValueAnimator.INFINITE
            interpolator = LinearInterpolator()
            addUpdateListener {
                phase = it.animatedValue as Float
                invalidate()
            }
            start()
        }
    }

    override fun onDetachedFromWindow() {
        spin?.cancel()
        spin = null
        super.onDetachedFromWindow()
    }

    override fun onDraw(canvas: Canvas) {
        for (i in 0..2) {
            // Each dot's turn is the first part of its cycle, a beat after the one before it.
            val t = ((phase - i * 0.18f) % 1f + 1f) % 1f
            val lift = if (!motion) 0.4f else if (t < 0.6f) sin(PI * t / 0.6f).toFloat() else 0f
            paint.alpha = (255 * (0.35f + 0.65f * lift)).toInt()
            canvas.drawCircle(r + i * step, height / 2f, r, paint)
        }
    }
}
