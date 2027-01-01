/* Adapted from WallForge (feiniaonn, MIT License). See client/assets/licenses/wallforge-MIT.txt. */
package io.wowgallery.wowgallery.steam

import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.web.WebLibrary
import io.wowgallery.wowgallery.wallpaper.web.WebPaths
import `in`.dragonbra.javasteam.steam.authentication.AuthenticationException
import java.io.IOException
import java.io.InterruptedIOException
import java.net.UnknownHostException
import java.security.GeneralSecurityException
import java.util.Locale
import javax.net.ssl.SSLException
import kotlinx.coroutines.TimeoutCancellationException

// Only this subset may be submitted by Flutter. The wire names are independent of R8.
internal enum class Event(val area: String, val title: String, val dart: String? = null) {
    START("应用", "启动"), FOREGROUND("应用", "回到前台"), BACKGROUND("应用", "进入后台"),
    READY("应用", "界面就绪", "ready"), FRAMEWORK("应用", "界面异常", "framework"),
    ASYNC("应用", "未处理异常", "asyncError"),
    LOGIN_QR("登录", "扫码登录"), LOGIN_PASSWORD("登录", "账号登录"), RESTORE("登录", "恢复登录"),
    DIRECTORY("登录", "获取服务器列表"),
    CONNECT("登录", "连接服务器"), BACKUP("登录", "尝试备用服务器"),
    QR("登录", "等待扫码"), GUARD("登录", "等待验证码"), CONFIRM("登录", "等待手机确认"),
    RECONNECT("登录", "重新连接"), LOGON("登录", "请求上线"), RESPONSE("登录", "收到上线响应"),
    ONLINE("登录", "上线成功"), LOGIN_FAILED("登录", "登录失败"), DISCONNECT("登录", "连接中断"),
    SAVE_LOGIN("登录", "保存登录状态"), PROFILE("登录", "读取资料"), CANCEL_LOGIN("登录", "取消登录"),
    LOGOUT("登录", "退出登录"), SOCKET("登录", "建立安全连接"), CLOSE("登录", "服务器关闭连接"),
    MESSAGE("登录", "处理消息"), CLIENT("登录", "客户端异常"), HANDLER("登录", "处理响应"),
    BROWSE("工坊", "获取列表", "browse"), WEB_QUERY("工坊", "网页查询", "webQuery"),
    PREFETCH("工坊", "预取列表", "prefetch"), ONLINE_QUERY("工坊", "登录就绪，切换 Steam 查询", "onlineQuery"),
    WAIT_FOR_PAGE("工坊", "滑到底部等待列表", "waitForPage"),
    AUTHOR("工坊", "加载作者", "author"),
    STEAM_QUERY("工坊", "Steam 查询"), DETAILS("工坊", "作品详情", "details"),
    COVER("预览", "加载封面", "cover"), RETRY_COVER("预览", "重试封面", "retryCover"),
    COVER_CACHE("预览", "读取封面缓存", "coverCache"), COVER_QUEUE("预览", "封面排队", "coverQueue"),
    COVER_FETCH("预览", "下载封面并缓存", "coverFetch"),
    THUMBNAIL("预览", "生成缩略图", "thumbnail"), LOOKUP("预览", "补取封面", "lookup"),
    AVATAR("预览", "加载头像", "avatar"), LOCAL_COVER("预览", "读取本地封面", "localCover"),
    QUEUED("下载", "加入队列"), RETRY("下载", "手动重试"), REMOVE("下载", "移除任务"),
    BEGIN("下载", "开始任务"), SESSION("下载", "连接 Steam"), AUTHORIZE("下载", "获取下载授权"),
    AUTHORIZED("下载", "授权完成"), CDN_DIRECTORY("下载", "补查节点目录"),
    CDN_CANDIDATES("下载", "视频候选节点"), CDN_GRANT("下载", "请求节点授权"),
    NOTICE("下载", "下载通知"), QUEUE_RESTORE("下载", "恢复队列"), QUEUE_SAVE("下载", "保存队列"),
    BLOCK_DEFERRED("下载", "视频块暂不可用，稍后补传"), BLOCK_REPAIR("下载", "补传缺块"),
    METADATA_RETRY("下载", "自动重试"), REBALANCE("下载", "低速，下一块尝试其他节点"),
    EDGE_SELECTED("下载", "视频块试传通过，切换接入地址"),
    CONNECTIONS("下载", "视频连接"), PREFERRED("下载", "复用近期优选节点"),
    CACHE_REPLY("下载", "缓存直接响应"), CACHE_HANDOFF("下载", "缓存转向已知边缘节点"),
    REDIRECT_FORMAT("下载", "缓存转发路径或参数不匹配"), REDIRECT_HOST("下载", "缓存转发目标不匹配或缺失"),
    CANCEL_REQUEST("下载", "请求取消"), READ_STOPPED("下载", "已停止读写"), CLEANUP("下载", "删除下载进度"),
    CDN_FAILURE("下载", "节点失败"), CDN_OK("下载", "节点可用"), CDN_RECOVERY("下载", "节点恢复传输"),
    CDN_COMPLETE("下载", "文件校验通过"), PROGRESS("下载", "传输"), STALL("下载", "未收到新数据"),
    RESUME("下载", "断点续传"), BLOCK_RETRY("下载", "重试视频块"), REDIRECT("下载", "边缘节点响应"),
    RESTART("下载", "重新连接 Steam"), SAVE("下载", "保存视频"), SKIP("下载", "已有本地文件"),
    DONE("下载", "已完成"), FAILED("下载", "任务失败"), CANCELLED("下载", "已取消"),
    STOP("下载", "下载服务停止"), ENQUEUE("下载", "提交任务"),
    LIBRARY("本地", "读取视频库"), DELETE("本地", "删除视频"), SAVE_COVER("本地", "保存封面"),
    FOLDER("本地", "读取下载位置"), CHOOSE_FOLDER("本地", "设置下载位置"), RESET_FOLDER("本地", "恢复默认位置"),
    WALLPAPER_SET("壁纸", "设置视频壁纸"), WALLPAPER_FAILED("壁纸", "视频壁纸不可用"),
    WALLPAPER_PICKER("壁纸", "打开系统壁纸选择页"),
    WALLPAPER_FALLBACK("壁纸", "回退到系统动态壁纸列表"),
    WALLPAPER_PICKER_FAILED("壁纸", "系统壁纸入口不可用"),
    SCENE_CONVERTED("场景", "转换场景包"), SCENE_TEXTURE_REJECTED("场景", "拒绝未支持贴图"),
    SCENE_EXPORT("场景", "导出场景包"), SCENE_SHARE("场景", "分享场景包"),
    SCENE_OPEN_WE("场景", "打开 Wallpaper Engine"),
    WEB_DOWNLOADED("网页", "网页下载完成"), WEB_PREVIEW("网页", "预览网页"),
    WEB_SET("网页", "设置网页壁纸"), WEB_FAILED("网页", "网页渲染失败"),
    AUTO("播放", "自动解码", "autoDecode"), SOFTWARE("播放", "软件解码", "softwareDecode"),
    SURFACE("播放", "Surface 硬解", "surface"), OPEN("播放", "打开视频", "openVideo"),
    PLAYBACK("播放", "播放器异常", "playback"), EXTERNAL("播放", "调用外部播放器"),
    APPEARANCE("设置", "保存外观"), LAYOUT("设置", "保存布局"),
    FILTERS("设置", "保存筛选"), LOAD_FILTERS("设置", "读取筛选"),
    LOAD_THEME("设置", "读取外观"), LOAD_LAYOUT("设置", "读取布局");
}

internal enum class Fault(val label: String) {
    TIMEOUT("超时"), DNS("域名解析失败"), TLS("安全连接失败"), NETWORK("网络异常"), IO("读写异常"),
    HTTP("请求失败"), INVALID("校验失败"), FORMAT("格式异常"), STORAGE("存储异常"), ACCESS("权限不足"),
    AUTH("身份验证失败"), EXPIRED("登录失效"), DISCONNECTED("连接中断"), UNAVAILABLE("不可用"),
    INCOMPLETE("结果不完整"), PLATFORM("系统调用失败"), OTHER("操作异常"),
    LIMITED("请求过于频繁"), SPACE("空间不足"), REFUSED("拒绝访问"), UNSUPPORTED("格式不支持");

    companion object {
        fun of(error: Throwable) = when (error) {
            is TimeoutCancellationException, is InterruptedIOException -> TIMEOUT
            is UnknownHostException -> DNS
            is SSLException, is GeneralSecurityException -> TLS
            is InvalidContentBlock, is CorruptContentBlock -> INVALID
            is AuthenticationException -> when (error.result) {
                `in`.dragonbra.javasteam.enums.EResult.RateLimitExceeded -> LIMITED
                else -> AUTH
            }
            is SavedLoginRejected -> EXPIRED
            is SteamLinkLost -> DISCONNECTED
            is ContentNodeUnavailable -> UNAVAILABLE
            is java.io.FileNotFoundException, is java.nio.file.FileSystemException -> STORAGE
            is SecurityException -> ACCESS
            is java.net.SocketException -> NETWORK
            is IOException -> IO
            is org.json.JSONException -> FORMAT
            is UserFailure -> when (error.message) {
                "可用空间不足" -> SPACE
                "暂不支持此视频格式", "作品不属于视频类型" -> UNSUPPORTED
                "文件校验不通过，请重新下载", "作品数据块长度不符", "作品数据块不连续",
                "作品数据块大小异常", "作品数据块校验失败，请重试" -> INVALID
                "Steam 没有授权此作品清单" -> REFUSED
                "无法保存视频，请检查文件夹或剩余空间", "无法保存作品，请检查剩余空间", "外部存储不可用，请检查手机存储" -> STORAGE
                "下载文件夹不可写，请重新选择", "下载文件夹不可用，请重新选择" -> ACCESS
                else -> UNAVAILABLE
            }
            else -> OTHER
        }
    }
}

internal enum class Network(val label: String) {
    DEFAULT("系统默认网络"), VPN("系统 VPN"), WIFI("Wi-Fi"), MOBILE("移动网络"), OFFLINE("无默认网络"),
}

internal data class NodeLabel(val secure: Boolean, val number: Int) {
    override fun toString() = (if (secure) "HTTPS-" else "HTTP-") + number
}

internal data class Diagnostic(
    val event: Event, val fault: Fault? = null, val task: Int? = null,
    val stage: ContentStage? = null, val node: NodeLabel? = null, val status: Int? = null,
    val network: Network? = null,
    val ms: Long? = null, val count: Int? = null, val http: Int? = null, val https: Int? = null,
    val written: Long? = null, val total: Long? = null, val speed: Long? = null,
    val workers: Int? = null, val h1: Int? = null, val h2: Int? = null,
    val active: Int? = null, val stalled: Int? = null, val writeSpeed: Long? = null,
    val headersMs: Long? = null, val decodeMs: Long? = null, val writeMs: Long? = null,
    val cache: Int? = null, val backup: Int? = null, val page: Int? = null, val importance: Int? = null,
    val assignments: Map<NodeLabel, Int> = emptyMap(),
) {
    fun text() = listOfNotNull(
        task?.let { "#$it" }, event.title, stage?.label, page?.let { "第 $it 页" },
        cache?.let { "缓存 $it" }, importance?.let { "重要性 $it" },
        node?.let { if (event == Event.PROGRESS || event == Event.STALL) "最近 $it" else it }, network?.label,
        fault?.label,
        status?.let { if (event == Event.CLOSE) "WS $it" else "HTTP $it" },
        workers?.let { "并发 $it 块" }, count?.let { when (event) {
            Event.BLOCK_RETRY, Event.METADATA_RETRY -> "第 $it 次"
            Event.PREFETCH -> "剩余 ${it / 10}.${it % 10} 屏"
            Event.COVER_QUEUE -> "待取 $it 张"
            else -> "$it 项"
        } },
        http?.let { "HTTP × $it" }, https?.let { "HTTPS × $it" },
        backup?.let { "其中备用 $it" },
        active?.let { "进行中 $it" }, stalled?.let { "其中 5 秒无数据 $it" },
        assignments.takeIf { it.isNotEmpty() }?.entries?.joinToString("、", prefix = "分配 ") { "${it.key} × ${it.value}" },
        h1?.let { "累计 HTTP/1.1 × $it" }, h2?.let { "累计 HTTP/2 × $it" },
        headersMs?.let { "平均等响应头 $it ms" }, decodeMs?.let { "解密解压均值 $it ms" },
        writeMs?.let { "含排队写盘均值 $it ms" },
        if (written != null && total != null && total > 0) "${mb(written)} / ${mb(total)} MB" else null,
        speed?.let { "接收 ${mb(it)} MB/s" }, writeSpeed?.let { "写入 ${mb(it)} MB/s" }, ms?.let { "$it ms" },
    ).joinToString(" · ")

    private fun mb(value: Long) = String.format(Locale.ROOT, "%.2f", value / 1e6)

    companion object {
        fun fromFlutter(args: Map<*, *>): Diagnostic? {
            val event = Event.entries.firstOrNull { it.dart != null && it.dart == args["event"] } ?: return null
            val fault = args["fault"]?.let { value -> Fault.entries.find { it.name == value } ?: Fault.OTHER }
            return Diagnostic(event, fault, status = (args["status"] as? Int)?.takeIf { it in 100..599 },
                ms = (args["ms"] as? Int)?.takeIf { it in 0..3_600_000 }?.toLong(),
                page = (args["page"] as? Int)?.takeIf { it in 1..100000 },
                count = (args["count"] as? Int)?.takeIf { it in 0..1000 })
        }
    }
}
