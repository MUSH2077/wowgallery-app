package io.wowgallery.wowgallery.wallpaper

import io.wowgallery.wowgallery.steam.VideoLibrary
import io.wowgallery.wowgallery.wallpaper.scene.Lz4Block
import io.wowgallery.wowgallery.wallpaper.scene.PkgArchive
import io.wowgallery.wowgallery.wallpaper.scene.PkgSource
import io.wowgallery.wowgallery.wallpaper.scene.ShaderGlesFixer
import io.wowgallery.wowgallery.wallpaper.web.WebNetworkPolicy
import io.wowgallery.wowgallery.wallpaper.web.WebWallpaperConfig
import io.wowgallery.wowgallery.wallpaper.web.webWallpaperGeometry
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.net.InetAddress
import java.nio.file.Files

class WallpaperEffectsAndFormatTest {

    @Test
    fun clipSpecRoundTripsAndClamps() {
        val raw = JSONObject()
            .put("id", "c1")
            .put("asset", "a1")
            .put("video", true)
            .put("sourceDurationMs", 10_000L)
            .put("startMs", 500L)
            .put("endMs", 4_000L)
            .put("scale", 9.0)
            .put("offsetX", -5.0)
            .put("rotationDeg", 90.0)
            .put("muted", false)
            .put("flipHorizontal", true)
            .put("blur", 99.0)
            .put("exposure", 2.0)
            .put("contrast", 0.1)
            .put("saturation", 3.0)
            .put("warmth", -2.0)
            .put("tint", 0.4)
            .put("hue", 120.0)
            .put("vignette", 0.99)
            .put("invertColors", true)
        val parsed = WallpaperClipSpec.fromJson(raw)
        assertEquals(6.0f, parsed.scale, 0.001f)
        assertEquals(-2.0f, parsed.offsetX, 0.001f)
        assertEquals(90.0f, parsed.rotationDeg, 0.001f)
        assertFalse(parsed.muted)
        assertTrue(parsed.flipHorizontal)
        assertEquals(24.0f, parsed.blur, 0.001f)
        assertEquals(1.0f, parsed.exposure, 0.001f)
        assertEquals(0.6f, parsed.contrast, 0.001f)
        assertEquals(2.0f, parsed.saturation, 0.001f)
        assertEquals(-1.0f, parsed.warmth, 0.001f)
        assertEquals(0.4f, parsed.tint, 0.001f)
        assertEquals(45.0f, parsed.hue, 0.001f)
        assertEquals(0.8f, parsed.vignette, 0.001f)
        assertTrue(parsed.invertColors)

        val roundTrip = WallpaperClipSpec.fromJson(parsed.toJson())
        assertEquals(parsed, roundTrip)
    }

    @Test
    fun pkgArchiveRoundTripsAndRejectsPathTraversal() {
        val dir = Files.createTempDirectory("wowpaper-pkg-test").toFile()
        try {
            val f1 = File(dir, "project.json").apply { writeText("""{"type":"scene"}""") }
            val f2 = File(dir, "sub/hello.txt").apply {
                parentFile?.mkdirs()
                writeText("world")
            }
            val pkg = File(dir, "scene.pkg")
            PkgArchive.write(
                pkg,
                "PKGV0018",
                listOf(PkgSource("project.json", f1), PkgSource("sub/hello.txt", f2)),
            )
            val archive = PkgArchive.open(pkg)
            assertEquals("PKGV0018", archive.magic)
            val outDir = File(dir, "out").apply { mkdirs() }
            val extracted = archive.entries.associate { it.name to File(outDir, it.name).also { f -> archive.extract(it, f) } }
            assertEquals("world", extracted.getValue("sub/hello.txt").readText())
            try {
                PkgArchive.validatePath("../escape.txt")
                fail("Expected traversal path rejection")
            } catch (_: IllegalArgumentException) {
                // expected
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun lz4BlockDecodesLiteralStream() {
        // Token 0x50 => 5 literal bytes, no match
        val compressed = byteArrayOf(0x50, 'h'.code.toByte(), 'e'.code.toByte(), 'l'.code.toByte(), 'l'.code.toByte(), 'o'.code.toByte())
        val decoded = Lz4Block.decompress(compressed, 5)
        assertArrayEquals("hello".toByteArray(), decoded)
    }

    @Test
    fun shaderGlesFixerRunsCleanly() {
        val fixed = ShaderGlesFixer.fix("void main() { gl_FragColor = vec4(1.0); }")
        assertTrue(fixed.isNotBlank())
    }

    @Test
    fun webNetworkPolicyEnforcesSsrfAndModeGuards() {
        val offline = WebNetworkPolicy("off")
        assertNull(offline.allowedUrl("https://lrclib.net/api/get"))

        val trusted = WebNetworkPolicy("trusted")
        assertNotNull(trusted.allowedUrl("https://lrclib.net/api/get"))
        assertNull(trusted.allowedUrl("https://evil.example.com/x"))
        assertNull(trusted.allowedUrl("http://lrclib.net/api/get"))

        val all = WebNetworkPolicy("all")
        assertNotNull(all.allowedUrl("https://example.org/data"))
        assertNull(all.allowedUrl("https://127.0.0.1/admin"))
        assertNull(all.allowedUrl("https://192.168.1.1/router"))
        assertNull(all.allowedUrl("https://10.0.0.5/internal"))
        assertNull(all.allowedUrl("https://169.254.169.254/latest/meta-data"))
        assertNull(all.allowedUrl("https://localhost/test"))

        assertFalse(WebNetworkPolicy.isPublicAddress(InetAddress.getByName("127.0.0.1")))
        assertFalse(WebNetworkPolicy.isPublicAddress(InetAddress.getByName("10.0.0.1")))
        assertTrue(WebNetworkPolicy.isFakeIpAddress(InetAddress.getByName("198.18.0.42")))
        assertTrue(WebNetworkPolicy.isPublicAddress(InetAddress.getByName("1.1.1.1")))
    }

    @Test
    fun webWallpaperGeometryComputesValidSizes() {
        val cfg = WebWallpaperConfig(id = "123456", fps = 30, scale = 0.75, rotation = 90)
        val geo = webWallpaperGeometry(1080, 2400, cfg, preview = false)
        assertTrue(geo.layout.virtualWidth > 0)
        assertTrue(geo.layout.virtualHeight > 0)
        assertTrue(geo.layout.contentWidth > 0)
        assertTrue(geo.layout.contentHeight > 0)
    }

    @Test
    fun workshopVideoValidationHelpers() {
        assertTrue(VideoLibrary.validId("123456789"))
        assertFalse(VideoLibrary.validId("../bad"))
        assertFalse(VideoLibrary.validId("0"))
        assertEquals(
            "video.mp4",
            VideoLibrary.videoName("""{"type":"video","file":"video.mp4"}"""),
        )
        try {
            VideoLibrary.videoName("""{"type":"web","file":"index.html"}""")
            fail("Expected rejection for non-video project")
        } catch (_: Exception) {
            // expected
        }
    }
}
