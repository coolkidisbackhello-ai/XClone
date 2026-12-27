#!/usr/bin/env bash
set -e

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
