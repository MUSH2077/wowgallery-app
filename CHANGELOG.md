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
