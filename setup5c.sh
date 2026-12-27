#!/usr/bin/env bash
set -e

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
