package com.netpulse.netpulse_optimizer

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.VpnService
import android.net.wifi.ScanResult
import android.net.wifi.WifiInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

/**
 * Android native bridge for NetPulse (API 29+).
 *
 *  wifiLink  -> WifiInfo from NetworkCapabilities.transportInfo (API 31+) or
 *               WifiManager.connectionInfo, joined with the matching ScanResult
 *               for channel width.
 *  scan      -> WifiManager.startScan + scanResults (throttled by Android to
 *               4 scans / 2 min for foreground apps).
 *  netInfo   -> LinkProperties: default-route gateway, DNS servers, Private DNS.
 *  applyDns  -> local VpnService that captures only DNS traffic (no root).
 */
class MainActivity : FlutterActivity() {
    private val channelName = "netpulse/native"
    private var pendingPermission: MethodChannel.Result? = null
    private var pendingVpn: MethodChannel.Result? = null
    private var pendingDns: Pair<String, String?>? = null

    private val wifi by lazy { applicationContext.getSystemService(WIFI_SERVICE) as WifiManager }
    private val cm by lazy { getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "ensurePermissions" -> ensurePermissions(result)
                    "wifiLink" -> result.success(wifiLink())
                    "scan" -> result.success(scan())
                    "netInfo" -> result.success(netInfo())
                    "applyDns" -> applyDns(call.argument<String>("primary")!!, call.argument<String>("secondary"), result)
                    "clearDns" -> { DnsVpnService.stop(this); result.success(null) }
                    "openSettings" -> { openSettings(call.argument<String>("page") ?: "wifi"); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("native", e.message, null)
            }
        }
    }

    // ------------------------------------------------------------ permissions
    private fun neededPermissions(): Array<String> {
        val p = mutableListOf(Manifest.permission.ACCESS_FINE_LOCATION)
        if (Build.VERSION.SDK_INT >= 33) {
            p += Manifest.permission.NEARBY_WIFI_DEVICES
            p += Manifest.permission.POST_NOTIFICATIONS
        }
        return p.toTypedArray()
    }

    private fun ensurePermissions(result: MethodChannel.Result) {
        val missing = neededPermissions().filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) { result.success(true); return }
        pendingPermission = result
        requestPermissions(missing.toTypedArray(), 42)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 42) {
            val fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
            pendingPermission?.success(fine)
            pendingPermission = null
        }
    }

    // ------------------------------------------------------------ Wi-Fi link
    @Suppress("DEPRECATION")
    private fun currentWifiInfo(): WifiInfo? {
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return null
        if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return null
        if (Build.VERSION.SDK_INT >= 31) {
            (caps.transportInfo as? WifiInfo)?.let { return it }
        }
        return wifi.connectionInfo
    }

    private fun wifiLink(): Map<String, Any?>? {
        val info = currentWifiInfo() ?: return null
        val bssid = info.bssid?.lowercase()
        val match = safeScanResults().firstOrNull { it.BSSID.lowercase() == bssid }
        @Suppress("DEPRECATION")
        val ssid = info.ssid?.trim('"')?.takeUnless { it == WifiManager.UNKNOWN_SSID.trim('<', '>') || it == "<unknown ssid>" }
        return mapOf(
            "ssid" to ssid,
            "bssid" to bssid,
            "rssi" to info.rssi,
            "linkSpeed" to info.linkSpeed,
            "txLinkSpeed" to info.txLinkSpeedMbps,
            "rxLinkSpeed" to info.rxLinkSpeedMbps,
            "frequency" to info.frequency,
            "channelWidth" to (match?.let { widthMhz(it.channelWidth) }),
            "standard" to if (Build.VERSION.SDK_INT >= 30) standardName(info.wifiStandard) else null,
        )
    }

    private fun standardName(s: Int): String = when (s) {
        8 -> "Wi-Fi 7 (802.11be)"
        6 -> "Wi-Fi 6/6E (802.11ax)"
        5 -> "Wi-Fi 5 (802.11ac)"
        4 -> "Wi-Fi 4 (802.11n)"
        1 -> "Legacy 802.11a/b/g"
        else -> "Unknown"
    }

    private fun widthMhz(w: Int): Int = when (w) {
        ScanResult.CHANNEL_WIDTH_40MHZ -> 40
        ScanResult.CHANNEL_WIDTH_80MHZ -> 80
        ScanResult.CHANNEL_WIDTH_160MHZ, ScanResult.CHANNEL_WIDTH_80MHZ_PLUS_MHZ -> 160
        5 -> 320 // CHANNEL_WIDTH_320MHZ (API 33)
        else -> 20
    }

    // ------------------------------------------------------------ scanning
    private fun safeScanResults(): List<ScanResult> = try {
        if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED) wifi.scanResults else emptyList()
    } catch (_: SecurityException) { emptyList() }

    private fun scan(): List<Map<String, Any?>> {
        @Suppress("DEPRECATION")
        wifi.startScan() // may be throttled; we then return the cached results
        val connected = currentWifiInfo()?.bssid?.lowercase()
        return safeScanResults().map {
            mapOf(
                "ssid" to (if (Build.VERSION.SDK_INT >= 33) it.wifiSsid?.toString()?.trim('"') else @Suppress("DEPRECATION") it.SSID),
                "bssid" to it.BSSID.lowercase(),
                "rssi" to it.level,
                "frequency" to it.frequency,
                "channelWidth" to widthMhz(it.channelWidth),
                "centerFrequency" to (if (it.channelWidth == ScanResult.CHANNEL_WIDTH_20MHZ || it.centerFreq0 == 0) it.frequency
                    else if (it.channelWidth == ScanResult.CHANNEL_WIDTH_160MHZ && it.centerFreq1 != 0) it.centerFreq1 else it.centerFreq0),
                "connected" to (it.BSSID.lowercase() == connected),
            )
        }
    }

    // ------------------------------------------------------------ network
    private fun netInfo(): Map<String, Any?> {
        val net = cm.activeNetwork
        val lp: LinkProperties? = net?.let { cm.getLinkProperties(it) }
        val caps = net?.let { cm.getNetworkCapabilities(it) }
        val gw = lp?.routes?.firstOrNull { it.isDefaultRoute && it.gateway is Inet4Address }?.gateway?.hostAddress
        val ip = lp?.linkAddresses?.firstOrNull { it.address is Inet4Address }?.address?.hostAddress
        val transport = when {
            caps == null -> null
            caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            else -> "other"
        }
        return mapOf(
            "gateway" to gw,
            "localIp" to ip,
            "dnsServers" to (lp?.dnsServers?.mapNotNull { it.hostAddress } ?: emptyList<String>()),
            "interfaceName" to lp?.interfaceName,
            "transport" to transport,
            "privateDnsActive" to (lp?.isPrivateDnsActive ?: false),
            "privateDnsServer" to lp?.privateDnsServerName,
        )
    }

    // ------------------------------------------------------------ DNS tunnel
    private fun applyDns(primary: String, secondary: String?, result: MethodChannel.Result) {
        val consent = VpnService.prepare(this)
        if (consent == null) {
            DnsVpnService.start(this, primary, secondary)
            result.success("DNS tunnel started: $primary")
        } else {
            pendingVpn = result
            pendingDns = primary to secondary
            startActivityForResult(consent, 77)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 77) {
            val r = pendingVpn; val d = pendingDns
            pendingVpn = null; pendingDns = null
            if (resultCode == RESULT_OK && d != null) {
                DnsVpnService.start(this, d.first, d.second)
                r?.success("DNS tunnel started: ${d.first}")
            } else {
                r?.error("denied", "VPN permission was not granted", null)
            }
        }
    }

    private fun openSettings(page: String) {
        val action = when (page) {
            "location" -> Settings.ACTION_LOCATION_SOURCE_SETTINGS
            "privateDns" -> Settings.ACTION_WIRELESS_SETTINGS
            "vpn" -> Settings.ACTION_VPN_SETTINGS
            else -> Settings.ACTION_WIFI_SETTINGS
        }
        startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
