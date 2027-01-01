/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.enums.EResult
import `in`.dragonbra.javasteam.networking.steam3.ProtocolTypes
import `in`.dragonbra.javasteam.steam.discovery.ServerRecord
import `in`.dragonbra.javasteam.steam.discovery.SmartCMServerList
import `in`.dragonbra.javasteam.steam.handlers.steamuser.callback.LoggedOffCallback
import `in`.dragonbra.javasteam.steam.handlers.steamuser.callback.LoggedOnCallback
import `in`.dragonbra.javasteam.steam.steamclient.AsyncJobFailedException
import `in`.dragonbra.javasteam.steam.steamclient.callbackmgr.CallbackMsg
import `in`.dragonbra.javasteam.steam.steamclient.callbacks.DisconnectedCallback
import `in`.dragonbra.javasteam.steam.webapi.WebAPI.WebAPIRequestException
import java.io.IOException
import java.io.InterruptedIOException
import java.net.UnknownHostException
import java.security.cert.CertPathValidatorException
import java.security.cert.CertificateException
import javax.net.ssl.SSLException
import javax.net.ssl.SSLPeerUnverifiedException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit

internal data class ConnectionFailure(val message: String, val retryable: Boolean = true)

internal class SteamLinkLost(message: String) : UserFailure(message)

// JavaSteam cancels pending jobs on disconnect, but fails jobs submitted after the disconnect.
internal suspend fun <T> steamRequest(isReady: () -> Boolean = { true }, request: suspend () -> T): T = try {
    request()
} catch (_: CancellationException) {
    currentCoroutineContext().ensureActive()
    throw SteamLinkLost("Steam 请求超时或连接中断，请重试")
} catch (e: AsyncJobFailedException) {
    currentCoroutineContext().ensureActive()
    if (isReady()) throw e
    throw SteamLinkLost("Steam 连接已断开，请重试")
}

internal fun EResult.requireSuccess(message: String) {
    when (this) {
        EResult.OK -> return
        EResult.NoConnection, EResult.Timeout, EResult.ServiceUnavailable, EResult.TryAnotherCM ->
            throw SteamLinkLost("Steam 连接暂不可用（$this）")
        else -> throw UserFailure("$message（$this）")
    }
}

internal class SteamLogonState(private val route: String) {
    val logged = CompletableDeferred<Unit>()
    val ended = CompletableDeferred<UserFailure>()
    val online get() = logged.isCompleted && !logged.isCancelled && !ended.isCompleted

    fun receive(msg: CallbackMsg, failure: ConnectionFailure?) {
        val error = when (msg) {
            is LoggedOnCallback -> {
                if (msg.result == EResult.OK) {
                    logged.complete(Unit)
                    return
                }
                logonFailure(msg.result, route)
            }
            is LoggedOffCallback -> when (val reason = logonFailure(msg.result, route)) {
                is SteamLinkLost, is SavedLoginRejected -> reason
                else -> UserFailure("Steam 已结束会话（${msg.result}）")
            }
            is DisconnectedCallback -> failure?.asLoginError(route)
                ?: UserFailure("Steam 客户端中断了连接（$route）")
            else -> return
        }
        ended.complete(error)
        logged.completeExceptionally(error)
    }
}

internal fun ConnectionFailure.asLoginError(route: String): UserFailure {
    val text = "$message（$route）"
    return if (retryable) SteamLinkLost(text) else UserFailure(text)
}

internal fun logonFailure(result: EResult, route: String): UserFailure = when (result) {
    EResult.InvalidPassword, EResult.Revoked, EResult.Expired, EResult.CachedCredentialInvalid ->
        SavedLoginRejected("Steam 登录状态已失效（$result），请重新登录")
    EResult.RateLimitExceeded -> UserFailure("Steam 登录过于频繁，请稍后再试")
    EResult.TryAnotherCM, EResult.ServiceUnavailable, EResult.NoConnection, EResult.Timeout ->
        SteamLinkLost("Steam 登录服务器暂不可用（$route，$result）")
    else -> UserFailure("Steam 拒绝登录（$result）")
}

// Only the online logon can be retried. The interactive challenge runs outside this block.
internal suspend fun finishSteamLogin(reconnect: suspend () -> Unit, logon: suspend () -> Unit) {
    try {
        logon()
    } catch (e: SteamLinkLost) {
        currentCoroutineContext().ensureActive()
        reconnect()
        currentCoroutineContext().ensureActive()
        logon()
    }
}

internal fun connectionFailure(
    error: Throwable,
    status: Int? = (error as? WebAPIRequestException)?.statusCode,
    directory: Boolean = false,
): ConnectionFailure {
    val target = if (directory) "Steam 服务器列表" else "Steam 登录服务器"
    val certificateError = generateSequence(error) { it.cause }.any {
        it is SSLPeerUnverifiedException || it is CertificateException || it is CertPathValidatorException
    }
    return when {
        certificateError -> ConnectionFailure("$target 证书校验失败", false)
        status != null -> ConnectionFailure("$target 返回 HTTP $status", status in 500..599 || status == 408)
        error is UnknownHostException -> ConnectionFailure("无法解析 $target 地址")
        error is InterruptedIOException -> ConnectionFailure("连接 $target 超时")
        error is SSLException -> ConnectionFailure("$target 安全连接失败")
        else -> ConnectionFailure(if (directory) "无法获取 Steam 登录服务器列表" else "无法连接 Steam 登录服务器")
    }
}

// The SDK's automatic discovery loses the reason for an I/O error and skips its fallback.
internal suspend fun connectSteam(
    route: String,
    report: (String) -> Unit,
    load: () -> List<ServerRecord>,
    previousHost: String? = null,
    preferred: ServerRecord? = null,
    open: suspend (ServerRecord) -> ConnectionFailure?,
) {
    connectSteamParallel(
        route = route,
        report = report,
        load = load,
        previousHost = previousHost,
        preferred = preferred,
        concurrency = 1,
        openCandidate = { server ->
            val err = open(server)
            if (err == null) Unit to null else null to err
        },
        discard = {},
    )
}

internal suspend fun <T : Any> connectSteamParallel(
    route: String,
    report: (String) -> Unit,
    load: () -> List<ServerRecord>,
    previousHost: String? = null,
    preferred: ServerRecord? = null,
    concurrency: Int = 2,
    openCandidate: suspend (ServerRecord) -> Pair<T?, ConnectionFailure?>,
    discard: (T) -> Unit,
): T {
    val tried = mutableSetOf<String>()
    var failure: ConnectionFailure? = null
    suspend fun attemptSingle(server: ServerRecord, hint: String, event: Event = Event.CONNECT): T? {
        currentCoroutineContext().ensureActive()
        if (!tried.add(server.host)) return null
        if (hint.isNotEmpty()) report(hint)
        val started = System.nanoTime()
        val (session, error) = openCandidate(server)
        AppLog.write(Diagnostic(event, Fault.UNAVAILABLE.takeIf { error != null }, ms = elapsedMs(started)))
        if (session != null) return session
        if (error != null) {
            if (!error.retryable) throw error.asLoginError(route)
            failure = error
        }
        return null
    }
    if (preferred != null && preferred.host != previousHost) {
        attemptSingle(preferred, "正在连接 Steam")?.let { return it }
    }
    val fallback by lazy { ServerRecord.createWebSocketServer(SmartCMServerList.defaultServerWebSocket) }
    var directoryFailure: ConnectionFailure? = null
    for (round in 1..2) {
        currentCoroutineContext().ensureActive()
        if (round > 1) report("正在重新获取 Steam 服务器列表")
        val servers = try {
            load().filter { ProtocolTypes.WEB_SOCKET in it.protocolTypes && it.host !in tried }
                .distinctBy { it.host }.sortedBy { it.host == previousHost }.take(3)
        } catch (e: IOException) {
            AppLog.write(Diagnostic(Event.DIRECTORY, Fault.of(e), status = (e as? WebAPIRequestException)?.statusCode))
            val error = connectionFailure(e, directory = true)
            if (!error.retryable) throw error.asLoginError(route)
            directoryFailure = error
            emptyList()
        }
        if (servers.isNotEmpty()) {
            if (concurrency <= 1 || servers.size == 1) {
                for (server in servers) {
                    attemptSingle(server, if (tried.isEmpty()) "" else "正在切换 Steam 登录服务器")?.let { return it }
                }
            } else {
                val batch = servers.filter { tried.add(it.host) }
                if (batch.isNotEmpty()) {
                    if (tried.size > batch.size) report("正在切换 Steam 登录服务器")
                    val raced = raceConnectServers(
                        route = route,
                        servers = batch,
                        concurrency = concurrency,
                        openCandidate = openCandidate,
                        discard = discard,
                    )
                    if (raced.winner != null) return raced.winner
                    if (raced.lastFailure != null) failure = raced.lastFailure
                }
            }
        }
        currentCoroutineContext().ensureActive()
        attemptSingle(fallback, "正在尝试 Steam 备用服务器", Event.BACKUP)?.let { return it }
        if (servers.isNotEmpty()) break
    }
    val hint = listOfNotNull(directoryFailure?.message, failure?.message).joinToString("，")
    throw SteamLinkLost("$hint（$route）")
}

internal data class RaceConnectResult<T>(
    val winner: T? = null,
    val lastFailure: ConnectionFailure? = null,
)

// Concurrently probes up to [concurrency] CM servers and keeps the first connected session.
internal suspend fun <T : Any> raceConnectServers(
    route: String,
    servers: List<ServerRecord>,
    concurrency: Int = 2,
    openCandidate: suspend (ServerRecord) -> Pair<T?, ConnectionFailure?>,
    discard: (T) -> Unit,
): RaceConnectResult<T> {
    if (servers.isEmpty()) return RaceConnectResult()
    val semaphore = Semaphore(concurrency.coerceAtLeast(1))
    val winner = CompletableDeferred<T>()
    val fatal = CompletableDeferred<UserFailure>()
    val allFinished = CompletableDeferred<Unit>()
    var chosenWinner: T? = null
    var fatalError: UserFailure? = null
    var lastFailure: ConnectionFailure? = null
    val lock = Any()
    try {
        coroutineScope {
            val jobs = servers.map { server ->
                async {
                    semaphore.withPermit {
                        if (winner.isCompleted || fatal.isCompleted) return@withPermit
                        currentCoroutineContext().ensureActive()
                        val started = System.nanoTime()
                        val (session, error) = openCandidate(server)
                        AppLog.write(
                            Diagnostic(
                                Event.CONNECT,
                                Fault.UNAVAILABLE.takeIf { error != null },
                                ms = elapsedMs(started),
                            ),
                        )
                        if (session != null) {
                            val accepted = synchronized(lock) {
                                if (chosenWinner == null && fatalError == null) {
                                    chosenWinner = session
                                    true
                                } else {
                                    false
                                }
                            }
                            if (accepted) winner.complete(session) else discard(session)
                            return@withPermit
                        }
                        if (error != null) {
                            if (!error.retryable) {
                                val failure = error.asLoginError(route)
                                synchronized(lock) {
                                    if (fatalError == null) fatalError = failure
                                }
                                fatal.complete(failure)
                            } else {
                                synchronized(lock) { lastFailure = error }
                            }
                        }
                    }
                }
            }
            val monitor = launch {
                jobs.forEach { runCatching { it.join() } }
                allFinished.complete(Unit)
            }
            kotlinx.coroutines.selects.select<Unit> {
                winner.onAwait {}
                fatal.onAwait {}
                allFinished.onAwait {}
            }
            jobs.forEach { it.cancel() }
            monitor.cancel()
        }
    } catch (e: CancellationException) {
        val won = synchronized(lock) { chosenWinner }
        if (won != null) runCatching { discard(won) }
        // Preserve caller cancellation instead of masking it with a sibling failure.
        throw e
    }
    val (won, fatalThrown, failure) = synchronized(lock) {
        Triple(chosenWinner, fatalError, lastFailure)
    }
    if (fatalThrown != null) {
        if (won != null) runCatching { discard(won) }
        throw fatalThrown
    }
    return RaceConnectResult(winner = won, lastFailure = failure)
}
