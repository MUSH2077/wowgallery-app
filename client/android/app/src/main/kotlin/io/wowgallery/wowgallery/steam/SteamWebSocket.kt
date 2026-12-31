/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.networking.steam3.Connection
import `in`.dragonbra.javasteam.networking.steam3.NetMsgEventArgs
import `in`.dragonbra.javasteam.networking.steam3.ProtocolTypes
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ProtocolException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

internal class SteamWebSocket(
    private val http: OkHttpClient,
    private val failure: (ConnectionFailure) -> Unit,
) : Connection() {
    private val finished = AtomicBoolean()
    private lateinit var endpoint: InetSocketAddress
    @Volatile private var socket: WebSocket? = null

    override fun connect(endPoint: InetSocketAddress, timeout: Int) {
        endpoint = endPoint
        val request = Request.Builder()
            .url("wss://${endPoint.hostString}:${endPoint.port}/cmsocket/")
            .build()
        val client = http.newBuilder()
            .connectTimeout(timeout.toLong(), TimeUnit.MILLISECONDS)
            .pingInterval(15, TimeUnit.SECONDS)
            .build()
        socket = client.newWebSocket(request, listener)
    }

    private val listener = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            if (finished.get()) return webSocket.cancel()
            // JavaSteam sends its first packet synchronously inside onConnected.
            socket = webSocket
            onConnected()
        }

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            if (finished.get()) return
            try {
                onNetMsgReceived(NetMsgEventArgs(bytes.toByteArray(), endpoint))
            } catch (e: Exception) {
                AppLog.record(Event.MESSAGE, e)
                finish(false, ConnectionFailure("Steam 消息处理失败", false))
            }
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            AppLog.write(Diagnostic(Event.CLOSE, Fault.DISCONNECTED.takeUnless { code == 1000 }, status = code))
            finish(false, socketClosed(code))
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            if (finished.get()) return
            AppLog.write(Diagnostic(Event.SOCKET, Fault.of(t), status = response?.code))
            finish(false, socketFailure(t, response?.code))
        }
    }

    override fun disconnect(userInitiated: Boolean) = finish(userInitiated, null)

    private fun finish(userInitiated: Boolean, cause: ConnectionFailure?) {
        if (!finished.compareAndSet(false, true)) return
        if (cause != null) failure(cause)
        socket?.cancel()
        onDisconnected(userInitiated)
    }

    override fun send(data: ByteArray) {
        if (socket?.send(data.toByteString()) != true) {
            finish(false, ConnectionFailure("Steam 连接已中断，发送失败"))
        }
    }

    override fun getLocalIP(): InetAddress = InetAddress.getLocalHost()
    override fun getCurrentEndPoint() = endpoint
    override fun getProtocolTypes() = ProtocolTypes.WEB_SOCKET
}

internal fun socketClosed(code: Int) = ConnectionFailure(
    "Steam 服务器关闭连接（$code）", code !in setOf(1000, 1003, 1008),
)

internal fun socketFailure(error: Throwable, status: Int?): ConnectionFailure = when {
    status != null -> connectionFailure(error, status)
    error is ProtocolException -> ConnectionFailure("Steam 通信协议异常", false)
    error !is IOException -> ConnectionFailure("Steam 客户端处理异常", false)
    else -> connectionFailure(error)
}
