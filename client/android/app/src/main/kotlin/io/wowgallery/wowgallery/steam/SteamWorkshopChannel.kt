/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import android.content.Context
import android.net.ConnectivityManager
import `in`.dragonbra.javasteam.enums.EResult
import `in`.dragonbra.javasteam.protobufs.steamclient.SteammessagesPublishedfileSteamclient.CPublishedFile_GetDetails_Request
import `in`.dragonbra.javasteam.steam.handlers.steamapps.SteamApps
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.wowgallery.wowgallery.wallpaper.scene.SceneLibrary
import io.wowgallery.wowgallery.wallpaper.scene.isValidWorkshopId
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Narrow native bridge for Steam Workshop (strictly AppID 431960 / Wallpaper Engine).
 * Never stores user passwords; refresh tokens are owned by the host's SourceSecrets.
 */
internal class SteamWorkshopChannel(private val context: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val appContext = context.applicationContext

    @Volatile private var authSession: SteamSession? = null
    @Volatile private var activeAccountName: String = ""
    @Volatile private var activeSteamId: String = ""
    @Volatile private var ownsApp: Boolean? = null
    @Volatile private var anonymousSession: SteamSession? = null

    private data class PendingAuth(
        val id: String,
        val session: SteamSession,
        @Volatile var status: String = "connecting",
        @Volatile var message: String = "",
        @Volatile var challengeUrl: String = "",
        @Volatile var accountName: String = "",
        @Volatile var refreshToken: String = "",
        @Volatile var steamId: String = "",
        @Volatile var error: String? = null,
        @Volatile var job: Job? = null,
    )

    private data class ActiveDownload(
        val taskId: String,
        val id: String,
        @Volatile var status: String = "running",
        @Volatile var message: String = "",
        @Volatile var written: Long = 0L,
        @Volatile var total: Long = 0L,
        @Volatile var result: Map<String, Any?>? = null,
        @Volatile var error: String? = null,
        @Volatile var job: Job? = null,
    )

    private val pendingAuths = ConcurrentHashMap<String, PendingAuth>()
    private val downloads = ConcurrentHashMap<String, ActiveDownload>()
    private val activeQueries = ConcurrentHashMap<String, Job>()

    private fun videoRoot(): File = File(appContext.filesDir, "wowpaper-workshop/video")

    private fun networkHandle(): Long? = runCatching {
        appContext.getSystemService(ConnectivityManager::class.java)?.activeNetwork?.networkHandle
    }.getOrNull()

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val action = call.argument<String>("action").orEmpty()
        when (action) {
            "authBeginQr" -> authBeginQr(result)
            "authBeginPassword" -> authBeginPassword(call, result)
            "authGuardCode" -> authGuardCode(call, result)
            "authPoll" -> authPoll(call, result)
            "authRestore" -> authRestore(call, result)
            "authStatus" -> authStatus(call, result)
            "authSignOut" -> authSignOut(result)
            "query" -> queryWorkshop(call, result)
            "details" -> getDetails(call, result)
            "cancelQuery" -> {
                val requestId = call.argument<String>("requestId").orEmpty()
                activeQueries.remove(requestId)?.cancel()
                result.success(true)
            }
            "download" -> startOrAwaitDownload(call, result)
            "downloadStatus" -> {
                val taskId = call.argument<String>("taskId").orEmpty()
                val task = downloads[taskId]
                if (task == null) {
                    result.success(mapOf("status" to "missing"))
                } else {
                    result.success(taskSnapshot(task))
                }
            }
            "downloadCancel" -> {
                val taskId = call.argument<String>("taskId").orEmpty()
                downloads.remove(taskId)?.let {
                    it.status = "cancelled"
                    it.job?.cancel()
                }
                result.success(true)
            }
            "localStatus" -> {
                val id = call.argument<String>("id").orEmpty()
                result.success(localStatusMap(id))
            }
            "listLocal" -> {
                result.success(listAllLocal())
            }
            "deleteLocal" -> {
                val id = call.argument<String>("id").orEmpty()
                result.success(deleteLocal(id))
            }
            else -> result.error("steam_action", "Unknown Steam Workshop action: $action", null)
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        android.os.Handler(android.os.Looper.getMainLooper()).post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        android.os.Handler(android.os.Looper.getMainLooper()).post { result.error(code, message, null) }
    }

    private fun authBeginQr(result: MethodChannel.Result) {
        val sessionId = UUID.randomUUID().toString()
        lateinit var pending: PendingAuth
        val session = SteamSession { status, message, challenge ->
            pending.status = status
            pending.message = message
            if (challenge.isNotEmpty()) pending.challengeUrl = challenge
        }
        pending = PendingAuth(sessionId, session)
        pendingAuths[sessionId] = pending
        pending.job = scope.launch {
            try {
                val (account, token) = session.prepareLogin(name = null, password = null, saved = null)
                session.completeLogin(account to token)
                promoteAuthenticatedSession(session, account)
                pending.accountName = account
                pending.refreshToken = token
                pending.steamId = session.client.steamID?.convertToUInt64()?.toString().orEmpty()
                pending.status = "ready"
                pending.message = "OK"
            } catch (e: CancellationException) {
                pending.status = "cancelled"
                runCatching { session.close() }
            } catch (e: Exception) {
                pending.status = "error"
                pending.error = e.message ?: "Steam 登录失败"
                runCatching { session.close() }
            }
        }
        postSuccess(result, mapOf("sessionId" to sessionId, "status" to "connecting"))
    }

    private fun authBeginPassword(call: MethodCall, result: MethodChannel.Result) {
        val username = call.argument<String>("username").orEmpty().trim()
        val password = call.argument<String>("password").orEmpty()
        if (username.isEmpty() || password.isEmpty()) {
            postError(result, "steam_auth_input", "请输入 Steam 账号和密码")
            return
        }
        val sessionId = UUID.randomUUID().toString()
        lateinit var pending: PendingAuth
        val session = SteamSession { status, message, challenge ->
            pending.status = status
            pending.message = message
            if (challenge.isNotEmpty()) pending.challengeUrl = challenge
        }
        pending = PendingAuth(sessionId, session)
        pendingAuths[sessionId] = pending
        pending.job = scope.launch {
            try {
                val (account, token) = session.prepareLogin(username, password, saved = null)
                session.completeLogin(account to token)
                promoteAuthenticatedSession(session, account)
                pending.accountName = account
                pending.refreshToken = token
                pending.steamId = session.client.steamID?.convertToUInt64()?.toString().orEmpty()
                pending.status = "ready"
                pending.message = "OK"
            } catch (e: CancellationException) {
                pending.status = "cancelled"
                runCatching { session.close() }
            } catch (e: Exception) {
                pending.status = "error"
                pending.error = e.message ?: "Steam 登录失败"
                runCatching { session.close() }
            }
        }
        postSuccess(result, mapOf("sessionId" to sessionId, "status" to "connecting"))
    }

    private fun authGuardCode(call: MethodCall, result: MethodChannel.Result) {
        val sessionId = call.argument<String>("sessionId").orEmpty()
        val code = call.argument<String>("code").orEmpty().trim()
        val pending = pendingAuths[sessionId]
        if (pending == null || code.isEmpty()) {
            postSuccess(result, false)
            return
        }
        val accepted = pending.session.guard(code)
        postSuccess(result, accepted)
    }

    private fun authPoll(call: MethodCall, result: MethodChannel.Result) {
        val sessionId = call.argument<String>("sessionId").orEmpty()
        val pending = pendingAuths[sessionId]
        if (pending == null) {
            postSuccess(result, mapOf("status" to "expired", "message" to "登录会话已过期"))
            return
        }
        val payload = linkedMapOf<String, Any?>(
            "sessionId" to sessionId,
            "status" to pending.status,
            "message" to pending.message,
        )
        if (pending.challengeUrl.isNotEmpty()) payload["challengeUrl"] = pending.challengeUrl
        if (pending.status == "ready") {
            payload["accountName"] = pending.accountName
            payload["refreshToken"] = pending.refreshToken
            payload["steamId"] = pending.steamId
            payload["ownsWallpaperEngine"] = ownsApp
            pendingAuths.remove(sessionId)
        } else if (pending.status == "error" || pending.status == "cancelled") {
            payload["error"] = pending.error ?: pending.message
            pendingAuths.remove(sessionId)
        }
        postSuccess(result, payload)
    }

    private fun promoteAuthenticatedSession(session: SteamSession, accountName: String) {
        val old = authSession
        authSession = session
        activeAccountName = accountName
        activeSteamId = session.client.steamID?.convertToUInt64()?.toString().orEmpty()
        ownsApp = null
        if (old != null && old !== session) {
            runCatching { old.close() }
        }
    }

    private fun ensureRestored(username: String, refreshToken: String): SteamSession {
        val existing = authSession
        if (existing != null && existing.ready && activeAccountName == username) {
            return existing
        }
        error("Session not restored")
    }

    private suspend fun restoreIfNeeded(username: String, refreshToken: String): SteamSession {
        val existing = authSession
        if (existing != null && existing.ready && (username.isEmpty() || activeAccountName == username)) {
            return existing
        }
        if (username.isBlank() || refreshToken.isBlank()) {
            throw UserFailure("请先登录已拥有 Wallpaper Engine 的 Steam 账号")
        }
        val session = SteamSession()
        return try {
            val creds = session.prepareLogin(null, null, username to refreshToken)
            session.completeLogin(creds)
            promoteAuthenticatedSession(session, creds.first)
            session
        } catch (e: Exception) {
            runCatching { session.close() }
            throw e
        }
    }

    private suspend fun checkOwnership(session: SteamSession): Boolean {
        ownsApp?.let { return it }
        return try {
            val access = session.client.getHandler<SteamApps>()
                ?.getDepotDecryptionKey(APP_ID, APP_ID)
                ?.await()
            val owned = access?.result == EResult.OK
            ownsApp = owned
            owned
        } catch (_: Exception) {
            false
        }
    }

    private fun authRestore(call: MethodCall, result: MethodChannel.Result) {
        val username = call.argument<String>("username").orEmpty()
        val refreshToken = call.argument<String>("refreshToken").orEmpty()
        scope.launch {
            try {
                val session = restoreIfNeeded(username, refreshToken)
                val owned = checkOwnership(session)
                postSuccess(
                    result,
                    mapOf(
                        "signedIn" to true,
                        "accountName" to activeAccountName,
                        "steamId" to activeSteamId,
                        "ownsWallpaperEngine" to owned,
                    ),
                )
            } catch (e: Exception) {
                postError(result, "steam_auth_failed", e.message ?: "无法恢复 Steam 登录状态")
            }
        }
    }

    private fun authStatus(call: MethodCall, result: MethodChannel.Result) {
        val username = call.argument<String>("username").orEmpty()
        val refreshToken = call.argument<String>("refreshToken").orEmpty()
        val current = authSession
        if (current != null && current.ready) {
            scope.launch {
                val owned = checkOwnership(current)
                postSuccess(
                    result,
                    mapOf(
                        "signedIn" to true,
                        "accountName" to activeAccountName,
                        "steamId" to activeSteamId,
                        "ownsWallpaperEngine" to owned,
                    ),
                )
            }
            return
        }
        if (username.isNotBlank() && refreshToken.isNotBlank()) {
            authRestore(call, result)
            return
        }
        postSuccess(
            result,
            mapOf(
                "signedIn" to false,
                "accountName" to "",
                "steamId" to "",
                "ownsWallpaperEngine" to false,
            ),
        )
    }

    private fun authSignOut(result: MethodChannel.Result) {
        pendingAuths.values.forEach {
            it.job?.cancel()
            runCatching { it.session.close() }
        }
        pendingAuths.clear()
        authSession?.let { runCatching { it.close() } }
        authSession = null
        activeAccountName = ""
        activeSteamId = ""
        ownsApp = null
        postSuccess(result, true)
    }

    private fun queryWorkshop(call: MethodCall, result: MethodChannel.Result) {
        val requestId = call.argument<String>("requestId") ?: UUID.randomUUID().toString()
        val text = call.argument<String>("query").orEmpty()
        val page = (call.argument<Number>("page")?.toInt() ?: 1).coerceAtLeast(1)
        val perPage = (call.argument<Number>("perPage")?.toInt() ?: 50).coerceIn(1, 100)
        val sort = call.argument<String>("sort") ?: "trend"
        val days = call.argument<Number>("days")?.toInt()
        val required = (call.argument<List<*>>("required")?.filterIsInstance<String>()).orEmpty()
        val excluded = (call.argument<List<*>>("excluded")?.filterIsInstance<String>()).orEmpty()
        val mobileOnly = call.argument<Boolean>("mobileOnly") == true
        val username = call.argument<String>("username").orEmpty()
        val refreshToken = call.argument<String>("refreshToken").orEmpty()

        val job = scope.launch {
            try {
                val request = workshopQuery(
                    text = text,
                    page = page,
                    sort = sort,
                    days = days,
                    required = required,
                    excluded = excluded,
                    mobileOnly = mobileOnly,
                    perPage = perPage,
                )
                val active = authSession?.takeIf { it.ready }
                val response = if (active != null) {
                    active.queryWorkshop(request, anonymous = false)
                } else if (username.isNotBlank() && refreshToken.isNotBlank()) {
                    val restored = restoreIfNeeded(username, refreshToken)
                    restored.queryWorkshop(request, anonymous = false)
                } else {
                    val anon = anonymousSession?.takeIf { it.ready } ?: SteamSession().also {
                        anonymousSession = it
                    }
                    anon.queryWorkshop(request, anonymous = true)
                }
                postSuccess(result, response)
            } catch (_: CancellationException) {
                postError(result, "cancelled", "查询已取消")
            } catch (e: Exception) {
                postError(result, "WORKSHOP_NETWORK", e.message ?: "无法读取工坊作品")
            } finally {
                activeQueries.remove(requestId)
            }
        }
        activeQueries[requestId] = job
    }

    private fun getDetails(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id").orEmpty()
        if (!isValidWorkshopId(id)) {
            postError(result, "steam_invalid_id", "工坊 ID 无效")
            return
        }
        val username = call.argument<String>("username").orEmpty()
        val refreshToken = call.argument<String>("refreshToken").orEmpty()
        scope.launch {
            try {
                val session = authSession?.takeIf { it.ready }
                    ?: if (username.isNotBlank() && refreshToken.isNotBlank()) {
                        restoreIfNeeded(username, refreshToken)
                    } else {
                        (anonymousSession?.takeIf { it.ready } ?: SteamSession().also {
                            anonymousSession = it
                        }).also { it.connectAnonymous() }
                    }
                val req = CPublishedFile_GetDetails_Request.newBuilder()
                    .setAppid(APP_ID)
                    .addPublishedfileids(id.toLong())
                    .build()
                val res = session.published.getDetails(req).await()
                val item = res.body.publishedfiledetailsList.firstOrNull()
                if (item == null || item.result != 1 || item.consumerAppid != APP_ID) {
                    postError(result, "steam_not_found", "找不到该工坊作品")
                    return@launch
                }
                postSuccess(
                    result,
                    mapOf(
                        "publishedfileid" to item.publishedfileid.toString(),
                        "title" to item.title,
                        "short_description" to item.fileDescription,
                        "preview_url" to item.previewUrl,
                        "creator" to item.creator.toString(),
                        "file_size" to item.fileSize,
                        "time_updated" to item.timeUpdated,
                        "tags" to item.tagsList.map { mapOf("tag" to it.tag) },
                    ),
                )
            } catch (e: Exception) {
                postError(result, "WORKSHOP_NETWORK", e.message ?: "无法读取作品详情")
            }
        }
    }

    private fun startOrAwaitDownload(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id").orEmpty()
        if (!isValidWorkshopId(id)) {
            postError(result, "steam_invalid_id", "工坊 ID 无效")
            return
        }
        val title = call.argument<String>("title").orEmpty().ifBlank { "Workshop $id" }
        val kindHint = call.argument<String>("kind").orEmpty().lowercase()
        val username = call.argument<String>("username").orEmpty()
        val refreshToken = call.argument<String>("refreshToken").orEmpty()
        val taskId = call.argument<String>("taskId") ?: "we-$id"
        val task = ActiveDownload(taskId = taskId, id = id)
        downloads[taskId] = task

        task.job = scope.launch {
            try {
                val session = restoreIfNeeded(username, refreshToken)
                val owned = checkOwnership(session)
                if (!owned) {
                    throw UserFailure("当前 Steam 账号未拥有《Wallpaper Engine：壁纸引擎》（AppID 431960）")
                }
                val detectedKind = if (kindHint in setOf("video", "web", "scene")) kindHint else "video"
                val downloader = VideoDownload(session, DownloadTask(), ::networkHandle)
                val out: Map<String, Any?> = when (detectedKind) {
                    "web" -> {
                        val folder = WebLibrary(appContext).workFolder(id).apply { mkdirs() }
                        downloader.runWeb(
                            id = id,
                            folder = folder,
                            status = { task.message = it },
                            report = { w, t -> task.written = w; task.total = t },
                        )
                        File(folder, ".wowpaper-meta.json").writeText(
                            JSONObject().put("id", id).put("title", title).toString(),
                        )
                        File(folder, ".wowpaper-title").writeText(title)
                        val entry = runCatching {
                            WebLibrary.entryName(WebLibrary(appContext).project(id))
                        }.getOrDefault("index.html")
                        mapOf(
                            "type" to "web",
                            "id" to id,
                            "title" to title,
                            "wallpaperId" to id,
                            "entry" to entry,
                        )
                    }
                    "scene" -> {
                        val folder = SceneLibrary(appContext).workFolder(id).apply { mkdirs() }
                        downloader.runScene(
                            id = id,
                            folder = folder,
                            status = { task.message = it },
                            report = { w, t -> task.written = w; task.total = t },
                        )
                        File(folder, ".wowpaper-meta.json").writeText(
                            JSONObject().put("id", id).put("title", title).toString(),
                        )
                        mapOf(
                            "type" to "scene",
                            "id" to id,
                            "title" to title,
                            "wallpaperId" to id,
                            "hasScenePkg" to File(folder, "scene.pkg").isFile,
                        )
                    }
                    else -> {
                        val folder = File(videoRoot(), id).apply { mkdirs() }
                        downloader.run(
                            id = id,
                            folder = folder,
                            status = { task.message = it },
                            report = { w, t -> task.written = w; task.total = t },
                        )
                        val videoFile = folder.listFiles().orEmpty().firstOrNull {
                            it.isFile && it.nameWithoutExtension == "video" &&
                                it.extension.lowercase() in setOf("mp4", "webm", "mkv")
                        } ?: throw UserFailure("未找到下载的视频文件")
                        val mime = when (videoFile.extension.lowercase()) {
                            "webm" -> "video/webm"
                            "mkv" -> "video/x-matroska"
                            else -> "video/mp4"
                        }
                        File(folder, ".wowpaper-meta.json").writeText(
                            JSONObject()
                                .put("id", id)
                                .put("title", title)
                                .put("videoFile", videoFile.name)
                                .put("mimeType", mime)
                                .put("size", videoFile.length())
                                .toString(),
                        )
                        mapOf(
                            "type" to "video",
                            "id" to id,
                            "title" to title,
                            "filePath" to videoFile.absolutePath,
                            "fileName" to videoFile.name,
                            "mimeType" to mime,
                            "size" to videoFile.length(),
                        )
                    }
                }
                task.status = "completed"
                task.result = out
                postSuccess(result, out)
            } catch (_: CancellationException) {
                task.status = "cancelled"
                postError(result, "cancelled", "下载已取消")
            } catch (e: Exception) {
                task.status = "failed"
                task.error = e.message ?: "下载失败"
                postError(result, "steam_download_failed", task.error!!)
            }
        }
    }

    private fun taskSnapshot(task: ActiveDownload): Map<String, Any?> = mapOf(
        "taskId" to task.taskId,
        "id" to task.id,
        "status" to task.status,
        "message" to task.message,
        "written" to task.written,
        "total" to task.total,
        "result" to task.result,
        "error" to task.error,
    )

    private fun localStatusMap(id: String): Map<String, Any?> {
        if (!isValidWorkshopId(id)) return mapOf("downloaded" to false)
        val videoDir = File(videoRoot(), id)
        if (videoDir.isDirectory && !Files.isSymbolicLink(videoDir.toPath())) {
            val videoFile = videoDir.listFiles().orEmpty().firstOrNull {
                it.isFile && it.nameWithoutExtension == "video" &&
                    it.extension.lowercase() in setOf("mp4", "webm", "mkv")
            }
            if (videoFile != null) {
                val meta = runCatching {
                    JSONObject(File(videoDir, ".wowpaper-meta.json").readText())
                }.getOrNull()
                return mapOf(
                    "downloaded" to true,
                    "type" to "video",
                    "id" to id,
                    "title" to (meta?.optString("title").orEmpty().ifBlank { "Workshop $id" }),
                    "filePath" to videoFile.absolutePath,
                    "mimeType" to (meta?.optString("mimeType").orEmpty().ifBlank { "video/mp4" }),
                    "size" to videoFile.length(),
                )
            }
        }
        val webLib = WebLibrary(appContext)
        if (webLib.contains(id)) {
            return mapOf(
                "downloaded" to true,
                "type" to "web",
                "id" to id,
                "wallpaperId" to id,
            )
        }
        val sceneLib = SceneLibrary(appContext)
        if (sceneLib.contains(id)) {
            val mpkg = File(sceneLib.workFolder(id), "$id.mpkg")
            return mapOf(
                "downloaded" to true,
                "type" to "scene",
                "id" to id,
                "wallpaperId" to id,
                "converted" to (mpkg.isFile && mpkg.length() > 0),
            )
        }
        return mapOf("downloaded" to false)
    }

    private fun listAllLocal(): List<Map<String, Any?>> {
        val out = mutableListOf<Map<String, Any?>>()
        val vRoot = videoRoot()
        if (vRoot.isDirectory) {
            vRoot.listFiles().orEmpty().forEach { dir ->
                if (dir.isDirectory && isValidWorkshopId(dir.name)) {
                    val status = localStatusMap(dir.name)
                    if (status["downloaded"] == true) out.add(status)
                }
            }
        }
        WebLibrary(appContext).listEntries().forEach { out.add(it + ("type" to "web")) }
        SceneLibrary(appContext).listEntries().forEach { out.add(it + ("type" to "scene")) }
        return out
    }

    private fun deleteLocal(id: String): Boolean {
        if (!isValidWorkshopId(id)) return false
        var removed = false
        val videoDir = File(videoRoot(), id)
        if (videoDir.exists()) removed = videoDir.deleteRecursively() || removed
        removed = WebLibrary(appContext).delete(id) || removed
        removed = SceneLibrary(appContext).delete(id) || removed
        return removed
    }

    fun close() {
        activeQueries.values.forEach { it.cancel() }
        activeQueries.clear()
        downloads.values.forEach { it.job?.cancel() }
        downloads.clear()
        pendingAuths.values.forEach {
            it.job?.cancel()
            runCatching { it.session.close() }
        }
        pendingAuths.clear()
        authSession?.let { runCatching { it.close() } }
        authSession = null
        anonymousSession?.let { runCatching { it.close() } }
        anonymousSession = null
        scope.cancel()
    }
}
