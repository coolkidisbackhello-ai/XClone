#!/usr/bin/env bash
set -e

mkdir -p app/src/main/aidl/com/xclone/app/shizuku
mkdir -p app/src/main/java/com/xclone/app/shizuku
mkdir -p app/src/main/java/com/xclone/app/data
mkdir -p app/src/main/java/com/xclone/app/proxy
mkdir -p app/src/main/java/com/xclone/app/vpn
mkdir -p app/src/main/java/com/xclone/app/util
mkdir -p app/src/main/java/com/xclone/app/ui/theme
mkdir -p app/src/main/java/com/xclone/app/ui/screens

cat << '__XCLONE_EOF__' > app/build.gradle.kts
import java.net.URI

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
}

val hevAarFile = file("libs/hev-socks5-tunnel.aar")
val downloadHevTunnel by tasks.registering {
    onlyIf { !hevAarFile.exists() }
    doLast {
        hevAarFile.parentFile.mkdirs()
        val url = "https://github.com/heiher/hev-socks5-tunnel/releases/latest/download/hev-socks5-tunnel.aar"
        URI(url).toURL().openStream().use { input ->
            hevAarFile.outputStream().use { output -> input.copyTo(output) }
        }
    }
}

tasks.configureEach {
    if (name.startsWith("pre") && name.endsWith("Build")) {
        dependsOn(downloadHevTunnel)
    }
}

android {
    namespace = "com.xclone.app"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.xclone.app"
        minSdk = 29
        targetSdk = 35
        versionCode = 1
        versionName = "1.0.0"

        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    signingConfigs {
        create("release") {
            val keystorePath = System.getenv("XCLONE_KEYSTORE_PATH") ?: "xclone-release.jks"
            val ksFile = file(keystorePath)
            if (ksFile.exists()) {
                storeFile = ksFile
                storePassword = System.getenv("XCLONE_KEYSTORE_PASS") ?: "xclone1234"
                keyAlias = System.getenv("XCLONE_KEY_ALIAS") ?: "xclone"
                keyPassword = System.getenv("XCLONE_KEY_PASS") ?: "xclone1234"
            }
        }
    }

    buildTypes {
        debug {
            isDebuggable = true
            isMinifyEnabled = false
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            val ks = signingConfigs.findByName("release")
            if (ks?.storeFile?.exists() == true) {
                signingConfig = ks
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
    buildFeatures {
        compose = true
        aidl = true
        buildConfig = true
    }
}

dependencies {
    implementation(files("libs/hev-socks5-tunnel.aar"))

    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("androidx.activity:activity-compose:1.9.3")

    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")

    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")

    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")
}
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/proguard-rules.pro
-keep class hev.htproxy.** { *; }
-keep class com.xclone.app.shizuku.IXCloneUserService** { *; }
-keep class com.xclone.app.shizuku.XCloneUserService { *; }
-keepattributes *Annotation*
-keepclassmembers class * implements kotlinx.serialization.Serializable { *; }
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/AndroidManifest.xml
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools">

    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_SPECIAL_USE" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="com.android.launcher.permission.INSTALL_SHORTCUT" />
    <uses-permission
        android:name="android.permission.QUERY_ALL_PACKAGES"
        tools:ignore="QueryAllPackagesPermission" />

    <application
        android:allowBackup="false"
        android:label="XClone"
        android:supportsRtl="true"
        android:theme="@android:style/Theme.Material.NoActionBar">

        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTask">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity>

        <activity
            android:name=".vpn.VpnPrepareActivity"
            android:exported="true"
            android:excludeFromRecents="true"
            android:theme="@android:style/Theme.Translucent.NoTitleBar" />

        <service
            android:name=".vpn.XCloneVpnService"
            android:exported="true"
            android:foregroundServiceType="specialUse"
            android:permission="android.permission.BIND_VPN_SERVICE">
            <intent-filter>
                <action android:name="android.net.VpnService" />
            </intent-filter>
            <property
                android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE"
                android:value="per_clone_proxy_vpn_tunnel" />
        </service>

        <provider
            android:name="rikka.shizuku.ShizukuProvider"
            android:authorities="${applicationId}.shizuku"
            android:enabled="true"
            android:exported="true"
            android:multiprocess="false"
            android:permission="android.permission.INTERACT_ACROSS_USERS_FULL" />
    </application>
</manifest>
__XCLONE_EOF__

cat << '__XCLONE_EOF__' > app/src/main/aidl/com/xclone/app/shizuku/IXCloneUserService.aidl
package com.xclone.app.shizuku;

interface IXCloneUserService {
    String listUsersRaw();
    String createProfile(String name, int mode);
    boolean removeProfile(int userId);
    String installExistingInUser(int userId, String packageName);
    String uninstallFromUser(int userId, String packageName);
    boolean isPackageInstalledInUser(int userId, String packageName);
    String listPackagesInUser(int userId);
    String launchAppInUser(int userId, String packageName);
    boolean allowVpnAppOp(int userId, String packageName);
    String startVpnServiceInUser(int userId, String packageName, String proxyJson, String targetPackagesCsv);
    String stopVpnServiceInUser(int userId, String packageName);
    String prepareVpnActivityInUser(int userId, String packageName, String proxyJson, String targetPackagesCsv);
    boolean isVpnRunningInUser(int userId, String packageName);
    void destroy();
}
__XCLONE_EOF__
