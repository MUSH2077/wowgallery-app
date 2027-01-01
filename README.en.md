<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app"><img src="client/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" height="96" alt="WowGallery"></a>
</p>
<h1 align="center">WowGallery</h1>
<p align="center">One Android gallery for local photos, WebDAV, SMB shares, and signed site plugins — built for trust boundaries and fluid 2D motion.</p>

<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/latest"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/MUSH2077/wowgallery-app?style=flat-square&amp;label=Release&amp;color=1464e5"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/releases"><img alt="Release downloads" src="https://img.shields.io/github/downloads/MUSH2077/wowgallery-app/total?style=flat-square&amp;label=Downloads&amp;color=0d7493"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/latest"><img alt="Android 7.0+" src="https://img.shields.io/badge/Android-7.0%2B-365288?style=flat-square"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/actions/workflows/verify.yml"><img alt="Verify" src="https://img.shields.io/github/actions/workflow/status/MUSH2077/wowgallery-app/verify.yml?branch=main&amp;style=flat-square&amp;label=Verify"></a>
  <a href="PLUGIN_CONTRACT.md"><img alt="Plugin SDK 1.25.0" src="https://img.shields.io/badge/Plugin%20SDK-1.25.0-0d9488?style=flat-square"></a>
  <a href="LICENSE"><img alt="Apache 2.0" src="https://img.shields.io/badge/License-Apache--2.0-2673c9?style=flat-square"></a>
</p>

<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/latest"><strong>Download latest stable</strong></a> &nbsp;·&nbsp;
  <a href="CHANGELOG.md"><strong>Changelog</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/MUSH2077/wowgallery-plugins"><strong>Plugin sources</strong></a> &nbsp;·&nbsp;
  <a href="docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md"><strong>Architecture</strong></a> &nbsp;·&nbsp;
  <a href="PRIVACY.md"><strong>Privacy</strong></a>
</p>
<p align="center"><a href="README.md">简体中文</a> · <b>English</b></p>

<p align="center">
  <img src="docs/assets/hero-banner.svg" alt="WowGallery animated hero banner" width="100%">
</p>

## Visual Showcase & Highlights

<p align="center">
  <img src="docs/assets/ui-showcase-animation.svg" alt="WowGallery UI showcase animation" width="100%">
</p>

| Pillar | What You Get |
| --- | --- |
| **Unified Storage & Library** | Browse device photos, picker-granted folders, WebDAV, and SMB shares inside one masonry & timeline library with favorites, history, blocking, and a cross-source creator library |
| **Browsing and manga** | Customize card styles and grouped navigation. Switch chapters, resume reading or view comments from a compatible source on the detail page |
| **Dual-Track Plugin Sandbox** | Runs both `d4rt` isolated workers and the next-gen QuickJS `js-0.1` native sandbox (32 MiB heap ceiling), plus optional Layer 2 declarative 2D `SurfaceRenderer` screens |
| **Per-Instance Capability Policy** | Toggle **Read-Only Mode**, 10 semantic capability domains, and individual operations/sections per instance; enforced at both UI projection and runtime execution layers |
| **Dual-Engine Media & Editor** | Media3 and libmpv video playback (DASH / MKV / ASS danmaku & subtitle fallback plus audio privacy), alongside the Proof/Flow image editor and wallpaper clip studio |
| **Fluid 2D Motion** | Full-width zero-flash `WowSearchHero` search bar, edge-docking `FloatingSourceOrb` switcher, and a two-stage Browsing Experience / Card Canvas editor respecting reduced motion |

## Architecture & Security Pipeline

<p align="center">
  <img src="docs/assets/architecture-flow.svg" alt="WowGallery end-to-end architecture pipeline" width="100%">
</p>

<details>
<summary>Expand the 6-layer plugin-to-host pipeline (Mermaid) and architecture references</summary>

```mermaid
flowchart LR
  A["Signed .wgp / Local Sources"] --> B["Manifest & SDK Check"]
  B --> C["describe() + CapabilityProjector"]
  C --> D["Effective SourceDescription UI"]
  C --> E["OperationExecutor Gate"]
  E --> F["d4rt Isolate / QuickJS js-0.1"]
  F --> G["SourceHostBridge (Allowlist & Secrets)"]
  G --> H["Native Cards / 2D Surface / Media3 & libmpv"]
```

- **Capability & Declarative Spec**: [docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md](docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md)
- **Canonical UI & Hero Reuse Catalog**: [docs/architecture/HOST_UI_COMPONENT_CATALOG.md](docs/architecture/HOST_UI_COMPONENT_CATALOG.md)
- **Plugin Contract**: [PLUGIN_CONTRACT.md](PLUGIN_CONTRACT.md)

</details>

## Start with Your Photos

| Location | First step |
| --- | --- |
| On your phone | Open the device library and grant access to the media you want to see. |
| A specific folder | Select that directory with the Android system picker. |
| Home server or NAS | Switch or add a WebDAV or SMB connection from the Floating Source Orb. |

**[Get the latest stable Android release](https://github.com/MUSH2077/wowgallery-app/releases/latest).** Under **Assets**, choose the `arm64-v8a` APK for most recent devices or `armeabi-v7a` for 32-bit-only ARM devices. Starting with v0.6.0-beta.6, download `checksums.txt` and run `sha256sum --check --ignore-missing checksums.txt` in the download directory. The `-source.tar.gz` archive includes the corresponding source and SBOM.

> [!NOTE]
> Check the supported upgrade paths in the release notes and back up important data. Keep your installation and data if a development build uses a different certificate. [Beta releases](https://github.com/MUSH2077/wowgallery-app/releases) are marked Pre-release and share the app and data with stable. See [upgrade guidance](docs/release_channels.md).

## Site Plugins

The app includes local storage, WebDAV, and SMB. In Settings, open plugin management to opt in to the [signed team catalog](https://github.com/MUSH2077/wowgallery-plugin-repo). Check the publisher fingerprint, domains, and permissions before installation. The [plugin source repository](https://github.com/MUSH2077/wowgallery-plugins) is for development and cannot be used as a subscription URL.

Sources can suggest a card style and browsing layout. Your own settings take precedence. The card editor controls video duration and publication date separately.

Removing a plugin keeps its sources and settings by default. Select the checkbox to remove them as well. To clean up after an earlier uninstall, delete individual entries under **Retained sources and settings**. Favorites, history and downloaded files stay on your device.

<details>
<summary>Subscriptions, updates and restoring a previous publisher</summary>

The team catalog is off by default. A legacy address never enrolls you automatically. Enabling the catalog fetches a signed index from GitHub and compares versions locally. Install each plugin individually. Review the first install, publisher changes and increased permissions. Unsubscribing preserves installations and accounts. Revoking publisher trust disables its plugins.

After a site publisher transfer on a supported build, choose **Restore previous publisher** in the plugin menu. Review the version, permissions and domains. Only the retained local install is eligible. Both publishers must remain trusted, files must be intact and compatible, and access cannot increase. Disabled state and subscriptions are preserved. Another update, removal or revocation ends recovery. Older transfers without a recorded predecessor cannot be reconstructed.

After a local rollback, recovery uses the version you actually had installed. If the old files cannot be verified, the review shows a warning before transfer. Unsubscribing, re-adding a repository or receiving a newer team catalog invalidates pending installations. Select the plugin again to continue.

When editing settings loaded from a plugin, Save becomes available after a change. Reverting the edit or closing the sheet leaves the remote settings unchanged.

</details>

## Development

[Plugin contract](PLUGIN_CONTRACT.md) · [Building and relinking](REBUILD.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md)

### Your first contribution

| Goal | Start here |
| --- | --- |
| Add a site using existing capabilities | Fork only [the site plugin repository](https://github.com/MUSH2077/wowgallery-plugins). Try the offline starter for browsing and detail. No host edit or APK is needed. |
| Change shared UI, Android, device photos, WebDAV or SMB | Fork this repository. For a bug, reproduce it first with synthetic data. |
| Introduce a new protocol capability | Open an issue here describing compatibility and permissions. Coordinate the SDK, templates and pinned peer revisions across both repositories. |

Fork on GitHub and replace `YOUR_ACCOUNT` with your username. Collaborators with write access can use a short branch here.

```sh
git clone https://github.com/YOUR_ACCOUNT/wowgallery-app.git
cd wowgallery-app
git remote add upstream https://github.com/MUSH2077/wowgallery-app.git
git fetch upstream main
git switch --no-track -c fix/first-change upstream/main
python -I scripts/check_sdk_snapshot.py
```

The last command checks the public SDK snapshot with Python 3.11+. For a bilingual README-only change, check both pages' links and run `git diff --check`. For code, follow [REBUILD](REBUILD.md) for a dedicated patched Flutter 3.47.7 checkout and the Android toolchain. Configure the shared workstation queue in [Development](docs/development.md).

```sh
dart scripts/dev_execution.dart prepare
# Edit, run targeted flutter test in client/, then return to the repository root.
git diff --check
# Review the diff, stage the intended files and commit locally.
dart scripts/dev_execution.dart verify
```

`verify` checks for working tree differences. Review generated files and commit intended edits locally before running it. Full verification includes tests and the unsigned release build. No separate package build, release key or private checkout is needed.

Run `git push -u origin HEAD` and open a PR to this repository's `main`. Include reproduction steps, sanitized results and untested scope. First-time contributors may need a maintainer to allow CI. Resolve discussions and pass the up-to-date `verify` check before maintainer merge. Signing and publication are separate decisions.

> [!IMPORTANT]
> Every major/minor release or significant UI/architecture change must review and update `README.md`, `README.en.md`, and `docs/assets/` visuals as needed. See [CONTRIBUTING.md](CONTRIBUTING.md) and [release guidance](docs/release_channels.md).

## License & Attribution

Original work is [Apache-2.0](LICENSE). See [NOTICE](NOTICE), [runtime licenses](client/assets/licenses/) and [modified Photo View](packages/photo_view/README.wowgallery.md).

[Icon reuse terms](client/assets/icon/README.md) permit builds, modifications and redistribution with the project and its forks. Brand and endorsement rights are reserved.

Use a short-lived PR against public main. Source review, platform access, team distribution and user activation are separate decisions. See [development and release scope](CONTRIBUTING.md).

## Star History

[![MUSH2077/wowgallery-app · GitHub Star History](https://api.star-history.com/svg?repos=MUSH2077/wowgallery-app&type=Date)](https://www.star-history.com/#MUSH2077/wowgallery-app&Date)
