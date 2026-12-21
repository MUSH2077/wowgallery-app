# libsmb2 distribution sources

`dart_smb2 0.1.3` downloads native binaries from `ales-drnz/dart_smb2` release `libsmb2-r8`. The README calls the family 6.1.0, but build scripts pin `6.1.0+git20260814`, commit `595d128b4d11a88a335eee961689a157e4f76cd3`, with shared patches. Do not rebuild from the unpatched 6.1 tag.

Included are the upstream source archive and build scripts/patches snapshot `f0688e739ec56842981e455cf8eba4a34e7682e7`, present at the r8 release date (2026-09-19). `sources.json` records URLs and SHA-256 digests. The upstream archive digest matches the build script pin.

To rebuild on Linux/macOS with the Android NDK, unpack the archives. Run `scripts/build_libsmb2_android.sh` in the build-script tree. Its helpers download and verify the upstream tarball and apply the shared patches. The default toolchain is NDK 28.2.13676358 with API 24. Preserve dynamic linkage and the ability to replace the library.

For offline builds use the supplied upstream tarball. Check both input hashes in `sources.json`, extract a fresh tree, copy `scripts/shared/config/config.h` into its `include/` folder and run each `patches/libsmb2/shared/patch_*.py` once in filename order with the upstream tree as its argument. Use Python in UTF-8 mode. Follow the Android build script's source list, include paths, flags and targets. It also compiles the supplied `src/smb2_wrapper.c`.

### Use a replacement in the Flutter app

1. Make a local copy of the locked `dart_smb2 0.1.3` package outside your Pub cache. Keep its license. For each of `arm64-v8a`, `armeabi-v7a` and `x86_64`, copy the corresponding build output into the copy as `android/src/main/jniLibs/<abi>/libsmb2.so`.
2. In **that copy** update the corresponding `sha256` field in the `abis` map of `android/build.gradle.kts` for each file. Use the SHA-256 of the unstripped input you just copied. The default pre-build task fetches the upstream binary if the local digest does not match. Copying the files alone can silently undo the replacement. Preserve verification and stop if the build downloads an upstream binary.
3. Add `dart_smb2` to the existing `dependency_overrides` in `client/pubspec_overrides.yaml` with `path` pointing to the local package. Resolve packages and rebuild the whole application as in [REBUILD.md](../../REBUILD.md).
4. Check each packaged `lib/<abi>/libsmb2.so` in the APK against the corresponding Gradle stripped library. If the bytes differ from the input, check the ELF build ID and exported symbols before testing on an isolated installation. Do not use real credentials to test a replacement.

These sources, patches, instructions, LGPL-2.1 and notices must accompany redistributed APK artifacts. Runtime license text is in `client/assets/licenses`. A source URL alone does not provide the source distribution.

## Notices in the app

The minimal share-enumeration implementation includes code from
`libdcerpc/dcerpc.c` and `libdcerpc/dcerpc-srvsvc.c` through the two
`lib/libsmb2-dcerpc*.c` files even when the full DCE/RPC stack is disabled.
Keep the [component breakdown](../../client/assets/licenses/libsmb2-COPYING.txt),
[LGPL text](../../client/assets/licenses/libsmb2-LGPL-2.1.txt),
[DCE/RPC BSD notices](../../client/assets/licenses/libsmb2-DCE-RPC-BSD-2-Clause.txt)
and [Dart wrapper notice](../../client/assets/licenses/dart_smb2-BSD-3-Clause.txt)
together. The BSD file groups identical headers from the pinned source tree.

On a native dependency change, review the source headers again, update the
notices and their hashes in `scripts/verify_apk_isolation.dart`, run the
Flutter license registry test and check the finished APK. Keep the source
archives and build instructions with the corresponding release materials.
