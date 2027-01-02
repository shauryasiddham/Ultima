package io.github.shauryasiddham.ultron

import android.app.KeyguardManager
import android.util.Log
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/** Carries out one request at a time: at once if the phone can do it by itself, otherwise step by step with Claude. */
class Agent(private val s: UltronService) {
    private val phone = Phone(s)
    private val screen = Screen(s, phone)
    private val line = Executors.newSingleThreadExecutor()
    private val warm = Executors.newSingleThreadExecutor()
    private val run = AtomicInteger()
    @Volatile private var session: MacSession? = null
    @Volatile private var ready: java.util.concurrent.Future<MacSession>? = null
    @Volatile private var readyAt = 0L

    private class Stopped : Exception()
    private class Finished(val say: String, val moment: Spoken.Moment) : Exception()

    private fun system() = Prompt.character(Prefs.ultron, Prefs.villain) + "\n" + Prompt.rules

    /** Starts Claude on the Mac while you're still talking, so the answer comes sooner. */
    @Synchronized fun getReady() {
        val mac = Prefs.mac ?: return
        if (ready != null && System.currentTimeMillis() - readyAt < 90_000) return
        letGo()
        readyAt = System.currentTimeMillis()
        ready = warm.submit<MacSession> { MacSession.connect(s, mac).also { it.open(system()) } }
    }
    @Synchronized private fun take(): MacSession {
        val mac = Prefs.mac ?: throw Finished("That one needs your Mac to think it through. Link it in the ${Prefs.name} app first.", Spoken.Moment.FAILED)
        val r = ready; ready = null
        if (r != null && System.currentTimeMillis() - readyAt < 100_000) try { val m = r.get(20, TimeUnit.SECONDS); if (!m.closed) return m } catch (_: Exception) {}
        return MacSession.connect(s, mac).also { it.open(system()) }
    }
    @Synchronized fun letGo() { val r = ready ?: return; ready = null; warm.execute { try { r.get(1, TimeUnit.SECONDS).close() } catch (_: Exception) {} } }

    fun apps() = phone.apps().map { it.name }

    fun stop() { run.incrementAndGet(); session?.close(); s.voice.hush(); s.overlay.hide() }

    fun start(request: String) {
        val me = run.incrementAndGet()
        session?.close()
        line.execute {
            val end: Finished = try {
                if (s.getSystemService(KeyguardManager::class.java).isKeyguardLocked) throw Finished("Unlock your phone first.", Spoken.Moment.FAILED)
                work(request, me)
            } catch (f: Finished) { f } catch (_: Stopped) { return@execute }
            catch (p: LinkProblem) { Finished(p.message ?: "Something went wrong.", Spoken.Moment.FAILED) }
            catch (e: Exception) { Log.e("Ultron", "failed", e); Finished("Something went wrong. Try again?", Spoken.Moment.FAILED) }
            finally { session?.close(); session = null }
            if (run.get() != me) return@execute
            Log.i("Ultron", "end ${end.moment}: ${end.say}")
            letGo()
            if (end.say.isEmpty()) { s.overlay.hide(); return@execute }
            Prefs.remember(request, end.say)
            val aloud = Prefs.spoken.of(end.say, end.moment, Prefs.ultron)
            s.overlay.answer(end.say, failed = end.moment == Spoken.Moment.FAILED)
            if (aloud != null) s.voice.say(aloud)
        }
    }

    private fun alive(me: Int) { if (run.get() != me) throw Stopped() }

    private fun question(q: String, me: Int): Boolean {
        alive(me)
        val got = CountDownLatch(1); var yes = false
        Prefs.spoken.of(q, Spoken.Moment.QUESTION, Prefs.ultron)?.let { s.voice.say(it) }
        s.overlay.ask(q) { yes = it; got.countDown() }
        val end = System.currentTimeMillis() + 30_000
        while (!got.await(150, TimeUnit.MILLISECONDS)) { alive(me); if (System.currentTimeMillis() > end) break }
        alive(me)
        s.overlay.status("…")
        return yes
    }
    private val refusal get() = Finished(if (Prefs.ultron) "Very well. I won't." else "Okay, I won't.", Spoken.Moment.ANSWER)

    /** Does a direct command; null if it isn't one after all. */
    private fun direct(q: Quick, me: Int): Phone.Result? {
        var r = phone.run(q)
        if (r is Phone.Result.Ask) { if (Prefs.ask != AskMode.NEVER && !question(r.question, me)) throw refusal; r = r.go() }
        return if (r is Phone.Result.Pass) null else r
    }

    private fun work(request: String, me: Int): Finished {
        if (Safety.isProtected(request)) return Finished("That's your Photos Taken folder, so I'm staying out of it.", Spoken.Moment.FAILED)
        Quick.parse(request)?.let { q ->
            when (val r = direct(q, me)) {
                is Phone.Result.Done -> return Finished(r.say, if (r.answer) Spoken.Moment.ANSWER else Spoken.Moment.DONE)
                is Phone.Result.Failed -> return Finished(r.say, Spoken.Moment.FAILED)
                else -> {}
            }
        }
        s.overlay.status("Thinking…")
        val mac = take(); session = mac; alive(me)

        var snap: Screen.Snapshot? = null; var pic: Screen.Picture? = null
        var see = false; var look = false; var shown = false; var typed = ""; var report = ""; var idle = 0; var agreed = false; var did = 0
        val start = buildString {
            append("It is ${LocalDateTime.now().format(DateTimeFormatter.ofPattern("EEEE d MMMM yyyy, HH:mm"))}.\n")
            append("Apps: ${apps().joinToString(", ")}\nIn front now: ${phone.nameOf(screen.front())}\n")
            Prefs.recent().takeIf { it.isNotEmpty() }?.let { append("Just before this:\n$it\n") }
            append("\nRequest: $request")
        }

        for (round in 0 until 40) {
            alive(me)
            var message = if (round == 0) start else ""
            if (report.isNotEmpty()) message += "What happened:\n$report\n"
            pic = null
            if (see || look) {
                snap = screen.read()
                if (Safety.isProtected(snap.words)) return Finished("That's your Photos Taken folder, so I'm staying out of it.", Spoken.Moment.FAILED)
                if (snap.pkg == s.packageName) { message += "The Ultron app is in front, which is off limits. Open another app.\n" }
                else {
                    shown = true
                    message += snap.text
                    // Apps that draw their own buttons have almost no labels.
                    if (look || snap.items.size < 4) pic = screen.picture()
                    if (pic != null) message += "The picture shows the whole screen, ${pic.width}x${pic.height} pixels. Ignore the small status card at the top.\n"
                    else if (look) message += "No picture is available: this app doesn't allow it.\n"
                }
            }
            report = ""; look = false
            val t0 = System.currentTimeMillis()
            val answer = mac.ask(message, pic?.jpeg)
            alive(me)
            Log.i("Ultron", "round $round: ${snap?.app} ${snap?.items?.size} items, answer in ${System.currentTimeMillis() - t0} ms: $answer")
            val reply = Reply.decode(answer)
            if (reply == null) {
                if (++idle > 2) return Finished("I got muddled doing that. Try asking another way?", Spoken.Moment.FAILED)
                report = "That wasn't a JSON object. Reply with only the JSON object.\n"; continue
            }
            if (reply.say.isNotEmpty() && !reply.done) s.overlay.status(reply.say)
            if (reply.look) { look = true; if (++idle <= 5 && reply.steps.isEmpty()) continue }
            if (reply.see) { see = true; if (++idle <= 5 && reply.steps.isEmpty()) continue }
            if (reply.steps.isEmpty()) {
                if (reply.done) return Finished(reply.say.ifEmpty { "Done." }, if (did > 0) Spoken.Moment.DONE else Spoken.Moment.ANSWER)
                if (++idle > 5) return Finished("I couldn't find a way to do that.", Spoken.Moment.FAILED)
                report = "No steps were given. Give steps, or done.\n"; continue
            }
            idle = 0
            if (Prefs.ask == AskMode.ALWAYS && !agreed) { if (!question("Go ahead? ${reply.say.ifEmpty { request }}", me)) throw refusal; agreed = true }

            var failed = false
            for ((n, step) in reply.steps.take(12).withIndex()) {
                alive(me)
                val problem: String? = try { perform(step, snap, pic, typed, shown, me) { typed = it } } catch (i: Info) { report += "${n + 1}. ${step.verb}: ${i.text}\n"; did++; null }
                if (problem == null) did++
                report += if (problem == null) "${n + 1}. ${step.verb}: ok\n" else "${n + 1}. ${step.verb} failed: $problem\n"
                Log.i("Ultron", "  ${step.verb} ${step.args} -> ${problem ?: "ok"}")
                if (problem != null) { failed = true; break }
            }
            val asking = reply.steps.any { it.verb == "look_up" }
            if (reply.done && !failed && !asking) return Finished(reply.say.ifEmpty { "Done." }, Spoken.Moment.DONE)
            if (reply.steps.any { it.verb !in listOf("phone", "look_up") }) { see = true; screen.settle() }
        }
        return Finished("That's taking too many steps, so I've stopped.", Spoken.Moment.FAILED)
    }

    /** Something a step found out, for Claude to read. */
    private class Info(val text: String) : Exception()

    /** Does one step. Returns what went wrong, or null. */
    private fun perform(step: Step, snap: Screen.Snapshot?, pic: Screen.Picture?, typed: String, shown: Boolean, me: Int, nowTyped: (String) -> Unit): String? {
        var id = step.id; val name = step["label"]
        // A number that doesn't match its name is a slip: trust the name.
        if (id != null && name != null && snap?.item(id)?.let { !sameName(it.label, name) && it.label.isNotEmpty() } == true) id = null
        if (id == null && name != null) {
            val can = snap?.items?.filter { it.id != null && it.kind != "list" } ?: emptyList()
            id = (can.firstOrNull { it.label.equals(name, true) } ?: can.firstOrNull { it.label.contains(name, true) })?.id ?: return "nothing called “$name” on screen"
        }
        val item = id?.let { snap?.item(it) }; val node = id?.let { snap?.nodes?.get(it) }
        if (id != null && (item == null || node == null)) return "there's no [$id] in the list"

        var place = Place(app = "", pkg = "")
        var x = 0f; var y = 0f
        if (step.verb in listOf("tap", "long_press", "tap_at", "type", "enter", "scroll")) {
            // The app in front may have changed since the list was read, and that decides what's safe.
            val front = screen.front()
            if (snap == null) return "you haven't seen the screen yet; reply {\"see\":true}"
            if (front != snap.pkg && (id != null || step.verb == "tap_at")) return "another app came to the front"
            if (node != null && !node.refresh()) return "that has gone from the screen; look at the new list"
            if (item != null && !item.enabled) return "“${item.label}” can't be used right now"
            var target = item
            if (step.verb == "tap_at") {
                pic ?: return "tap_at needs a picture; reply look first"
                x = (step.number("x") ?: return "x is missing").toFloat() * pic.scale; y = (step.number("y") ?: return "y is missing").toFloat() * pic.scale
                if (x < 0 || y < 0 || x > pic.width * pic.scale || y > pic.height * pic.scale) return "that point is off the screen"
                target = screen.under(x.toInt(), y.toInt(), snap)
            }
            // Names made up from an app's own code ("(send_button)") still say what a button does.
            place = Place(phone.nameOf(front), front, target?.label.orEmpty().replace(Regex("^\\((.*)\\)$"), "$1"), target?.kind ?: if (step.verb in listOf("type", "enter")) screen.focusedKind() else "", typed, snap.app)
        } else place = Place(phone.nameOf(screen.front()), "")

        when (val v = Safety.check(step, place, s.packageName)) {
            is Safety.Verdict.Never -> throw Finished(v.why, Spoken.Moment.FAILED)
            is Safety.Verdict.Ask -> if (v.always || Prefs.ask != AskMode.NEVER) {
                if (!question(v.question, me)) throw refusal
                if (place.pkg.isNotEmpty() && screen.front() != place.pkg) return "another app came to the front while the user was deciding"
            }
            Safety.Verdict.Go -> {}
        }
        alive(me)

        when (step.verb) {
            "tap", "long_press" -> { node ?: return "which item? give an id and label"; if (!screen.tap(node, step.verb == "long_press")) return "it didn't respond"; if (Safety.soundsRisky(place.target)) nowTyped(""); Thread.sleep(350) }
            "tap_at" -> { if (!screen.touch(x, y)) return "it didn't respond"; Thread.sleep(350) }
            "type" -> { val t = step["text"] ?: ""; if (!screen.type(node, t, step.flag("add"))) return "that field won't take text"; nowTyped(t); Thread.sleep(200) }
            "enter" -> { if (!screen.enter()) return "there's no Enter key here; tap the button instead"; nowTyped(""); Thread.sleep(300) }
            "scroll" -> { if (!screen.scroll(node, step["direction"] ?: "down")) return "it didn't scroll"; Thread.sleep(250) }
            "back", "home", "recents", "notifications", "quick_settings" -> { if (phone.button(step.verb.replace('_', ' ')) !is Phone.Result.Done) return "the phone wouldn't"; nowTyped(""); Thread.sleep(400) }
            "open_app" -> {
                val app = phone.open(step["app"] ?: "") ?: return "no app called “${step["app"]}”"
                nowTyped("")
                val end = System.currentTimeMillis() + 6000
                while (screen.front() != app.pkg) { alive(me); if (System.currentTimeMillis() > end) return "${app.name} didn't come to the front"; Thread.sleep(100) }
                screen.settle(3000)
            }
            "open_url" -> { if (!phone.browse(step["url"] ?: "")) return "nothing could open that"; nowTyped(""); Thread.sleep(1500) }
            "wait" -> { val end = System.currentTimeMillis() + ((step.number("seconds") ?: 1.0).coerceIn(0.1, 10.0) * 1000).toLong(); while (System.currentTimeMillis() < end) { alive(me); Thread.sleep(100) } }
            "phone" -> when (val r = Quick.parse(step["command"] ?: "")?.let { direct(it, me) }) {
                null, is Phone.Result.Pass, is Phone.Result.Ask -> return "I don't know that command"
                is Phone.Result.Done -> throw Info(r.say.ifEmpty { "ok" })
                is Phone.Result.Failed -> return r.say
            }
            "look_up" -> {
                // A question to the web must never carry something from your screen.
                if (shown) return "the web can't be searched after seeing the screen; use the browser instead"
                s.overlay.status("Looking that up…")
                val web = MacSession.connect(s, Prefs.mac ?: return "no Mac")
                try { web.open(Prompt.LOOK_UP, web = true); throw Info(web.ask(step["question"] ?: return "no question")) } finally { web.close() }
            }
            else -> return "there's no step called ${step.verb}"
        }
        return null
    }
}
