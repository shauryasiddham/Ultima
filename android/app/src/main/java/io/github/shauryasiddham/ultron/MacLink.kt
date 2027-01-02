package io.github.shauryasiddham.ultron

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.Uri
import android.util.Base64
import org.json.JSONObject
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.security.SecureRandom
import java.util.concurrent.CountDownLatch
import java.util.concurrent.ExecutorCompletionService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** One connection's encryption: fresh keys from the shared secret and both sides' random numbers, and counted messages, so nothing can be read, changed or replayed. */
class LinkCrypto(secret: ByteArray, phoneNonce: ByteArray, macNonce: ByteArray, phone: Boolean) {
    private val up = derive(secret, "c2s", phoneNonce, macNonce)
    private val down = derive(secret, "s2c", phoneNonce, macNonce)
    private val mine = if (phone) up else down
    private val theirs = if (phone) down else up
    private var sent = 0L
    private var got = 0L

    private fun derive(secret: ByteArray, way: String, a: ByteArray, b: ByteArray): SecretKeySpec {
        val m = Mac.getInstance("HmacSHA256"); m.init(SecretKeySpec(secret, "HmacSHA256"))
        m.update(way.toByteArray()); m.update(a); m.update(b)
        return SecretKeySpec(m.doFinal(), "AES")
    }
    private fun run(mode: Int, key: SecretKeySpec, n: Long, d: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(mode, key, GCMParameterSpec(128, ByteBuffer.allocate(12).putInt(0).putLong(n).array()))
        return c.doFinal(d)
    }
    fun seal(d: ByteArray) = run(Cipher.ENCRYPT_MODE, mine, sent++, d)
    fun open(d: ByteArray): ByteArray { val out = run(Cipher.DECRYPT_MODE, theirs, got, d); got++; return out }
}

/** What the phone knows about the Mac it's linked to. */
data class MacAddress(val secret: ByteArray, val hosts: List<String>, val port: Int, val name: String) {
    companion object {
        const val PORT = 47823
        /** ultron://link?k=…&h=192.168.1.5,100.64.0.3&p=47823&n=My%20Mac (the code shown in Ultima's Settings). */
        fun parse(text: String): MacAddress? {
            val u = try { Uri.parse(text.trim()) } catch (_: Exception) { return null }
            if (u.scheme != "ultron" || u.host != "link") return null
            val k = try { Base64.decode(u.getQueryParameter("k") ?: return null, Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING) } catch (_: Exception) { return null }
            if (k.size != 32) return null
            return MacAddress(k, (u.getQueryParameter("h") ?: "").split(",").filter { it.isNotBlank() }, u.getQueryParameter("p")?.toIntOrNull() ?: PORT, u.getQueryParameter("n") ?: "your Mac")
        }
    }
}

class LinkProblem(message: String) : IOException(message)

/** One conversation with Claude, through the Mac. Use off the main thread. */
class MacSession private constructor(private val socket: Socket, private val crypto: LinkCrypto) {
    private val input = DataInputStream(socket.getInputStream().buffered())
    private val output = DataOutputStream(socket.getOutputStream().buffered())
    @Volatile var closed = false; private set

    private fun send(o: JSONObject) { val d = crypto.seal(o.toString().toByteArray()); output.writeInt(d.size); output.write(d); output.flush() }
    private fun receive(): JSONObject {
        val n = input.readInt(); if (n < 16 || n > 8_000_000) throw IOException("bad size")
        val d = ByteArray(n); input.readFully(d)
        return JSONObject(String(crypto.open(d)))
    }
    private fun request(o: JSONObject, patience: Int): JSONObject = try {
        socket.soTimeout = patience
        send(o)
        val r = receive()
        if (!r.optBoolean("ok")) throw LinkProblem(r.optString("error").ifEmpty { "Your Mac couldn't do that." })
        r
    } catch (e: LinkProblem) { throw e } catch (e: Exception) { close(); throw LinkProblem(if (e is java.net.SocketTimeoutException) "Claude took too long. Try again?" else "I lost the connection to your Mac.") }

    /** The Mac's name and whether Claude is ready there. */
    fun hello(): JSONObject = request(JSONObject().put("t", "hello"), 6000)
    fun open(system: String, web: Boolean = false) { request(JSONObject().put("t", "open").put("system", system).put("web", web), 15_000) }
    fun ask(text: String, jpeg: ByteArray? = null): String {
        val o = JSONObject().put("t", "ask").put("text", text)
        if (jpeg != null) o.put("jpeg", Base64.encodeToString(jpeg, Base64.NO_WRAP))
        return request(o, 100_000).getString("text")
    }
    fun close() { closed = true; try { socket.close() } catch (_: Exception) {} }

    companion object {
        /** Tries every address the Mac may be at together; the first one that proves it knows the secret wins. */
        fun connect(context: Context, mac: MacAddress, wait: Long = 7000): MacSession {
            val pool = Executors.newCachedThreadPool()
            val done = ExecutorCompletionService<MacSession>(pool)
            val end = System.currentTimeMillis() + wait
            var open = 0
            val tried = HashSet<String>()
            fun attempt(host: String, port: Int) { if (tried.add("$host:$port")) { done.submit { join(host, port, mac.secret, wait.toInt()) }; open++ } }
            mac.hosts.forEach { attempt(it, mac.port) }
            val found = java.util.concurrent.LinkedBlockingQueue<Pair<String, Int>>()
            val stop = discover(context) { h, p -> found.add(h to p) }
            try {
                while (System.currentTimeMillis() < end) {
                    while (true) { val f = found.poll() ?: break; attempt(f.first, f.second) }
                    val f = done.poll(120, TimeUnit.MILLISECONDS) ?: continue
                    open--
                    val s = try { f.get() } catch (_: Exception) { continue }
                    Prefs.rememberHost(s.socket.inetAddress.hostAddress ?: "")
                    // Anything that answers late is let go.
                    val rest = open
                    Thread { repeat(rest) { try { done.poll(wait, TimeUnit.MILLISECONDS)?.get()?.close() } catch (_: Exception) {} }; pool.shutdownNow() }.start()
                    return s
                }
            } finally { stop() }
            pool.shutdownNow()
            throw LinkProblem("I can't reach your Mac. Is it awake, with Ultima open, and on the same Wi-Fi?")
        }

        private fun join(host: String, port: Int, secret: ByteArray, wait: Int): MacSession {
            val s = Socket()
            try {
                s.connect(InetSocketAddress(host, port), wait)
                s.soTimeout = 5000; s.tcpNoDelay = true; s.keepAlive = true
                val mine = ByteArray(16).also { SecureRandom().nextBytes(it) }
                s.getOutputStream().apply { write("ULT1".toByteArray()); write(mine); flush() }
                val theirs = ByteArray(16); DataInputStream(s.getInputStream()).readFully(theirs)
                val session = MacSession(s, LinkCrypto(secret, mine, theirs, phone = true))
                session.hello()
                return session
            } catch (e: Exception) { s.close(); throw e }
        }

        /** Looks for Macs running Ultima on this Wi-Fi. Returns what stops the search. */
        private fun discover(context: Context, found: (String, Int) -> Unit): () -> Unit {
            val nsd = context.getSystemService(NsdManager::class.java) ?: return {}
            val l = object : NsdManager.DiscoveryListener {
                override fun onServiceFound(i: NsdServiceInfo) {
                    @Suppress("DEPRECATION")
                    nsd.resolveService(i, object : NsdManager.ResolveListener {
                        override fun onServiceResolved(r: NsdServiceInfo) { r.host?.hostAddress?.let { found(it, r.port) } }
                        override fun onResolveFailed(i: NsdServiceInfo, e: Int) {}
                    })
                }
                override fun onDiscoveryStarted(t: String) {}
                override fun onDiscoveryStopped(t: String) {}
                override fun onServiceLost(i: NsdServiceInfo) {}
                override fun onStartDiscoveryFailed(t: String, e: Int) {}
                override fun onStopDiscoveryFailed(t: String, e: Int) {}
            }
            return try { nsd.discoverServices("_ultron._tcp.", NsdManager.PROTOCOL_DNS_SD, l); { try { nsd.stopServiceDiscovery(l) } catch (_: Exception) {} } } catch (_: Exception) { {} }
        }
    }
}
