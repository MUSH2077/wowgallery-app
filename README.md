# WowGallery

[English](README.en.md)

WowGallery 是面向 Android 的 Flutter 图库。可以从本机照片和系统文件夹开始，也可以配置自己的 WebDAV 或 SMB 服务器。基础插件 `device`、`webdav`、`smb` 随应用提供。

## 使用网络插件

在设置的插件管理页选择是否启用 WowGallery 团队维护的站点仓。默认关闭，启用前不会访问该仓库。确认后从 GitHub 读取签名索引，在设备上比较版本。插件需逐个安装，首次安装、发布者迁移和权限扩大时检查权限及域名。关闭自动检查后可手动刷新。取消订阅保留已装插件与账号，撤销发布者信任会禁用其插件。自建仓请单独核对指纹。

当前为本地候选，线上地址尚未验证。首次公开版本使用新签名，不能直接覆盖旧开发签名的同包名应用。请保留旧安装和数据。

## 构建与反馈

按 [构建和重新链接说明](REBUILD.md) 准备 Flutter 3.47.7 和 Android 工具链，再在 `client` 执行 `flutter test` 和 `flutter build apk --release`。默认构建不含正式签名。请阅读[隐私说明](PRIVACY.md)、[贡献指南](CONTRIBUTING.md)和[安全报告流程](SECURITY.md)。

原创代码采用 [Apache-2.0](LICENSE)。第三方许可、修改和归属见 [NOTICE](NOTICE)、[运行时声明](client/assets/licenses/) 和 [Photo View](packages/photo_view/README.wowgallery.md)。

新增插件和升级前请查阅[声明式接入与版本兼容](PLUGIN_CONTRACT.md)。
