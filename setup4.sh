#!/usr/bin/env bash
set -e

cat << '__XCLONE_EOF__' > app/src/main/java/com/xclone/app/proxy/ProxyTester.kt
package com.xclone.app.proxy

import android.net.VpnService
import android.util.Base64
import com.xclone.app.data.ProxyConfig
import com.xclone.app.data.ProxyTestResult
import com.xclone.app.data.ProxyType
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.charset.StandardCharsets
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

object ProxyTester {

    suspend fun testProxy(
        config: ProxyConfig,
        vpnService: VpnService? = null,
        timeoutMs: Int = 10_000
    ): ProxyTestResult = withContext(Dispatchers.IO) {
        if (!config.isValid()) {
            return@withContext ProxyTestResult(false, errorMessage = "Host atau Port proxy tidak valid")
        }

        val startTime = System.currentTimeMillis()
        var socket: Socket? = null
        try {
            socket = connectUpstreamThroughProxy(
                config = config,
                targetHost = "api.ipify.org",
                targetPort = 80,
                vpnService = vpnService,
                timeoutMs = timeoutMs
            )

            val out = socket.getOutputStream()
            val req = "GET / HTTP/1.1\r\nHost: api.ipify.org\r\nUser-Agent: XClone/1.0\r\nConnection: close\r\n\r\n"
            out.write(req.toByteArray(StandardCharsets.US_ASCII))
            out.flush()

            val response = socket.getInputStream().bufferedReader().readText()
            val latency = System.currentTimeMillis() - startTime

            val parts = response.split("\r\n\r\n", limit = 2)
            val body = parts.getOrNull(1)?.trim().orEmpty()
            val firstLine = parts.firstOrNull()?.lines()?.firstOrNull().orEmpty()

            if (!firstLine.contains("200") || body.isBlank()) {
                return@withContext ProxyTestResult(
                    success = false,
                    latencyMs = latency,
                    errorMessage = "Proxy terhubung namun gagal mengambil IP publik ($firstLine)"
                )
            }

            val ipLine = body.lines().firstOrNull { line ->
                line.trim().matches(Regex("""^(\d{1,3}\.){3}\d{1,3}$|^[0-9a-fA-F:]+$"""))
            }?.trim() ?: body.trim()

            ProxyTestResult(
                success = true,
                latencyMs = latency,
                publicIp = ipLine
            )
        } catch (e: Exception) {
            ProxyTestResult(
                success = false,
                errorMessage = e.message ?: "Koneksi proxy gagal"
            )
        } finally {
            runCatching { socket?.close() }
        }
    }

    fun connectUpstreamThroughProxy(
        config: ProxyConfig,
        targetHost: String,
        targetPort: Int,
        vpnService: VpnService? = null,
        timeoutMs: Int = 12_000
    ): Socket {
        val rawSocket = Socket()
        vpnService?.protect(rawSocket)
        rawSocket.soTimeout = timeoutMs
        rawSocket.connect(InetSocketAddress(config.host.trim(), config.port), timeoutMs)

        val socket: Socket = if (config.type == ProxyType.HTTPS) {
            val sslFactory = SSLSocketFactory.getDefault() as SSLSocketFactory
            val sslSocket = sslFactory.createSocket(
                rawSocket,
                config.host.trim(),
                config.port,
                true
            ) as SSLSocket
            sslSocket.soTimeout = timeoutMs
            sslSocket.startHandshake()
            sslSocket
        } else {
            rawSocket
        }

        try {
            when (config.type) {
                ProxyType.SOCKS5 -> performSocks5Handshake(socket, config, targetHost, targetPort)
                ProxyType.SOCKS4 -> performSocks4Handshake(socket, config, targetHost, targetPort)
                ProxyType.HTTP, ProxyType.HTTPS -> performHttpConnectHandshake(socket, config, targetHost, targetPort)
            }
            socket.soTimeout = 0
            return socket
        } catch (e: Exception) {
            runCatching { socket.close() }
            throw e
        }
    }

    private fun performSocks5Handshake(
        socket: Socket,
        config: ProxyConfig,
        targetHost: String,
        targetPort: Int
    ) {
        val out = socket.getOutputStream()
        val inp = socket.getInputStream()

        val hasAuth = config.username.isNotEmpty() || config.password.isNotEmpty()
        if (hasAuth) {
            out.write(byteArrayOf(0x05, 0x02, 0x00, 0x02))
        } else {
            out.write(byteArrayOf(0x05, 0x01, 0x00))
        }
        out.flush()

        val greeting = readExact(inp, 2)
        if (greeting[0] != 0x05.toByte()) {
            throw IllegalStateException("Respons SOCKS5 tidak valid")
        }
        when (greeting[1].toInt() and 0xFF) {
            0x00 -> Unit
            0x02 -> {
                if (!hasAuth) throw IllegalStateException("Proxy memerlukan username/password")
                val userBytes = config.username.toByteArray(StandardCharsets.UTF_8)
                val passBytes = config.password.toByteArray(StandardCharsets.UTF_8)
                val authReq = ByteArrayOutputStream().apply {
                    write(0x01)
                    write(userBytes.size)
                    write(userBytes)
                    write(passBytes.size)
                    write(passBytes)
                }.toByteArray()
                out.write(authReq)
                out.flush()
                val authResp = readExact(inp, 2)
                if (authResp[1] != 0x00.toByte()) {
                    throw IllegalStateException("Autentikasi SOCKS5 gagal")
                }
            }
            0xFF -> throw IllegalStateException("Metode autentikasi SOCKS5 ditolak server")
            else -> throw IllegalStateException("Metode autentikasi SOCKS5 tidak didukung")
        }

        val req = ByteArrayOutputStream()
        req.write(0x05)
        req.write(0x01)
        req.write(0x00)
        val ipv4 = parseIpv4(targetHost)
        if (ipv4 != null) {
            req.write(0x01)
            req.write(ipv4)
        } else {
            val hostBytes = targetHost.toByteArray(StandardCharsets.UTF_8)
            req.write(0x03)
            req.write(hostBytes.size)
            req.write(hostBytes)
        }
        req.write((targetPort ushr 8) and 0xFF)
        req.write(targetPort and 0xFF)
        out.write(req.toByteArray())
        out.flush()

        val head = readExact(inp, 4)
        if (head[1] != 0x00.toByte()) {
            throw IllegalStateException("SOCKS5 CONNECT gagal (kode=${head[1].toInt() and 0xFF})")
        }
        when (head[3].toInt() and 0xFF) {
            0x01 -> readExact(inp, 4 + 2)
            0x03 -> {
                val len = readExact(inp, 1)[0].toInt() and 0xFF
                readExact(inp, len + 2)
            }
            0x04 -> readExact(inp, 16 + 2)
        }
    }

    private fun performSocks4Handshake(
        socket: Socket,
        config: ProxyConfig,
        targetHost: String,
        targetPort: Int
    ) {
        val out = socket.getOutputStream()
        val inp = socket.getInputStream()
        val ipv4 = parseIpv4(targetHost)

        val req = ByteArrayOutputStream()
        req.write(0x04)
        req.write(0x01)
        req.write((targetPort ushr 8) and 0xFF)
        req.write(targetPort and 0xFF)
        if (ipv4 != null) {
            req.write(ipv4)
        } else {
            req.write(byteArrayOf(0x00, 0x00, 0x00, 0x01))
        }
        req.write(config.username.toByteArray(StandardCharsets.UTF_8))
        req.write(0x00)
        if (ipv4 == null) {
            req.write(targetHost.toByteArray(StandardCharsets.UTF_8))
            req.write(0x00)
        }
        out.write(req.toByteArray())
        out.flush()

        val resp = readExact(inp, 8)
        if (resp[1] != 0x5A.toByte()) {
            throw IllegalStateException("SOCKS4 CONNECT ditolak (kode=${resp[1].toInt() and 0xFF})")
        }
    }

    private fun performHttpConnectHandshake(
        socket: Socket,
        config: ProxyConfig,
        targetHost: String,
        targetPort: Int
    ) {
        val out: OutputStream = socket.getOutputStream()
        val inp: InputStream = socket.getInputStream()

        val hostHeader = if (targetHost.contains(":")) "[$targetHost]:$targetPort" else "$targetHost:$targetPort"
        val sb = StringBuilder()
        sb.append("CONNECT ").append(hostHeader).append(" HTTP/1.1\r\n")
        sb.append("Host: ").append(hostHeader).append("\r\n")
        if (config.username.isNotEmpty() || config.password.isNotEmpty()) {
            val rawCreds = "${config.username}:${config.password}".toByteArray(StandardCharsets.UTF_8)
            val encoded = Base64.encodeToString(rawCreds, Base64.NO_WRAP)
            sb.append("Proxy-Authorization: Basic ").append(encoded).append("\r\n")
        }
        sb.append("Proxy-Connection: Keep-Alive\r\n\r\n")

        out.write(sb.toString().toByteArray(StandardCharsets.US_ASCII))
        out.flush()

        val headerBuf = ByteArrayOutputStream()
        var state = 0
        while (true) {
            val b = inp.read()
            if (b == -1) throw IllegalStateException("HTTP proxy menutup koneksi saat handshake")
            headerBuf.write(b)
            state = when (state) {
                0 -> if (b == '\r'.code) 1 else 0
                1 -> if (b == '\n'.code) 2 else if (b == '\r'.code) 1 else 0
                2 -> if (b == '\r'.code) 3 else 0
                3 -> if (b == '\n'.code) 4 else 0
                else -> 0
            }
            if (state == 4) break
            if (headerBuf.size() > 16 * 1024) throw IllegalStateException("Header HTTP proxy terlalu besar")
        }

        val statusLine = headerBuf.toString("US-ASCII").lines().firstOrNull().orEmpty()
        if (!statusLine.startsWith("HTTP/1.") || !statusLine.contains(" 200")) {
            throw IllegalStateException("HTTP CONNECT gagal: $statusLine")
        }
    }

    private fun readExact(inp: InputStream, count: Int): ByteArray {
        val buf = ByteArray(count)
        var offset = 0
        while (offset < count) {
            val read = inp.read(buf, offset, count - offset)
            if (read == -1) throw IllegalStateException("EOF tak terduga dari server proxy")
            offset += read
        }
        return buf
    }

    private fun parseIpv4(host: String): ByteArray? {
        val parts = host.split(".")
        if (parts.size != 4) return null
        val out = ByteArray(4)
        for (i in 0..3) {
            val v = parts[i].toIntOrNull() ?: return null
            if (v !in 0..255) return null
            out[i] = v.toByte()
        }
        return out
    }
}
__XCLONE_EOF__
