# Android lossless mux source and license materials

The evaluated Flutter package is **ffmpeg_kit_flutter_new_min 3.6.7** (not the
repository's default full-GPL variant). Its Android native dependency is
**com.antonkarpenko:ffmpeg-kit-min:2.2.3**. Application use is limited to local
host-owned track inputs and stream copy. FFmpeg commands are not plugin APIs.

## Fixed inputs

| Material | Fixed source / SHA-256 |
| --- | --- |
| Pub 3.6.7 archive | `826bb431f00714f0c7b002ac5d52dd9adbc770d5b99e534b6e338f808751c63f` |
| Native 2.2.3 AAR | `08b92d0fa0a5765d61b5514b2ed3695169d603fc7ab44e5e439aacb2eb59a39f` |
| Native 2.2.2 AAR | `f5272f7d5adf904897b4e0384981a7781e7c443ed4d6d2dc7692ebcfd7f7d2a0` |
| Native build scripts/wrapper | [sk3llo/ffmpeg-kit@984fa2dba93f93cd768dccb3033e6f175c46d3b5](https://github.com/sk3llo/ffmpeg-kit/tree/984fa2dba93f93cd768dccb3033e6f175c46d3b5) |
| FFmpeg n8.1.2 | [arthenica/FFmpeg@38b88335f99e76ed89ff3c93f877fdefce736c13](https://github.com/arthenica/FFmpeg/tree/38b88335f99e76ed89ff3c93f877fdefce736c13) |
| Android Java/Maven producer | [sk3llo/ffmpeg_kit_flutter_android@5c82cf3bed3914fb6f52b6bce58d77c8719b9dde](https://github.com/sk3llo/ffmpeg_kit_flutter_android/tree/5c82cf3bed3914fb6f52b6bce58d77c8719b9dde) |
| SAF patch and license materials | [android-apple-8.1.2-licenses@b482ff03a94e91fe7886b2db5984798a8c699eaf](https://github.com/sk3llo/ffmpeg-kit/tree/b482ff03a94e91fe7886b2db5984798a8c699eaf/licenses/android-2.2.2/min) |
| cpu_features v0.8.0 / ndk_compat | [936b9ab5515dead115606559502e3864958f7f6e](https://github.com/arthenica/cpu_features/tree/936b9ab5515dead115606559502e3864958f7f6e), Apache-2.0 |
| gnu-config v20210814 | [805517123cbfe33d17c989a18e78c5789fab0437](https://github.com/arthenica/gnu-config/tree/805517123cbfe33d17c989a18e78c5789fab0437) |

The maintainer documented [the native source, patch and toolchain](https://github.com/sk3llo/ffmpeg_kit_flutter/issues/172#issuecomment-5961615358)
and [their applicability to 2.2.3](https://github.com/sk3llo/ffmpeg_kit_flutter/issues/172#issuecomment-5994224420).
Independent local comparison confirmed all **44** native libraries in the two
published AARs are byte-identical. The published SAF diff applies to the four
specified files in the pinned FFmpeg source. Native configuration reports
n8.1.2, NDK 29.0.13113456/API 24, shared/version3, zlib/MediaCodec, without
enable-gpl or enable-nonfree. This is not a claim of a bit-for-bit rebuild.

## Materials to retain with delivery

The in-app license entry retains the upstream 2.2.2 notice verbatim and separately
states the 2.2.3 association. It includes LGPLv3, GPLv3 (incorporated by LGPLv3),
FFmpeg licensing details, FFmpegKit and the statically linked cpu_features
notice. System zlib/liblog/libandroid/libc/libm/libdl are not bundled copies.

Keep complete source archives at the fixed revisions above, the original SAF
diff, the two Pub package archives pinned by the lockfile, hashes, and build
instructions alongside the executable delivery. Do not treat Maven's Java
sources.jar as the entire native corresponding source. Do not pre-apply SAF
changes and then let the build scripts append them a second time.

The documented upstream native build is `SUDO= ./build-all.sh android min`,
using NDK r29/API 24, JDK 17 and the upstream Unix prerequisites. Build the
matching Java producer with the replacement shared libraries to create a local
compatible AAR. Keep the min configuration and existing ABI coverage; validate
16 KB ELF/APK alignment, JNI loading and local stream copy again after changes.

The Flutter Dart wrapper is also LGPL and is compiled into AOT. Replacing native
shared libraries alone does not address that layer. A source-based relink kit
must retain the complete application Dart sources at the delivered commit, the
fixed Flutter/Gradle/Android toolchain and package lock, the wrapper source,
assets and build scripts so a modified wrapper can be compiled into a new
application. Preserve the ability to modify the library and debug/relink those
changes; do not add license terms forbidding that work. The application owner's
local source checkout is retained. The final executable's accompanying
source/relink archive and rebuild verification remain an M4 delivery item.

Normal-app replacement is independent of library rebuilding. Repository QA uses
its isolated package and protected runner; a rebuilt executable is never
automatically installed over or used to clear the normal application.
