<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app"><img src="client/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="108" height="108" alt="WowGallery"></a>
</p>
<h1 align="center">WowGallery</h1>
<p align="center">One gallery for local photos, WebDAV and SMB on Android.</p>
<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.2.0"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/MUSH2077/wowgallery-app?label=Release&amp;color=1464e5"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/releases"><img alt="Release downloads" src="https://img.shields.io/github/downloads/MUSH2077/wowgallery-app/total?label=Downloads&amp;color=0d7493"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.2.0"><img alt="Android 7.0+" src="https://img.shields.io/badge/Android-7.0%2B-365288"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/actions/workflows/verify.yml"><img alt="Verify" src="https://img.shields.io/github/actions/workflow/status/MUSH2077/wowgallery-app/verify.yml?branch=main&amp;label=Verify"></a>
  <a href="LICENSE"><img alt="Apache 2.0" src="https://img.shields.io/badge/License-Apache--2.0-2673c9"></a>
</p>
<p align="center"><a href="https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-release.apk"><strong>Download APK</strong></a> &nbsp;·&nbsp; <a href="https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.2.0"><strong>Release notes</strong></a> &nbsp;·&nbsp; <a href="https://github.com/MUSH2077/wowgallery-plugins"><strong>Plugin sources</strong></a> &nbsp;·&nbsp; <a href="PRIVACY.md"><strong>Privacy</strong></a></p>
<p align="center"><a href="README.md">简体中文</a> · <b>English</b></p>

## Start with your photos

| Location | First step |
| --- | --- |
| On your phone | Open the device library and grant access to the media you want to see. |
| A specific folder | Select that directory with the Android system picker. |
| Home server or NAS | Open the source switcher at the top left and add a WebDAV or SMB connection. |

**[Download Android v0.2.0](https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-release.apk)** · [SHA-256](https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-release.apk.sha256) · [Matching source and SBOM](https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-source.tar.gz) · [Source checksum](https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-source.tar.gz.sha256)

Stable is the default. Beta builds are opt-in prereleases on [Releases](https://github.com/MUSH2077/wowgallery-app/releases) and share the same data. Keep the installation when leaving Beta and wait for a compatible newer stable build. See [upgrade guidance](docs/release_channels.md).

> [!IMPORTANT]
> This release is for fresh installations. A development build with a different signing certificate cannot be updated in place. Keep the old installation and its data. Do not uninstall it or clear storage to try this build.

## Site plugins

The app ships with `device`, `webdav` and `smb`. Browse the [site plugin sources](https://github.com/MUSH2077/wowgallery-plugins) to see how site browsing and reverse image search work. **The team's signed catalog is not open yet.** The source repository cannot be used as a subscription URL. Check the publisher fingerprint, permissions and domains before trusting a custom catalog.

<details>
<summary>Subscriptions, updates and restoring a previous publisher</summary>

Once available, the team catalog will be opt-in under plugin management. A legacy address never enrolls you automatically. Enabling the catalog fetches a signed index from GitHub and compares versions locally. Install each plugin individually. Review the first install, publisher changes and increased permissions. Unsubscribing preserves installations and accounts. Revoking publisher trust disables its plugins.

After a site publisher transfer on a supported build, choose **Restore previous publisher** in the plugin menu. Review the version, permissions and domains. Only the retained local install is eligible. Both publishers must remain trusted, files must be intact and compatible, and access cannot increase. Disabled state and subscriptions are preserved. Another update, removal or revocation ends recovery. Older transfers without a recorded predecessor cannot be reconstructed.

After a local rollback, recovery uses the version you actually had installed. If the old files cannot be verified, the review shows a warning before transfer. Unsubscribing, re-adding a repository or receiving a newer team catalog invalidates pending installations. Select the plugin again to continue.

When editing settings loaded from a plugin, Save becomes available after a change. Reverting the edit or closing the sheet leaves the remote settings unchanged.

</details>

## Development

[Plugin contract](PLUGIN_CONTRACT.md) · [Building and relinking](REBUILD.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

Follow the build guide for Flutter 3.47.7 and the Android toolchain. After generating the required files, run `flutter test` and `flutter build apk --release` in `client`. Local release builds are unsigned.

Original work is [Apache-2.0](LICENSE). See [NOTICE](NOTICE), [runtime licenses](client/assets/licenses/) and [modified Photo View](packages/photo_view/README.wowgallery.md).

[Icon reuse terms](client/assets/icon/README.md) permit builds, modifications and redistribution with the project and its forks. Brand and endorsement rights are reserved.

Use a short-lived PR against public main. Source review, platform access, team distribution and user activation are separate decisions. See [development and release scope](CONTRIBUTING.md).

## Star history

[![MUSH2077/wowgallery-app · GitHub Star History](https://api.star-history.com/svg?repos=MUSH2077/wowgallery-app&type=Date)](https://www.star-history.com/#MUSH2077/wowgallery-app&Date)
