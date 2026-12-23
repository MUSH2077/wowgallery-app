<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app"><img src="client/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="108" height="108" alt="WowGallery"></a>
</p>
<h1 align="center">WowGallery</h1>
<p align="center">在 Android 上，把本机照片、WebDAV 和 SMB 共享目录放进同一个图库。</p>
<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.2.0"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/MUSH2077/wowgallery-app?label=Release&amp;color=1464e5"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/releases"><img alt="Release downloads" src="https://img.shields.io/github/downloads/MUSH2077/wowgallery-app/total?label=Downloads&amp;color=0d7493"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.2.0"><img alt="Android 7.0+" src="https://img.shields.io/badge/Android-7.0%2B-365288"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/actions/workflows/verify.yml"><img alt="Verify" src="https://img.shields.io/github/actions/workflow/status/MUSH2077/wowgallery-app/verify.yml?branch=main&amp;label=Verify"></a>
  <a href="LICENSE"><img alt="Apache 2.0" src="https://img.shields.io/badge/License-Apache--2.0-2673c9"></a>
</p>
<p align="center"><a href="https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-release.apk"><strong>下载 APK</strong></a> &nbsp;·&nbsp; <a href="https://github.com/MUSH2077/wowgallery-app/releases/tag/v0.2.0"><strong>发行说明</strong></a> &nbsp;·&nbsp; <a href="https://github.com/MUSH2077/wowgallery-plugins"><strong>插件源码</strong></a> &nbsp;·&nbsp; <a href="PRIVACY.md"><strong>隐私说明</strong></a></p>
<p align="center"><b>简体中文</b> · <a href="README.en.md">English</a></p>

## 开始使用

| 你的照片在哪里 | 第一步 |
| --- | --- |
| 手机上 | 选择本机图库，授予所需的媒体访问权限 |
| 某个文件夹 | 使用 Android 文件选择器，只授权要浏览的目录 |
| 家庭服务器或 NAS | 从左上角切换来源，添加 WebDAV 或 SMB 实例 |

**[下载 Android v0.2.0](https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-release.apk)** · [SHA-256](https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-release.apk.sha256) · [对应源码与 SBOM](https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-source.tar.gz) · [源码校验](https://github.com/MUSH2077/wowgallery-app/releases/download/v0.2.0/WowGallery-0.2.0-2-source.tar.gz.sha256)

默认使用正式版。Beta 在 [Releases](https://github.com/MUSH2077/wowgallery-app/releases) 中标为预发布，需要主动选择。两者共享数据。退出预览后请等待兼容且版本更高的正式版，保留现有安装。详情见[升级说明](docs/release_channels.md)。

> [!IMPORTANT]
> 此版面向全新安装。使用不同证书的开发版无法直接覆盖升级。请保留旧应用和数据，勿为试用而卸载或清除存储。

## 从图库到站点插件

内置插件为 `device`、`webdav` 和 `smb`。要了解站点浏览与搜图的实现，请查看[插件源码仓](https://github.com/MUSH2077/wowgallery-plugins)。**团队签名目录尚未开放**，请勿把源码仓地址填入订阅栏。使用自建仓前请核对发布者指纹、权限和域名。

<details>
<summary>订阅、更新和恢复到原发布者</summary>

团队目录开放后，可在设置的插件管理页主动启用。默认关闭，旧地址不会自动切换到新仓。启用后从 GitHub 读取签名索引，在设备上比较版本。安装需逐项确认，首次安装、发布者迁移和权限扩大时检查权限及域名。取消订阅保留已装插件与账号，撤销发布者信任会禁用其插件。

使用支持恢复的版本迁移到站点发布者后，可在插件菜单选择“恢复到原发布者”。确认旧版本、权限和访问域名后，只恢复本机保留的上一份安装。需要双方仍受信任、文件完整、兼容且权限不扩大。停用状态和订阅保持原样。再次更新、卸载或撤销信任会清除恢复入口。迁移前未保留记录的旧版宿主无法事后补建记录。

普通回退后再迁移，恢复目标为迁移时实际使用的版本。若无法验证旧文件，迁移确认时会提示无法恢复。退订、重新添加仓库或读取到更新一代的团队目录后，原安装请求失效，需要重新选择插件。

编辑从远端读取的插件设置时，只有修改内容后才能保存。恢复原值或直接关闭编辑页不会提交更改。

</details>

## 开发与反馈

[声明式插件接入](PLUGIN_CONTRACT.md) · [构建与原生库重链接](REBUILD.md) · [贡献指南](CONTRIBUTING.md) · [安全报告](SECURITY.md)

使用 Flutter 3.47.7，按构建说明准备工具链和生成文件，再在 `client` 目录运行 `flutter test` 和 `flutter build apk --release`。自行构建的 APK 不含正式签名。

原创代码采用 [Apache-2.0](LICENSE)。第三方许可、修改和归属见 [NOTICE](NOTICE)、[运行时声明](client/assets/licenses/) 和 [Photo View](packages/photo_view/README.wowgallery.md)。

[图标复用条款](client/assets/icon/README.md)允许随项目和衍生项目构建、修改及再分发。品牌和官方背书权利保留。

公开主线接受短分支 PR。源码合并、平台接入、团队分发和用户启用分别确认。参见[开发与发布边界](CONTRIBUTING.md)。

## Star 趋势

[![MUSH2077/wowgallery-app · GitHub Star History](https://api.star-history.com/svg?repos=MUSH2077/wowgallery-app&type=Date)](https://www.star-history.com/#MUSH2077/wowgallery-app&Date)
