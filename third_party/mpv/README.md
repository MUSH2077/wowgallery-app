# Trimmed libmpv fallback integration (T-14)

WowGallery keeps Android `Media3 / ExoPlayer` and iOS `AVPlayer` as the default
low-power hardware playback engine. For MKV / FLV / styled ASS subtitles or
runtime decode failures, the app integrates `media_kit` + `media_kit_video` +
`media_kit_libs_android_video` (`1.3.8`, `v1.1.11` prebuilt `libmpv.so`,
`~5.35 MiB` compressed for `arm64-v8a` alongside `~120 KiB`
`libmediakitandroidhelper.so` — zero `libav*.so` or `libc++_shared.so` conflict
with `ffmpeg_kit_flutter_new_min`).

Key implementation files:
- `client/lib/features/playback/engine/dual_video_engine_router.dart`:
  `DualVideoEngineRouter` and `DualEnginePlaybackSession` for automatic
  routing and position-preserving fallback.
- `client/lib/features/playback/engine/mpv_video_engine.dart`:
  `MpvVideoEngine` (lazy `MediaKit.ensureInitialized()`), `MpvRuntimeProbe`,
  and `createDualVideoEngine`.
- `client/assets/licenses/media_kit-and-libmpv-NOTICES.txt`:
  MIT (`media_kit`) and LGPL-2.1-or-later (`libmpv`) attribution notices.

If rebuilding `libmpv.so` manually with custom FFmpeg/mpv trim flags:
- Disable all encoders, muxers, devices, and unneeded avfilters
  (`--disable-encoders --disable-muxers --disable-devices --disable-filters`).
- Keep common video/audio decoders (h264, hevc, vp9, av1, aac, flac, opus, mp3)
  and common demuxers (matroska, flv, mov, mpegts, ogg, flac) plus `libass`.
- Compile with `-Os -ffunction-sections -fdata-sections` and link with
  `-Wl,--gc-sections -Wl,-z,max-page-size=16384`.
- Target compressed `libmpv.so` size per ABI: `<= 6.0 MiB`.
- Verify with `python3 -I scripts/apk_size_budget.py --profile split_arm64_with_mpv --check`.
