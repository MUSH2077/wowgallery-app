package io.wowgallery.wowgallery

import android.media.MediaCodecInfo.CodecProfileLevel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HdrFormatPolicyTest {
    @Test
    fun unknownTransferAllowsKnownAvcProfileToReachTheBaseDecoderCheck() {
        assertEquals(true, HdrFormatPolicy.support("video/avc", CodecProfileLevel.AVCProfileHigh,
            null, 36, mapOf(CodecProfileLevel.AVCProfileHigh to CodecProfileLevel.AVCLevel41), CodecProfileLevel.AVCLevel41))
    }

    @Test
    fun unknownTransferDoesNotQualifyAnUnknownProfile() {
        assertNull(HdrFormatPolicy.support("video/avc", null, null, 36, emptyMap()))
    }

    @Test
    fun invalidTransferRemainsUnknown() {
        for (hdr in listOf("", "unknown", "pq", "SDR")) {
            assertNull(HdrFormatPolicy.support("video/avc", CodecProfileLevel.AVCProfileHigh,
                hdr, 36, emptyMap()))
        }
    }

    @Test
    fun eightBitProfilesCannotQualifyAsHdr() {
        for ((mime, profile) in listOf(
            "video/avc" to CodecProfileLevel.AVCProfileHigh,
            "video/hevc" to CodecProfileLevel.HEVCProfileMain,
            "video/x-vnd.on2.vp9" to CodecProfileLevel.VP9Profile0,
            "video/av01" to CodecProfileLevel.AV1ProfileMain8,
        )) {
            for (hdr in listOf("hdr10", "hlg")) {
                assertEquals(false, HdrFormatPolicy.support(mime, profile, hdr, 36, emptyMap()))
            }
        }
    }

    @Test
    fun plainHevcDoesNotProveDolbyVision() {
        assertNull(HdrFormatPolicy.support("video/hevc", CodecProfileLevel.HEVCProfileMain10,
            "dolbyVision", 36, mapOf(CodecProfileLevel.HEVCProfileMain10 to 1)))
        assertEquals(true, HdrFormatPolicy.support("video/dolby-vision", CodecProfileLevel.DolbyVisionProfileDvheSt,
            "dolbyVision", 36, mapOf(CodecProfileLevel.DolbyVisionProfileDvheSt to 1)))
    }

    @Test
    fun hlgHevcBeforeApi33RemainsUnknown() {
        assertNull(HdrFormatPolicy.support("video/hevc", CodecProfileLevel.HEVCProfileMain10, "hlg", 32, emptyMap()))
        assertEquals(true, HdrFormatPolicy.support("video/hevc", CodecProfileLevel.HEVCProfileMain10, "hlg", 33, emptyMap()))
    }

    @Test
    fun vp9NeedsAnAdvertisedHdrProfile() {
        assertNull(HdrFormatPolicy.support("video/x-vnd.on2.vp9", CodecProfileLevel.VP9Profile2, "hdr10", 36, null))
        assertEquals(false, HdrFormatPolicy.support("video/x-vnd.on2.vp9", CodecProfileLevel.VP9Profile2,
            "hdr10", 36, mapOf(CodecProfileLevel.VP9Profile2 to CodecProfileLevel.VP9Level51), CodecProfileLevel.VP9Level51))
        assertEquals(true, HdrFormatPolicy.support("video/x-vnd.on2.vp9", CodecProfileLevel.VP9Profile2,
            "hdr10", 36, mapOf(CodecProfileLevel.VP9Profile2HDR to CodecProfileLevel.VP9Level51), CodecProfileLevel.VP9Level51))
    }

    @Test
    fun vp9HdrMustSupportTheRequestedLevelNotOnlyTheGenericProfile() {
        assertEquals(false, HdrFormatPolicy.support("video/x-vnd.on2.vp9", CodecProfileLevel.VP9Profile2,
            "hdr10", 36, mapOf(CodecProfileLevel.VP9Profile2 to CodecProfileLevel.VP9Level51,
                CodecProfileLevel.VP9Profile2HDR to CodecProfileLevel.VP9Level31), CodecProfileLevel.VP9Level51))
    }
}
