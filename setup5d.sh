#!/usr/bin/env bash
set -e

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
                val installRes = svc.installExistingInUser(userId, app.packageName)
                if (!installRes.startsWith("OK:")) { _uiMessage.value = "Gagal clone: ${installRes.removePrefix("ERR:")}"; return@launch }

                val cloneId = java.util.UUID.randomUUID().toString()
                val iconPath = customIcon?.let { repository.saveCustomIcon(cloneId, it) }
                val newClone = ClonedApp(cloneId, app.packageName, app.label, customLabel.ifBlank { "${app.label} Clone" }, userId, profileName, iconPath)
                repository.addOrUpdateClone(newClone)
                refreshProfiles()
                _uiMessage.value = "${newClone.customLabel} berhasil di-clone di User $userId"
            } finally { _isBusy.value = false }
        }
    }

    fun updateCloneCustomization(clone: ClonedApp, newLabel: String, newIcon: Bitmap?) {
        viewModelScope.launch(Dispatchers.IO) {
            val iconPath = newIcon?.let { repository.saveCustomIcon(clone.id, it) } ?: clone.customIconPath
            repository.addOrUpdateClone(clone.copy(customLabel = newLabel.ifBlank { clone.originalLabel }, customIconPath = iconPath))
            _uiMessage.value = "Nama & ikon aplikasi clone diperbarui"
        }
    }

    fun pinShortcut(clone: ClonedApp) {
        val ok = ShortcutHelper.pinClonedAppShortcut(getApplication(), clone, repository.loadCustomIcon(clone.customIconPath))
        _uiMessage.value = if (ok) "Permintaan shortcut layar utama dikirim" else "Launcher tidak mendukung pinned shortcut"
    }

    fun launchClonedApp(clone: ClonedApp) {
        viewModelScope.launch(Dispatchers.IO) {
            val svc = shizukuManager.getService() ?: run { _uiMessage.value = "Shizuku harus aktif"; return@launch }
            if (clone.proxyConfig?.enabled == true && clone.tunnelStatus == TunnelStatus.ERROR) {
                _uiMessage.value = "Proxy ERROR (Fail-Closed). Perbaiki proxy sebelum membuka clone."; return@launch
            }
            val res = svc.launchAppInUser(clone.userId, clone.packageName)
            if (!res.startsWith("OK:")) _uiMessage.value = "Gagal membuka clone: ${res.removePrefix("ERR:")}"
        }
    }

    fun deleteClone(clone: ClonedApp, alsoRemoveProfileIfEmpty: Boolean) {
        viewModelScope.launch(Dispatchers.IO) {
            _isBusy.value = true
            try {
                val svc = shizukuManager.getService() ?: run { _uiMessage.value = "Shizuku belum terhubung"; return@launch }
                val selfPkg = getApplication<Application>().packageName
                runCatching { svc.stopVpnServiceInUser(clone.userId, selfPkg) }
                val res = svc.uninstallFromUser(clone.userId, clone.packageName)
                if (res.startsWith("OK:")) {
                    repository.removeClone(clone.id)
                    if (alsoRemoveProfileIfEmpty && clonedApps.value.none { it.userId == clone.userId }) svc.removeProfile(clone.userId)
                    refreshProfiles()
                    _uiMessage.value = "${clone.customLabel} dihapus (aplikasi asli tetap aman)"
                } else _uiMessage.value = "Gagal menghapus clone: ${res.removePrefix("ERR:")}"
            } finally { _isBusy.value = false }
        }
    }

    fun testProxyConfig(config: ProxyConfig) {
        viewModelScope.launch {
            _isBusy.value = true; _proxyTestResult.value = null
            try { _proxyTestResult.value = ProxyTester.testProxy(config) } finally { _isBusy.value = false }
        }
    }

    fun saveProxyForClone(clone: ClonedApp, config: ProxyConfig) {
        repository.addOrUpdateClone(clone.copy(proxyConfig = config))
        _uiMessage.value = "Pengaturan proxy untuk ${clone.customLabel} disimpan"
    }

    fun toggleProxyForClone(clone: ClonedApp, enable: Boolean) {
        viewModelScope.launch(Dispatchers.IO) {
            val config = clone.proxyConfig
            if (enable && (config == null || !config.isValid())) {
                _uiMessage.value = "Isi dan simpan konfigurasi proxy yang valid dulu"; return@launch
            }
            _isBusy.value = true
            try {
                val svc = shizukuManager.getService() ?: run { _uiMessage.value = "Shizuku diperlukan untuk VPN profil"; return@launch }
                val selfPkg = getApplication<Application>().packageName
                if (!enable) {
                    svc.stopVpnServiceInUser(clone.userId, selfPkg)
                    repository.addOrUpdateClone(clone.copy(proxyConfig = config?.copy(enabled = false), tunnelStatus = TunnelStatus.DISCONNECTED, lastError = null))
                    _uiMessage.value = "Proxy dinonaktifkan"; return@launch
                }
                repository.addOrUpdateClone(clone.copy(tunnelStatus = TunnelStatus.CONNECTING, lastError = null))
                val test = ProxyTester.testProxy(config!!)
                if (!test.success) {
                    repository.addOrUpdateClone(clone.copy(proxyConfig = config.copy(enabled = false), tunnelStatus = TunnelStatus.ERROR, lastError = test.errorMessage))
                    _uiMessage.value = "Proxy gagal: ${test.errorMessage}. Tidak kembali ke koneksi langsung."
                    return@launch
                }
                if (!svc.isPackageInstalledInUser(clone.userId, selfPkg)) svc.installExistingInUser(clone.userId, selfPkg)
                svc.allowVpnAppOp(clone.userId, selfPkg)

                val enabledConfig = config.copy(enabled = true)
                val proxyJson = json.encodeToString(enabledConfig)
                val targetCsv = clonedApps.value.filter { it.userId == clone.userId && (it.id == clone.id || it.proxyConfig?.enabled == true) }
                    .joinToString(",") { it.packageName }
                svc.prepareVpnActivityInUser(clone.userId, selfPkg, proxyJson, targetCsv)
                val startRes = svc.startVpnServiceInUser(clone.userId, selfPkg, proxyJson, targetCsv)
                val status = if (startRes.startsWith("OK:")) TunnelStatus.CONNECTED else TunnelStatus.ERROR
                repository.addOrUpdateClone(
                    clone.copy(proxyConfig = enabledConfig, lastKnownPublicIp = test.publicIp, tunnelStatus = status,
                        lastError = if (status == TunnelStatus.ERROR) startRes.removePrefix("ERR:") else null)
                )
                _uiMessage.value = if (status == TunnelStatus.CONNECTED) "Proxy aktif • IP Publik: ${test.publicIp}" else "Gagal VPN profil: $startRes"
            } finally { _isBusy.value = false }
        }
    }

    suspend fun checkNormalDeviceIp(): ProxyTestResult = withContext(Dispatchers.IO) {
        val start = System.currentTimeMillis()
        try {
            val ip = java.net.URL("https://api.ipify.org").openConnection().run {
                connectTimeout = 7000; readTimeout = 7000
                getInputStream().bufferedReader().readText().trim()
            }
            ProxyTestResult(true, System.currentTimeMillis() - start, ip)
        } catch (e: Exception) { ProxyTestResult(false, errorMessage = e.message) }
    }
}
__XCLONE_EOF__
