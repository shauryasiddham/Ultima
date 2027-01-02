package io.github.shauryasiddham.ultron

import android.Manifest
import android.annotation.SuppressLint
import android.app.role.RoleManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning

/** Setup and settings. */
class MainActivity : ComponentActivity() {
    private var offer by mutableStateOf<MacAddress?>(null)
    private var macStatus by mutableStateOf("")
    private val allow = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { Prefs.changes.intValue++ }

    override fun onCreate(b: Bundle?) {
        super.onCreate(b); enableEdgeToEdge(SystemBarStyle.dark(0), SystemBarStyle.dark(0))
        setContent { MaterialTheme(darkColorScheme(primary = Color(Prefs.accent), surface = Color(0xFF161012), background = Color(0xFF0B0708))) { Page() } }
        read(intent)
    }
    override fun onNewIntent(i: Intent) { super.onNewIntent(i); read(i) }
    override fun onResume() { super.onResume(); Prefs.changes.intValue++; if (Prefs.mac != null && macStatus.isEmpty()) checkMac() }

    private fun read(i: Intent?) {
        // Any app could send a link, so linking always waits for a tap on "Link".
        i?.data?.let { offer = MacAddress.parse(it.toString()) }
        if (i?.getStringExtra("ask") == "calls") allow.launch(arrayOf(Manifest.permission.READ_CONTACTS, Manifest.permission.CALL_PHONE))
    }

    private fun checkMac() {
        val mac = Prefs.mac ?: return
        macStatus = "Looking for ${mac.name}…"
        Thread {
            val t = try { MacSession.connect(this, mac).run { val h = hello(); close(); if (h.optBoolean("claude")) "Connected, and Claude is ready." else "Connected, but Claude isn't signed in on your Mac." } } catch (e: Exception) { e.message ?: "I can't reach your Mac." }
            runOnUiThread { macStatus = t }
        }.start()
    }

    private fun scan() {
        GmsBarcodeScanning.getClient(this, GmsBarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()).startScan()
            .addOnSuccessListener { c -> offer = MacAddress.parse(c.rawValue ?: ""); if (offer == null) macStatus = "That isn't Ultima's code." }
            .addOnFailureListener { macStatus = "The scanner isn't ready yet. Try again in a minute." }
    }

    private fun go(i: Intent) { try { startActivity(i) } catch (_: Exception) { startActivity(Intent(Settings.ACTION_SETTINGS)) } }
    private fun has(p: String) = checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    @SuppressLint("BatteryLife")
    @Composable private fun Page() {
        Prefs.changes.intValue
        val accent = Color(Prefs.accent); val on = UltronService.here != null
        Box(Modifier.fillMaxSize().background(Color(0xFF0B0708)).background(Brush.verticalGradient(listOf(accent.copy(alpha = .2f), Color.Transparent), endY = 1100f))) {
            Column(Modifier.verticalScroll(rememberScrollState()).systemBarsPadding().padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 10.dp)) {
                    key(Prefs.ultron) { AndroidView({ Orb(it) }, Modifier.size(58.dp)) }
                    Column(Modifier.padding(start = 14.dp)) {
                        Text(Prefs.name, color = Color.White, fontSize = 30.sp, fontWeight = FontWeight.Bold)
                        Text(if (!on) "A few things to switch on first" else if (Prefs.mac == null) "Ready for simple commands. Link your Mac for the rest." else "Ready", color = Color.White.copy(alpha = .65f), fontSize = 15.sp)
                    }
                }
                if (on) Chip("Talk to ${Prefs.name}", accent) { UltronService.here?.talk() }

                Section("Setup") {
                    Todo("See and touch the screen", "Settings › Accessibility › Downloaded apps › Ultron. This is what lets him use your apps.", on) { go(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)) }
                    Todo("Microphone", "Only while the panel says he's listening.", has(Manifest.permission.RECORD_AUDIO)) { allow.launch(arrayOf(Manifest.permission.RECORD_AUDIO)) }
                    Todo("Contacts and calls", "So “call Mum” works.", has(Manifest.permission.READ_CONTACTS) && has(Manifest.permission.CALL_PHONE)) { allow.launch(arrayOf(Manifest.permission.READ_CONTACTS, Manifest.permission.CALL_PHONE)) }
                    Todo("Keep running", "Stops the phone closing him to save battery.", getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)) { go(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))) }
                    Todo("Hold the power button to talk", "Make him the phone's assistant app. Optional: the round button always works.", getSystemService(RoleManager::class.java).isRoleHeld(RoleManager.ROLE_ASSISTANT)) { go(Intent(Settings.ACTION_VOICE_INPUT_SETTINGS)) }
                }

                Section("Your Mac") {
                    val mac = Prefs.mac
                    Note(if (mac == null) "Anything more than a simple command is worked out by Claude on your Mac. In Ultima, open Settings › ${Prefs.name} › Phone, switch it on, then scan the code." else "${mac.name}: ${macStatus.ifEmpty { "linked" }}")
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Chip(if (mac == null) "Scan the code" else "Scan again", if (mac == null) accent else Color.White.copy(alpha = .12f)) { scan() }
                        if (mac != null) { Chip("Check", Color.White.copy(alpha = .12f)) { checkMac() }; Chip("Unlink", Color.White.copy(alpha = .12f)) { Prefs.mac = null; macStatus = "" } }
                    }
                }

                Section("Asking first") { AskMode.entries.forEach { m -> Choice(m.title, Prefs.ask == m) { Prefs.ask = m } }; Note(Prefs.ask.note + " He never types passwords or PINs.") }
                Section("How much he says") { Spoken.entries.forEach { m -> Choice(m.title, Prefs.spoken == m) { Prefs.spoken = m } }; Note("The whole answer is always shown.") }
                Section("Who he is") {
                    Choice("Ultron", Prefs.ultron) { Prefs.ultron = true; UltronService.here?.overlay?.bubble(Prefs.bubble) }
                    Choice("Jarvis", !Prefs.ultron) { Prefs.ultron = false; UltronService.here?.overlay?.bubble(Prefs.bubble) }
                    if (Prefs.ultron) Flip("Movie villain manner", Prefs.villain) { Prefs.villain = it }
                }
                Section("Button") { Flip("Show the round button over other apps", Prefs.bubble) { Prefs.bubble = it; UltronService.here?.overlay?.bubble(it) }; Note("Drag it anywhere along the sides.") }
                Text("Version ${BuildConfig.VERSION_NAME}", color = Color.White.copy(alpha = .4f), fontSize = 13.sp, modifier = Modifier.padding(6.dp, 4.dp, 6.dp, 20.dp))
            }
        }
        offer?.let { m ->
            AlertDialog({ offer = null }, { TextButton({ Prefs.mac = m; offer = null; macStatus = ""; checkMac() }) { Text("Link") } }, dismissButton = { TextButton({ offer = null }) { Text("Cancel") } },
                title = { Text("Link to ${m.name}?") }, text = { Text("Only do this if the code came from your own Mac. What you ask, and what's on screen while he works, goes through it to Claude.") })
        }
    }

    @Composable private fun Section(t: String, c: @Composable ColumnScope.() -> Unit) = Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(26.dp)).background(Color(0xFF171113)).border(1.dp, Color.White.copy(alpha = .07f), RoundedCornerShape(26.dp)).padding(18.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(t, color = Color.White, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(bottom = 4.dp)); c()
    }
    @Composable private fun Note(t: String) = Text(t, color = Color.White.copy(alpha = .6f), fontSize = 14.sp, lineHeight = 20.sp, modifier = Modifier.padding(vertical = 4.dp))
    @Composable private fun Todo(t: String, why: String, done: Boolean, tap: () -> Unit) = Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).clickable(onClick = tap).padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) { Text(t, color = Color.White, fontSize = 16.sp); Text(why, color = Color.White.copy(alpha = .55f), fontSize = 13.sp, lineHeight = 18.sp) }
        Text(if (done) "✓ On" else "Turn on", color = if (done) Color(0xFF58D68D) else Color(Prefs.accent), fontSize = 15.sp, fontWeight = FontWeight.Medium)
    }
    @Composable private fun Choice(t: String, on: Boolean, tap: () -> Unit) = Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).clip(RoundedCornerShape(14.dp)).clickable(onClick = tap), verticalAlignment = Alignment.CenterVertically) { RadioButton(on, tap); Text(t, color = Color.White, fontSize = 16.sp, modifier = Modifier.padding(start = 4.dp)) }
    @Composable private fun Flip(t: String, on: Boolean, set: (Boolean) -> Unit) = Row(Modifier.fillMaxWidth().heightIn(min = 50.dp).clip(RoundedCornerShape(14.dp)).clickable { set(!on) }, verticalAlignment = Alignment.CenterVertically) { Text(t, color = Color.White, fontSize = 16.sp, modifier = Modifier.weight(1f)); Switch(on, set) }
}
