package io.github.shauryasiddham.ultron

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** The panel that listens (or lets you type), over whatever app you're in. It closes before anything is done, so that app is in front again. */
class AskActivity : ComponentActivity() {
    private var heard by mutableStateOf("")
    private var hint by mutableStateOf("")
    private var level by mutableFloatStateOf(0f)
    private var typing by mutableStateOf(false)
    private var ear: SpeechRecognizer? = null
    private var sent = false
    private val allow = registerForActivityResult(ActivityResultContracts.RequestPermission()) { if (it) listen() else { hint = "I can't hear you without the microphone. Type instead."; typing = true } }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setContent { Panel() }
        begin()
    }
    override fun onNewIntent(i: Intent) { super.onNewIntent(i); if (!typing) { ear?.destroy(); begin() } }

    private fun begin() {
        val s = UltronService.here
        if (s == null) { startActivity(Intent(this, MainActivity::class.java)); finish(); return }
        s.voice.hush(); s.agent.getReady()
        hint = if (Prefs.ultron) "Speak." else "Go ahead, I'm listening…"
        if (typing) return
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) listen() else allow.launch(Manifest.permission.RECORD_AUDIO)
    }

    private fun listen() {
        if (!SpeechRecognizer.isRecognitionAvailable(this)) { hint = "This phone has no speech recognition switched on. Type instead."; typing = true; return }
        ear?.destroy(); heard = ""
        ear = SpeechRecognizer.createSpeechRecognizer(this).apply {
            setRecognitionListener(object : RecognitionListener {
                override fun onPartialResults(r: Bundle) { best(r)?.let { heard = it } }
                override fun onResults(r: Bundle) { best(r)?.let { heard = it }; if (heard.isNotBlank()) send(heard) else again() }
                override fun onError(e: Int) {
                    level = 0f
                    when {
                        heard.isNotBlank() -> send(heard)
                        e == SpeechRecognizer.ERROR_NO_MATCH || e == SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> again()
                        e == SpeechRecognizer.ERROR_NETWORK || e == SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> hint = "Speech needs the internet right now. Tap the ring to try again, or type."
                        else -> hint = "I couldn't listen. Tap the ring to try again, or type."
                    }
                }
                override fun onRmsChanged(v: Float) { level = ((v + 2) / 12).coerceIn(0f, 1f) }
                override fun onReadyForSpeech(p: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onBufferReceived(b: ByteArray?) {}
                override fun onEndOfSpeech() { level = 0f }
                override fun onEvent(t: Int, p: Bundle?) {}
            })
            startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM).putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                // The names of your apps, so they're heard right.
                .putStringArrayListExtra(RecognizerIntent.EXTRA_BIASING_STRINGS, ArrayList(UltronService.here?.agent?.apps().orEmpty().take(90) + listOf("Ultron", "Jarvis"))))
        }
    }
    private fun best(r: Bundle) = r.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()?.takeIf { it.isNotBlank() }
    private fun again() { hint = "I didn't hear anything. Tap the ring to try again." }

    private fun send(t: String) {
        if (sent || t.isBlank()) return
        sent = true; val s = UltronService.here
        finish(); @Suppress("DEPRECATION") overridePendingTransition(0, 0)
        window.decorView.postDelayed({ s?.agent?.start(t.trim()) }, 180)
    }

    /** The round button would sit on top of the panel. */
    override fun onStart() { super.onStart(); UltronService.here?.overlay?.hideBubble(true) }
    override fun onStop() { super.onStop(); UltronService.here?.overlay?.hideBubble(false); ear?.destroy(); ear = null; if (!sent) { UltronService.here?.agent?.letGo(); if (!isChangingConfigurations) finish() } }

    @Composable private fun Panel() {
        val accent = Color(Prefs.accent)
        val size by animateFloatAsState(1f + level * 0.35f, label = "level")
        var text by remember { mutableStateOf("") }
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xB3000000)))).clickable(remember { MutableInteractionSource() }, null) { finish() }, contentAlignment = Alignment.BottomCenter) {
            Column(Modifier.imePadding().navigationBarsPadding().padding(12.dp).widthIn(max = 560.dp).fillMaxWidth().clip(RoundedCornerShape(34.dp)).background(Color(0xFF100A0C))
                .border(1.dp, accent.copy(alpha = .45f), RoundedCornerShape(34.dp)).clickable(remember { MutableInteractionSource() }, null) {}.padding(22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(heard.ifEmpty { hint }, color = if (heard.isEmpty()) Color.White.copy(alpha = .6f) else Color.White, fontSize = 21.sp, lineHeight = 28.sp, fontWeight = FontWeight.Medium, modifier = Modifier.fillMaxWidth())
                Spacer(Modifier.height(18.dp))
                if (typing) {
                    val focus = remember { FocusRequester() }
                    LaunchedEffect(Unit) { focus.requestFocus() }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        BasicTextField(text, { text = it }, Modifier.weight(1f).clip(RoundedCornerShape(24.dp)).background(Color.White.copy(alpha = .09f)).padding(18.dp, 14.dp).focusRequester(focus), textStyle = TextStyle(Color.White, 17.sp),
                            cursorBrush = SolidColor(accent), maxLines = 5, keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send), keyboardActions = KeyboardActions(onSend = { send(text) }))
                        Spacer(Modifier.width(10.dp)); Chip("Send", accent) { send(text) }
                    }
                } else Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
                    Chip("Type", Color.White.copy(alpha = .12f)) { ear?.destroy(); ear = null; typing = true }
                    Box(Modifier.size(84.dp).clip(CircleShape).clickable { begin() }, contentAlignment = Alignment.Center) {
                        Canvas(Modifier.size(56.dp)) {
                            drawCircle(accent.copy(alpha = .22f), this.size.minDimension / 2 * size * 1.3f); drawCircle(accent, this.size.minDimension / 2 * size, style = androidx.compose.ui.graphics.drawscope.Stroke(9f)); drawCircle(Color.White, this.size.minDimension / 5)
                        }
                    }
                    Chip("Cancel", Color.White.copy(alpha = .12f)) { finish() }
                }
            }
        }
    }
}

@Composable fun Chip(t: String, fill: Color, tap: () -> Unit) = Box(Modifier.heightIn(min = 48.dp).clip(RoundedCornerShape(24.dp)).background(fill).clickable(onClick = tap).padding(horizontal = 20.dp), contentAlignment = Alignment.Center) { Text(t, color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.Medium) }
