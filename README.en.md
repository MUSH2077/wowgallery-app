# WowGallery

[中文](README.md)

A Flutter gallery for Android. Start with local photos and system folders, or connect your own WebDAV and SMB servers. Only `device`, `webdav` and `smb` ship with the host.

**The team catalog is not available yet.** You can use the three bundled plugins. The site source repository is for development and verification. It has no signed index to subscribe to. Check custom publishers, permissions and domains independently.

Once available, the team catalog will be opt-in under plugin management. A legacy address never enrolls you automatically. Enabling the catalog fetches a signed index from GitHub and compares versions locally. Install each plugin individually. Review the first install, publisher changes and increased permissions. Unsubscribing preserves installations and accounts. Revoking publisher trust disables its plugins.

After a site publisher transfer on a supported build, choose **Restore previous publisher** in the plugin menu. Review the version, permissions and domains. Only the retained local install is eligible. Both publishers must remain trusted, files must be intact and compatible, and access cannot increase. Disabled state and subscriptions are preserved. Another update, removal or revocation ends recovery. Older transfers without a recorded predecessor cannot be reconstructed.

After a local rollback, recovery uses the version you actually had installed. If the old files cannot be verified, the review shows a warning before transfer. Unsubscribing, re-adding a repository or receiving a newer team catalog invalidates pending installations. Select the plugin again to continue.

When editing settings loaded from a plugin, Save becomes available after a change. Reverting the edit or closing the sheet leaves the remote settings unchanged.

A local build may use a different signing certificate. Preserve your installation and data. Do not uninstall an existing app to try a build.

See [building and relinking](REBUILD.md) for Flutter 3.47.7 and the Android toolchain. Run `flutter test` and `flutter build apk --release` from `client`. Local release builds are unsigned. Read the [privacy information](PRIVACY.md), [contribution guide](CONTRIBUTING.md) and [security policy](SECURITY.md).

Original work is [Apache-2.0](LICENSE). See [NOTICE](NOTICE), [runtime licenses](client/assets/licenses/) and [modified Photo View](packages/photo_view/README.wowgallery.md).

See [declarative plugins and compatibility](PLUGIN_CONTRACT.md) before adding or upgrading a plugin.

[Icon reuse terms](client/assets/icon/README.md) permit builds, modifications and redistribution with the project and its forks. Brand and endorsement rights are reserved.
