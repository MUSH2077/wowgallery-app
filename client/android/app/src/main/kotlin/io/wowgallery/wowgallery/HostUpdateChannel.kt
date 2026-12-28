package io.wowgallery.wowgallery

import android.app.DownloadManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.os.Build
import android.os.Process
import android.provider.MediaStore
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executor

/** Only the installed public host can export a verified update. No plugin
 * controls the path, package, signing certificate or destination. */
internal class HostUpdateChannel(private val activity: MainActivity, private val io: Executor) {
    private val staged get() = File(activity.cacheDir, "host-update.apk")
    private val abi = if (Process.is64Bit()) HostUpdateAbi.ARM64 else HostUpdateAbi.ARM
    private val flags get() = if (Build.VERSION.SDK_INT >= 28) {
        PackageManager.GET_SIGNING_CERTIFICATES
    } else {
        // Android 7 and 8 only populate PackageInfo.signatures with this flag.
        @Suppress("DEPRECATION")
        PackageManager.GET_SIGNATURES
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "unmetered") {
            val cm = activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            result.success(cm.activeNetwork != null && !cm.isActiveNetworkMetered)
            return
        }
        if (call.method !in setOf("installed", "verifyApk", "exportApk")) {
            result.notImplemented()
            return
        }
        io.execute {
            try {
                val current = activity.packageManager.getPackageInfo(activity.packageName, flags)
                val currentCode = PackageInfoCompat.getLongVersionCode(current)
                val official = authentic(current)
                val value: Any = if (call.method == "installed") {
                    mapOf("version" to current.versionName, "code" to abi.baseCode(currentCode),
                        "abi" to abi.label, "official" to official, "staging" to staged.path,
                        "canExport" to (Build.VERSION.SDK_INT >= 29 && abi.label in Build.SUPPORTED_ABIS))
                } else {
                    official && verifyAndExport(call, currentCode)
                }
                activity.runOnUiThread {
                    result.success(value)
                    if (value == true && call.method == "exportApk") {
                        // An OEM may not expose a downloads activity. The file
                        // is already saved and can be opened in Files.
                        runCatching { activity.startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS)) }
                    }
                }
            } catch (_: Exception) {
                activity.runOnUiThread { result.error("host_update", "Update storage unavailable", null) }
            }
        }
    }

    private fun authentic(info: PackageInfo): Boolean {
        if (info.packageName != "io.wowgallery.wowgallery") return false
        val signatures = if (Build.VERSION.SDK_INT >= 28) {
            info.signingInfo?.apkContentsSigners
        } else {
            @Suppress("DEPRECATION")
            info.signatures
        }
        val signer = signatures?.singleOrNull() ?: return false
        return hex(MessageDigest.getInstance("SHA-256").digest(signer.toByteArray())) ==
            "fcdb45c985b4091e6061c0b45aa02e616cd593ad378927d31507fc032313ed92"
    }

    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it) }

    private fun verifyAndExport(call: MethodCall, currentCode: Long): Boolean {
        if (Build.VERSION.SDK_INT < 29 || !staged.isFile) return false
        val code = call.argument<Int>("code") ?: return false
        val expectedCode = abi.upgradeCode(code, currentCode) ?: return false
        val version = call.argument<String>("version") ?: return false
        val size = call.argument<Int>("size") ?: return false
        val hash = call.argument<String>("sha256") ?: return false
        if (size !in 1..268435456 || staged.length() != size.toLong() ||
            !version.matches(Regex("""\d+\.\d+\.\d+(-beta\.\d+)?"""))) return false
        val apk = activity.packageManager.getPackageArchiveInfo(staged.path, flags) ?: return false
        if (!authentic(apk) || apk.versionName != version ||
            PackageInfoCompat.getLongVersionCode(apk) != expectedCode) return false
        val digest = MessageDigest.getInstance("SHA-256")
        staged.inputStream().buffered().use { input ->
            val buffer = ByteArray(65536)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        if (hex(digest.digest()) != hash) return false
        if (call.method == "verifyApk") return true
        val resolver = activity.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, "WowGallery-$version-$code-${abi.label}-release.apk")
            put(MediaStore.MediaColumns.MIME_TYPE, "application/vnd.android.package-archive")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = checkNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values))
        try {
            checkNotNull(resolver.openOutputStream(uri)).use { out ->
                staged.inputStream().use { input -> check(input.copyTo(out) == size.toLong()) }
            }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            check(resolver.update(uri, values, null, null) == 1)
            return true
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }
}
