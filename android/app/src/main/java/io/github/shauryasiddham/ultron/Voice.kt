package io.github.shauryasiddham.ultron

import android.content.Context
import android.media.AudioAttributes
import android.speech.tts.TextToSpeech
import java.util.Locale

/** Reads answers aloud with the phone's own voice. */
class Voice(context: Context) {
    private var ready = false
    private var waiting: String? = null
    private val tts: TextToSpeech = TextToSpeech(context) { ok -> ready = ok == TextToSpeech.SUCCESS; waiting?.let { say(it) }; waiting = null }

    fun say(text: String) {
        if (!ready) { waiting = text; return }
        tts.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
        // Google's American men's voices, best first; otherwise whatever the phone speaks with.
        val all = try { tts.voices.orEmpty().filter { !it.isNetworkConnectionRequired } } catch (_: Exception) { emptyList() }
        val want = if (Prefs.ultron) listOf("en-us-x-iom", "en-us-x-iol", "en-us-x-tpd") else listOf("en-gb-x-rjs", "en-gb-x-gbd", "en-gb-x-gbb")
        val v = want.firstNotNullOfOrNull { w -> all.firstOrNull { it.name.startsWith(w) } }
        if (v != null) tts.voice = v else tts.language = if (Prefs.ultron) Locale.US else Locale.UK
        tts.setPitch(if (Prefs.ultron) 0.88f else 1f); tts.setSpeechRate(1.03f)
        tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "u")
    }
    fun hush() { waiting = null; if (ready) tts.stop() }
    fun close() = tts.shutdown()
}
