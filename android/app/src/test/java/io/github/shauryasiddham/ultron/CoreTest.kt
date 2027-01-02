package io.github.shauryasiddham.ultron

import org.junit.Assert.*
import org.junit.Test

class CoreTest {
    @Test fun quickCommands() {
        val cases = mapOf(
            "Open WhatsApp." to Quick.Open("whatsapp"), "hey Ultron, turn on the torch" to Quick.Torch(true), "flashlight off" to Quick.Torch(false),
            "turn the volume up" to Quick.Volume(null, 1), "volume to 40%" to Quick.Volume(40), "mute" to Quick.Volume(0), "set brightness to 70 percent" to Quick.Brightness(70),
            "set a timer for 10 minutes" to Quick.Timer(600), "timer for twenty five minutes" to Quick.Timer(1500), "set a 5 minute timer" to Quick.Timer(300), "start a timer for an hour" to Quick.Timer(3600),
            "set an alarm for 7:30 am" to Quick.Alarm(7, 30), "wake me up at 6" to Quick.Alarm(6, 0), "set an alarm for 9 pm" to Quick.Alarm(21, 0), "set an alarm for 12 am" to Quick.Alarm(0, 0),
            "call mum" to Quick.Call("mum"), "navigate to Changi Airport" to Quick.Directions("changi airport"), "go home" to Quick.Button("home"), "take a screenshot" to Quick.Button("screenshot"),
            "pause the music" to Quick.Media("pause"), "next song" to Quick.Media("next"), "how much battery do I have left?" to Quick.Tell("battery"), "what time is it" to Quick.Tell("time"),
            "could you please lock my phone" to Quick.Button("lock"),
        )
        for ((said, want) in cases) assertEquals(said, want, Quick.parse(said))
        for (said in listOf("open WhatsApp and message Mum", "message mum I'm late", "call mum on whatsapp", "play Adele on Spotify", "what's the capital of Peru", "set an alarm for 27", "open the second chat in whatsapp"))
            assertNull(said, Quick.parse(said))
    }

    @Test fun replies() {
        val r = Reply.decode("""Sure: {"say":"Opening","steps":[{"do":"tap","id":12,"label":"Search"},{"do":"type","text":"a \"b\"","add":true},{"x":1}],"done":false}""")!!
        assertEquals(2, r.steps.size); assertEquals(12, r.steps[0].id); assertTrue(r.steps[1].flag("add")); assertFalse(r.done)
        assertTrue(Reply.decode("""{"see":true}""")!!.see)
        assertNull(Reply.decode("hello")); assertNull(Reply.decode("{}"))
    }

    private fun check(verb: String, target: String, pkg: String = "com.android.chrome", kind: String = "button", typed: String = "", vararg args: Pair<String, String>) =
        Safety.check(Step(verb, mapOf(*args)), Place("App", pkg, target, kind, typed), own = "me")

    @Test fun safety() {
        fun asks(v: Safety.Verdict) = v is Safety.Verdict.Ask
        assertTrue(asks(check("tap", "Send"))); assertTrue(asks(check("tap", "Delete chat"))); assertTrue(asks(check("tap", "Post")))
        assertEquals(Safety.Verdict.Ask("Send “hi” in App?"), check("tap", "", "com.whatsapp", typed = "hi"))
        assertTrue(asks(check("enter", "", "com.whatsapp", typed = "hi"))); assertEquals(Safety.Verdict.Go, check("enter", "", typed = "ramen"))
        assertTrue((check("tap", "Pay $12.50") as Safety.Verdict.Ask).always); assertTrue((check("tap", "Place order") as Safety.Verdict.Ask).always)
        assertEquals(Safety.Verdict.Go, check("tap", "Search")); assertEquals(Safety.Verdict.Go, check("tap", "Ali, can you send me the file from yesterday's meeting please"))
        assertEquals(Safety.Verdict.Go, check("tap", "Mum, Order pizza?, 10:30", kind = "item")); assertTrue(asks(check("tap", "Pay, $12.50", kind = "item")))
        assertTrue(asks(check("tap", "Blue thing", args = arrayOf("risky" to "true"))))
        assertTrue(check("type", "PIN", kind = "password field") is Safety.Verdict.Never)
        assertTrue(check("tap", "Photos Taken") is Safety.Verdict.Never); assertTrue(check("tap", "Never ask", pkg = "me") is Safety.Verdict.Never)
        assertTrue(check("open_url", "", args = arrayOf("url" to "intent://x")) is Safety.Verdict.Never)
        assertEquals(Safety.Verdict.Go, check("open_url", "", args = arrayOf("url" to "maps.google.com/?q=ramen")))
    }

    @Test fun names() {
        val apps = listOf("Google", "Google Maps", "YouTube", "YouTube Music", "WhatsApp", "Clock", "Play Store", "Calculator")
        assertEquals("Google Maps", matchApp("maps", apps)); assertEquals("YouTube", matchApp("you tube", apps)); assertEquals("WhatsApp", matchApp("the WhatsApp app", apps)); assertNull(matchApp("Folio", apps))
        assertTrue(sameName("Search chats", "Search")); assertFalse(sameName("8", "48"))
    }

    @Test fun screenText() {
        val t = ScreenText.describe("Chrome", listOf(Item(1, "switch", "Wi-Fi", checked = true), Item(null, "text", "Hello\n there"), Item(null, "text", "Hello there"), Item(2, "field", "Name", "Ann", focused = true)))
        assertEquals("App: Chrome\n[1] switch \"Wi-Fi\" (on)\n- Hello there\n[2] field \"Name\" = \"Ann\" (typing here)\n", t)
    }

    @Test fun spoken() {
        assertEquals("Done.", Spoken.WORD.of("The message has been sent to Mum.", Spoken.Moment.DONE, true))
        assertEquals("That's 12.", Spoken.WORD.of("That's 12.", Spoken.Moment.ANSWER, true))
        assertEquals("It will rain at 4.30 p.m. today.", Spoken.FIRST.of("It will rain at 4.30 p.m. today. Take an umbrella.", Spoken.Moment.ANSWER, true))
    }

    /** The same numbers are checked in the Mac's LinkTests, so both ends are known to agree. */
    @Test fun linkMatchesMac() {
        val key = ByteArray(32) { it.toByte() }
        val c = LinkCrypto(key, ByteArray(16) { 1 }, ByteArray(16) { 2 }, phone = true)
        val sealed = c.seal("hello".toByteArray())
        assertEquals("3334bd7be48ecf37734d115ea5596c0d9b21ca3ecc", sealed.joinToString("") { "%02x".format(it) })
        val mac = LinkCrypto(key, ByteArray(16) { 1 }, ByteArray(16) { 2 }, phone = false)
        assertEquals("hello", String(mac.open(sealed)))
        assertEquals("hi", String(c.open(mac.seal("hi".toByteArray()))))
        assertThrows(Exception::class.java) { mac.open(sealed) }   // a repeated message is refused
    }
}
