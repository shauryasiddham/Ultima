package io.github.shauryasiddham.ultron

import android.app.Application
import android.content.Context
import android.content.SharedPreferences
import android.util.Base64
import androidx.compose.runtime.mutableIntStateOf

class UltronApp : Application() {
    override fun onCreate() { super.onCreate(); Prefs.p = getSharedPreferences("ultron", Context.MODE_PRIVATE) }
}

/** What you chose, and the last few things said. Nothing here leaves the phone except as part of a request. */
object Prefs {
    lateinit var p: SharedPreferences
    /** Goes up on every change, so the settings page redraws. */
    val changes = mutableIntStateOf(0)
    private fun edit(f: SharedPreferences.Editor.() -> Unit) { p.edit().apply(f).apply(); changes.intValue++ }

    var ultron: Boolean get() = p.getBoolean("ultron", true); set(v) = edit { putBoolean("ultron", v) }
    var villain: Boolean get() = p.getBoolean("villain", false); set(v) = edit { putBoolean("villain", v) }
    var spoken: Spoken get() = Spoken.entries.getOrElse(p.getInt("spoken", 1)) { Spoken.FIRST }; set(v) = edit { putInt("spoken", v.ordinal) }
    var ask: AskMode get() = AskMode.entries.getOrElse(p.getInt("ask", 1)) { AskMode.RISKY }; set(v) = edit { putInt("ask", v.ordinal) }
    var bubble: Boolean get() = p.getBoolean("bubble", true); set(v) = edit { putBoolean("bubble", v) }
    var bubbleX: Int get() = p.getInt("bubbleX", -1); set(v) = p.edit().putInt("bubbleX", v).apply()
    var bubbleY: Int get() = p.getInt("bubbleY", -1); set(v) = p.edit().putInt("bubbleY", v).apply()
    val name: String get() = if (ultron) "Ultron" else "Jarvis"
    val accent: Int get() = if (ultron) 0xFFFF3B30.toInt() else 0xFF3EC6FF.toInt()

    var mac: MacAddress?
        get() {
            val k = p.getString("macKey", null) ?: return null
            return MacAddress(Base64.decode(k, Base64.NO_WRAP), (p.getString("macHosts", "") ?: "").split(",").filter { it.isNotEmpty() }, p.getInt("macPort", MacAddress.PORT), p.getString("macName", null) ?: "your Mac")
        }
        set(m) = edit {
            if (m == null) { remove("macKey"); remove("macHosts"); remove("macName") }
            else { putString("macKey", Base64.encodeToString(m.secret, Base64.NO_WRAP)); putString("macHosts", m.hosts.joinToString(",")); putInt("macPort", m.port); putString("macName", m.name) }
        }

    /** The Mac's address changes with the network: keep the last few that worked. */
    fun rememberHost(h: String) {
        val m = mac ?: return
        if (h.isEmpty() || m.hosts.firstOrNull() == h) return
        p.edit().putString("macHosts", (listOf(h) + m.hosts.filter { it != h }).take(6).joinToString(",")).apply()
    }

    private val turns = ArrayDeque<Triple<Long, String, String>>()
    @Synchronized fun remember(asked: String, said: String) { turns.addLast(Triple(System.currentTimeMillis(), asked, said)); while (turns.size > 6) turns.removeFirst() }
    /** The last quarter of an hour, so "and tell Dad too" makes sense. */
    @Synchronized fun recent(): String = turns.filter { System.currentTimeMillis() - it.first < 15 * 60_000 }.joinToString("\n") { "User: ${it.second}\nYou: ${it.third}" }
}
