package io.github.shauryasiddham.ultron

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.SweepGradient
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.text.method.ScrollingMovementMethod
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.WindowManager.LayoutParams
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import kotlin.math.abs

/** What floats over other apps: the round button, and a card with progress, questions and answers. */
class Overlay(private val s: UltronService) {
    private val wm = s.getSystemService(WindowManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val d = s.resources.displayMetrics.density
    private fun dp(x: Number) = (x.toFloat() * d).toInt()
    private var bubble: Orb? = null
    private var card: View? = null
    private var cardParams: LayoutParams? = null
    private var statusText: TextView? = null
    private val away = Runnable { hide() }

    private fun params(w: Int, h: Int) = LayoutParams(w, h, LayoutParams.TYPE_ACCESSIBILITY_OVERLAY, LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_LAYOUT_IN_SCREEN, PixelFormat.TRANSLUCENT)
    private fun ui(f: () -> Unit) { if (Looper.myLooper() == main.looper) f() else main.post(f) }

    fun bubble(show: Boolean): Unit = ui {
        bubble?.let { wm.removeView(it) }; bubble = null
        if (!show) return@ui
        val v = Orb(s); val size = dp(54); val b = wm.maximumWindowMetrics.bounds
        val p = params(size, size).apply { gravity = Gravity.TOP or Gravity.START
            x = Prefs.bubbleX.takeIf { it >= 0 } ?: (b.width() - size - dp(6)); y = Prefs.bubbleY.takeIf { it >= 0 } ?: (b.height() * 6 / 10) }
        v.contentDescription = "Talk to ${Prefs.name}"
        val slop = ViewConfiguration.get(s).scaledTouchSlop
        var fromX = 0f; var fromY = 0f; var startX = 0; var startY = 0; var moved = false
        v.setOnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { fromX = e.rawX; fromY = e.rawY; startX = p.x; startY = p.y; moved = false; v.animate().scaleX(.88f).scaleY(.88f).setDuration(90) }
                MotionEvent.ACTION_MOVE -> {
                    if (abs(e.rawX - fromX) > slop || abs(e.rawY - fromY) > slop) moved = true
                    if (moved) { p.x = startX + (e.rawX - fromX).toInt(); p.y = (startY + (e.rawY - fromY).toInt()).coerceIn(dp(30), b.height() - size - dp(40)); wm.updateViewLayout(v, p) }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    v.animate().scaleX(1f).scaleY(1f).setDuration(160)
                    if (moved) {   // rest against the nearer side
                        val to = if (p.x + size / 2 < b.width() / 2) dp(6) else b.width() - size - dp(6)
                        ValueAnimator.ofInt(p.x, to).apply { duration = 180; addUpdateListener { p.x = it.animatedValue as Int; if (v.isAttachedToWindow) wm.updateViewLayout(v, p) }; start() }
                        Prefs.bubbleX = to; Prefs.bubbleY = p.y
                    } else if (e.actionMasked == MotionEvent.ACTION_UP) { v.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK); v.performClick() }
                }
            }
            true
        }
        v.setOnClickListener { s.talk() }
        wm.addView(v, p); bubble = v
    }

    fun hideBubble(yes: Boolean): Unit = ui { bubble?.visibility = if (yes) View.GONE else View.VISIBLE }

    private fun text(t: String, size: Float, color: Int = Color.WHITE, bold: Boolean = false) = TextView(s).apply {
        text = t; textSize = size; setTextColor(color); setLineSpacing(0f, 1.12f); if (bold) typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
    }
    private fun pill(t: String, fill: Int, ink: Int, tap: () -> Unit) = text(t, 15f, ink, true).apply {
        gravity = Gravity.CENTER; minHeight = dp(46); minWidth = dp(64); setPadding(dp(18), 0, dp(18), 0)
        background = GradientDrawable().apply { cornerRadius = dp(23).toFloat(); setColor(fill) }
        setOnClickListener { it.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK); tap() }
    }

    /** Replaces the card at the top of the screen. */
    private fun show(content: View) {
        main.removeCallbacks(away); statusText = null
        val old = card
        val box = FrameLayout(s).apply {
            setPadding(dp(18), dp(14), dp(14), dp(14))
            background = GradientDrawable().apply { cornerRadius = dp(26).toFloat(); setColor(0xF2100A0C.toInt()); setStroke(dp(1), (Prefs.accent and 0xFFFFFF) or 0x66000000) }
            addView(content)
        }
        val p = params((wm.maximumWindowMetrics.bounds.width() - dp(24)).coerceAtMost(dp(520)), LayoutParams.WRAP_CONTENT).apply { gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL; y = dp(44) }
        wm.addView(box, p)
        if (old == null) { box.alpha = 0f; box.translationY = -dp(24).toFloat(); box.animate().alpha(1f).translationY(0f).setDuration(200) } else wm.removeView(old)
        card = box; cardParams = p
    }

    fun status(t: String): Unit = ui {
        statusText?.let { it.text = t; return@ui }
        val row = LinearLayout(s).apply { isBaselineAligned = false; gravity = Gravity.CENTER_VERTICAL }
        row.addView(Orb(s).apply { busy = true }, LinearLayout.LayoutParams(dp(30), dp(30)))
        val label = text(t, 15f).apply { maxLines = 3; setPadding(dp(12), 0, dp(10), 0) }
        row.addView(label, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        row.addView(pill("Stop", 0x26FFFFFF, Color.WHITE) { s.agent.stop() })
        show(row); statusText = label
    }

    fun ask(q: String, answer: (Boolean) -> Unit): Unit = ui {
        val col = LinearLayout(s).apply { orientation = LinearLayout.VERTICAL }
        col.addView(text(q, 17f, bold = true).apply { maxLines = 8 })
        val row = LinearLayout(s).apply { isBaselineAligned = false; gravity = Gravity.END; setPadding(0, dp(14), 0, 0) }
        row.addView(pill("No", 0x26FFFFFF, Color.WHITE) { answer(false) })
        row.addView(View(s), LinearLayout.LayoutParams(dp(10), 1))
        row.addView(pill("Yes", Prefs.accent, if (Prefs.ultron) Color.WHITE else Color.BLACK) { answer(true) })
        col.addView(row); show(col)
    }

    fun answer(t: String, failed: Boolean): Unit = ui {
        val row = LinearLayout(s).apply { isBaselineAligned = false }   // or the text slides down and loses its last line
        row.addView(text(t, 16f, if (failed) 0xFFFFC9A8.toInt() else Color.WHITE).apply { maxHeight = dp(320); movementMethod = ScrollingMovementMethod(); setPadding(0, dp(4), dp(8), dp(4)) }, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        row.addView(pill("✕", 0x1FFFFFFF, Color.WHITE) { s.voice.hush(); hide() }.apply { contentDescription = "Close" })
        show(row)
        main.postDelayed(away, (3000L + t.split(" ").size * 420L).coerceAtMost(60_000))
    }

    fun hide(): Unit = ui {
        main.removeCallbacks(away); statusText = null
        val v = card ?: return@ui; card = null; cardParams = null
        v.animate().alpha(0f).translationY(-dp(20).toFloat()).setDuration(150).withEndAction { try { wm.removeView(v) } catch (_: Exception) {} }
    }

    /** While a touch is being made for you, the card and the button let it through. */
    fun letTouchesThrough(yes: Boolean) {
        val done = java.util.concurrent.CountDownLatch(1)
        main.post {
            fun flip(v: View?) { val p = v?.layoutParams as? LayoutParams ?: return; if (!v.isAttachedToWindow) return
                p.flags = if (yes) p.flags or LayoutParams.FLAG_NOT_TOUCHABLE else p.flags and LayoutParams.FLAG_NOT_TOUCHABLE.inv(); wm.updateViewLayout(v, p) }
            flip(card); flip(bubble); done.countDown()
        }
        done.await(500, java.util.concurrent.TimeUnit.MILLISECONDS)
        if (yes) Thread.sleep(40)
    }

    fun close(): Unit = ui { bubble?.let { wm.removeView(it) }; bubble = null; card?.let { try { wm.removeView(it) } catch (_: Exception) {} }; card = null }
}

/** The logo: a ring with a bright core. It only moves while he's working. */
class Orb(c: Context) : View(c) {
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND }
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private var turn: ValueAnimator? = null
    private var angle = 0f
    var busy = false
    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        if (busy) turn = ValueAnimator.ofFloat(0f, 360f).apply { duration = 1400; repeatCount = -1; interpolator = null; addUpdateListener { angle = it.animatedValue as Float; invalidate() }; start() }
    }
    override fun onDetachedFromWindow() { turn?.cancel(); super.onDetachedFromWindow() }
    override fun onDraw(k: Canvas) {
        val r = width / 2f; val a = Prefs.accent
        fill.color = 0xE60C0809.toInt(); k.drawCircle(r, r, r * .96f, fill)
        ring.strokeWidth = r * .15f
        ring.shader = SweepGradient(r, r, intArrayOf(a, Color.argb(70, Color.red(a), Color.green(a), Color.blue(a)), a), null)
        k.save(); k.rotate(angle, r, r)
        for (i in 0..2) k.drawArc(r * .28f, r * .28f, r * 1.72f, r * 1.72f, i * 120f + 10, 92f, false, ring)
        k.restore()
        fill.color = Color.WHITE; k.drawCircle(r, r, r * .3f, fill); fill.color = a; k.drawCircle(r, r, r * .17f, fill)
    }
}
