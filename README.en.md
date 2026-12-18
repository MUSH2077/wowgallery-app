# WowGallery

[中文](README.md)

A Flutter gallery for Android. Start with local photos and system folders, or connect your own WebDAV and SMB servers. Only `device`, `webdav` and `smb` ship with the host.

In plugin management, you can enable the separately maintained WowGallery team catalog. It is off by default. Enabling it contacts GitHub for a signed index. Version comparisons stay on the device. Install each plugin manually and review the publisher, permissions and domains. You can disable automatic checks, unsubscribe without removing installations, or revoke trust to disable a publisher's plugins. Verify custom publishers independently.

This is a local candidate. Online delivery has not been verified. The new release signer cannot directly replace the old development-signed application. Preserve the existing installation and data.

See [building and relinking](REBUILD.md) for Flutter 3.47.7 and the Android toolchain. Run `flutter test` and `flutter build apk --release` from `client`. Local release builds are unsigned. Read the [privacy information](PRIVACY.md), [contribution guide](CONTRIBUTING.md) and [security policy](SECURITY.md).

Original work is [Apache-2.0](LICENSE). See [NOTICE](NOTICE), [runtime licenses](client/assets/licenses/) and [modified Photo View](packages/photo_view/README.wowgallery.md).

See [declarative plugins and compatibility](PLUGIN_CONTRACT.md) before adding or upgrading a plugin.
