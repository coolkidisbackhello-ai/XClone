#!/usr/bin/env bash
set -e

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/shizuku/XCloneUserService.kt
package com.xclone.app.shizuku

import android.os.Build
import java.io.BufferedReader
import java.io.InputStreamReader
import kotlin.system.exitProcess

class XCloneUserService : IXCloneUserService.Stub() {

    private fun execShell(cmd: String): Pair<Int, String> {
        return try {
            val process = Runtime.getRuntime().exec(arrayOf("sh", "-c", cmd))
            val out = BufferedReader(InputStreamReader(process.inputStream)).use { it.readText() }
            val err = BufferedReader(InputStreamReader(process.errorStream)).use { it.readText() }
            val code = process.waitFor()
            val combined = buildString {
                if (out.isNotBlank()) append(out.trim())
                if (err.isNotBlank()) {
                    if (isNotEmpty()) append("\n")
                    append(err.trim())
                }
            }
            code to combined
        } catch (e: Exception) {
            -1 to (e.message ?: "Shell execution error")
        }
    }

    private fun sanitizeArg(input: String): String =
        "'" + input.replace("'", "'\"'\"'") + "'"

    override fun listUsersRaw(): String {
        val (_, out) = execShell("pm list users")
        return out
    }

    override fun createProfile(name: String, mode: Int): String {
        val safeName = sanitizeArg(name.ifBlank { "XClone Space" })
        val cmd = when (mode) {
            1 -> {
                if (Build.VERSION.SDK_INT >= 34) {
                    "pm create-user --profileOf 0 --user-type android.os.usertype.profile.CLONE $safeName"
                } else {
                    "pm create-user --profileOf 0 --managed $safeName"
                }
            }
            2 -> "pm create-user $safeName"
            else -> "pm create-user --profileOf 0 --managed $safeName"
        }
        val (code, out) = execShell(cmd)
        return if (code == 0) "OK:$out" else "ERR:$out"
    }

    override fun removeProfile(userId: Int): Boolean {
        if (userId <= 0) return false
        val (code, _) = execShell("pm remove-user $userId")
        return code == 0
    }

    override fun installExistingInUser(userId: Int, packageName: String): String {
        if (userId < 0) return "ERR:Invalid userId"
        val (code, out) = execShell("pm install-existing --user $userId ${sanitizeArg(packageName)}")
        return if (code == 0 || out.contains("installed for user", ignoreCase = true)) {
            "OK:$out"
        } else {
            "ERR:$out"
        }
    }

    override fun uninstallFromUser(userId: Int, packageName: String): String {
        if (userId <= 0) return "ERR:Cannot uninstall from primary User 0"
        val (code, out) = execShell("pm uninstall --user $userId ${sanitizeArg(packageName)}")
        return if (code == 0 || out.contains("Success", ignoreCase = true)) "OK:$out" else "ERR:$out"
    }

    override fun isPackageInstalledInUser(userId: Int, packageName: String): Boolean {
        val (code, out) = execShell("pm list packages --user $userId ${sanitizeArg(packageName)}")
        return code == 0 && out.lines().any { it.trim() == "package:$packageName" }
    }

    override fun listPackagesInUser(userId: Int): String {
        val (_, out) = execShell("pm list packages --user $userId -3")
        return out
    }

    override fun launchAppInUser(userId: Int, packageName: String): String {
        execShell("am start-user $userId")
        val (_, resolved) = execShell(
            "cmd package resolve-activity --brief --user $userId -a android.intent.action.MAIN -c android.intent.category.LAUNCHER ${sanitizeArg(packageName)} | tail -n 1"
        )
        val component = resolved.trim()
        val cmd = if (component.contains("/")) {
            "am start --user $userId -n ${sanitizeArg(component)}"
        } else {
            "monkey --pct-syskeys 0 -p ${sanitizeArg(packageName)} 1"
        }
        val (code, out) = execShell(cmd)
        return if (code == 0 && !out.contains("Error", ignoreCase = true)) "OK:$out" else "ERR:$out"
    }

    override fun allowVpnAppOp(userId: Int, packageName: String): Boolean {
        val (c1, _) = execShell("cmd appops set --user $userId ${sanitizeArg(packageName)} ACTIVATE_VPN allow")
        val (c2, _) = execShell("cmd appops set --user $userId ${sanitizeArg(packageName)} ACTIVATE_PLATFORM_VPN allow")
        return c1 == 0 || c2 == 0
    }

    override fun startVpnServiceInUser(
        userId: Int,
        packageName: String,
        proxyJson: String,
        targetPackagesCsv: String
    ): String {
        execShell("am start-user $userId")
        val component = "$packageName/com.xclone.app.vpn.XCloneVpnService"
        val cmd = "am start-foreground-service --user $userId -n ${sanitizeArg(component)} " +
            "--es action start " +
            "--es proxy_json ${sanitizeArg(proxyJson)} " +
            "--es target_packages ${sanitizeArg(targetPackagesCsv)}"
        val (code, out) = execShell(cmd)
        return if (code == 0 && !out.contains("Error", ignoreCase = true)) "OK:$out" else "ERR:$out"
    }

    override fun stopVpnServiceInUser(userId: Int, packageName: String): String {
        val component = "$packageName/com.xclone.app.vpn.XCloneVpnService"
        val (code, out) = execShell(
            "am start-foreground-service --user $userId -n ${sanitizeArg(component)} --es action stop"
        )
        return if (code == 0) "OK:$out" else "ERR:$out"
    }

    override fun prepareVpnActivityInUser(
        userId: Int,
        packageName: String,
        proxyJson: String,
        targetPackagesCsv: String
    ): String {
        execShell("am start-user $userId")
        val component = "$packageName/com.xclone.app.vpn.VpnPrepareActivity"
        val cmd = "am start --user $userId -n ${sanitizeArg(component)} " +
            "--es proxy_json ${sanitizeArg(proxyJson)} " +
            "--es target_packages ${sanitizeArg(targetPackagesCsv)}"
        val (code, out) = execShell(cmd)
        return if (code == 0) "OK:$out" else "ERR:$out"
    }

    override fun isVpnRunningInUser(userId: Int, packageName: String): Boolean {
        val (_, out) = execShell("dumpsys activity services $packageName")
        return out.contains("XCloneVpnService") && out.contains("user=$userId")
    }

    override fun destroy() {
        exitProcess(0)
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/data/Models.kt
package com.xclone.app.data

import kotlinx.serialization.Serializable

@Serializable
enum class ProxyType(val label: String) {
    HTTP("HTTP"),
    HTTPS("HTTPS"),
    SOCKS4("SOCKS4"),
    SOCKS5("SOCKS5")
}

@Serializable
data class ProxyConfig(
    val id: String = java.util.UUID.randomUUID().toString(),
    val name: String = "Proxy",
    val type: ProxyType = ProxyType.SOCKS5,
    val host: String = "",
    val port: Int = 1080,
    val username: String = "",
    val password: String = "",
    val enabled: Boolean = false
) {
    fun isValid(): Boolean = host.isNotBlank() && port in 1..65535
}

@Serializable
data class ClonedApp(
    val id: String = java.util.UUID.randomUUID().toString(),
    val packageName: String,
    val originalLabel: String,
    val customLabel: String,
    val userId: Int,
    val profileName: String,
    val customIconPath: String? = null,
    val proxyConfig: ProxyConfig? = null,
    val lastKnownPublicIp: String? = null,
    val tunnelStatus: TunnelStatus = TunnelStatus.DISCONNECTED,
    val lastError: String? = null,
    val createdAt: Long = System.currentTimeMillis()
)

@Serializable
enum class TunnelStatus {
    DISCONNECTED,
    CONNECTING,
    CONNECTED,
    ERROR
}

@Serializable
data class AppSettings(
    val strictKillSwitch: Boolean = true,
    val blockIpv6Leak: Boolean = true,
    val dnsViaProxy: Boolean = true,
    val defaultProfileMode: Int = 0,
    val verifyIpOnEnable: Boolean = true
)

data class InstalledAppItem(
    val packageName: String,
    val label: String,
    val versionName: String,
    val isSystem: Boolean
)

data class AndroidUserInfo(
    val userId: Int,
    val name: String,
    val flagsHex: String,
    val isRunning: Boolean
)

data class ShizukuStatus(
    val isInstalled: Boolean = false,
    val isRunning: Boolean = false,
    val isPermissionGranted: Boolean = false,
    val isServiceBound: Boolean = false,
    val shizukuVersion: Int = -1,
    val privilegeUid: Int = -1
) {
    val isReady: Boolean get() = isInstalled && isRunning && isPermissionGranted
}

data class ProxyTestResult(
    val success: Boolean,
    val latencyMs: Long = -1,
    val publicIp: String? = null,
    val errorMessage: String? = null
)
__XCLONE_EOF__
