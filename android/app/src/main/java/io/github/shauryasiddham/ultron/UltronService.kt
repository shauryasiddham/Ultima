package io.github.shauryasiddham.ultron

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent

/** The part that stays on: it can see and touch the screen, and shows the round button. Android starts it once it's allowed in Settings. */
class UltronService : AccessibilityService() {
    lateinit var overlay: Overlay; private set
    lateinit var voice: Voice; private set
    lateinit var agent: Agent; private set
    /** When the screen last changed. */
    @Volatile var lastChange = 0L

    override fun onServiceConnected() {
        overlay = Overlay(this); voice = Voice(this); agent = Agent(this)
        here = this
        overlay.bubble(Prefs.bubble)
        Prefs.changes.intValue++
    }
    override fun onAccessibilityEvent(e: AccessibilityEvent) { if (e.packageName != packageName) lastChange = SystemClock.uptimeMillis() }
    override fun onInterrupt() {}
    override fun onUnbind(i: Intent?): Boolean { here = null; if (::agent.isInitialized) { agent.stop(); overlay.close(); voice.close() }; Prefs.changes.intValue++; return false }

    fun talk() { voice.hush(); startActivity(Intent(this, AskActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)) }

    companion object { @Volatile var here: UltronService? = null }
}
