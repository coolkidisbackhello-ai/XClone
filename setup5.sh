#!/usr/bin/env bash
set -e

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/proxy/LocalProxyBridge.kt
package com.xclone.app.proxy

import android.net.VpnService
import com.xclone.app.data.ProxyConfig
import kotlinx.coroutines.*
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.charset.StandardCharsets
import java.util.concurrent.atomic.AtomicBoolean

class LocalProxyBridge(
    private val vpnService: VpnService,
    private val upstreamConfig: ProxyConfig,
    private val onError: (String) -> Unit
) {
    private val running = AtomicBoolean(false)
    private var serverSocket: ServerSocket? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    var listenPort: Int = 0
        private set

    fun start(): Int {
        val ss = ServerSocket(0, 128, InetAddress.getByName("127.0.0.1"))
        serverSocket = ss
        listenPort = ss.localPort
        running.set(true)
        scope.launch {
            while (running.get() && !ss.isClosed) {
                try {
                    val client = ss.accept()
                    launch { handleClient(client) }
                } catch (_: Exception) {
                    if (!running.get()) break
                }
            }
        }
        return listenPort
    }

    fun stop() {
        running.set(false)
        runCatching { serverSocket?.close() }
        scope.cancel()
    }

    private suspend fun handleClient(client: Socket) = withContext(Dispatchers.IO) {
        var upstream: Socket? = null
        try {
            client.soTimeout = 15_000
            val cIn = client.getInputStream()
            val cOut = client.getOutputStream()
            if (cIn.read() != 0x05) { client.close(); return@withContext }
            val nMethods = cIn.read().coerceAtLeast(0)
            readN(cIn, nMethods)
            cOut.write(byteArrayOf(0x05, 0x00)); cOut.flush()

            val reqHead = readN(cIn, 4)
            val cmd = reqHead[1].toInt() and 0xFF
            val atyp = reqHead[3].toInt() and 0xFF
            val targetHost = when (atyp) {
                0x01 -> InetAddress.getByAddress(readN(cIn, 4)).hostAddress ?: throw IllegalStateException("Bad IPv4")
                0x03 -> String(readN(cIn, cIn.read()), StandardCharsets.UTF_8)
                0x04 -> InetAddress.getByAddress(readN(cIn, 16)).hostAddress ?: throw IllegalStateException("Bad IPv6")
                else -> throw IllegalStateException("Unsupported ATYP: $atyp")
            }
            val portBytes = readN(cIn, 2)
            val targetPort = ((portBytes[0].toInt() and 0xFF) shl 8) or (portBytes[1].toInt() and 0xFF)
            if (cmd != 0x01) { sendSocks5Error(cOut, 0x07); return@withContext }

            upstream = try {
                ProxyTester.connectUpstreamThroughProxy(upstreamConfig, targetHost, targetPort, vpnService, 12_000)
            } catch (e: Exception) {
                sendSocks5Error(cOut, 0x04)
                onError(e.message ?: "Upstream proxy error")
                return@withContext
            }

            cOut.write(byteArrayOf(0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0)); cOut.flush()
            client.soTimeout = 0
            val uIn = upstream.getInputStream()
            val uOut = upstream.getOutputStream()
            joinAll(launch { pipe(cIn, uOut) }, launch { pipe(uIn, cOut) })
        } catch (_: Exception) {
        } finally {
            runCatching { client.close() }
            runCatching { upstream?.close() }
        }
    }

    private fun pipe(inp: InputStream, out: OutputStream) {
        val buf = ByteArray(16 * 1024)
        try {
            while (true) {
                val n = inp.read(buf)
                if (n <= 0) break
                out.write(buf, 0, n); out.flush()
            }
        } catch (_: Exception) {
        } finally { runCatching { out.flush() } }
    }

    private fun sendSocks5Error(out: OutputStream, rep: Byte) {
        runCatching { out.write(byteArrayOf(0x05, rep, 0x00, 0x01, 0, 0, 0, 0, 0, 0)); out.flush() }
    }

    private fun readN(inp: InputStream, n: Int): ByteArray {
        val buf = ByteArray(n); var off = 0
        while (off < n) {
            val r = inp.read(buf, off, n - off)
            if (r == -1) throw IllegalStateException("EOF")
            off += r
        }
        return buf
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/vpn/XCloneVpnService.kt
package com.xclone.app.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import com.xclone.app.data.ProxyConfig
import com.xclone.app.proxy.LocalProxyBridge
import com.xclone.app.proxy.ProxyTester
import hev.htproxy.TProxyService
import kotlinx.coroutines.*
import kotlinx.serialization.json.Json
import java.io.File

class XCloneVpnService : VpnService() {
    private val json = Json { ignoreUnknownKeys = true }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var tunInterface: ParcelFileDescriptor? = null
    private var bridge: LocalProxyBridge? = null
    private var activeConfigFile: File? = null

    companion object {
        private const val CHANNEL_ID = "xclone_proxy_vpn"
        private const val NOTIF_ID = 4041
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureNotificationChannel()
        val action = intent?.getStringExtra("action") ?: "start"
        if (action == "stop") { stopTunnel(); stopSelf(); return START_NOT_STICKY }

        val proxyJson = intent?.getStringExtra("proxy_json")
        val targetPackagesCsv = intent?.getStringExtra("target_packages") ?: ""
        if (proxyJson.isNullOrBlank()) { notifyError("Konfigurasi proxy kosong."); stopSelf(); return START_NOT_STICKY }

        val config = runCatching { json.decodeFromString<ProxyConfig>(proxyJson) }.getOrNull()
        if (config == null || !config.isValid()) { notifyError("Konfigurasi proxy tidak valid."); stopSelf(); return START_NOT_STICKY }

        startForegroundCompat("Menghubungkan ke ${config.type.label} ${config.host}:${config.port}...")
        scope.launch {
            startTunnel(config, targetPackagesCsv.split(",").map { it.trim() }.filter { it.isNotEmpty() })
        }
        return START_REDELIVER_INTENT
    }

    private suspend fun startTunnel(config: ProxyConfig, targetPackages: List<String>) {
        stopTunnel()
        val testResult = ProxyTester.testProxy(config, vpnService = this)
        if (!testResult.success) {
            notifyError("Proxy gagal (${testResult.errorMessage}). Tidak kembali ke koneksi langsung.")
            return
        }
        if (prepare(this) != null) { notifyError("Izin VPN profil belum disetujui."); return }

        val localBridge = LocalProxyBridge(this, config) { err -> notifyError("Error proxy: $err") }
        val localPort = localBridge.start()
        bridge = localBridge

        val builder = Builder()
            .setSession("XClone Proxy (${config.host})")
            .setMtu(8500)
            .addAddress("198.18.0.1", 32)
            .addRoute("0.0.0.0", 0)
            .addAddress("fc00::1", 128)
            .addRoute("::", 0)
            .addDnsServer("198.18.0.2")

        var allowedCount = 0
        for (pkg in targetPackages) {
            if (pkg == packageName) continue
            runCatching { builder.addAllowedApplication(pkg); allowedCount++ }
        }
        if (allowedCount == 0) { notifyError("Paket target clone tidak ditemukan di profil ini."); stopTunnel(); return }

        val pfd = builder.establish() ?: run { notifyError("Gagal membuat antarmuka TUN VPN."); stopTunnel(); return }
        tunInterface = pfd

        val yml = """
            tunnel:
              mtu: 8500
              ipv4: '198.18.0.1'
              ipv6: 'fc00::1'
            socks5:
              port: $localPort
              address: '127.0.0.1'
              udp: 'tcp'
            mapdns:
              address: '198.18.0.2'
              port: 53
              network: '240.0.0.0'
              netmask: '240.0.0.0'
              cache-size: 10000
            misc:
              connect-timeout: 15000
              tcp-read-write-timeout: 300000
              udp-read-write-timeout: 60000
              log-level: warn
        """.trimIndent()

        val cfgFile = File(cacheDir, "hev_tunnel.yml")
        cfgFile.writeText(yml)
        activeConfigFile = cfgFile

        if (!TProxyService.TProxyStartService(cfgFile.absolutePath, pfd.fd)) {
            notifyError("Native engine tun2socks gagal dijalankan."); stopTunnel(); return
        }
        startForegroundCompat("Aktif (${config.type.label}) • IP Publik: ${testResult.publicIp ?: "-"}")
    }

    private fun stopTunnel() {
        runCatching { TProxyService.TProxyStopService() }
        runCatching { bridge?.stop() }; bridge = null
        runCatching { tunInterface?.close() }; tunInterface = null
        runCatching { activeConfigFile?.delete() }
    }

    override fun onRevoke() { stopTunnel(); stopSelf() }
    override fun onDestroy() { stopTunnel(); scope.cancel(); super.onDestroy() }

    private fun ensureNotificationChannel() {
        val nm = getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL_ID, "XClone Proxy Tunnel", NotificationManager.IMPORTANCE_LOW))
        }
    }

    private fun startForegroundCompat(text: String) {
        val notif = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("XClone Proxy Isolation")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_vp_phone_call)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 34) startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(NOTIF_ID, notif)
    }

    private fun notifyError(msg: String) {
        val nm = getSystemService(NotificationManager::class.java)
        val notif = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("XClone Proxy Error (Fail-Closed)")
            .setContentText(msg)
            .setSmallIcon(android.R.drawable.stat_notify_error)
            .build()
        nm.notify(NOTIF_ID + 1, notif)
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/vpn/VpnPrepareActivity.kt
package com.xclone.app.vpn

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts

class VpnPrepareActivity : ComponentActivity() {
    private var proxyJson: String? = null
    private var targetPackages: String? = null

    private val consentLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == Activity.RESULT_OK) startTunnelService()
        finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        proxyJson = intent.getStringExtra("proxy_json")
        targetPackages = intent.getStringExtra("target_packages")
        val prepareIntent = VpnService.prepare(this)
        if (prepareIntent != null) consentLauncher.launch(prepareIntent)
        else { startTunnelService(); finish() }
    }

    private fun startTunnelService() {
        val svc = Intent(this, XCloneVpnService::class.java).apply {
            putExtra("action", "start")
            putExtra("proxy_json", proxyJson)
            putExtra("target_packages", targetPackages)
        }
        startForegroundService(svc)
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/util/ShortcutHelper.kt
package com.xclone.app.util

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.xclone.app.MainActivity
import com.xclone.app.data.ClonedApp

object ShortcutHelper {
    fun pinClonedAppShortcut(context: Context, clone: ClonedApp, customBitmap: Bitmap?): Boolean {
        if (!ShortcutManagerCompat.isRequestPinShortcutSupported(context)) return false
        val iconBmp = customBitmap ?: drawableToBitmap(runCatching { context.packageManager.getApplicationIcon(clone.packageName) }.getOrNull())
        val launchIntent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            putExtra("launch_clone_user_id", clone.userId)
            putExtra("launch_clone_package", clone.packageName)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val shortcut = ShortcutInfoCompat.Builder(context, "xclone_${clone.id}")
            .setShortLabel(clone.customLabel)
            .setLongLabel("${clone.customLabel} (${clone.profileName})")
            .setIcon(IconCompat.createWithBitmap(iconBmp))
            .setIntent(launchIntent)
            .build()
        return ShortcutManagerCompat.requestPinShortcut(context, shortcut, null)
    }

    fun drawableToBitmap(drawable: Drawable?): Bitmap {
        if (drawable is BitmapDrawable && drawable.bitmap != null) return drawable.bitmap
        val w = (drawable?.intrinsicWidth ?: 128).coerceAtLeast(128)
        val h = (drawable?.intrinsicHeight ?: 128).coerceAtLeast(128)
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        drawable?.setBounds(0, 0, canvas.width, canvas.height)
        drawable?.draw(canvas)
        return bmp
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/ui/XCloneViewModel.kt
package com.xclone.app.ui

import android.app.Application
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.xclone.app.data.*
import com.xclone.app.proxy.ProxyTester
import com.xclone.app.shizuku.ShizukuManager
import com.xclone.app.util.ShortcutHelper
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

class XCloneViewModel(application: Application) : AndroidViewModel(application) {
    val shizukuManager = ShizukuManager(application)
    val repository = XCloneRepository(application)
    private val json = Json { encodeDefaults = true }

    val shizukuStatus: StateFlow<ShizukuStatus> = shizukuManager.status
    val clonedApps: StateFlow<List<ClonedApp>> = repository.clonedApps
    val settings: StateFlow<AppSettings> = repository.settings

    private val _installedApps = MutableStateFlow<List<InstalledAppItem>>(emptyList())
    val installedApps: StateFlow<List<InstalledAppItem>> = _installedApps.asStateFlow()

    private val _profiles = MutableStateFlow<List<AndroidUserInfo>>(emptyList())
    val profiles: StateFlow<List<AndroidUserInfo>> = _profiles.asStateFlow()

    private val _uiMessage = MutableStateFlow<String?>(null)
    val uiMessage: StateFlow<String?> = _uiMessage.asStateFlow()

    private val _isBusy = MutableStateFlow(false)
    val isBusy: StateFlow<Boolean> = _isBusy.asStateFlow()

    private val _proxyTestResult = MutableStateFlow<ProxyTestResult?>(null)
    val proxyTestResult: StateFlow<ProxyTestResult?> = _proxyTestResult.asStateFlow()

    init {
        shizukuManager.registerListeners()
        loadInstalledApps()
        refreshProfiles()
    }

    override fun onCleared() {
        shizukuManager.unregisterListeners()
        super.onCleared()
    }

    fun clearMessage() { _uiMessage.value = null }
    fun clearProxyTestResult() { _proxyTestResult.value = null }

    fun loadInstalledApps() {
        viewModelScope.launch(Dispatchers.IO) {
            val pm = getApplication<Application>().packageManager
            val selfPkg = getApplication<Application>().packageName
            val apps = pm.getInstalledApplications(PackageManager.GET_META_DATA)
                .filter { it.packageName != selfPkg }
                .map { info ->
                    val isSys = (info.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                    val pkgInfo = runCatching { pm.getPackageInfo(info.packageName, 0) }.getOrNull()
                    InstalledAppItem(info.packageName, info.loadLabel(pm).toString(), pkgInfo?.versionName ?: "1.0", isSys)
                }.sortedBy { it.label.lowercase() }
            _installedApps.value = apps
        }
    }

    fun refreshProfiles() {
        viewModelScope.launch(Dispatchers.IO) {
            val svc = shizukuManager.getService() ?: return@launch
            val raw = runCatching { svc.listUsersRaw() }.getOrDefault("")
            _profiles.value = shizukuManager.parseUsers(raw)
            val selfPkg = getApplication<Application>().packageName
            clonedApps.value.forEach { clone ->
                val running = runCatching { svc.isVpnRunningInUser(clone.userId, selfPkg) }.getOrDefault(false)
                if (clone.proxyConfig?.enabled == true && running && clone.tunnelStatus != TunnelStatus.CONNECTED) {
                    repository.addOrUpdateClone(clone.copy(tunnelStatus = TunnelStatus.CONNECTED))
                }
            }
        }
    }

    fun createNewProfile(name: String, mode: Int = settings.value.defaultProfileMode) {
        viewModelScope.launch(Dispatchers.IO) {
            _isBusy.value = true
            try {
                val svc = shizukuManager.getService() ?: run { _uiMessage.value = "Shizuku belum terhubung"; return@launch }
                val res = svc.createProfile(name, mode)
                if (res.startsWith("OK:")) { refreshProfiles(); _uiMessage.value = "Profil \"$name\" berhasil dibuat" }
                else _uiMessage.value = "Gagal membuat profil: ${res.removePrefix("ERR:")}"
            } finally { _isBusy.value = false }
        }
    }

    fun cloneApp(app: InstalledAppItem, customLabel: String, targetUserId: Int?, newProfileName: String, customIcon: Bitmap?) {
        viewModelScope.launch(Dispatchers.IO) {
            _isBusy.value = true
            try {
                val svc = shizukuManager.getService() ?: run { _uiMessage.value = "Hubungkan Shizuku terlebih dahulu"; return@launch }
                var userId = targetUserId
                var profileName = _profiles.value.firstOrNull { it.userId == targetUserId }?.name ?: newProfileName
                if (userId == null) {
                    val createRes = svc.createProfile(newProfileName, settings.value.defaultProfileMode)
                    if (!createRes.startsWith("OK:")) { _uiMessage.value = "Gagal buat profil: ${createRes.removePrefix("ERR:")}"; return@launch }
                    userId = Regex("""created user id (\d+)""").find(createRes)?.groupValues?.get(1)?.toIntOrNull()
                        ?: run { _uiMessage.value = "ID profil gagal dibaca: $createRes"; return@launch }
                    profileName = newProfileName
                }
                val selfPkg = getApplication<Application>().packageName
                if (!svc.isPackageInstalledInUser(userId, selfPkg)) svc.installExistingInUser(userId, selfPkg)
