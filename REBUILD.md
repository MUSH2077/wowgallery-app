# Build, check and replace native components

Use Python 3.11+, PowerShell 7, Git, JDK 17, a configured Android SDK (including command line tools), Flutter 3.47.7 from `.flutter-version` and its Dart SDK. Use a separate disposable copy of that Flutter checkout as PATCHED. Retain the pristine SDK as ORIGINAL. The recorded [patch](scripts/flutter_patches/192724.json) changes framework semantics geometry. The [CI action](.github/actions/prepare-flutter-semantics/action.yml) shows the full Linux setup. Start from the repository root.

The Android build uses the checked-in Gradle 9.3.1 wrapper, Android Gradle
Plugin 9.1.0, Build Tools 36.0.0 and built-in Kotlin. Two separate
[Flutter migration](https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-app-developers)
diagnostics can appear with the pinned SDK.

- Flutter 3.47.7 uses `AbstractAppExtension.applicationVariants`. Keep
  `android.newDsl=false` until the Flutter plugin supports the new DSL.
  To recheck after upgrading Flutter, run `./gradlew :app:help -Pandroid.newDsl=true`
  from `client/android` in an isolated checkout. The pinned SDK fails during
  configuration. Recheck Debug and Release before removing the opt-out.
- Flutter scans plugin build scripts as text. It matches the conditional
  `kotlin-android` fallback in [photo_manager 3.12.0](https://pub.dev/packages/photo_manager/changelog).
  On this build both `:app` and `:photo_manager` compile with built-in Kotlin.
  When updating either dependency, check `pluginManager.hasPlugin` for both
  `org.jetbrains.kotlin.android` and `kotlin-android` after project evaluation
  and verify both modules produce classes under `intermediates/built_in_kotlinc`.
  A newly applied legacy plugin needs investigation.

For a fresh test compiler diagnostic, run
`./gradlew :app:compileDebugUnitTestKotlin --rerun --no-build-cache` in
`client/android`. Use the normal warning mode to count individual Kotlin
locations. Gradle's `--warning-mode=all` can group repeated diagnostics.

```sh
(cd client && flutter pub get --enforce-lockfile)
dart --packages=client/.dart_tool/package_config.json scripts/apply_flutter_semantics_patch.dart --shared-flutter-root "$ORIGINAL" --flutter-root "$PATCHED"
export FLUTTER_ROOT="$PATCHED"
export PATH="$PATCHED/bin:$PATH"
(cd client && flutter pub get --enforce-lockfile)
dart --packages=client/.dart_tool/package_config.json scripts/build_source_plugins.dart
dart --packages=client/.dart_tool/package_config.json scripts/embed_source_plugins.dart
(cd client && flutter analyze && flutter test && flutter build apk --release --split-per-abi --target-platform android-arm64,android-arm)
dart --packages=client/.dart_tool/package_config.json scripts/verify_apk_isolation.dart --mode release --apk client/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk --output isolation-arm64.json
dart --packages=client/.dart_tool/package_config.json scripts/verify_apk_isolation.dart --mode release --apk client/build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk --output isolation-arm32.json
```

Run the release build with dependency resolution enabled so Flutter regenerates the release plugin registrant. No site repository or signing credential is needed to build. Set `WOWGALLERY_CATALOG` to the absolute path of a separately checked out signed distribution for the optional loopback test. Never use production accounts for testing.

## Replacement and relinking

1. Use the matching source kit. Verify the hashes under `third_party/ffmpeg` with `sha256sum -c SHA256SUMS` and match the two SMB archives to [sources.json](third_party/libsmb2/sources.json).
2. Follow [libsmb2 replacement](third_party/libsmb2/README.md) to rebuild its shared objects. Copy the pinned dart_smb2 package into a local directory, replace the corresponding ABI libraries, update the three per-ABI Gradle SHA-256 pins in that copy to prevent a redownload, and use a path override in `client/pubspec_overrides.yaml`.
3. Follow [FFmpegKit min inputs and build](docs/third_party/ffmpeg_kit_min.md). The source kit contains the pinned native producer, FFmpeg, toolchain inputs, SAF diff and Flutter package archives. Apply the SAF changes once. Publish the replacement AAR to an isolated local Maven repository, put that repository first in `client/android/build.gradle.kts`, and point both app and wrapper at the replacement. Extract the Flutter wrapper and platform interface archives into separate directories and override their Pub dependencies with the local paths. Keep the matching min ABIs and LGPL notices.
4. Run `flutter clean`, resolve the modified dependencies without enforcing the previous lock, and rebuild the entire app including Dart AOT. Inspect the packaged shared libraries and exercise local mux and SMB on an isolated test install. Sign a personal rebuild with your own Android certificate using Android build tools. An existing differently signed installation cannot be upgraded directly. Do not uninstall an application containing user data to test a rebuild.

## Maintainer releases

Keep release keys outside the repository. The host, base packages and site packages have independent keys. Review the proposed changes to source, domains and permissions before signing. The base catalog uses `scripts/distribution/sign_catalog.ps1 -Role base -Source plugins -Output plugins/bundled -Dart <dart> -Review <private-review>`. Preview first and follow the [delivery policy](scripts/distribution/POLICY.md) before supplying -ConfirmRequest. Retain one compatible signed rollback index, embed again, and rerun verification before tagging. A protected `vX.Y.Z` or `vX.Y.Z-beta.N` tag builds an unsigned CI artifact. Verify the checkout, tag, previous version code, artifact provenance and SHA-256 independently. Use `scripts/distribution/sign_apk.ps1` from a Windows account with the protected release key. Verify the final APK, source kit and release notes with `create_draft.ps1`. Follow [channel and signing checks](docs/release_channels.md). Only `-UploadDraft` can create a draft. `-AuditPublished` is read-only. Inspect all attachments and notices before promoting a draft. Test recovery on a separate device before enabling public delivery.

## Source kit and inventory

Place the archives listed in [FFmpeg inputs](scripts/distribution/ffmpeg.sha256) in a dedicated directory, retaining the relative paths. The min subdirectory comes from the pinned SAF patch and license tree. Capture the Android dependency graph from the same release build. From the clean signed revision, run the following with PowerShell 7, providing external file paths.

```powershell
Push-Location client/android
./gradlew.bat --offline -q :app:dependencies --configuration releaseRuntimeClasspath > $classpath
Pop-Location
./scripts/distribution/source_kit.ps1 -NativeInputs $inputs -Classpath $classpath -Apk @($apkArm64, $apkArm32) -Stage $newDirectory -Output $kit
./scripts/distribution/create_draft.ps1 -Repository $repo -Apk @($apkArm64, $apkArm32) -BuildTools $tools -SourceKit $kit -Notes $releaseNotes
```

The kit contains the exact Git tree, dependency inventory, revision record and source materials. The inventory includes the full Pub lock (including development tools) and parsed Maven release coordinates. Verify the signed APK and archive hashes and compare BUILD.json with the reviewed revision. Complete a separate native relink test before distribution.

## Base packages and compatibility

Run these commands from the repository root after resolving dependencies.

```sh
dart --packages=client/.dart_tool/package_config.json scripts/build_source_plugins.dart --check
dart --packages=client/.dart_tool/package_config.json scripts/plugin_release_lock.dart --bundled
```

The reviewed `plugins/bundled/release.lock.json` covers both signed base indexes. Before updating the lock, use `--bundled --proposal` in a staging checkout and compare both generations. Production embeds exactly the three approved base IDs with the pinned publisher. Site packages stay outside the application.

The default test suite includes random signed packages and opt-in cancellation without a site checkout. Set `WOWGALLERY_CATALOG` to the absolute directory of the local signed site distribution for a full loopback install, revocation, signature and opt-in test. Set `WOWGALLERY_PREVIOUS_CATALOG` as well to test signed upgrades, disabled states, rollback, restoration and index replay. Test servers and intercepted requests do not contact the live repository.

For the coordinated local checks, native unit tests and guarded device suites, see [development and acceptance](docs/development.md).
