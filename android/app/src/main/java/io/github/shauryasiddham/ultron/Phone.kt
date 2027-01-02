package io.github.shauryasiddham.ultron

import android.Manifest
import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.net.Uri
import android.os.BatteryManager
import android.os.SystemClock
import android.provider.AlarmClock
import android.provider.ContactsContract
import android.provider.Settings
import android.view.KeyEvent
import java.time.LocalDate
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** Things the phone does directly, without looking at the screen. */
class Phone(private val c: AccessibilityService) {
    data class App(val name: String, val pkg: String)
    sealed class Result {
        data class Done(val say: String, val answer: Boolean = false) : Result()
        data class Failed(val say: String) : Result()
        /** Needs a yes first; then [go]. */
        data class Ask(val question: String, val go: () -> Result) : Result()
        /** Not something the phone does directly after all. */
        object Pass : Result()
    }

    private var cached: List<App> = emptyList()
    private var cachedAt = 0L
    fun apps(): List<App> {
        if (cached.isEmpty() || SystemClock.elapsedRealtime() - cachedAt > 60_000) {
            val pm = c.packageManager
            cached = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
                .map { App(it.loadLabel(pm).toString(), it.activityInfo.packageName) }.filter { it.pkg != c.packageName }.distinctBy { it.pkg }.sortedBy { it.name.lowercase() }
            cachedAt = SystemClock.elapsedRealtime()
        }
        return cached
    }
    fun nameOf(pkg: String) = apps().firstOrNull { it.pkg == pkg }?.name ?: try { c.packageManager.run { getApplicationLabel(getApplicationInfo(pkg, 0)).toString() } } catch (_: Exception) { pkg.substringAfterLast('.') }

    fun open(name: String): App? {
        val all = apps()
        val app = matchApp(name, all.map { it.name })?.let { n -> all.first { it.name == n } } ?: return null
        val i = c.packageManager.getLaunchIntentForPackage(app.pkg) ?: return null
        return if (start(i)) app else null
    }
    fun start(i: Intent): Boolean = try { c.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)); true } catch (_: Exception) { false }

    fun run(q: Quick): Result = when (q) {
        is Quick.Open -> open(q.app)?.let { Result.Done("Opening ${it.name}.") } ?: Result.Pass
        is Quick.Torch -> torch(q.on)
        is Quick.Volume -> volume(q)
        is Quick.Brightness -> brightness(q)
        is Quick.Timer -> if (start(Intent(AlarmClock.ACTION_SET_TIMER).putExtra(AlarmClock.EXTRA_LENGTH, q.seconds).putExtra(AlarmClock.EXTRA_SKIP_UI, true).putExtra(AlarmClock.EXTRA_MESSAGE, Prefs.name)))
            Result.Done("Timer set for ${spell(q.seconds)}.") else Result.Failed("Your clock app won't take timers from me.")
        is Quick.Alarm -> if (start(Intent(AlarmClock.ACTION_SET_ALARM).putExtra(AlarmClock.EXTRA_HOUR, q.hour).putExtra(AlarmClock.EXTRA_MINUTES, q.minute).putExtra(AlarmClock.EXTRA_SKIP_UI, true)))
            Result.Done("Alarm set for ${LocalTime.of(q.hour, q.minute).format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))}.") else Result.Failed("Your clock app won't take alarms from me.")
        is Quick.Call -> call(q.who)
        is Quick.Directions -> if (start(Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com/maps/dir/?api=1&destination=${Uri.encode(q.to)}"))))
            Result.Done("Directions to ${q.to}.") else Result.Failed("I couldn't open maps.")
        is Quick.Media -> { media(q.what); Result.Done(when (q.what) { "play" -> "Playing."; "pause" -> "Paused."; "next" -> "Next song."; else -> "Previous song." }) }
        is Quick.Button -> button(q.what)
        is Quick.Tell -> Result.Done(when (q.what) {
            "time" -> "It's ${LocalTime.now().format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))}."
            "date" -> "It's ${LocalDate.now().format(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL))}."
            else -> c.getSystemService(BatteryManager::class.java).let { "${it.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)} percent${if (it.isCharging) ", and charging" else ""}." }
        }, answer = true)
    }

    private fun spell(s: Int): String {
        fun n(x: Int, w: String) = if (x == 0) null else "$x $w${if (x == 1) "" else "s"}"
        return listOfNotNull(n(s / 3600, "hour"), n(s % 3600 / 60, "minute"), n(s % 60, "second")).joinToString(" and ")
    }

    private fun torch(on: Boolean): Result = try {
        val m = c.getSystemService(CameraManager::class.java)
        m.setTorchMode(m.cameraIdList.first { m.getCameraCharacteristics(it).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true }, on)
        Result.Done(if (on) "Torch on." else "Torch off.")
    } catch (_: Exception) { Result.Failed("I couldn't reach the torch. Is the camera in use?") }

    private fun volume(q: Quick.Volume): Result {
        val a = c.getSystemService(AudioManager::class.java)
        val max = a.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val to = q.percent?.let { Math.round(it / 100f * max) } ?: (a.getStreamVolume(AudioManager.STREAM_MUSIC) + q.change * maxOf(1, max / 7))
        a.setStreamVolume(AudioManager.STREAM_MUSIC, to.coerceIn(0, max), AudioManager.FLAG_SHOW_UI)
        return Result.Done("Volume ${Math.round(a.getStreamVolume(AudioManager.STREAM_MUSIC) * 100f / max)} percent.")
    }

    private fun brightness(q: Quick.Brightness): Result {
        if (!Settings.System.canWrite(c)) {
            start(Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, Uri.parse("package:${c.packageName}")))
            return Result.Failed("Turn on “modify system settings” for me here, then ask again.")
        }
        val r = c.contentResolver
        // The slider isn't straight: half way along is far less than half the light.
        fun toRaw(p: Int) = Math.round(Math.pow(p / 100.0, 2.2) * 254 + 1).toInt()
        val now = Math.round(Math.pow((Settings.System.getInt(r, Settings.System.SCREEN_BRIGHTNESS, 128) - 1).coerceAtLeast(0) / 254.0, 1 / 2.2) * 100).toInt()
        val p = (q.percent ?: (now + q.change * 20)).coerceIn(2, 100)
        Settings.System.putInt(r, Settings.System.SCREEN_BRIGHTNESS_MODE, Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL)
        Settings.System.putInt(r, Settings.System.SCREEN_BRIGHTNESS, toRaw(p))
        return Result.Done("Brightness $p percent.")
    }

    private fun media(what: String) {
        val a = c.getSystemService(AudioManager::class.java)
        val k = when (what) { "play" -> KeyEvent.KEYCODE_MEDIA_PLAY; "pause" -> KeyEvent.KEYCODE_MEDIA_PAUSE; "next" -> KeyEvent.KEYCODE_MEDIA_NEXT; else -> KeyEvent.KEYCODE_MEDIA_PREVIOUS }
        a.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, k)); a.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, k))
    }

    fun button(what: String): Result {
        val ok = c.performGlobalAction(when (what) {
            "home" -> AccessibilityService.GLOBAL_ACTION_HOME; "back" -> AccessibilityService.GLOBAL_ACTION_BACK; "recents" -> AccessibilityService.GLOBAL_ACTION_RECENTS
            "notifications" -> AccessibilityService.GLOBAL_ACTION_NOTIFICATIONS; "quick settings" -> AccessibilityService.GLOBAL_ACTION_QUICK_SETTINGS
            "screenshot" -> AccessibilityService.GLOBAL_ACTION_TAKE_SCREENSHOT; else -> AccessibilityService.GLOBAL_ACTION_LOCK_SCREEN })
        return if (ok) Result.Done("") else Result.Failed("The phone wouldn't let me.")
    }

    private fun call(who: String): Result {
        fun dial(number: String, name: String) = Result.Ask("Call $name?") {
            val may = c.checkSelfPermission(Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
            if (start(Intent(if (may) Intent.ACTION_CALL else Intent.ACTION_DIAL, Uri.fromParts("tel", number, null)))) Result.Done(if (may) "Calling $name." else "Press the green button to call $name.") else Result.Failed("I couldn't start the call.")
        }
        if (who.count { it.isDigit() } >= 3 && who.all { it.isDigit() || it in "+ -()" }) return dial(who, who)
        if (c.checkSelfPermission(Manifest.permission.READ_CONTACTS) != PackageManager.PERMISSION_GRANTED) {
            start(Intent(c, MainActivity::class.java).putExtra("ask", "calls"))
            return Result.Failed("Allow contacts and calls first, then ask again.")
        }
        val people = ArrayList<Pair<String, String>>()
        c.contentResolver.query(Uri.withAppendedPath(ContactsContract.CommonDataKinds.Phone.CONTENT_FILTER_URI, Uri.encode(who)),
            arrayOf(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME, ContactsContract.CommonDataKinds.Phone.NUMBER), null, null, "${ContactsContract.CommonDataKinds.Phone.IS_SUPER_PRIMARY} DESC")
            ?.use { while (it.moveToNext() && people.size < 30) people.add(it.getString(0) to it.getString(1)) }
        val name = matchApp(who, people.map { it.first }) ?: people.firstOrNull()?.first ?: return Result.Failed("I can't find $who in your contacts.")
        return dial(people.first { it.first == name }.second, name)
    }

    fun browse(url: String): Boolean {
        val s = if (Regex("^https?://", RegexOption.IGNORE_CASE).containsMatchIn(url)) url else "https://$url"
        return start(Intent(Intent.ACTION_VIEW, Uri.parse(s)).addCategory(Intent.CATEGORY_BROWSABLE))
    }
}
