/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.enums.EResult
import `in`.dragonbra.javasteam.protobufs.steamclient.SteammessagesPublishedfileSteamclient.CPublishedFile_GetDetails_Request
import `in`.dragonbra.javasteam.steam.cdn.Client
import `in`.dragonbra.javasteam.steam.cdn.DepotChunk
import `in`.dragonbra.javasteam.steam.cdn.Server
import `in`.dragonbra.javasteam.steam.handlers.steamapps.SteamApps
import `in`.dragonbra.javasteam.steam.handlers.steamcontent.SteamContent
import `in`.dragonbra.javasteam.types.ChunkData
import `in`.dragonbra.javasteam.types.DepotManifest
import `in`.dragonbra.javasteam.types.FileData
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import org.json.JSONObject

private data class Authorization(val manifestId: Long, val code: ULong, val servers: List<Server>)

internal class WebDownloadProgress(
    fileCount: Int,
    private val total: Long,
    private val report: suspend (Long, Long) -> Unit,
) {
    private val updates = Mutex()
    private val progress = LongArray(fileCount)
    private var aggregate = 0L

    suspend fun update(index: Int, written: Long) = updates.withLock {
        // A failed file verification resets only that file's contribution.
        aggregate += written - progress[index]
        progress[index] = written
        report(aggregate, total)
    }
}

internal class SpeedMonitor {
    private var slowWindows = 0
    private var previous = 0L
    @Volatile var baseline = 0L

    fun sample(speed: Long, online: Boolean): Boolean {
        if (!online) {
            previous = 0
            slowWindows = 0
            return false
        }
        baseline = maxOf(baseline, minOf(previous, speed))
        previous = speed
        slowWindows = if (speed < maxOf(baseline * 6 / 10, 1_500_000L)) slowWindows + 1 else 0
        if (slowWindows < 2) return false
        slowWindows = 0
        return true
    }
}

internal suspend fun Client.readManifest(
    id: Long, code: ULong, server: Server, key: ByteArray, token: String?,
): DepotManifest {
    val manifest = try {
        downloadManifest(APP_ID, id, code, server, key, cdnAuthToken = token)
    } catch (_: NoSuchElementException) {
        // JavaSteam reports invalid section markers and missing manifest sections this way.
        throw InvalidContentBlock()
    } catch (_: java.util.zip.ZipException) {
        throw InvalidContentBlock()
    }
    if (manifest.manifestGID != id || manifest.depotID != APP_ID || manifest.filenamesEncrypted) {
        throw InvalidContentBlock()
    }
    return manifest
}

internal class VideoDownload(
    private val session: SteamSession,
    private val task: DownloadTask,
    private val networkHandle: () -> Long?,
) {
    private companion object { val history = RouteHistory() }
    private val content = session.client.getHandler<SteamContent>()!!
    private val details = if (BuildConfig.TRANSFER_LOGS) TransferTrace { AppLog.transfer(task.number, it) } else null
    // The manifest budget starts at the first CDN request, after Steam authorization.
    private val requests by lazy { ContentFetch(task::log, labels = task.labels, authorize = ::authorizeNode) }
    @Volatile private var nodes: ContentNodes = ContentNodes()
    private lateinit var key: ByteArray
    private val monitor = SpeedMonitor()
    private val stats = ConnectionStats()
    val received get() = stats.bytes
    private var lastStats: Diagnostic? = null
    private fun routing(
        scope: CoroutineScope,
        servers: List<Server>,
        http: okhttp3.OkHttpClient,
        stage: ContentStage,
    ) = DownloadRouting(
        scope, servers, http, networkHandle, history, monitor, task.labels, task::log, details,
    ) { resourceNodes -> requests.preAuthorizeLocal(resourceNodes, stage) }

    fun sampleDetails(speed: Long, received: Long, written: Long, network: Network) {
        details?.sample(speed, received, written, network, task.message, networkHandle())
    }

    fun sampleSpeed(speed: Long, network: Network) {
        logConnections()
        if (monitor.sample(speed, network != Network.OFFLINE) && nodes.rebalance()) {
            task.log(Diagnostic(Event.REBALANCE, network = network, node = source, speed = speed))
        }
    }

    private fun logConnections() {
        val entry = stats.snapshot().copy(assignments = nodes.assignments(task.labels))
        if (entry != lastStats) task.log(entry)
        lastStats = entry
    }
    private val localChunks = AtomicInteger()
    private val secureChunks = AtomicInteger()
    @Volatile private var lastNode: NodeLabel? = null
    val source get() = lastNode

    private suspend fun authorizeNode(host: String): NodeGrant {
        if (!session.ready) throw SteamLinkLost("Steam 连接已断开，请重试下载")
        val start = System.nanoTime()
        val auth = steamRequest(session::ready) {
            coroutineScope { content.getCDNAuthToken(APP_ID, APP_ID, host, this).await() }
        }
        details?.log("节点授权 ${EndpointNames.host(host)} 结果=${auth.result} 有凭据=${auth.token.isNotEmpty()} " +
            "剩余秒=${(auth.expiration.time - System.currentTimeMillis()) / 1000} ${elapsedMs(start)}ms")
        if (auth.result == EResult.InvalidParam || auth.result == EResult.Fail) throw InvalidNodeGrant()
        auth.result.requireSuccess("Steam 内容节点授权失败")
        return NodeGrant(host, auth.token, auth.expiration.time)
    }

    private suspend fun authorize(id: Long): Authorization = coroutineScope {
        if (!session.ready) throw SteamLinkLost("Steam 已断开，请重试下载")
        var start = System.nanoTime()
        val request = CPublishedFile_GetDetails_Request.newBuilder().setAppid(APP_ID).addPublishedfileids(id).build()
        val response = session.published.getDetails(request).await()
        val item = response.body.publishedfiledetailsList.singleOrNull()
        details?.log("查询作品 ${elapsedMs(start)}ms 结果=${response.result} 条目结果=${item?.result}")
        response.result.requireSuccess("Steam 获取作品信息失败")
        if (item == null || item.result != 1 || item.consumerAppid != APP_ID ||
            item.publishedfileid != id || item.banned || item.hcontentFile == 0L) throw UserFailure("作品不可用，请检查可见性")
        start = System.nanoTime()
        val access = session.client.getHandler<SteamApps>()!!.getDepotDecryptionKey(APP_ID, APP_ID).await()
        details?.log("获取解密授权 ${elapsedMs(start)}ms 结果=${access.result}")
        access.result.requireSuccess("Steam 下载授权失败")
        key = access.depotKey
        start = System.nanoTime()
        val code = content.getManifestRequestCode(APP_ID, APP_ID, item.hcontentFile, parentScope = this).await()
        details?.log("申请清单请求码 ${elapsedMs(start)}ms 有请求码=${code != 0L}")
        if (code == 0L) throw UserFailure("Steam 没有授权此作品清单")
        start = System.nanoTime()
        val servers = content.getServersForSteamPipe(maxNumServers = 60, parentScope = this).await()
        details?.log("节点目录 ${elapsedMs(start)}ms 返回=${servers.size}")
        Authorization(item.hcontentFile, code.toULong(), servers)
    }

    private fun decode(chunk: ChunkData, raw: ByteArray, buffers: BlockBuffers, stage: ContentStage): ByteArray {
        val start = System.nanoTime()
        try {
            return buffers.plain(chunk.uncompressedLength).also { DepotChunk.process(chunk, raw, it, key) }
        } catch (error: GeneralSecurityException) {
            details?.log("${stage.label}@${chunk.offset} 解密失败 ${error.javaClass.simpleName}")
            throw InvalidContentBlock()
        } catch (error: IOException) {
            details?.log("${stage.label}@${chunk.offset} 解压或校验失败 ${error.javaClass.simpleName}")
            throw InvalidContentBlock()
        } finally {
            if (stage.isDepotBlock()) stats.decoded(System.nanoTime() - start)
            details?.log("${stage.label}@${chunk.offset} 解密解压=${elapsedMs(start)}ms")
        }
    }

    private suspend fun write(file: FileData, target: File, report: (suspend (Long, Long) -> Unit)? = null,
        contentStage: ContentStage = if (report == null) ContentStage.PROJECT else ContentStage.VIDEO,
        read: suspend BlockBuffers.(ChunkData, Server, NodeGrant?) -> ByteArray) {
        transferFile(file, target, report ?: { _, _ -> }, stage = contentStage, trace = task::log,
            stats = stats.takeIf { contentStage.isDepotBlock() }, details = details, start = { reused, workers ->
            if (report != null) {
                task.log(Diagnostic(if (reused > 0) Event.RESUME else Event.PROGRESS, workers = workers,
                    written = reused, total = file.totalSize))
                report(reused, file.totalSize)
            }
        }) { chunk ->
            var attempt = 0
            requests.fetch(nodes, contentStage, if (chunk.compressedLength >= 65536) chunk.compressedLength else 0) { server, grant ->
                details?.log("${contentStage.label}@${chunk.offset} 尝试=${++attempt} ${task.labels.forServer(server)} " +
                    "${EndpointNames.host(server.vHost.orEmpty())} " +
                    "长度=${chunk.compressedLength}B 有节点凭据=${!grant?.token.isNullOrEmpty()}")
                val decoded = try {
                    read(chunk, server, grant)
                } catch (error: Exception) {
                    details?.log("${contentStage.label}@${chunk.offset} 该次请求失败 ${TransferTrace.failure(error)}")
                    throw error
                }
                currentCoroutineContext().ensureActive()
                if (report != null) {
                    lastNode = task.labels.forServer(server)
                    if (server.protocol == Server.ConnectionProtocol.HTTP) localChunks.incrementAndGet()
                    else secureChunks.incrementAndGet()
                }
                decoded
            }
        }
    }

    private suspend fun readProject(cdn: Client, auth: Authorization, folder: File, status: suspend (String) -> Unit): FileData {
        val data = requests.fetch(nodes, ContentStage.MANIFEST) { server, grant ->
            cdn.readManifest(auth.manifestId, auth.code, server, key, grant?.token)
        }
        fun find(path: String) = data.files.singleOrNull {
            it.fileName.replace('\\', '/').equals(path, true) && it.linkTarget.isNullOrEmpty()
        } ?: throw UserFailure("作品清单未找到唯一的目标文件")
        val description = find("project.json")
        if (description.totalSize !in 1..2097152) throw UserFailure("作品描述大小异常")
        status("正在读取作品描述")
        val project = folder.resolve("project.json")
        write(description, project) { chunk, server, grant ->
            val raw = compressed(chunk.compressedLength)
            cdn.downloadDepotChunk(APP_ID, chunk, server, raw, key, cdnAuthToken = grant?.token)
            currentCoroutineContext().ensureActive()
            decode(chunk, raw, this, ContentStage.PROJECT)
        }
        return find(VideoLibrary.videoName(project.readText()))
    }

    suspend fun runScene(
        id: String,
        folder: File,
        status: suspend (String) -> Unit,
        report: suspend (Long, Long) -> Unit,
    ) = coroutineScope {
        val started = System.nanoTime()
        val auth = steamRequest(session::ready) { withTimeout(30000) { authorize(id.toLong()) } }
        task.log(Diagnostic(Event.AUTHORIZED, ms = elapsedMs(started)))
        status("正在获取场景清单")
        nodes = contentRoutes(auth.servers).metadataNodes()
        if (nodes.size == 0) throw ContentNodeUnavailable("没有可用的 HTTPS 场景节点")
        val metadataHttp = contentHttp(video = false, candidates = nodes.size, details = details)
        val resourceHttp = contentHttp(video = true, stats = stats, details = details, trace = task::log)
        val endpoints = VideoEndpoints(resourceHttp, networkHandle, details, task::log)
        val routing = routing(this, auth.servers, resourceHttp, ContentStage.SCENE)
        try {
            Client(cdnSteamClient(metadataHttp)).use { cdn ->
                val manifest = requests.fetch(nodes, ContentStage.MANIFEST) { server, grant ->
                    cdn.readManifest(auth.manifestId, auth.code, server, key, grant?.token)
                }
                val files = manifest.files.filter { it.linkTarget.isNullOrEmpty() }
                fun exact(path: String) = files.singleOrNull {
                    it.fileName.replace('\\', '/').equals(path, true)
                } ?: throw UserFailure("作品清单未找到唯一的目标文件")
                val description = exact("project.json")
                if (description.totalSize !in 1..(4L shl 20)) throw UserFailure("作品描述大小异常")
                val projectPath = File(folder, "project.json")
                status("正在读取作品描述")
                write(description, projectPath, contentStage = ContentStage.PROJECT) { chunk, server, grant ->
                    readSceneChunk(cdn, chunk, server, grant, this, ContentStage.PROJECT)
                }
                val project = try {
                    JSONObject(projectPath.readText(Charsets.UTF_8).removePrefix("\uFEFF"))
                } catch (_: Exception) {
                    throw UserFailure("作品描述格式无效")
                }
                if (!project.optString("type").equals("scene", true)) {
                    throw UserFailure("作品不属于场景类型")
                }
                val packageFiles = files.filter {
                    it.fileName.replace('\\', '/').substringAfterLast('/').equals("scene.pkg", true)
                }
                if (packageFiles.size > 1) throw UserFailure("作品清单包含多个场景包")
                if (packageFiles.isEmpty()) {
                    throw UserFailure("暂不支持未打包 scene.pkg 的场景作品")
                }
                val preview = files.filter {
                    val name = it.fileName.replace('\\', '/').substringAfterLast('/').lowercase()
                    name in setOf("preview.gif", "preview.jpg", "preview.jpeg", "preview.png")
                }.minByOrNull {
                    when (it.fileName.substringAfterLast('.').lowercase()) {
                        "gif" -> 0
                        "png" -> 1
                        else -> 2
                    }
                }
                val sceneFiles = listOf(packageFiles.single())
                val transfers = (sceneFiles + listOfNotNull(preview?.takeUnless { it in sceneFiles }))
                    .distinctBy { it.fileName }
                if (transfers.any { it.totalSize !in 1..0xffff_ffffL }) {
                    throw UserFailure("场景资源大小异常")
                }
                val total = transfers.sumOf { it.totalSize }
                if (total !in 1..0xffff_ffffL) throw UserFailure("场景包过大")
                try {
                    routing.transfer(nodes.provenServer()) { resourceNodes ->
                    nodes = resourceNodes
                    var base = 0L
                    status("正在下载场景资源")
                    for (file in transfers) {
                        currentCoroutineContext().ensureActive()
                        val normalized = try {
                            PkgArchive.validatePath(file.fileName)
                        } catch (_: IllegalArgumentException) {
                            throw UserFailure("作品资源路径无效")
                        }
                        val targetName = when {
                            file === packageFiles.single() -> "scene.pkg"
                            preview === file -> "workshop_preview.${normalized.substringAfterLast('.', "img")}"
                            else -> normalized
                        }
                        val target = safeTarget(folder, targetName)
                        target.parentFile?.mkdirs()
                        val currentBase = base
                        write(file, target, report = { written, _ -> report(currentBase + written, total) },
                            contentStage = ContentStage.SCENE) { chunk, server, grant ->
                            endpoints.read(server, chunk, this) { client, block, buffers ->
                                client.readVideoBlock(server, chunk, grant, block)
                                currentCoroutineContext().ensureActive()
                                decode(chunk, block.raw, buffers, ContentStage.SCENE)
                            }
                        }
                        base += file.totalSize
                    }
                    }
                    task.log(Diagnostic(Event.CDN_COMPLETE, http = localChunks.get(), https = secureChunks.get()))
                } finally {
                    logConnections()
                }
            }
        } finally {
            routing.close()
            endpoints.close()
            resourceHttp.connectionPool.evictAll()
            resourceHttp.dispatcher.executorService.shutdown()
            metadataHttp.connectionPool.evictAll()
            metadataHttp.dispatcher.executorService.shutdown()
        }
    }

    suspend fun runWeb(
        id: String, folder: File, status: suspend (String) -> Unit, report: suspend (Long, Long) -> Unit,
    ) = coroutineScope {
        val auth = steamRequest(session::ready) { withTimeout(30000) { authorize(id.toLong()) } }
        status("正在获取网页清单")
        nodes = contentRoutes(auth.servers).metadataNodes()
        if (nodes.size == 0) throw ContentNodeUnavailable("没有可用的 HTTPS 网页节点")
        val http = contentHttp(video = false, candidates = nodes.size, details = details)
        val resourceHttp = contentHttp(video = true, stats = stats, details = details, trace = task::log)
        val endpoints = VideoEndpoints(resourceHttp, networkHandle, details, task::log)
        val routing = routing(this, auth.servers, resourceHttp, ContentStage.WEB)
        try {
            Client(cdnSteamClient(http)).use { cdn ->
                val manifest = requests.fetch(nodes, ContentStage.MANIFEST) { server, grant ->
                    cdn.readManifest(auth.manifestId, auth.code, server, key, grant?.token)
                }
                val files = manifest.files.filter {
                    it.linkTarget.isNullOrEmpty() && !(it.totalSize == 0L && it.chunks.isEmpty())
                }
                val names = files.map {
                    try { PkgArchive.validatePath(it.fileName.replace('\\', '/')) }
                    catch (_: IllegalArgumentException) { throw UserFailure("作品资源路径无效") }
                }
                val foldedNames = names.map { it.lowercase(Locale.ROOT) }.toSet()
                if (foldedNames.size != names.size || names.any { it.equals(".wowpaper-title", true) }) {
                    throw UserFailure("作品清单包含重复或保留路径")
                }
                if (names.any { name ->
                    name.split('/').dropLast(1).indices.any { index ->
                        name.split('/').take(index + 1).joinToString("/").lowercase(Locale.ROOT) in foldedNames
                    }
                }) throw UserFailure("作品清单包含冲突路径")
                val description = files.singleOrNull { it.fileName == "project.json" }
                    ?: throw UserFailure("作品清单缺少唯一的 project.json")
                if (description.totalSize !in 1..(4L shl 20)) throw UserFailure("作品描述大小异常")
                val projectPath = WebPaths.resolve(folder, "project.json")
                write(description, projectPath) { chunk, server, grant ->
                    readSceneChunk(cdn, chunk, server, grant, this, ContentStage.PROJECT)
                }
                val project = try { JSONObject(projectPath.readText().removePrefix("\uFEFF")) }
                    catch (_: Exception) { throw UserFailure("网页作品描述无效") }
                if (!project.optString("type").equals("web", true)) throw UserFailure("作品不属于网页类型")
                val entry = WebLibrary.entryName(project)
                if (entry !in names || entry.substringAfterLast('.').lowercase(Locale.ROOT) !in setOf("htm", "html")) {
                    throw UserFailure("作品清单未找到有效网页入口")
                }
                val transfers = files.filter { it !== description }
                if (transfers.any { it.totalSize !in 1..0xffff_ffffL }) throw UserFailure("网页资源大小异常")
                val total = transfers.sumOf { it.totalSize }
                if (total !in 0..0xffff_ffffL) throw UserFailure("网页作品过大")
                status("正在下载网页资源")
                try {
                    routing.transfer(nodes.provenServer()) { resourceNodes ->
                    nodes = resourceNodes
                    val progress = WebDownloadProgress(files.size, total, report)
                    val limiter = Semaphore(6)
                    val blockLimiter = Semaphore(MAX_VIDEO_READS)
                    coroutineScope {
                        files.withIndex().filter { (_, file) -> file !== description }.map { (index, file) ->
                            async {
                                limiter.withPermit {
                                    currentCoroutineContext().ensureActive()
                                    val target = WebPaths.resolve(folder, names[index])
                                    val parent = target.parentFile!!
                                    if (!parent.isDirectory && !parent.mkdirs() && !parent.isDirectory) {
                                        throw UserFailure("无法创建网页资源目录")
                                    }
                                    write(file, target, { written, _ ->
                                        progress.update(index, written)
                                    }, ContentStage.WEB) { chunk, server, grant ->
                                        blockLimiter.withPermit {
                                            endpoints.read(server, chunk, this) { client, block, buffers ->
                                                client.readVideoBlock(server, chunk, grant, block)
                                                currentCoroutineContext().ensureActive()
                                                decode(chunk, block.raw, buffers, ContentStage.WEB)
                                            }
                                        }
                                    }
                                }
                            }
                        }.awaitAll()
                    }
                    }
                } finally {
                    logConnections()
                }
                if (total == 0L) report(0, 0)
                WebLibrary.validateEntry(folder, project)
                val allowed = names.toSet() + ".wowpaper-title"
                WebPaths.files(folder).filter { it.relativeTo(folder).invariantSeparatorsPath !in allowed }
                    .forEach { if (!it.delete()) throw UserFailure("无法清理过期网页资源") }
                folder.walkBottomUp().filter { it != folder && it.isDirectory && it.list()?.isEmpty() == true }
                    .forEach { it.delete() }
                task.log(Diagnostic(Event.WEB_DOWNLOADED, count = files.size, total = total))
            }
        } finally {
            routing.close()
            endpoints.close()
            resourceHttp.connectionPool.evictAll()
            resourceHttp.dispatcher.executorService.shutdown()
            http.connectionPool.evictAll()
            http.dispatcher.executorService.shutdown()
        }
    }

    private suspend fun readSceneChunk(
        cdn: Client,
        chunk: ChunkData,
        server: Server,
        grant: NodeGrant?,
        buffers: BlockBuffers,
        stage: ContentStage,
    ): ByteArray {
        val raw = buffers.compressed(chunk.compressedLength)
        cdn.downloadDepotChunk(APP_ID, chunk, server, raw, key, cdnAuthToken = grant?.token)
        currentCoroutineContext().ensureActive()
        return decode(chunk, raw, buffers, stage)
    }

    private fun safeTarget(root: File, name: String): File {
        val target = File(root, name)
        val rootPath = root.canonicalFile.toPath()
        require(target.canonicalFile.toPath().startsWith(rootPath)) { "Scene path escaped staging directory" }
        var current: File? = target.parentFile
        while (current != null && current.toPath().startsWith(rootPath)) {
            require(!java.nio.file.Files.isSymbolicLink(current.toPath())) { "Scene staging path contains a symlink" }
            if (current == root) break
            current = current.parentFile
        }
        return target
    }

    suspend fun run(
        id: String,
        folder: File,
        status: suspend (String) -> Unit,
        report: suspend (Long, Long) -> Unit,
    ) = coroutineScope {
        val started = System.nanoTime()
        details?.log("开始下载 D3 真实地址=${BuildConfig.PRIVATE_NAMES} Steam在线=${session.ready}")
        val auth = try {
            steamRequest(session::ready) { withTimeout(30000) { authorize(id.toLong()) } }
        } catch (error: Exception) {
            details?.log("下载授权中止 ${elapsedMs(started)}ms ${TransferTrace.failure(error)}")
            throw error
        }
        task.log(Diagnostic(Event.AUTHORIZED, ms = elapsedMs(started)))
        val videoHttp = contentHttp(video = true, stats = stats, details = details, trace = task::log)
        val endpoints = VideoEndpoints(videoHttp, networkHandle, details, task::log)
        val routing = routing(this, auth.servers, videoHttp, ContentStage.VIDEO)
        try {
            status("正在获取文件清单")
            nodes = contentRoutes(auth.servers).metadataNodes()
            val metadataHttp = contentHttp(video = false, candidates = nodes.size, details = details)
            val video = try { Client(cdnSteamClient(metadataHttp)).use { client ->
                steamRequest(session::ready) {
                    withTimeoutOrNull(35000) { readProject(client, auth, folder, status) }
                        ?: throw ContentNodeUnavailable("读取文件清单或作品描述超时")
                }
            } } finally {
                metadataHttp.connectionPool.evictAll()
                metadataHttp.dispatcher.executorService.shutdown()
            }
            val target = folder.resolve("video." + video.fileName.substringAfterLast('.').lowercase())
            for (old in folder.listFiles().orEmpty()) {
                if (old.nameWithoutExtension == "video" && old != target && !old.delete()) {
                    throw UserFailure("无法清理旧版视频")
                }
            }
            if (target.length() > 0) status("正在检查已下载部分")
            try {
                routing.transfer(nodes.provenServer()) { resourceNodes ->
                    nodes = resourceNodes
                        write(video, target, report) { chunk, server, grant ->
                            endpoints.read(server, chunk, this) { client, block, buffers ->
                                client.readVideoBlock(server, chunk, grant, block)
                                currentCoroutineContext().ensureActive()
                                decode(chunk, block.raw, buffers, ContentStage.VIDEO)
                            }
                        }
                }
            } finally {
                logConnections()
            }
            currentCoroutineContext().ensureActive()
            task.log(Diagnostic(Event.CDN_COMPLETE, http = localChunks.get(), https = secureChunks.get()))
            details?.log("文件校验通过 HTTP=${localChunks.get()} HTTPS=${secureChunks.get()}")
        } catch (error: Exception) {
            details?.log("传输中止 ${TransferTrace.failure(error)}")
            throw error
        } finally {
            routing.close()
            details?.log("传输结束 收=${stats.bytes}B 已写=${task.written}B 耗时=${elapsedMs(started)}ms")
            endpoints.close()
            videoHttp.connectionPool.evictAll()
            videoHttp.dispatcher.executorService.shutdown()
        }
    }
}
