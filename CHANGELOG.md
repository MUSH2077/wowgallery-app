# 0.6.0-beta.11+18

## 中文

- 浏览页可以调整卡片样式和分组导航。详情页将本机收藏、稍后再看与站点操作分开，创作者关系操作移至个人页。
- 漫画详情可在章节和来源提供的只读评论间切换。阅读器预载相邻页面，减少翻页时的闪烁。
- 从视频详情进入创作者页时暂停播放。返回时尽量复用已验证的播放信息，修复部分 DASH 音轨重定向失败后反复切换清晰度的问题。
- 新增反馈页。打开时会读取 GitHub 公开议题。跳转到 GitHub 前请检查内容，可取消附带诊断摘要。
- 插件 SDK 升至 1.25.0，增加创意工坊和壁纸支持。网页壁纸默认离线。可选的 Android 通知访问会让壁纸脚本读取媒体标题、封面和进度等信息。可在系统设置中撤销。应用仍只内置本机图库、WebDAV 和 SMB，站点插件另行安装。

这是预览版。请先备份图库和重要文件。从同一发行证书的 0.5.1 或 0.6.0-beta.6 升级时，选择与原安装架构相同的 APK。退出预览请切回正式渠道并等待更高版本，切勿卸载、清数据或降级。请在 GitHub Issues 提供系统版本、复现步骤和脱敏日志。

## English

- Customize card styles and grouped navigation. Detail pages separate favorites and Watch Later from site actions. Creator relationship controls are on the creator profile.
- Switch between manga chapters and read-only comments when the source supports them. The reader preloads nearby pages to reduce flicker.
- Visiting a creator pauses video playback. Returning can reuse validated playback information. Fixed repeated quality changes after certain DASH audio redirects failed.
- The feedback page loads public GitHub issues. Review the text and optional diagnostics before opening the issue form.
- Plugin SDK 1.25.0 adds Workshop and wallpaper support. Web wallpapers are offline by default. Optional Android notification access lets wallpaper scripts read media titles, artwork and playback progress. Revoke access in system settings. Only device storage, WebDAV and SMB are bundled. Install site plugins separately.

This is a prerelease. Back up your library and important files first. To upgrade an official 0.5.1 or 0.6.0-beta.6 installation, choose the APK with the same ABI and signing certificate. To leave the preview, select the stable channel and wait for a newer version. Do not uninstall, clear storage or downgrade. Report issues on GitHub with the OS version, steps to reproduce and redacted logs.

# 0.6.0-beta.6+13

## 中文

- 漫画有独立的详情、章节和续读入口。优先显示来源声明的封面。图库和搜索卡片进出详情时延续同一张封面，宽图和长图保持原比例。
- 详情页使用左上角悬浮返回键。漫画与图片共用创作者条目和左下角分享、复制链接、打开原网页操作。
- 阅读选项分为排版、显示和操作，支持连续阅读页间距、点击翻页区域、翻页动画、反转音量键方向。修复部分屏幕上滑动一次未能翻页的问题。
- 图库新增“稍后再看”。可从本地文件安装签名插件，安装前请核对发布者指纹、权限和来源绑定。站点插件与应用独立分发，部分站点需要另行授权。

这是预览版。请先备份图库与重要资料，再从同一正式证书的 0.5.1 或 0.6.0-beta.5 选择相同架构的 APK 覆盖安装。退出预览请切回正式渠道并等待更高版本，切勿降级、清除数据或卸载。出现问题请在 GitHub Issues 提供系统版本、复现步骤和脱敏日志。

## English

- Manga now has a dedicated detail page, chapter list and resume action. Library and search transitions keep the selected cover and respect its aspect ratio. Declared covers take priority over the first page.
- Detail pages share a floating back button. Manga uses the same creator row and floating share, copy and open actions as image details.
- Reader options group layout, display and controls. Adjust page gaps, tap zones, page-turn animation and volume key direction. Fixed missed swipes on some displays.
- Save works for later and install signed plugins from local files. Check the publisher fingerprint, permissions and source bindings first. Site plugins are distributed separately and some sites require additional authorization.

This is a prerelease. Back up your library and important files before updating a matching official 0.5.1 or 0.6.0-beta.5 installation with the same ABI. To leave the preview, select the stable channel and wait for a newer version. Do not downgrade, clear storage or uninstall. Report issues on GitHub with the OS version, reproduction steps and redacted logs.

# 0.5.1+7

[正式版](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.5.1)修复了 v0.5.0 正式包在真机上执行 Bilibili 与 Pixiv 登录报错的问题：移除了会破坏 `d4rt 0.2.4` 内部类桥接（`_SimpleUri` / `_AllMatchesIterable` / `_Uint8ArrayView` 等）的 `--obfuscate` 标志，补齐了 R8 ProGuard 对 `webview_flutter_android`、`flutter_secure_storage` / Google Tink、`app_links` 与 `androidx.webkit` 等插件的保留规则，并新增了真机隔离 QA（`d4rt` 桥接 + 安全存储 + WebView 初始化）与离线签名门禁强制校验。支持从 v0.4.0 / v0.5.0 原地覆盖升级（仍保持分 ABI 轻量包体）。

The [stable release](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.5.1) fixes Bilibili and Pixiv login failures on real devices in v0.5.0 by removing `--obfuscate` (which broke `d4rt 0.2.4` internal Dart VM type bridging such as `_SimpleUri` and `_Uint8ArrayView`), completing R8 ProGuard keep rules for `webview_flutter_android`, `flutter_secure_storage`/Tink, `app_links`, and `androidx.webkit`, and adding machine-enforced real-device QA receipts (`d4rt` bridge, secure storage, and WebView checks) to `sign-apk`. Supports in-place upgrade from v0.4.0 and v0.5.0.

# 0.5.0+6

[正式版](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.5.0)启用 Android 分 ABI（`arm64-v8a` / `armeabi-v7a`）与 `.so` 压缩/R8 裁剪打包（主包体从 ~182 MiB 大幅瘦身），新增双轨 QuickJS `js-0.1` 插件运行时与声明式 2D Surface 引擎、Media3/libmpv 双引擎视频播放与隐私增强、GPU 分级与纸感动效系统、悬浮放射源球与可视化卡片编辑台，以及全宽零闪烁 Hero 搜索与分组设置内搜索。支持从 0.4.0 正式版原地覆盖升级（安装对应设备架构的 ABI 包，64 位设备选择 `arm64-v8a`，32 位设备选择 `armeabi-v7a`）。

The [stable release](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.5.0) switches Android builds to split-per-ABI (`arm64-v8a` / `armeabi-v7a`) with compressed `.so` libraries and R8 shrinking, adds the dual-track QuickJS `js-0.1` plugin runtime and declarative 2D Surface engine, dual-engine Media3/libmpv video playback with audio privacy, GPU tiering and paper/spring motion system, dockable radial source orb with visual Browsing Experience / Card Canvas editor, zero-flash Hero top-bar search, and inline settings search. Supports in-place upgrade from stable 0.4.0 (pick `arm64-v8a` for 64-bit devices or `armeabi-v7a` for 32-bit devices).

# 0.4.0+5

[正式版](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.4.0)统一了宿主与插件模板前端风格（设置分组、搜索页、备份与恢复页、开发者诊断页、实例与插件页），集成 Proof/Flow 编辑器界面与以图搜图裁剪预设，绑定 OAuth 状态回调，并将插件 SDK 升级至 1.24.0（支持声明式用户可配置域名槽位）。支持从 0.3.0 正式版原地覆盖升级。

The [stable release](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.4.0) unifies host and plugin template frontend styles across settings, global search, backup & restore, developer diagnostics, and instances & plugins, integrates the Proof/Flow monochrome editor UI and image-search crop presets, binds OAuth state callbacks, and upgrades the plugin SDK to 1.24.0 with declarative user-configurable domain slots. Supports in-place upgrade from stable 0.3.0.

# 0.3.0+4

[正式版](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.3.0)包含下方预览改进。修复了设备重启后首次解锁前启动时，后台任务调度器过早访问应用存储引发的一处崩溃。调度请求在解锁后按最后一次设置处理。请先解锁再打开应用。

The [stable release](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.3.0) includes the preview changes below. It fixes a startup crash caused by the background scheduler accessing app storage before the first unlock after reboot. Deferred scheduling uses the most recent setting after unlock. Unlock the device before opening the app.

# 0.3.0-beta.1+3

[公开预览版](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.3.0-beta.1)改进了播放器首帧、横屏浏览、作者统计、翻页和返回搜索状态。预览和正式版共用数据，此预览版可直接升级到 0.3.0 正式版。

This [public preview](https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.3.0-beta.1) improves first-frame playback, landscape navigation, creator counts, paging and search restoration. Both channels share data. Upgrade directly from this Beta to stable 0.3.0.

# 0.2.0+2

已发布正式版。新安装随包提供本机图库与文件夹、WebDAV 和 SMB。站点仓默认关闭，由用户选择是否启用和安装。可关闭自动检查、取消订阅，或撤销发布者信任。旧开发版用户应保留原安装，暂勿覆盖或卸载。

Published stable release. The host includes device storage, WebDAV and SMB. Site subscriptions and installation are optional. Users can disable automatic checks, unsubscribe or revoke publisher trust. Keep any existing development-signed installation. The new release uses a separate certificate.

See [privacy](PRIVACY.md) and [rebuilding](REBUILD.md).
