package io.github.ccch1mneyyy.dsh_app.pet

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.phone.PromptInputPolicy
import io.github.ccch1mneyyy.dsh_app.phone.a11y.InjectGuard
import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.SystemClock
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityManager
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.LinearLayout
import android.widget.TextView

/**
 * The app's 雾蓝 surfaces and ink (app/lib/ui/theme/palette.dart). Cards (the bubble, 问一句's
 * panel) wear phone control's surface (phone/a11y/OverlayLook.kt): a faint fall from [surfaceTop]
 * to [surfaceBottom], a top [rim] of light, a [hairline] and a soft cool-ink [shadow]. On a
 * card, [field] is what sits in it: the input, her lines in the chat, the mic key.
 */
internal class OverlayPalette(
    val fill: Int, val stroke: Int, val ink: Int, val muted: Int, val pressed: Int,
    val accent: Int, val onAccent: Int, val tonal: Int, val onTonal: Int, val danger: Int,
    val surfaceTop: Int, val surfaceBottom: Int, val rim: Int, val hairline: Int, val shadow: Int, val field: Int,
) {
    companion object {
        private val light = OverlayPalette(
            fill = 0xFFFBFCFF.toInt(), stroke = 0xFFDCE0E8.toInt(), ink = 0xFF1E232E.toInt(),
            muted = 0xFF646974.toInt(), pressed = 0xFFE7EBF4.toInt(),
            accent = 0xFF4B67B4.toInt(), onAccent = 0xFFFFFFFF.toInt(), tonal = 0xFFDEE8FF.toInt(), onTonal = 0xFF213262.toInt(),
            danger = 0xFFB3261E.toInt(),
            surfaceTop = 0xFFFDFDFF.toInt(), surfaceBottom = 0xFFF5F7FC.toInt(), rim = 0xE6FFFFFF.toInt(),
            hairline = 0x1F0B152D, shadow = 0x330B152D, field = 0xFFEBEEF5.toInt(),
        )
        private val dark = OverlayPalette(
            fill = 0xFF232730.toInt(), stroke = 0xFF343841.toInt(), ink = 0xFFE6E9F0.toInt(),
            muted = 0xFF9A9EA9.toInt(), pressed = 0xFF2D323C.toInt(),
            accent = 0xFF97B1F0.toInt(), onAccent = 0xFF121C34.toInt(), tonal = 0xFF2E3C5F.toInt(), onTonal = 0xFFD8E1F6.toInt(),
            danger = 0xFFFFB4AB.toInt(),
            surfaceTop = 0xFF2C313C.toInt(), surfaceBottom = 0xFF262A34.toInt(), rim = 0x24FFFFFF,
            hairline = 0x1AFFFFFF, shadow = 0x8C000000.toInt(), field = 0xFF383D49.toInt(),
        )

        fun of(context: Context): OverlayPalette =
            if (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES) dark else light
    }
}

internal fun Context.dp(v: Float): Int =
    TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics).toInt()

/**
 * Rounded card with a small tail pointing at the pet: down when the bubble is above it, up when
 * below, sideways when beside it ([Tail]); [tailAt] is where along that edge, from the card's
 * own corner. Null [tail]: a plain card (问一句's panel). The card is drawn [shade] px inside its
 * bounds on every side, the room its shadow falls into (API 28+ draws it; older ones none).
 */
internal class BubbleBackground(
    private val palette: OverlayPalette,
    private val radius: Float,
    private val tailW: Float,
    val tailH: Float,
    private val strokeW: Float,
    val shade: Float = 0f,
) : Drawable() {
    var tailAt = 0f
    var tail: Tail? = Tail.DOWN
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.FILL
        if (shade > 0f) setShadowLayer(shade * 0.75f, 0f, shade * 0.3f, palette.shadow)
    }
    private val rim = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = strokeW }
    private val hairline = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.hairline; style = Paint.Style.STROKE; strokeWidth = strokeW
    }
    private val path = Path()
    private val tailPath = Path()
    private val box = RectF()
    private var shadedTop = Float.NaN
    private var shadedBottom = Float.NaN

    override fun draw(canvas: Canvas) {
        val b = bounds
        val inset = strokeW / 2 + shade
        val pointing = tail
        val t = if (pointing == null) 0f else tailH
        box.set(
            b.left + inset + (if (pointing == Tail.LEFT) t else 0f),
            b.top + inset + (if (pointing == Tail.UP) t else 0f),
            b.right - inset - (if (pointing == Tail.RIGHT) t else 0f),
            b.bottom - inset - (if (pointing == Tail.DOWN) t else 0f),
        )
        if (box.top != shadedTop || box.bottom != shadedBottom) {
            // The surface falls over the card's height; the rim of light is gone a little way down.
            fill.shader = LinearGradient(0f, box.top, 0f, box.bottom, palette.surfaceTop, palette.surfaceBottom, Shader.TileMode.CLAMP)
            val fade = minOf(box.height() / 3, radius * 1.5f)
            rim.shader = LinearGradient(0f, box.top, 0f, box.top + fade, palette.rim, palette.rim and 0x00FFFFFF, Shader.TileMode.CLAMP)
            shadedTop = box.top
            shadedBottom = box.bottom
        }
        path.reset()
        path.addRoundRect(box, radius, radius, Path.Direction.CW)
        if (pointing != null) {
            tailPath.reset()
            val at = tailAt + shade
            when (pointing) {
                Tail.DOWN, Tail.UP -> {
                    val tx = at.coerceIn(box.left + radius, maxOf(box.left + radius, box.right - radius))
                    val edge = if (pointing == Tail.DOWN) box.bottom - strokeW else box.top + strokeW
                    val tip = if (pointing == Tail.DOWN) box.bottom + tailH else box.top - tailH
                    tailPath.moveTo(tx - tailW / 2, edge)
                    tailPath.lineTo(tx, tip)
                    tailPath.lineTo(tx + tailW / 2, edge)
                }
                Tail.LEFT, Tail.RIGHT -> {
                    // A short card: the tail may start on the corners' curve, the union covers it.
                    val ty = at.coerceIn(box.top + tailW / 2, maxOf(box.top + tailW / 2, box.bottom - tailW / 2))
                    val edge = if (pointing == Tail.RIGHT) box.right - strokeW else box.left + strokeW
                    val tip = if (pointing == Tail.RIGHT) box.right + tailH else box.left - tailH
                    tailPath.moveTo(edge, ty - tailW / 2)
                    tailPath.lineTo(tip, ty)
                    tailPath.lineTo(edge, ty + tailW / 2)
                }
            }
            tailPath.close()
            path.op(tailPath, Path.Op.UNION)
        }
        canvas.drawPath(path, fill)
        canvas.drawPath(path, rim)
        canvas.drawPath(path, hairline)
    }

    override fun setAlpha(alpha: Int) {
        fill.alpha = alpha
        rim.alpha = alpha
        hairline.alpha = (palette.hairline ushr 24) * alpha / 255
    }

    override fun setColorFilter(colorFilter: ColorFilter?) {
        fill.colorFilter = colorFilter
        rim.colorFilter = colorFilter
        hairline.colorFilter = colorFilter
    }

    @Deprecated("Deprecated in Java")
    override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
}

/**
 * The bubble: one line, 「标题 · 做完了」; under it 问一句's reply (its first two lines), or a request
 * with its answers (docs/design/pets.md §2.7). Nothing else from a conversation ever shows here.
 * The resident companion's bubble is what she says, read whole: up to [COMPANION_LINES] lines,
 * the rest in her chat a tap away.
 */
@SuppressLint("ViewConstructor")
internal class BubbleView(context: Context, onTap: () -> Unit) : LinearLayout(context) {
    private val palette = OverlayPalette.of(context)
    private val bg = BubbleBackground(
        palette,
        radius = context.dp(16f).toFloat(),
        tailW = context.dp(14f).toFloat(),
        tailH = context.dp(7f).toFloat(),
        strokeW = context.dp(1f).coerceAtLeast(1).toFloat(),
        shade = context.dp(SHADE_DP).toFloat(),
    )
    private val padH = context.dp(14f)
    private var padV = context.dp(8f)
    private val text = TextView(context).apply {
        textSize = 14f
        setTextColor(palette.ink)
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        maxLines = 1
        ellipsize = TextUtils.TruncateAt.END
    }
    private var companion = false

    /** The reply's first lines, or what a request asks: under the line. */
    private val detail = TextView(context).apply {
        textSize = 13f
        setTextColor(palette.ink)
        setLineSpacing(0f, 1.15f)
        ellipsize = TextUtils.TruncateAt.END
        visibility = GONE
    }
    private val actions = LinearLayout(context).apply { orientation = VERTICAL; visibility = GONE }
    private var wide = false
    val showsCompanionLine: Boolean get() = companion && !wide

    init {
        orientation = VERTICAL
        background = bg
        addView(text, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT))
        addView(detail, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { topMargin = context.dp(2f) })
        addView(actions, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { topMargin = context.dp(8f) })
        isClickable = true
        setOnClickListener { onTap() }
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_YES
        accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
        setTail(0, Tail.DOWN)
    }

    /** One line fits in 240 dp; a request with its buttons, or her words, get a little more. */
    val maxBubbleWidth: Int get() = context.dp(if (wide) 272f else if (companion) 264f else 240f)

    /** How far the tail reaches out of the card. */
    val tailPx: Int get() = bg.tailH.toInt()

    /** The room round the card for its shadow, on every side: the window is this much larger. */
    val shadePx: Int get() = bg.shade.toInt()

    fun bind(b: PetBubble) {
        val hers = b.kind == "companion"
        if (hers != companion) {
            companion = hers
            // Her words read as speech, not as a status line.
            text.typeface = if (hers) Typeface.DEFAULT else Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            text.textSize = if (hers) 14.5f else 14f
            text.setLineSpacing(0f, if (hers) 1.22f else 1f)
            text.maxLines = if (hers) COMPANION_LINES else 1
            padV = context.dp(if (hers) 10f else 8f)
            setTail(bg.tailAt.toInt(), bg.tail ?: Tail.DOWN)
        }
        text.text = b.line
        val more = b.ask?.text ?: b.detail
        detail.text = more
        detail.maxLines = if (b.ask != null) ASK_LINES else DETAIL_LINES
        detail.visibility = if (more == null) GONE else VISIBLE
        wide = b.ask != null
        contentDescription = listOfNotNull(b.line, more).joinToString("\n")
    }

    /** After [measureCard]: the request's text shows whole, nothing cut off at its last line. */
    fun detailWhole(): Boolean {
        val layout = detail.layout ?: return detail.visibility == GONE
        return layout.lineCount <= detail.maxLines && layout.getEllipsisCount(layout.lineCount - 1) == 0
    }

    private val buttons = ArrayList<TextView>()

    /**
     * Puts [list] under the text, each calling [onAction]. Answers (not 「去回答」) are guarded as
     * phone control's prompt is: no touch before [armedAt], none through another window, none injected.
     */
    fun setActions(list: List<BubbleAction>, kind: String?, armedAt: Long, onAction: (BubbleAction) -> Unit) {
        actions.removeAllViews()
        buttons.clear()
        actions.visibility = if (list.isEmpty()) GONE else VISIBLE
        if (list.isEmpty()) return
        val gap = context.dp(8f)
        val pair = list.size == 2 && list.all { it.kind == BubbleAction.Kind.REJECT || it.kind == BubbleAction.Kind.ALLOW }
        val row = if (pair) LinearLayout(context).apply { orientation = HORIZONTAL }.also { actions.addView(it) } else actions
        for ((i, a) in list.withIndex()) {
            val primary = a.kind == BubbleAction.Kind.ALLOW
            val label = when (a.kind) {
                // The notification's own words: one grant, this call only.
                BubbleAction.Kind.ALLOW -> AppStrings.get(context, R.string.notify_allow_once)
                BubbleAction.Kind.REJECT -> AppStrings.get(context, R.string.notify_decline)
                BubbleAction.Kind.CHOOSE -> a.choice.orEmpty()
                BubbleAction.Kind.OPEN -> AppStrings.get(context, if (kind == PetAsk.QUESTION) R.string.pet_go_answer else R.string.pet_go_review)
            }
            val b = (if (a.kind == BubbleAction.Kind.OPEN) TextView(context) else GuardedButton(context, armedAt)).apply {
                text = label
                textSize = 14f
                typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
                gravity = Gravity.CENTER
                // Choice labels are consent: wrap them instead of hiding a suffix.
                maxLines = if (a.kind == BubbleAction.Kind.CHOOSE) Int.MAX_VALUE else 1
                ellipsize = if (a.kind == BubbleAction.Kind.CHOOSE) null else TextUtils.TruncateAt.END
                minHeight = context.dp(40f)
                setPadding(context.dp(12f), 0, context.dp(12f), 0)
                setTextColor(if (primary) palette.onAccent else if (a.kind == BubbleAction.Kind.OPEN) palette.onTonal else palette.ink)
                background = GradientDrawable().apply {
                    cornerRadius = context.dp(12f).toFloat()
                    setColor(if (primary) palette.accent else if (a.kind == BubbleAction.Kind.OPEN) palette.tonal else palette.fill)
                    if (!primary && a.kind != BubbleAction.Kind.OPEN) setStroke(context.dp(1f).coerceAtLeast(1), palette.stroke)
                }
                isClickable = true
                isFocusable = true
                setOnClickListener { onAction(a) }
            }
            buttons += b
            val lp = if (pair) {
                LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f).apply { if (i > 0) marginStart = gap }
            } else {
                LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { if (i > 0) topMargin = gap }
            }
            row.addView(b, lp)
        }
        // Guarded answers read as off until they take touches, as on phone control's prompt.
        val wait = (armedAt - SystemClock.uptimeMillis()).coerceAtLeast(0)
        for (b in buttons) {
            if (b !is GuardedButton || wait == 0L) continue
            b.alpha = 0.5f
            b.animate().alpha(1f).setStartDelay(wait).setDuration(120).start()
        }
    }

    /** An answer is on its way: [busy]'s button says so, none takes another tap. */
    fun setBusy(busy: BubbleAction?) {
        for (b in buttons) {
            b.isEnabled = busy == null
            b.alpha = if (busy == null) 1f else 0.5f
        }
    }

    /** The answer didn't go through: [message] in place of the request, one button to the chat. */
    fun showFailed(message: String, kind: String?, onOpen: () -> Unit) {
        detail.text = message
        detail.visibility = VISIBLE
        setActions(listOf(BubbleAction(BubbleAction.Kind.OPEN)), kind, 0L) { onOpen() }
        contentDescription = listOfNotNull(text.text, message).joinToString("\n")
    }

    /**
     * Points the tail [tail]wards, [at] px along that edge of the card; the card grows by [tailPx]
     * on that side, the window by [shadePx] more on every side.
     */
    fun setTail(at: Int, tail: Tail) {
        bg.tailAt = at.toFloat()
        bg.tail = tail
        val t = tailPx
        val s = shadePx
        setPadding(
            s + padH + (if (tail == Tail.LEFT) t else 0), s + padV + (if (tail == Tail.UP) t else 0),
            s + padH + (if (tail == Tail.RIGHT) t else 0), s + padV + (if (tail == Tail.DOWN) t else 0),
        )
        invalidate()
    }

    /** The card's size, the tail and the shadow left out, within [maxBubbleWidth] whichever side the tail is on. */
    fun measureCard(): Pair<Int, Int> {
        val tail = bg.tail ?: Tail.DOWN
        val side = tail == Tail.LEFT || tail == Tail.RIGHT
        val s = 2 * shadePx
        measure(
            MeasureSpec.makeMeasureSpec(maxBubbleWidth + s + if (side) tailPx else 0, MeasureSpec.AT_MOST),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
        )
        return when (tail) {
            Tail.DOWN, Tail.UP -> measuredWidth - s to measuredHeight - s - tailPx
            Tail.LEFT, Tail.RIGHT -> measuredWidth - s - tailPx to measuredHeight - s
        }
    }

    companion object {
        /** The bubble's shadow falls this far round it. */
        const val SHADE_DP = 8f

        /** Her words: this many lines in the bubble, all of them in her chat. */
        const val COMPANION_LINES = 8

        /** 问一句's reply: its first two lines. */
        private const val DETAIL_LINES = 2

        /** A request: up to four lines, and answered only when it fits them whole. */
        private const val ASK_LINES = 4
    }
}

/**
 * A bubble's answer key, as careful as phone control's prompt ([PromptInputPolicy]): no touch before
 * [armedAt] (the bubble may pop up under a finger), none through another app's window, none while
 * this app is sending input itself ([PromptInputPolicy] says why that is the line).
 */
@SuppressLint("ViewConstructor")
internal class GuardedButton(context: Context, private val armedAt: Long) : TextView(context) {
    private val a11y = context.getSystemService(AccessibilityManager::class.java)
    private var rejected = false

    init {
        filterTouchesWhenObscured = true
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) {
            rejected = !PromptInputPolicy.allows(
                SystemClock.uptimeMillis(), armedAt, isEnabled, InjectGuard.active(),
                event.flags and (MotionEvent.FLAG_WINDOW_IS_OBSCURED or 0x2) != 0,
            )
        }
        if (rejected) {
            if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) isPressed = false
            return true
        }
        return super.dispatchTouchEvent(event)
    }

    override fun performClick(): Boolean {
        if (!isEnabled || SystemClock.uptimeMillis() < armedAt || InjectGuard.active()) return false
        return super.performClick()
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        if ((action == AccessibilityNodeInfo.ACTION_CLICK || action == AccessibilityNodeInfo.ACTION_LONG_CLICK) &&
            (SystemClock.uptimeMillis() < armedAt || InjectGuard.active() || !a11y.isTouchExplorationEnabled)
        ) {
            return false
        }
        return super.performAccessibilityAction(action, arguments)
    }
}

/** The 「×」 at the bottom middle while dragging; [setArmed] grows it when the pet is over it. */
internal class DismissTargetView(context: Context) : View(context) {
    private val palette = OverlayPalette.of(context)
    private val disc = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette.fill; style = Paint.Style.FILL }
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.stroke; style = Paint.Style.STROKE; strokeWidth = context.dp(1f).coerceAtLeast(1).toFloat()
    }
    private val cross = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = palette.ink; style = Paint.Style.STROKE; strokeWidth = context.dp(2f).toFloat(); strokeCap = Paint.Cap.ROUND
    }
    var armed = false
        private set

    fun setArmed(on: Boolean) {
        if (on == armed) return
        armed = on
        animate().scaleX(if (on) 1.2f else 1f).scaleY(if (on) 1.2f else 1f).setDuration(120).start()
    }

    override fun onDraw(canvas: Canvas) {
        val c = width / 2f
        val r = c / 1.2f - ring.strokeWidth
        canvas.drawCircle(c, c, r, disc)
        canvas.drawCircle(c, c, r, ring)
        val a = r * 0.36f
        canvas.drawLine(c - a, c - a, c + a, c + a, cross)
        canvas.drawLine(c - a, c + a, c + a, c - a, cross)
    }
}
