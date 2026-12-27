#!/usr/bin/env bash
set -e

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/ui/theme/Theme.kt
package com.xclone.app.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

val XBg = Color(0xFF0B0F14)
val XSurface = Color(0xFF131922)
val XSurfaceElevated = Color(0xFF1B2330)
val XAccent = Color(0xFF22D3EE)
val XEmerald = Color(0xFF10B981)
val XWarning = Color(0xFFF59E0B)
val XError = Color(0xFFEF4444)
val XTextPrimary = Color(0xFFF1F5F9)
val XTextSecondary = Color(0xFF94A3B8)

private val XCloneDarkScheme = darkColorScheme(
    primary = XAccent, onPrimary = Color(0xFF041418), secondary = XEmerald,
    background = XBg, onBackground = XTextPrimary, surface = XSurface,
    onSurface = XTextPrimary, surfaceVariant = XSurfaceElevated,
    onSurfaceVariant = XTextSecondary, error = XError
)

@Composable
fun XCloneTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = XCloneDarkScheme, content = content)
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/ui/screens/DashboardScreen.kt
package com.xclone.app.ui.screens

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.xclone.app.data.TunnelStatus
import com.xclone.app.ui.XCloneViewModel
import com.xclone.app.ui.theme.*
import kotlinx.coroutines.launch

@Composable
fun DashboardScreen(vm: XCloneViewModel, onNavigateToTab: (Int) -> Unit) {
    val shizuku by vm.shizukuStatus.collectAsState()
    val clones by vm.clonedApps.collectAsState()
    val profiles by vm.profiles.collectAsState()
    val scope = rememberCoroutineScope()
    var deviceIp by remember { mutableStateOf("Memeriksa...") }

    LaunchedEffect(Unit) {
        val res = vm.checkNormalDeviceIp()
        deviceIp = if (res.success) "${res.publicIp} (${res.latencyMs} ms)" else "Offline / Error"
    }
    val activeProxies = clones.count { it.tunnelStatus == TunnelStatus.CONNECTED }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        item {
            Text("XClone", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold, color = XTextPrimary)
            Text("Isolated App Cloner & Per-Clone Proxy", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
        }
        item {
            Card(shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
                Row(modifier = Modifier.fillMaxWidth().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (shizuku.isReady) Icons.Rounded.VerifiedUser else Icons.Rounded.GppBad, null,
                        tint = if (shizuku.isReady) XEmerald else XWarning, modifier = Modifier.size(32.dp))
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) {
                        Text(if (shizuku.isReady) "Shizuku Terhubung" else "Shizuku Belum Siap", fontWeight = FontWeight.SemiBold)
                        Text(
                            when {
                                !shizuku.isInstalled -> "Aplikasi Shizuku belum terpasang"
                                !shizuku.isRunning -> "Service Shizuku belum aktif"
                                !shizuku.isPermissionGranted -> "Izin Shizuku belum diberikan"
                                else -> "UID ${shizuku.privilegeUid} • ${profiles.size} Profil Terdeteksi"
                            }, style = MaterialTheme.typography.bodySmall, color = XTextSecondary
                        )
                    }
                    FilledTonalButton(onClick = {
                        if (shizuku.isRunning && !shizuku.isPermissionGranted) vm.shizukuManager.requestPermissionOrConnect()
                        else onNavigateToTab(4)
                    }) { Text(if (shizuku.isReady) "Detail" else "Hubungkan") }
                }
            }
        }
        item {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                StatCard(Modifier.weight(1f), "Aplikasi Clone", clones.size.toString(), Icons.Rounded.Layers, XAccent)
                StatCard(Modifier.weight(1f), "Proxy Aktif", activeProxies.toString(), Icons.Rounded.VpnLock, XEmerald)
            }
        }
        item {
            Card(shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Public, null, tint = XAccent)
                        Spacer(Modifier.width(8.dp))
                        Text("IP Publik Utama (Aplikasi Asli)", fontWeight = FontWeight.SemiBold)
                        Spacer(Modifier.weight(1f))
                        IconButton(onClick = {
                            scope.launch {
                                deviceIp = "Memeriksa..."
                                val res = vm.checkNormalDeviceIp()
                                deviceIp = if (res.success) "${res.publicIp} (${res.latencyMs} ms)" else "Error"
                            }
                        }) { Icon(Icons.Rounded.Refresh, "Refresh IP") }
                    }
                    Text(deviceIp, style = MaterialTheme.typography.titleMedium, color = XEmerald)
                    Text("Aplikasi asli tetap memakai koneksi normal. Setiap clone memiliki proxy & IP terpisah.",
                        style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
                }
            }
        }
        item {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button(modifier = Modifier.weight(1f), onClick = { onNavigateToTab(2) }, shape = RoundedCornerShape(14.dp)) {
                    Icon(Icons.Rounded.Add, null); Spacer(Modifier.width(6.dp)); Text("Clone App")
                }
                OutlinedButton(modifier = Modifier.weight(1f), onClick = { onNavigateToTab(3) }, shape = RoundedCornerShape(14.dp)) {
                    Icon(Icons.Rounded.Dns, null); Spacer(Modifier.width(6.dp)); Text("Atur Proxy")
                }
            }
        }
        item {
            AnimatedVisibility(visible = clones.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Ringkasan Isolasi Terbaru", fontWeight = FontWeight.SemiBold)
                    clones.take(3).forEach { clone ->
                        Card(shape = RoundedCornerShape(14.dp), colors = CardDefaults.cardColors(containerColor = XSurfaceElevated)) {
                            Row(modifier = Modifier.fillMaxWidth().padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                                Column(Modifier.weight(1f)) {
                                    Text(clone.customLabel, fontWeight = FontWeight.Medium)
                                    Text("User ${clone.userId} • ${clone.lastKnownPublicIp ?: "Direct / Belum Aktif"}",
                                        style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
                                }
                                StatusChip(clone.tunnelStatus)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun StatCard(modifier: Modifier, title: String, value: String, icon: androidx.compose.ui.graphics.vector.ImageVector, tint: androidx.compose.ui.graphics.Color) {
    Card(modifier = modifier, shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
        Column(Modifier.padding(16.dp)) {
            Icon(icon, null, tint = tint); Spacer(Modifier.height(10.dp))
            Text(value, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
            Text(title, style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
        }
    }
}

@Composable
fun StatusChip(status: TunnelStatus) {
    val (label, color) = when (status) {
        TunnelStatus.CONNECTED -> "Proxy Aktif" to XEmerald
        TunnelStatus.CONNECTING -> "Menghubungkan" to XWarning
        TunnelStatus.ERROR -> "Error" to XError
        TunnelStatus.DISCONNECTED -> "Nonaktif" to XTextSecondary
    }
    Surface(shape = RoundedCornerShape(50), color = color.copy(alpha = 0.16f)) {
        Text(label, color = color, style = MaterialTheme.typography.labelSmall, modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp))
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/ui/screens/ClonedAppsScreen.kt
package com.xclone.app.ui.screens

import android.graphics.ImageDecoder
import android.os.Build
import android.provider.MediaStore
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.xclone.app.data.ClonedApp
import com.xclone.app.data.TunnelStatus
import com.xclone.app.ui.XCloneViewModel
import com.xclone.app.ui.theme.*
import com.xclone.app.util.ShortcutHelper

@Composable
fun ClonedAppsScreen(vm: XCloneViewModel, onOpenProxyForClone: (String) -> Unit) {
    val clones by vm.clonedApps.collectAsState()
    val context = LocalContext.current
    var editingClone by remember { mutableStateOf<ClonedApp?>(null) }
    var deletingClone by remember { mutableStateOf<ClonedApp?>(null) }

    Column(modifier = Modifier.fillMaxSize().padding(16.dp)) {
        Text("My Cloned Apps", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Text("Kelola instance, nama, ikon, shortcut, dan proxy terpisah", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
        Spacer(Modifier.height(12.dp))
        if (clones.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("Belum ada aplikasi yang di-clone.\nBuka tab Add untuk memulai.", color = XTextSecondary)
            }
        } else {
            LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                items(clones, key = { it.id }) { clone ->
                    val iconBmp = remember(clone.customIconPath, clone.packageName) {
                        vm.repository.loadCustomIcon(clone.customIconPath) ?: runCatching {
                            ShortcutHelper.drawableToBitmap(context.packageManager.getApplicationIcon(clone.packageName))
                        }.getOrNull()
                    }
                    Card(shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
                        Column(Modifier.padding(14.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                if (iconBmp != null) Image(iconBmp.asImageBitmap(), null, Modifier.size(46.dp).clip(RoundedCornerShape(12.dp)))
                                Spacer(Modifier.width(12.dp))
                                Column(Modifier.weight(1f)) {
                                    Text(clone.customLabel, fontWeight = FontWeight.SemiBold)
                                    Text("${clone.packageName} • User ${clone.userId} (${clone.profileName})", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
                                    if (clone.tunnelStatus == TunnelStatus.CONNECTED && clone.lastKnownPublicIp != null) {
                                        Text("Exit IP: ${clone.lastKnownPublicIp} (${clone.proxyConfig?.type?.label})", style = MaterialTheme.typography.labelSmall, color = XEmerald)
                                    } else if (clone.tunnelStatus == TunnelStatus.ERROR) {
                                        Text("Error: ${clone.lastError ?: "Proxy gagal"}", style = MaterialTheme.typography.labelSmall, color = XError)
                                    }
                                }
                                StatusChip(clone.tunnelStatus)
                            }
                            Spacer(Modifier.height(10.dp))
                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                Button(onClick = { vm.launchClonedApp(clone) }, modifier = Modifier.weight(1f), shape = RoundedCornerShape(10.dp)) {
                                    Icon(Icons.Rounded.PlayArrow, null, Modifier.size(18.dp)); Spacer(Modifier.width(4.dp)); Text("Buka")
                                }
                                OutlinedButton(onClick = { onOpenProxyForClone(clone.id) }, shape = RoundedCornerShape(10.dp)) {
                                    Icon(Icons.Rounded.VpnKey, null, Modifier.size(18.dp)); Spacer(Modifier.width(4.dp)); Text("Proxy")
                                }
                                IconButton(onClick = { editingClone = clone }) { Icon(Icons.Rounded.Edit, "Rename / Icon") }
                                IconButton(onClick = { vm.pinShortcut(clone) }) { Icon(Icons.Rounded.AddToHomeScreen, "Shortcut") }
                                IconButton(onClick = { deletingClone = clone }) { Icon(Icons.Rounded.DeleteOutline, "Delete", tint = XError) }
                            }
                        }
                    }
                }
            }
        }
    }

    editingClone?.let { clone ->
        var newName by remember { mutableStateOf(clone.customLabel) }
        var pickedBitmap by remember { mutableStateOf<android.graphics.Bitmap?>(null) }
        val launcher = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
            if (uri != null) {
                pickedBitmap = if (Build.VERSION.SDK_INT >= 28) ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri))
                else @Suppress("DEPRECATION") MediaStore.Images.Media.getBitmap(context.contentResolver, uri)
            }
        }
        AlertDialog(
            onDismissRequest = { editingClone = null },
            title = { Text("Ubah Nama & Ikon") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedTextField(newName, { newName = it }, label = { Text("Nama Aplikasi Clone") }, singleLine = true)
                    OutlinedButton(onClick = { launcher.launch("image/*") }) {
                        Icon(Icons.Rounded.Image, null); Spacer(Modifier.width(6.dp))
                        Text(if (pickedBitmap == null) "Pilih Ikon dari Galeri" else "Ikon Baru Dipilih")
                    }
                }
            },
            confirmButton = { Button(onClick = { vm.updateCloneCustomization(clone, newName, pickedBitmap); editingClone = null }) { Text("Simpan") } },
            dismissButton = { TextButton(onClick = { editingClone = null }) { Text("Batal") } }
        )
    }

    deletingClone?.let { clone ->
        var removeProfile by remember { mutableStateOf(false) }
        AlertDialog(
            onDismissRequest = { deletingClone = null },
            title = { Text("Hapus ${clone.customLabel}?") },
            text = {
                Column {
                    Text("Aplikasi asli di perangkat Anda tidak akan terhapus.")
                    Spacer(Modifier.height(8.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Checkbox(removeProfile, { removeProfile = it })
                        Text("Hapus juga profil User ${clone.userId} jika kosong")
                    }
                }
            },
            confirmButton = {
                Button(colors = ButtonDefaults.buttonColors(containerColor = XError),
                    onClick = { vm.deleteClone(clone, removeProfile); deletingClone = null }) { Text("Hapus Clone") }
            },
            dismissButton = { TextButton(onClick = { deletingClone = null }) { Text("Batal") } }
        )
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/ui/screens/AddAppScreen.kt
package com.xclone.app.ui.screens

import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.xclone.app.data.InstalledAppItem
import com.xclone.app.ui.XCloneViewModel
import com.xclone.app.ui.theme.*
import com.xclone.app.util.ShortcutHelper

@Composable
fun AddAppScreen(vm: XCloneViewModel) {
    val apps by vm.installedApps.collectAsState()
    val profiles by vm.profiles.collectAsState()
    val context = LocalContext.current
    var query by remember { mutableStateOf("") }
    var showSystem by remember { mutableStateOf(false) }
    var selectedApp by remember { mutableStateOf<InstalledAppItem?>(null) }

    val filtered = remember(apps, query, showSystem) {
        apps.filter { (showSystem || !it.isSystem) && (query.isBlank() || it.label.contains(query, true) || it.packageName.contains(query, true)) }
    }

    Column(modifier = Modifier.fillMaxSize().padding(16.dp)) {
        Text("Add App to Clone", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(10.dp))
        OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), leadingIcon = { Icon(Icons.Rounded.Search, null) },
            placeholder = { Text("Cari nama atau package...") }, singleLine = true, shape = RoundedCornerShape(14.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Checkbox(showSystem, { showSystem = it })
            Text("Tampilkan aplikasi sistem", color = XTextSecondary, style = MaterialTheme.typography.bodySmall)
        }
        LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(filtered, key = { it.packageName }) { app ->
                val bmp = remember(app.packageName) { runCatching { ShortcutHelper.drawableToBitmap(context.packageManager.getApplicationIcon(app.packageName)) }.getOrNull() }
                Card(Modifier.fillMaxWidth().clickable { selectedApp = app }, shape = RoundedCornerShape(14.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
                    Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (bmp != null) Image(bmp.asImageBitmap(), null, Modifier.size(40.dp).clip(RoundedCornerShape(10.dp)))
                        Spacer(Modifier.width(12.dp))
                        Column(Modifier.weight(1f)) {
                            Text(app.label, fontWeight = FontWeight.Medium)
                            Text(app.packageName, style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
                        }
                        Icon(Icons.Rounded.AddCircleOutline, null, tint = XAccent)
                    }
                }
            }
        }
    }

    selectedApp?.let { app ->
        var customName by remember { mutableStateOf("${app.label} Clone") }
        val nonPrimary = profiles.filter { it.userId > 0 }
        var createNew by remember { mutableStateOf(nonPrimary.isEmpty()) }
        var chosenId by remember { mutableStateOf(nonPrimary.firstOrNull()?.userId) }
        var newProfName by remember { mutableStateOf("XClone Space ${nonPrimary.size + 1}") }

        AlertDialog(
            onDismissRequest = { selectedApp = null },
            title = { Text("Clone ${app.label}") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(customName, { customName = it }, label = { Text("Nama Instance Clone") }, singleLine = true)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(createNew, { createNew = true }); Text("Buat Ruang Profil Baru (IP Terpisah)")
                    }
                    if (createNew) OutlinedTextField(newProfName, { newProfName = it }, label = { Text("Nama Profil Baru") }, singleLine = true)
                    if (nonPrimary.isNotEmpty()) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            RadioButton(!createNew, { createNew = false }); Text("Gunakan Profil yang Ada")
                        }
                        if (!createNew) nonPrimary.forEach { prof ->
                            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.clickable { chosenId = prof.userId }) {
                                RadioButton(chosenId == prof.userId, { chosenId = prof.userId }); Text("${prof.name} (User ${prof.userId})")
                            }
                        }
                    }
                }
            },
            confirmButton = {
                Button(onClick = {
                    vm.cloneApp(app, customName, if (createNew) null else chosenId, newProfName, null)
                    selectedApp = null
                }) { Text("Clone Sekarang") }
            },
            dismissButton = { TextButton(onClick = { selectedApp = null }) { Text("Batal") } }
        )
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/ui/screens/ProxyManagerScreen.kt
package com.xclone.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.xclone.app.data.*
import com.xclone.app.ui.XCloneViewModel
import com.xclone.app.ui.theme.*

@Composable
fun ProxyManagerScreen(vm: XCloneViewModel, initialCloneId: String?) {
    val clones by vm.clonedApps.collectAsState()
    val testResult by vm.proxyTestResult.collectAsState()
    var selectedCloneId by remember(initialCloneId, clones) { mutableStateOf(initialCloneId ?: clones.firstOrNull()?.id) }
    val selectedClone = clones.firstOrNull { it.id == selectedCloneId }

    var proxyType by remember(selectedClone?.id) { mutableStateOf(selectedClone?.proxyConfig?.type ?: ProxyType.SOCKS5) }
    var host by remember(selectedClone?.id) { mutableStateOf(selectedClone?.proxyConfig?.host ?: "") }
    var port by remember(selectedClone?.id) { mutableStateOf((selectedClone?.proxyConfig?.port ?: 1080).toString()) }
    var username by remember(selectedClone?.id) { mutableStateOf(selectedClone?.proxyConfig?.username ?: "") }
    var password by remember(selectedClone?.id) { mutableStateOf(selectedClone?.proxyConfig?.password ?: "") }
    var dropdownOpen by remember { mutableStateOf(false) }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Proxy Manager", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Text("Konfigurasi proxy per aplikasi clone (isolasi VPN per-profil, anti bocor IP/DNS)", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)

        if (clones.isEmpty()) {
            Card(colors = CardDefaults.cardColors(containerColor = XSurface)) {
                Text("Belum ada aplikasi clone.", modifier = Modifier.padding(16.dp), color = XTextSecondary)
            }
            return
        }

        Box {
            OutlinedButton(onClick = { dropdownOpen = true }, modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(12.dp)) {
                Text(selectedClone?.let { "${it.customLabel} (User ${it.userId})" } ?: "Pilih Aplikasi Clone", Modifier.weight(1f))
                Icon(Icons.Rounded.ArrowDropDown, null)
            }
            DropdownMenu(dropdownOpen, { dropdownOpen = false }) {
                clones.forEach { clone ->
                    DropdownMenuItem(text = { Text("${clone.customLabel} • User ${clone.userId}") }, onClick = {
                        selectedCloneId = clone.id; dropdownOpen = false; vm.clearProxyTestResult()
                    })
                }
            }
        }

        selectedClone?.let { clone ->
            Card(shape = RoundedCornerShape(16.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("Status Tunnel", fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                        StatusChip(clone.tunnelStatus)
                    }
                    Text("IP Publik Terdeteksi: ${clone.lastKnownPublicIp ?: "Belum aktif"}",
                        color = if (clone.tunnelStatus == TunnelStatus.CONNECTED) XEmerald else XTextSecondary, style = MaterialTheme.typography.bodySmall)
                    if (!clone.lastError.isNullOrBlank()) Text("Error: ${clone.lastError}", color = XError, style = MaterialTheme.typography.bodySmall)
                }
            }

            Text("Jenis Proxy", fontWeight = FontWeight.Medium)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                ProxyType.entries.forEach { type ->
                    FilterChip(selected = proxyType == type, onClick = { proxyType = type }, label = { Text(type.label) })
                }
            }

            OutlinedTextField(host, { host = it }, label = { Text("Host / IP Address") }, placeholder = { Text("contoh: 123.45.67.89") }, modifier = Modifier.fillMaxWidth(), singleLine = true)
            OutlinedTextField(port, { port = it.filter { c -> c.isDigit() } }, label = { Text("Port") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), modifier = Modifier.fillMaxWidth(), singleLine = true)
            OutlinedTextField(username, { username = it }, label = { Text("Username (opsional)") }, modifier = Modifier.fillMaxWidth(), singleLine = true)
            OutlinedTextField(password, { password = it }, label = { Text("Password (opsional)") }, visualTransformation = PasswordVisualTransformation(), modifier = Modifier.fillMaxWidth(), singleLine = true)

            val buildConfig = {
                ProxyConfig(clone.proxyConfig?.id ?: java.util.UUID.randomUUID().toString(), "${clone.customLabel} Proxy",
                    proxyType, host.trim(), port.toIntOrNull() ?: 0, username, password, clone.proxyConfig?.enabled == true)
            }

            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                OutlinedButton(modifier = Modifier.weight(1f), onClick = { vm.testProxyConfig(buildConfig()) }, shape = RoundedCornerShape(12.dp)) {
                    Icon(Icons.Rounded.Speed, null); Spacer(Modifier.width(6.dp)); Text("Test Proxy")
                }
                Button(modifier = Modifier.weight(1f), onClick = { vm.saveProxyForClone(clone, buildConfig()) }, shape = RoundedCornerShape(12.dp)) {
                    Icon(Icons.Rounded.Save, null); Spacer(Modifier.width(6.dp)); Text("Save Proxy")
                }
            }

            val isEnabled = clone.proxyConfig?.enabled == true && clone.tunnelStatus == TunnelStatus.CONNECTED
            Button(
                modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(12.dp),
                colors = ButtonDefaults.buttonColors(containerColor = if (isEnabled) XError else XEmerald),
                onClick = { val cfg = buildConfig(); vm.saveProxyForClone(clone, cfg); vm.toggleProxyForClone(clone.copy(proxyConfig = cfg), !isEnabled) }
            ) {
                Icon(if (isEnabled) Icons.Rounded.PowerOff else Icons.Rounded.Power, null)
                Spacer(Modifier.width(8.dp)); Text(if (isEnabled) "Disable Proxy" else "Enable Proxy")
            }

            testResult?.let { res ->
                Card(shape = RoundedCornerShape(14.dp), colors = CardDefaults.cardColors(
                    containerColor = if (res.success) XEmerald.copy(alpha = 0.14f) else XError.copy(alpha = 0.14f))) {
                    Column(Modifier.padding(14.dp)) {
                        Text(if (res.success) "Proxy Berhasil Terhubung" else "Tes Proxy Gagal", fontWeight = FontWeight.Bold, color = if (res.success) XEmerald else XError)
                        if (res.success) { Text("IP Publik Keluar: ${res.publicIp}"); Text("Latency: ${res.latencyMs} ms") }
                        else Text(res.errorMessage ?: "Unknown error", color = XError)
                    }
                }
            }
        }
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/ui/screens/ShizukuSettingsScreen.kt
package com.xclone.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.xclone.app.ui.XCloneViewModel
import com.xclone.app.ui.theme.*

@Composable
fun ShizukuSettingsScreen(vm: XCloneViewModel) {
    val status by vm.shizukuStatus.collectAsState()
    val profiles by vm.profiles.collectAsState()
    var newProfileName by remember { mutableStateOf("XClone Work") }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("Shizuku Settings", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Text("XClone menggunakan Shizuku (tanpa root & tanpa Google) untuk membuat ruang profil & isolasi VPN", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)

        Card(shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                StatusRow("Aplikasi Shizuku Terpasang", status.isInstalled)
                StatusRow("Shizuku Service Berjalan", status.isRunning)
                StatusRow("Izin Shizuku Diberikan", status.isPermissionGranted)
                StatusRow("XClone UserService Terikat", status.isServiceBound)
                if (status.shizukuVersion > 0) Text("Versi API Shizuku: ${status.shizukuVersion} • UID: ${status.privilegeUid}", style = MaterialTheme.typography.bodySmall, color = XAccent)
                Spacer(Modifier.height(6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Button(modifier = Modifier.weight(1f), onClick = { vm.shizukuManager.requestPermissionOrConnect() }) {
                        Icon(Icons.Rounded.Link, null); Spacer(Modifier.width(6.dp)); Text("Connect Shizuku")
                    }
                    OutlinedButton(onClick = { vm.shizukuManager.refreshStatus(); vm.refreshProfiles() }) { Icon(Icons.Rounded.Refresh, null) }
                }
            }
        }

        if (!status.isRunning || !status.isInstalled) {
            Card(shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurfaceElevated)) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Panduan Mengaktifkan Shizuku (Tanpa Root)", fontWeight = FontWeight.SemiBold)
                    Text("1. Pasang aplikasi Shizuku resmi dari RikkaApps.", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
                    Text("2. Aktifkan Opsi Pengembang & Wireless Debugging (Android 11+).", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
                    Text("3. Buka Shizuku → Start via Wireless Debugging → Pairing kode.", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
                    Text("4. Android 10 (ADB PC): adb shell sh /sdcard/Android/data/moe.shizuku.privileged.api/start.sh", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
                    OutlinedButton(onClick = { vm.shizukuManager.openShizukuApp() }) {
                        Text(if (status.isInstalled) "Buka Aplikasi Shizuku" else "Unduh Shizuku")
                    }
                }
            }
        }

        Card(shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Ruang Profil Android Terdeteksi", fontWeight = FontWeight.SemiBold)
                profiles.forEach { u ->
                    Text("• User ${u.userId}: ${u.name} ${if (u.isRunning) "(Aktif)" else ""}",
                        style = MaterialTheme.typography.bodySmall, color = if (u.userId == 0) XTextSecondary else XAccent)
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(newProfileName, { newProfileName = it }, label = { Text("Nama Profil Baru") }, modifier = Modifier.weight(1f), singleLine = true)
                    Button(onClick = { vm.createNewProfile(newProfileName) }) { Text("Buat") }
                }
            }
        }
    }
}

@Composable
private fun StatusRow(label: String, ok: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Icon(if (ok) Icons.Rounded.CheckCircle else Icons.Rounded.Cancel, null, tint = if (ok) XEmerald else XError, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp)); Text(label, style = MaterialTheme.typography.bodyMedium)
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/ui/screens/AppSettingsScreen.kt
package com.xclone.app.ui.screens

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.xclone.app.ui.XCloneViewModel
import com.xclone.app.ui.theme.*

@Composable
fun AppSettingsScreen(vm: XCloneViewModel) {
    val settings by vm.settings.collectAsState()
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text("App Settings", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
        Text("Privasi, keamanan isolasi, dan mode profil clone", style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
        Card(shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                SettingToggle("Strict Fail-Closed Kill Switch", "Jangan pernah fallback ke internet langsung jika proxy error", settings.strictKillSwitch) {
                    vm.repository.updateSettings(settings.copy(strictKillSwitch = it))
                }
                SettingToggle("Blokir Kebocoran IPv6", "Tangkap rute IPv6 ke dalam TUN agar ISP tidak membocorkan IPv6 asli", settings.blockIpv6Leak) {
                    vm.repository.updateSettings(settings.copy(blockIpv6Leak = it))
                }
                SettingToggle("DNS Melalui Proxy (mapdns)", "Resolve domain di sisi proxy untuk mencegah DNS leak", settings.dnsViaProxy) {
                    vm.repository.updateSettings(settings.copy(dnsViaProxy = it))
                }
            }
        }
        Card(shape = RoundedCornerShape(18.dp), colors = CardDefaults.cardColors(containerColor = XSurface)) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("Mode Pembuatan Profil Default", fontWeight = FontWeight.SemiBold)
                listOf(
                    0 to "Managed / Work Profile (Direkomendasikan, ala Island)",
                    1 to "Clone Profile (Khusus Android 14+)",
                    2 to "Secondary User (Cocok jika Work Profile penuh)"
                ).forEach { (id, desc) ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(settings.defaultProfileMode == id, { vm.repository.updateSettings(settings.copy(defaultProfileMode = id)) })
                        Text(desc, style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
        }
    }
}

@Composable
private fun SettingToggle(title: String, subtitle: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, fontWeight = FontWeight.Medium)
            Text(subtitle, style = MaterialTheme.typography.bodySmall, color = XTextSecondary)
        }
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/MainActivity.kt
package com.xclone.app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.core.content.ContextCompat
import com.xclone.app.ui.XCloneViewModel
import com.xclone.app.ui.screens.*
import com.xclone.app.ui.theme.*
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val vm: XCloneViewModel by viewModels()
    private val notifPermLauncher = registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            notifPermLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        handleShortcutLaunch(intent)
        setContent { XCloneTheme { XCloneRootScreen(vm) } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleShortcutLaunch(intent)
    }

    private fun handleShortcutLaunch(intent: Intent?) {
        val userId = intent?.getIntExtra("launch_clone_user_id", -1) ?: -1
        val pkg = intent?.getStringExtra("launch_clone_package")
        if (userId > 0 && !pkg.isNullOrBlank()) {
            vm.clonedApps.value.firstOrNull { it.userId == userId && it.packageName == pkg }?.let { vm.launchClonedApp(it) }
        }
    }
}

@Composable
private fun XCloneRootScreen(vm: XCloneViewModel) {
    var selectedTab by remember { mutableIntStateOf(0) }
    var proxyTargetCloneId by remember { mutableStateOf<String?>(null) }
    val message by vm.uiMessage.collectAsState()
    val isBusy by vm.isBusy.collectAsState()
    val snackbarHostState = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()

    LaunchedEffect(message) {
        message?.let { msg -> scope.launch { snackbarHostState.showSnackbar(msg); vm.clearMessage() } }
    }

    val navItems = listOf(
        Triple("Dashboard", Icons.Rounded.Dashboard, 0),
        Triple("Clones", Icons.Rounded.Apps, 1),
        Triple("Add", Icons.Rounded.AddBox, 2),
        Triple("Proxy", Icons.Rounded.VpnKey, 3),
        Triple("Shizuku", Icons.Rounded.Terminal, 4),
        Triple("Settings", Icons.Rounded.Settings, 5)
    )

    Scaffold(
        containerColor = XBg,
        snackbarHost = { SnackbarHost(snackbarHostState) },
        bottomBar = {
            NavigationBar(containerColor = XSurface) {
                navItems.forEach { (label, icon, index) ->
                    NavigationBarItem(selected = selectedTab == index, onClick = { selectedTab = index },
                        icon = { Icon(icon, label) }, label = { Text(label, maxLines = 1) })
                }
            }
        }
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            Column(Modifier.fillMaxSize()) {
                if (isBusy) LinearProgressIndicator(Modifier.fillMaxWidth())
                Crossfade(targetState = selectedTab, label = "tab_anim") { tab ->
                    when (tab) {
                        0 -> DashboardScreen(vm) { selectedTab = it }
                        1 -> ClonedAppsScreen(vm) { cloneId -> proxyTargetCloneId = cloneId; selectedTab = 3 }
                        2 -> AddAppScreen(vm)
                        3 -> ProxyManagerScreen(vm, proxyTargetCloneId)
                        4 -> ShizukuSettingsScreen(vm)
                        5 -> AppSettingsScreen(vm)
                    }
                }
            }
        }
    }
}
__XCLONE_EOF__
