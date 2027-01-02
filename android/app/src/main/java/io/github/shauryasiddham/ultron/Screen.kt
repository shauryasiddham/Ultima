package io.github.shauryasiddham.ultron

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.graphics.Bitmap
import android.graphics.Path
import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.view.Display
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction
import android.view.accessibility.AccessibilityWindowInfo
import java.io.ByteArrayOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Reads what's on screen and touches it, like a screen reader would. Use off the main thread. */
class Screen(private val s: UltronService, private val phone: Phone) {
    class Snapshot(val pkg: String, val app: String, val items: List<Item>, val nodes: Map<Int, AccessibilityNodeInfo>) {
        val text get() = ScreenText.describe(app, items)
        fun item(id: Int) = items.firstOrNull { it.id == id }
        val words get() = items.joinToString(" ") { it.label }
    }
    class Picture(val jpeg: ByteArray, val width: Int, val height: Int, val scale: Float)

    private val bounds: Rect get() = s.getSystemService(android.view.WindowManager::class.java).maximumWindowMetrics.bounds

    /** The windows that matter: the app in front, anything over it, and the notification shade when it's down. Never Ultron's own bubble or the keyboard. */
    private fun roots(): List<AccessibilityNodeInfo> {
        val full = bounds.width() * bounds.height()
        val r = Rect()
        val wanted = s.windows.filter { w ->
            w.getBoundsInScreen(r)
            when (w.type) {
                AccessibilityWindowInfo.TYPE_APPLICATION -> true
                AccessibilityWindowInfo.TYPE_SYSTEM -> r.width() * r.height() > full / 3
                else -> false
            }
        }.sortedByDescending { it.layer }
        val out = ArrayList<AccessibilityNodeInfo>()
        for (w in wanted) {
            val root = w.root ?: continue
            if (root.packageName == null) continue
            out += root
            w.getBoundsInScreen(r)
            if (r.width() * r.height() > full * 0.9) break   // whatever is under a full window can't be seen
        }
        if (out.isEmpty()) s.rootInActiveWindow?.let { out += it }
        return out
    }

    fun front(): String = roots().firstOrNull()?.packageName?.toString() ?: ""

    fun read(): Snapshot {
        val items = ArrayList<Item>(); val nodes = HashMap<Int, AccessibilityNodeInfo>()
        val roots = roots()
        var next = 1; var budget = 2500
        fun own(n: AccessibilityNodeInfo) = (n.contentDescription?.toString()?.trim().orEmpty()).ifEmpty { n.text?.toString()?.trim().orEmpty() }
        fun acts(n: AccessibilityNodeInfo) = n.isClickable || n.isCheckable || n.isEditable || n.isLongClickable
        /** The words inside a row or button that aren't buttons themselves. */
        fun inside(n: AccessibilityNodeInfo, into: MutableList<String>, depth: Int) {
            if (depth > 12 || into.size >= 8) return
            for (i in 0 until n.childCount) { val c = n.getChild(i) ?: continue; if (!c.isVisibleToUser || acts(c)) continue; own(c).takeIf { it.isNotEmpty() && it !in into }?.let { into += it }; inside(c, into, depth + 1) }
        }
        fun kind(n: AccessibilityNodeInfo): String {
            val k = n.className?.toString().orEmpty()
            return when {
                n.isPassword -> "password field"; n.isEditable || k.endsWith("EditText") -> "field"
                k.endsWith("Switch") || k.endsWith("ToggleButton") -> "switch"; n.isCheckable -> "checkbox"
                k.endsWith("Button") -> "button"; k.endsWith("ImageView") || k.endsWith("Image") -> "image"; k.endsWith("SeekBar") -> "slider"; else -> "item"
            }
        }
        fun walk(n: AccessibilityNodeInfo, covered: Boolean, depth: Int) {
            if (budget-- <= 0 || depth > 60 || !n.isVisibleToUser) return
            val scrolls = n.isScrollable
            if (acts(n)) {
                val k = kind(n)
                val parts = ArrayList<String>(); own(n).takeIf { it.isNotEmpty() && !n.isEditable }?.let { parts += it }
                if (!n.isEditable) inside(n, parts, 0)
                val hint = n.hintText?.toString().orEmpty().ifEmpty { n.contentDescription?.toString().orEmpty() }.ifEmpty { n.viewIdResourceName?.substringAfterLast('/')?.replace('_', ' ').orEmpty() }
                var label = if (n.isEditable) hint else parts.distinct().joinToString(", ")
                if (label.isEmpty()) n.viewIdResourceName?.substringAfterLast('/')?.replace('_', ' ')?.let { label = "($it)" }
                val value = when { n.isPassword -> ""; n.isEditable && !n.isShowingHintText -> n.text?.toString().orEmpty(); else -> n.stateDescription?.toString().orEmpty() }
                val big = Rect().also { n.getBoundsInScreen(it) }.let { it.width().toLong() * it.height() > bounds.width().toLong() * bounds.height() * 3 / 4 }
                if (!(big && label.isEmpty())) {
                    val id = next++
                    items += Item(id, k, label, value, n.isEnabled, n.isFocused && n.isEditable, if (n.isCheckable) n.isChecked else null)
                    nodes[id] = n
                }
                for (i in 0 until n.childCount) n.getChild(i)?.let { walk(it, covered = !big, depth = depth + 1) }
                return
            }
            if (scrolls) { val id = next++; items += Item(id, "list", own(n)); nodes[id] = n }
            else if (!covered) own(n).takeIf { it.isNotEmpty() }?.let { items += Item(null, "text", it) }
            for (i in 0 until n.childCount) n.getChild(i)?.let { walk(it, covered, depth + 1) }
        }
        roots.forEach { walk(it, covered = false, depth = 0) }
        val pkg = roots.firstOrNull()?.packageName?.toString().orEmpty()
        return Snapshot(pkg, if (pkg.isEmpty()) "(nothing readable)" else phone.nameOf(pkg), items, nodes)
    }

    fun tap(n: AccessibilityNodeInfo, long: Boolean): Boolean {
        if (n.performAction(if (long) AccessibilityNodeInfo.ACTION_LONG_CLICK else AccessibilityNodeInfo.ACTION_CLICK)) return true
        val r = Rect(); n.getBoundsInScreen(r)
        return r.width() > 0 && touch(r.exactCenterX(), r.exactCenterY(), long)
    }

    fun touch(x: Float, y: Float, long: Boolean = false) = gesture(Path().apply { moveTo(x, y) }, if (long) 700 else 60)

    private fun gesture(path: Path, ms: Long): Boolean {
        val done = CountDownLatch(1); var ok = false
        // The status card must not catch the touch meant for the app under it.
        s.overlay.letTouchesThrough(true)
        val g = GestureDescription.Builder().addStroke(GestureDescription.StrokeDescription(path, 0, ms)).build()
        val sent = s.dispatchGesture(g, object : AccessibilityService.GestureResultCallback() {
            override fun onCompleted(d: GestureDescription?) { ok = true; done.countDown() }
            override fun onCancelled(d: GestureDescription?) { done.countDown() }
        }, null)
        if (sent) done.await(3, TimeUnit.SECONDS)
        s.overlay.letTouchesThrough(false)
        return ok
    }

    fun type(field: AccessibilityNodeInfo?, text: String, add: Boolean): Boolean {
        val n = field ?: s.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        if (!n.isFocused) { n.performAction(AccessibilityNodeInfo.ACTION_FOCUS); n.performAction(AccessibilityNodeInfo.ACTION_CLICK); Thread.sleep(250) }
        // Some apps swap a search box for a real one once it's touched.
        n.refresh()
        val t = if (n.isEditable) n else s.findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return false
        if (t.isPassword) return false
        val before = if (add && !t.isShowingHintText) t.text?.toString().orEmpty() else ""
        val b = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, before + text) }
        if (t.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, b)) return true
        s.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("", text))
        return t.performAction(AccessibilityNodeInfo.ACTION_PASTE)
    }

    fun focusedKind(): String = s.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.let { if (it.isPassword) "password field" else "field" }.orEmpty()
    fun enter(): Boolean = s.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.performAction(AccessibilityAction.ACTION_IME_ENTER.id) ?: false

    fun scroll(n: AccessibilityNodeInfo?, direction: String): Boolean {
        val b = Rect(); if (n != null) n.getBoundsInScreen(b) else b.set(bounds)
        b.intersect(Rect(bounds).apply { inset(bounds.width() / 12, bounds.height() / 7) })
        val x = b.exactCenterX(); val y = b.exactCenterY(); val dx = b.width() * 0.38f; val dy = b.height() * 0.36f
        val p = Path()
        when (direction) {
            "up" -> { p.moveTo(x, y - dy); p.lineTo(x, y + dy) }
            "left" -> { p.moveTo(x - dx, y); p.lineTo(x + dx, y) }
            "right" -> { p.moveTo(x + dx, y); p.lineTo(x - dx, y) }
            else -> { p.moveTo(x, y + dy); p.lineTo(x, y - dy) }
        }
        return gesture(p, 380)
    }

    /** What's under a point of the screen, so a tap by picture is checked like any other. */
    fun under(x: Int, y: Int, snap: Snapshot): Item? = snap.nodes.entries.filter { (_, n) -> Rect().also { n.getBoundsInScreen(it) }.contains(x, y) }
        .minByOrNull { (_, n) -> Rect().also { n.getBoundsInScreen(it) }.let { it.width().toLong() * it.height() } }?.let { snap.item(it.key) }?.takeIf { it.kind != "list" }

    fun picture(): Picture? {
        repeat(3) {
            val got = CountDownLatch(1); var bmp: Bitmap? = null
            s.takeScreenshot(Display.DEFAULT_DISPLAY, { it.run() }, object : AccessibilityService.TakeScreenshotCallback {
                override fun onSuccess(r: AccessibilityService.ScreenshotResult) {
                    bmp = Bitmap.wrapHardwareBuffer(r.hardwareBuffer, r.colorSpace)?.copy(Bitmap.Config.ARGB_8888, false); r.hardwareBuffer.close(); got.countDown()
                }
                override fun onFailure(e: Int) { got.countDown() }
            })
            got.await(4, TimeUnit.SECONDS)
            bmp?.let { full ->
                val w = 720; val h = full.height * w / full.width
                val small = Bitmap.createScaledBitmap(full, w, h, true)
                val out = ByteArrayOutputStream(); small.compress(Bitmap.CompressFormat.JPEG, 72, out)
                return Picture(out.toByteArray(), w, h, full.width / w.toFloat())
            }
            Thread.sleep(1100)   // Android allows one picture a second
        }
        return null
    }

    /** Waits until the screen stops changing. */
    fun settle(most: Long = 2500) {
        val end = SystemClock.uptimeMillis() + most
        Thread.sleep(250)
        while (SystemClock.uptimeMillis() < end && SystemClock.uptimeMillis() - s.lastChange < 350) Thread.sleep(50)
    }
}
