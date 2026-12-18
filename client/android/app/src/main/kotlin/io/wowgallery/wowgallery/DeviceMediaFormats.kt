package io.wowgallery.wowgallery

import android.app.Activity
import android.content.Context
import android.os.Build
import android.view.Display
import androidx.media3.common.C
import androidx.media3.common.ColorInfo
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.CodecSpecificDataUtil
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil

/** No resource addresses or account information enter this capability query. */
@UnstableApi
object DeviceMediaFormats {
    fun displayState(activity: Activity): Map<String, Any?> {
        val display = if (Build.VERSION.SDK_INT >= 30) activity.display else {
            @Suppress("DEPRECATION")
            activity.windowManager.defaultDisplay
        }
        if (display == null) return mapOf("available" to false)
        return mapOf(
            "available" to true,
            "sdk" to Build.VERSION.SDK_INT,
            "hdrTypes" to if (Build.VERSION.SDK_INT >= 24) display.hdrCapabilities.supportedHdrTypes.toList() else emptyList<Int>(),
            "windowColorMode" to if (Build.VERSION.SDK_INT >= 26) activity.window.colorMode else null,
            "hdrSdrRatio" to if (Build.VERSION.SDK_INT >= 34 && display.isHdrSdrRatioAvailable) display.hdrSdrRatio.toDouble() else null,
        )
    }

    fun query(context: Context, input: Map<*, *>?): Map<String, Boolean?> {
        val unidentified = mapOf<String, Boolean?>("decoder" to null, "display" to null)
        val codecs = input?.get("codecs") as? String ?: return unidentified
        if (!Regex("[A-Za-z0-9][A-Za-z0-9_.-]{0,63}").matches(codecs)) return unidentified
        val mime = MimeTypes.getMediaMimeType(codecs) ?: return unidentified
        val video = mime.startsWith("video/")
        if (!video && !mime.startsWith("audio/")) return unidentified
        val unknown = unidentified + ("video" to video)
        val declaredHdr = input["hdrType"]
        val hdr = declaredHdr as? String
        if (declaredHdr != null && hdr == null) return unknown
        if (hdr != null && hdr !in setOf("sdr", "hdr10", "hlg", "dolbyVision")) return unknown
        fun number(key: String): Int? = (input[key] as? Number)?.toLong()
            ?.takeIf { it in 1..Int.MAX_VALUE.toLong() }?.toInt()
        val builder = Format.Builder().setSampleMimeType(mime).setCodecs(codecs)
        if (video) {
            builder.setWidth(number("width") ?: return unknown)
                .setHeight(number("height") ?: return unknown)
            (input["frameRate"] as? String)?.let { text ->
                val parts = text.split('/')
                val rate = parts.firstOrNull()?.toDoubleOrNull()?.div(
                    if (parts.size == 2) parts[1].toDoubleOrNull() ?: return unknown else 1.0
                ) ?: return unknown
                if (!rate.isFinite() || rate <= 0 || parts.size > 2) return unknown
                builder.setFrameRate(rate.toFloat())
            }
            if (hdr != null && hdr != "sdr") {
                builder.setColorInfo(ColorInfo.Builder().setColorSpace(C.COLOR_SPACE_BT2020)
                    .setColorRange(C.COLOR_RANGE_LIMITED)
                    .setColorTransfer(if (hdr == "hlg") C.COLOR_TRANSFER_HLG else C.COLOR_TRANSFER_ST2084).build())
            }
        } else {
            number("sampleRate")?.let(builder::setSampleRate)
            number("channels")?.let(builder::setChannelCount)
        }
        val format = builder.build()
        // Media3 assumes profile support when it cannot parse a video codec.
        // Keep that case unknown instead of presenting it as qualified.
        val profileLevel = if (video) CodecSpecificDataUtil.getCodecProfileAndLevel(format) else null
        if (video && profileLevel == null) return unknown
        val decoder = try {
            val decoders = MediaCodecUtil.getDecoderInfos(mime, false, false)
            var incomplete = false
            val supported = decoders.any {
                val levels = it.capabilities?.profileLevels?.groupBy { level -> level.profile }
                    ?.mapValues { (_, entries) -> entries.maxOf { entry -> entry.level } }
                val qualifies = if (!video) true else HdrFormatPolicy.support(mime, profileLevel?.first, hdr,
                    Build.VERSION.SDK_INT, levels, profileLevel?.second)
                if (qualifies == null) incomplete = true
                qualifies == true && it.mimeType == mime && it.capabilities != null && it.isFormatSupported(context, format)
            }
            if (supported) true else if (incomplete) null else false
        } catch (_: MediaCodecUtil.DecoderQueryException) { null }
          catch (_: IllegalArgumentException) { null }
        val display = if (hdr == null) null else if (!video || hdr == "sdr") true else if (Build.VERSION.SDK_INT < 24) false else {
            val activity = context as? Activity
            val activeDisplay = if (activity == null) null else if (Build.VERSION.SDK_INT >= 30) activity.display else {
                @Suppress("DEPRECATION")
                activity.windowManager.defaultDisplay
            }
            val type = when (hdr) {
                "hdr10" -> Display.HdrCapabilities.HDR_TYPE_HDR10
                "hlg" -> Display.HdrCapabilities.HDR_TYPE_HLG
                else -> Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION
            }
            activeDisplay?.hdrCapabilities?.supportedHdrTypes?.contains(type)
        }
        return mapOf("decoder" to decoder, "display" to display, "video" to video)
    }
}
