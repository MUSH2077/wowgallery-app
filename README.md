# WowGallery

[English](README.en.md)

WowGallery 是面向 Android 的 Flutter 图库。可以从本机照片和系统文件夹开始，也可以配置自己的 WebDAV 或 SMB 服务器。基础插件 `device`、`webdav`、`smb` 随应用提供。

## 使用网络插件

**团队签名目录尚未开放。** 当前可使用随应用提供的三个基础插件。站点源码仓用于开发和验证，不提供可订阅的签名索引。自建仓请独立核实发布者指纹、权限和域名。

团队目录开放后，可在设置的插件管理页主动启用。默认关闭，旧地址不会自动切换到新仓。启用后从 GitHub 读取签名索引，在设备上比较版本。安装需逐项确认，首次安装、发布者迁移和权限扩大时检查权限及域名。取消订阅保留已装插件与账号，撤销发布者信任会禁用其插件。

编辑从远端读取的插件设置时，只有修改内容后才能保存。恢复原值或直接关闭编辑页不会提交更改。

自行构建的应用与现有安装可能使用不同签名。请保留旧安装和数据，不要为试用而卸载正式应用。

## 构建与反馈

按 [构建和重新链接说明](REBUILD.md) 准备 Flutter 3.47.7 和 Android 工具链，再在 `client` 执行 `flutter test` 和 `flutter build apk --release`。默认构建不含正式签名。请阅读[隐私说明](PRIVACY.md)、[贡献指南](CONTRIBUTING.md)和[安全报告流程](SECURITY.md)。

原创代码采用 [Apache-2.0](LICENSE)。第三方许可、修改和归属见 [NOTICE](NOTICE)、[运行时声明](client/assets/licenses/) 和 [Photo View](packages/photo_view/README.wowgallery.md)。

新增插件和升级前请查阅[声明式接入与版本兼容](PLUGIN_CONTRACT.md)。

[图标复用条款](client/assets/icon/README.md)允许随项目和衍生项目构建、修改及再分发。品牌和官方背书权利保留。
