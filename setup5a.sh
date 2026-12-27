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
