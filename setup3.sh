#!/usr/bin/env bash
set -e

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/shizuku/ShizukuManager.kt
package com.xclone.app.shizuku

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.PackageManager
import android.net.Uri
import android.os.IBinder
import com.xclone.app.BuildConfig
import com.xclone.app.data.AndroidUserInfo
import com.xclone.app.data.ShizukuStatus
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withTimeoutOrNull
import rikka.shizuku.Shizuku

class ShizukuManager(private val context: Context) {

    private val _status = MutableStateFlow(ShizukuStatus())
    val status: StateFlow<ShizukuStatus> = _status.asStateFlow()

    @Volatile
    private var userService: IXCloneUserService? = null
    private var pendingBindDeferred: CompletableDeferred<IXCloneUserService?>? = null
    private val requestCode = 1001

    private val serviceArgs by lazy {
        Shizuku.UserServiceArgs(ComponentName(context, XCloneUserService::class.java))
            .daemon(false)
            .processNameSuffix("xclone_shizuku")
            .debuggable(BuildConfig.DEBUG)
            .version(BuildConfig.VERSION_CODE)
    }

    private val userServiceConnection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, service: IBinder?) {
            val bound = IXCloneUserService.Stub.asInterface(service)
            userService = bound
            pendingBindDeferred?.complete(bound)
            refreshStatus()
        }

        override fun onServiceDisconnected(name: ComponentName?) {
            userService = null
            refreshStatus()
        }
    }

    private val binderListener = Shizuku.OnBinderReceivedListener { refreshStatus() }
    private val binderDeadListener = Shizuku.OnBinderDeadListener {
        userService = null
        refreshStatus()
    }
    private val permissionListener = Shizuku.OnRequestPermissionResultListener { code, grantResult ->
        if (code == requestCode) {
            refreshStatus()
            if (grantResult == PackageManager.PERMISSION_GRANTED) {
                bindServiceAsync()
            }
        }
    }

    fun registerListeners() {
        Shizuku.addBinderReceivedListenerSticky(binderListener)
        Shizuku.addBinderDeadListener(binderDeadListener)
        Shizuku.addRequestPermissionResultListener(permissionListener)
        refreshStatus()
    }

    fun unregisterListeners() {
        Shizuku.removeBinderReceivedListener(binderListener)
        Shizuku.removeBinderDeadListener(binderDeadListener)
        Shizuku.removeRequestPermissionResultListener(permissionListener)
    }

    fun isShizukuInstalled(): Boolean {
        val candidates = listOf("moe.shizuku.privileged.api", "rikka.sui")
        return candidates.any { pkg ->
            try {
                context.packageManager.getPackageInfo(pkg, 0)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    fun refreshStatus() {
        val installed = isShizukuInstalled()
        val binderAlive = try { Shizuku.pingBinder() } catch (_: Throwable) { false }
        val granted = if (binderAlive) {
            try { Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED } catch (_: Throwable) { false }
        } else false
        val version = if (binderAlive) { try { Shizuku.getVersion() } catch (_: Throwable) { -1 } } else -1
        val uid = if (binderAlive) { try { Shizuku.getUid() } catch (_: Throwable) { -1 } } else -1

        _status.value = ShizukuStatus(
            isInstalled = installed,
            isRunning = binderAlive,
            isPermissionGranted = granted,
            isServiceBound = userService != null,
            shizukuVersion = version,
            privilegeUid = uid
        )
    }

    fun requestPermissionOrConnect() {
        refreshStatus()
        if (!_status.value.isRunning) return
        if (!_status.value.isPermissionGranted) {
            Shizuku.requestPermission(requestCode)
        } else {
            bindServiceAsync()
        }
    }

    private fun bindServiceAsync() {
        try {
            Shizuku.bindUserService(serviceArgs, userServiceConnection)
        } catch (_: Throwable) {
            refreshStatus()
        }
    }

    suspend fun getService(): IXCloneUserService? {
        userService?.let { return it }
        refreshStatus()
        if (!_status.value.isRunning || !_status.value.isPermissionGranted) return null
        val deferred = CompletableDeferred<IXCloneUserService?>()
        pendingBindDeferred = deferred
        bindServiceAsync()
        return withTimeoutOrNull(5_000L) { deferred.await() }
    }

    fun openShizukuApp() {
        val launch = context.packageManager.getLaunchIntentForPackage("moe.shizuku.privileged.api")
        if (launch != null) {
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(launch)
        } else {
            val web = Intent(Intent.ACTION_VIEW, Uri.parse("https://shizuku.rikka.app/download/"))
            web.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(web)
        }
    }

    fun parseUsers(raw: String): List<AndroidUserInfo> {
        val regex = Regex("""UserInfo\{(\d+):([^:}]+):([0-9a-fA-F]+)\}(.*)""")
        return raw.lines().mapNotNull { line ->
            val match = regex.find(line.trim()) ?: return@mapNotNull null
            val id = match.groupValues[1].toIntOrNull() ?: return@mapNotNull null
            val name = match.groupValues[2]
            val flags = match.groupValues[3]
            val running = match.groupValues[4].contains("running")
            AndroidUserInfo(userId = id, name = name, flagsHex = flags, isRunning = running)
        }
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/data/XCloneRepository.kt
package com.xclone.app.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream

class XCloneRepository(private val context: Context) {

    private val json = Json {
        ignoreUnknownKeys = true
        prettyPrint = true
        encodeDefaults = true
    }

    private val clonesFile = File(context.filesDir, "cloned_apps.json")
    private val settingsFile = File(context.filesDir, "app_settings.json")
    private val iconsDir = File(context.filesDir, "custom_icons").apply { mkdirs() }

    private val _clonedApps = MutableStateFlow<List<ClonedApp>>(loadClones())
    val clonedApps: StateFlow<List<ClonedApp>> = _clonedApps.asStateFlow()

    private val _settings = MutableStateFlow(loadSettings())
    val settings: StateFlow<AppSettings> = _settings.asStateFlow()

    private fun loadClones(): List<ClonedApp> {
        return try {
            if (!clonesFile.exists()) emptyList()
            else json.decodeFromString(clonesFile.readText())
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun persistClones(list: List<ClonedApp>) {
        clonesFile.writeText(json.encodeToString(list))
        _clonedApps.value = list
    }

    private fun loadSettings(): AppSettings {
        return try {
            if (!settingsFile.exists()) AppSettings()
            else json.decodeFromString(settingsFile.readText())
        } catch (_: Exception) {
            AppSettings()
        }
    }

    fun updateSettings(newSettings: AppSettings) {
        settingsFile.writeText(json.encodeToString(newSettings))
        _settings.value = newSettings
    }

    fun addOrUpdateClone(clone: ClonedApp) {
        val current = _clonedApps.value.toMutableList()
        val idx = current.indexOfFirst { it.id == clone.id }
        if (idx >= 0) current[idx] = clone else current.add(0, clone)
        persistClones(current)
    }

    fun removeClone(cloneId: String) {
        val target = _clonedApps.value.firstOrNull { it.id == cloneId }
        target?.customIconPath?.let { path ->
            runCatching { File(path).delete() }
        }
        persistClones(_clonedApps.value.filterNot { it.id == cloneId })
    }

    fun saveCustomIcon(cloneId: String, bitmap: Bitmap): String {
        val file = File(iconsDir, "$cloneId.png")
        FileOutputStream(file).use { out ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
        }
        return file.absolutePath
    }

    fun loadCustomIcon(path: String?): Bitmap? {
        if (path.isNullOrBlank()) return null
        val file = File(path)
        return if (file.exists()) BitmapFactory.decodeFile(file.absolutePath) else null
    }
}
__XCLONE_EOF__
