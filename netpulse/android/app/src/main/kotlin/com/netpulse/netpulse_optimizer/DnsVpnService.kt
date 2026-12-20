package com.netpulse.netpulse_optimizer

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import java.io.FileInputStream
import java.io.FileOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.util.concurrent.Executors
import kotlin.concurrent.thread

/**
 * DNS-only local VPN (no root, no traffic leaves through us except DNS).
 *
 * The tunnel claims a single virtual DNS address (10.111.222.1). Android sends
 * all DNS lookups there because it is the VPN's DNS server, and only that /32
 * is routed into the tunnel, so all other traffic keeps using Wi-Fi/cellular
 * directly. Each UDP/53 packet is unwrapped, forwarded to the chosen resolver
 * over a protect()-ed socket (so it bypasses the tunnel), and the answer is
 * wrapped back into an IPv4/UDP packet and written to the tunnel.
 */
class DnsVpnService : VpnService() {
    companion object {
        const val VIRTUAL_DNS = "10.111.222.1"
        const val TUN_ADDR = "10.111.222.2"
        private const val CHANNEL = "netpulse_dns"

        fun start(ctx: Context, primary: String, secondary: String?) {
            val i = Intent(ctx, DnsVpnService::class.java)
                .putExtra("primary", primary).putExtra("secondary", secondary)
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        }

        fun stop(ctx: Context) {
            ctx.startService(Intent(ctx, DnsVpnService::class.java).setAction("stop"))
        }
    }

    @Volatile private var running = false
    private var tun: ParcelFileDescriptor? = null
    private val pool = Executors.newFixedThreadPool(8)
    private var upstreams: List<InetAddress> = emptyList()

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "stop") { shutdown(); stopSelf(); return START_NOT_STICKY }
        val primary = intent?.getStringExtra("primary") ?: "1.1.1.1"
        val secondary = intent?.getStringExtra("secondary")
        upstreams = listOfNotNull(primary, secondary).map { InetAddress.getByName(it) }
        startForegroundCompat("Encrypted-path DNS active: $primary")
        shutdown()
        tun = Builder()
            .setSession("NetPulse DNS")
            .addAddress(TUN_ADDR, 32)
            .addDnsServer(VIRTUAL_DNS)
            .addRoute(VIRTUAL_DNS, 32)
            .setBlocking(true)
            .setMtu(1500)
            .apply { if (Build.VERSION.SDK_INT >= 29) setMetered(false) }
            .establish()
        running = tun != null
        if (running) thread(name = "dns-tun") { loop() }
        return START_STICKY
    }

    private fun loop() {
        val fd = tun ?: return
        val input = FileInputStream(fd.fileDescriptor)
        val output = FileOutputStream(fd.fileDescriptor)
        val buf = ByteArray(32767)
        while (running) {
            val n = try { input.read(buf) } catch (_: Exception) { -1 }
            if (n <= 0) { if (!running) break; continue }
            val pkt = buf.copyOf(n)
            val q = parseUdp(pkt) ?: continue
            if (q.dstPort != 53) continue
            pool.execute {
                val answer = forward(q.payload) ?: return@execute
                val reply = buildUdp(q.dst, q.src, 53, q.srcPort, answer)
                synchronized(output) { try { output.write(reply) } catch (_: Exception) {} }
            }
        }
    }

    /** Forward one DNS message; try the secondary if the primary times out. */
    private fun forward(query: ByteArray): ByteArray? {
        for (server in upstreams) {
            try {
                DatagramSocket().use { s ->
                    protect(s) // keep this socket outside the tunnel
                    s.soTimeout = 2500
                    s.send(DatagramPacket(query, query.size, server, 53))
                    val resp = ByteArray(4096)
                    val p = DatagramPacket(resp, resp.size)
                    s.receive(p)
                    return resp.copyOf(p.length)
                }
            } catch (_: Exception) { /* next upstream */ }
        }
        return null
    }

    private class Udp(val src: ByteArray, val dst: ByteArray, val srcPort: Int, val dstPort: Int, val payload: ByteArray)

    private fun parseUdp(p: ByteArray): Udp? {
        if (p.size < 28 || (p[0].toInt() shr 4) != 4 || p[9].toInt() != 17) return null
        val ihl = (p[0].toInt() and 0x0F) * 4
        if (p.size < ihl + 8) return null
        val sp = ((p[ihl].toInt() and 0xFF) shl 8) or (p[ihl + 1].toInt() and 0xFF)
        val dp = ((p[ihl + 2].toInt() and 0xFF) shl 8) or (p[ihl + 3].toInt() and 0xFF)
        val len = ((p[ihl + 4].toInt() and 0xFF) shl 8) or (p[ihl + 5].toInt() and 0xFF)
        if (len < 8 || ihl + len > p.size) return null
        return Udp(p.copyOfRange(12, 16), p.copyOfRange(16, 20), sp, dp, p.copyOfRange(ihl + 8, ihl + len))
    }

    private fun buildUdp(src: ByteArray, dst: ByteArray, sp: Int, dp: Int, data: ByteArray): ByteArray {
        val total = 20 + 8 + data.size
        val b = ByteArray(total)
        b[0] = 0x45; b[2] = (total shr 8).toByte(); b[3] = total.toByte()
        b[6] = 0x40 // DF
        b[8] = 64; b[9] = 17
        System.arraycopy(src, 0, b, 12, 4); System.arraycopy(dst, 0, b, 16, 4)
        val csum = checksum(b, 0, 20)
        b[10] = (csum shr 8).toByte(); b[11] = csum.toByte()
        b[20] = (sp shr 8).toByte(); b[21] = sp.toByte(); b[22] = (dp shr 8).toByte(); b[23] = dp.toByte()
        val ul = 8 + data.size
        b[24] = (ul shr 8).toByte(); b[25] = ul.toByte() // UDP checksum 0 = none (valid for IPv4)
        System.arraycopy(data, 0, b, 28, data.size)
        return b
    }

    private fun checksum(b: ByteArray, off: Int, len: Int): Int {
        var sum = 0L
        var i = off
        while (i < off + len) {
            sum += ((b[i].toInt() and 0xFF) shl 8) or (b[i + 1].toInt() and 0xFF)
            i += 2
        }
        while (sum shr 16 != 0L) sum = (sum and 0xFFFF) + (sum shr 16)
        return sum.inv().toInt() and 0xFFFF
    }

    private fun startForegroundCompat(text: String) {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "DNS optimizer", NotificationManager.IMPORTANCE_LOW))
        }
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val n: Notification = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else @Suppress("DEPRECATION") Notification.Builder(this))
            .setContentTitle("NetPulse DNS optimizer")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(1, n)
        }
    }

    private fun shutdown() {
        running = false
        try { tun?.close() } catch (_: Exception) {}
        tun = null
    }

    override fun onRevoke() { shutdown(); stopSelf() }
    override fun onDestroy() { shutdown(); pool.shutdownNow(); super.onDestroy() }
}
