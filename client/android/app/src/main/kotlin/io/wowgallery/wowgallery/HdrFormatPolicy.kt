package io.wowgallery.wowgallery

import android.media.MediaCodecInfo.CodecProfileLevel

/** Constrain the parsed profile for a declared transfer before the base decoder
 * check. True only permits that check; it does not qualify HDR display/output.
 * Null denotes insufficient format/capability information. */
object HdrFormatPolicy {
    fun support(mime: String, profile: Int?, hdr: String?, sdk: Int, nativeProfiles: Map<Int, Int>?, level: Int? = null): Boolean? {
        if (hdr == "sdr") return true
        if (profile == null) return null
        if (hdr == null) return true
        if (hdr == "dolbyVision") return if (mime == "video/dolby-vision") true else null
        if (hdr != "hdr10" && hdr != "hlg") return null
        return when (mime) {
            "video/hevc" -> when (profile) {
                CodecProfileLevel.HEVCProfileMain -> false
                CodecProfileLevel.HEVCProfileMain10,
                CodecProfileLevel.HEVCProfileMain10HDR10,
                CodecProfileLevel.HEVCProfileMain10HDR10Plus -> if (hdr == "hlg" && sdk < 33) null else true
                else -> null
            }
            "video/av01" -> when (profile) {
                CodecProfileLevel.AV1ProfileMain8 -> false
                CodecProfileLevel.AV1ProfileMain10,
                CodecProfileLevel.AV1ProfileMain10HDR10,
                CodecProfileLevel.AV1ProfileMain10HDR10Plus -> true
                else -> null
            }
            "video/x-vnd.on2.vp9" -> when (profile) {
                CodecProfileLevel.VP9Profile0, CodecProfileLevel.VP9Profile1 -> false
                CodecProfileLevel.VP9Profile2 -> hdrLevelSupported(nativeProfiles, level,
                    setOf(CodecProfileLevel.VP9Profile2HDR, CodecProfileLevel.VP9Profile2HDR10Plus))
                CodecProfileLevel.VP9Profile3 -> hdrLevelSupported(nativeProfiles, level,
                    setOf(CodecProfileLevel.VP9Profile3HDR, CodecProfileLevel.VP9Profile3HDR10Plus))
                else -> null
            }
            "video/avc" -> when (profile) {
                CodecProfileLevel.AVCProfileBaseline, CodecProfileLevel.AVCProfileMain,
                CodecProfileLevel.AVCProfileExtended, CodecProfileLevel.AVCProfileHigh -> false
                else -> null
            }
            else -> null
        }
    }

    private fun hdrLevelSupported(profiles: Map<Int, Int>?, requested: Int?, hdrProfiles: Set<Int>): Boolean? {
        if (profiles == null || requested == null) return null
        return hdrProfiles.any { (profiles[it] ?: -1) >= requested }
    }
}
