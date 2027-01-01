<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app"><img src="client/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png" width="96" height="96" alt="WowGallery"></a>
</p>
<h1 align="center">WowGallery</h1>
<p align="center">在 Android 上，把本机照片、WebDAV、SMB 共享目录与签名站点插件放进同一个安全、流畅的现代图库。</p>

<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/latest"><img alt="GitHub Release" src="https://img.shields.io/github/v/release/MUSH2077/wowgallery-app?style=flat-square&amp;label=Release&amp;color=1464e5"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/releases"><img alt="Release downloads" src="https://img.shields.io/github/downloads/MUSH2077/wowgallery-app/total?style=flat-square&amp;label=Downloads&amp;color=0d7493"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/latest"><img alt="Android 7.0+" src="https://img.shields.io/badge/Android-7.0%2B-365288?style=flat-square"></a>
  <a href="https://github.com/MUSH2077/wowgallery-app/actions/workflows/verify.yml"><img alt="Verify" src="https://img.shields.io/github/actions/workflow/status/MUSH2077/wowgallery-app/verify.yml?branch=main&amp;style=flat-square&amp;label=Verify"></a>
  <a href="PLUGIN_CONTRACT.md"><img alt="Plugin SDK 1.25.0" src="https://img.shields.io/badge/Plugin%20SDK-1.25.0-0d9488?style=flat-square"></a>
  <a href="LICENSE"><img alt="Apache 2.0" src="https://img.shields.io/badge/License-Apache--2.0-2673c9?style=flat-square"></a>
</p>

<p align="center">
  <a href="https://github.com/MUSH2077/wowgallery-app/releases/latest"><strong>下载最新正式版</strong></a> &nbsp;·&nbsp;
  <a href="CHANGELOG.md"><strong>更新记录</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/MUSH2077/wowgallery-plugins"><strong>插件源码</strong></a> &nbsp;·&nbsp;
  <a href="docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md"><strong>架构规范</strong></a> &nbsp;·&nbsp;
  <a href="PRIVACY.md"><strong>隐私说明</strong></a>
</p>
<p align="center"><b>简体中文</b> · <a href="README.en.md">English</a></p>

<p align="center">
  <img src="docs/assets/hero-banner.svg" alt="WowGallery animated hero banner" width="100%">
</p>

## 界面与交互亮点

<p align="center">
  <img src="docs/assets/ui-showcase-animation.svg" alt="WowGallery UI showcase animation" width="100%">
</p>

| 能力模块 | 核心体验 |
| --- | --- |
| **统一存储与图库** | 将本机相册、系统选择器授权目录、WebDAV 与 SMB 共享整合进同一套瀑布流与时间线界面，支持星标、历史、屏蔽与跨站作者库 |
| **浏览与漫画阅读** | 自定义卡片样式和分组导航，直接从详情页切换章节、继续阅读，或查看兼容来源提供的评论 |
| **双轨插件沙箱** | 同时支持 `d4rt` 隔离 Worker 与新一代 QuickJS `js-0.1` 原生沙箱（32 MiB 堆上限），以及插件可选的 Layer 2 声明式 2D `SurfaceRenderer` 独立界面 |
| **实例级能力策略** | 每个来源实例支持一键**只读模式**、10 个语义能力域与单操作/单分区开关；在投影层与执行层双重拦截，未授权入口自动隐藏 |
| **双引擎媒体与编辑** | 集成 Media3 与 libmpv 双引擎视频播放（支持 DASH / MKV / ASS 弹幕字幕回退与音频隐私增强），并提供 Proof/Flow 图片编辑与壁纸裁剪 |
| **纯 2D 流畅动效** | 全宽零闪烁 `WowSearchHero` 顶栏搜索、可停靠 `FloatingSourceOrb` 悬浮来源切换球、两段式浏览体验/卡片画布编辑台，全程遵循系统减动效偏好 |

## 架构与安全链路

<p align="center">
  <img src="docs/assets/architecture-flow.svg" alt="WowGallery end-to-end architecture pipeline" width="100%">
</p>

<details>
<summary>展开查看宿主 6 层插件接入链路（Mermaid）与核心规范入口</summary>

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

- **能力与声明式规范**：[docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md](docs/architecture/HOST_CAPABILITY_AND_DECLARATIVE_SPEC.md)
- **唯一规范 UI 与 Hero 复用目录**：[docs/architecture/HOST_UI_COMPONENT_CATALOG.md](docs/architecture/HOST_UI_COMPONENT_CATALOG.md)
- **插件协议契约**：[PLUGIN_CONTRACT.md](PLUGIN_CONTRACT.md)

</details>

## 快速开始与下载

| 你的照片在哪里 | 第一步 |
| --- | --- |
| 手机上 | 选择本机图库，授予所需的媒体访问权限 |
| 某个文件夹 | 使用 Android 文件选择器，只授权要浏览的目录 |
| 家庭服务器或 NAS | 通过悬浮来源球切换或添加 WebDAV / SMB 实例 |

**[下载最新 Android 正式版](https://github.com/MUSH2077/wowgallery-app/releases/latest)**。在发行页的 **Assets（附件）** 中选择一个 APK。大多数新设备选 `arm64-v8a`，仅支持 32 位 ARM 的设备选 `armeabi-v7a`。从 v0.6.0-beta.6 起，可下载 `checksums.txt`，在下载目录运行 `sha256sum --check --ignore-missing checksums.txt` 校验已下载的附件。`-source.tar.gz` 包含对应源码与 SBOM。

> [!NOTE]
> 升级前请核对发行说明列出的兼容起点，并备份重要数据。不同签名的开发版无法直接覆盖升级，请保留原安装和数据。[预览版](https://github.com/MUSH2077/wowgallery-app/releases)标有 Pre-release，需主动选择，与正式版共享应用和数据。详见[升级说明](docs/release_channels.md)。

## 从图库到站点插件

宿主内置本机图库、WebDAV 和 SMB。在设置的插件管理页可以主动启用[团队签名目录](https://github.com/MUSH2077/wowgallery-plugin-repo)，核对发布者指纹、域名和权限后按需安装。[站点插件源码仓](https://github.com/MUSH2077/wowgallery-plugins)供开发者使用，请勿把它填入订阅栏。

来源可以为卡片和浏览布局提供默认值。手动设置优先。视频时长和发布日期可在卡片编辑器中分别调整。

删除插件时默认保留来源和配置，可勾选同时删除。已经卸载的插件也可在「保留的来源与配置」中逐个删除来源。删除配置不会移除收藏、历史记录或已下载的文件。

<details>
<summary>订阅、更新和恢复到原发布者</summary>

团队目录默认关闭，旧地址不会自动切换到新仓。启用后从 GitHub 读取签名索引，在设备上比较版本。安装需逐项确认，首次安装、发布者迁移和权限扩大时检查权限及域名。取消订阅保留已装插件与账号，撤销发布者信任会禁用其插件。

使用支持恢复的版本迁移到站点发布者后，可在插件菜单选择“恢复到原发布者”。确认旧版本、权限和访问域名后，只恢复本机保留的上一份安装。需要双方仍受信任、文件完整、兼容且权限不扩大。停用状态和订阅保持原样。再次更新、卸载或撤销信任会清除恢复入口。迁移前未保留记录的旧版宿主无法事后补建记录。

普通回退后再迁移，恢复目标为迁移时实际使用的版本。若无法验证旧文件，迁移确认时会提示无法恢复。退订、重新添加仓库或读取到更新一代的团队目录后，原安装请求失效，需要重新选择插件。

编辑从远端读取的插件设置时，只有修改内容后才能保存。恢复原值或直接关闭编辑页不会提交更改。

</details>

## 开发与反馈

[声明式插件接入](PLUGIN_CONTRACT.md) · [构建与原生库重链接](REBUILD.md) · [贡献指南](CONTRIBUTING.md) · [安全报告](SECURITY.md)

### 第一次贡献

| 你想做什么 | 从哪里开始 |
| --- | --- |
| 增加一个已有能力覆盖的站点 | 只 Fork [站点插件仓](https://github.com/MUSH2077/wowgallery-plugins)，用离线模板验证列表和详情。无需修改本仓或构建 APK。 |
| 修改共享界面、Android、本机图库、WebDAV 或 SMB | Fork 本仓，按下方流程提交。修复缺陷时先用合成数据重现。 |
| 增加协议没有的能力 | 先在本仓提 Issue，说明旧包兼容性和权限影响。SDK、模板和插件仓的固定版本需要配套审查。 |

在 GitHub 上 Fork 后，将下面的 `YOUR_ACCOUNT` 换成你的用户名。已有写权限的协作者也可在本仓创建短分支。

```sh
git clone https://github.com/YOUR_ACCOUNT/wowgallery-app.git
cd wowgallery-app
git remote add upstream https://github.com/MUSH2077/wowgallery-app.git
git fetch upstream main
git switch --no-track -c fix/first-change upstream/main
python -I scripts/check_sdk_snapshot.py
```

最后一条用 Python 3.11+ 校验公开 SDK 快照。只改双语 README 时运行 `git diff --check` 并检查两个页面的链接即可。代码贡献请先按 [REBUILD](REBUILD.md) 准备独立的 Flutter 3.47.7 补丁副本和 Android 工具链，再按[开发与验收](docs/development.md)配置这台机器共用的资源队列。

```sh
dart scripts/dev_execution.dart prepare
# 修改代码，在 client/ 运行相关 flutter test，再回到仓库根目录
git diff --check
# 审查差异，暂存目标文件并提交到本地分支
dart scripts/dev_execution.dart verify
```

`verify` 会检查工作区差异。请先审查生成文件并将预期改动提交到本地分支。完整验证已包含测试和未签名 Release 构建。无需另行打包、申请正式密钥或访问私有仓。

用 `git push -u origin HEAD` 推送个人分支，向本仓 `main` 开 PR。附上复现步骤、脱敏检查结果和未测范围。首次贡献的 CI 可能等待维护者放行。解决讨论并通过最新 `verify` 后由维护者合并。签发和公开发行另行决定。

> [!IMPORTANT]
> 每次大版本/次版本发行或重要界面/架构变更时，须按需同步复核并更新 `README.md`、`README.en.md` 与 `docs/assets/` 可视化资源。详见[贡献指南](CONTRIBUTING.md)与[发布流程](docs/release_channels.md)。

## 许可与署名

原创代码采用 [Apache-2.0](LICENSE)。第三方许可、修改和归属见 [NOTICE](NOTICE)、[运行时声明](client/assets/licenses/) 和 [Photo View](packages/photo_view/README.wowgallery.md)。

[图标复用条款](client/assets/icon/README.md)允许随项目和衍生项目构建、修改及再分发。品牌和官方背书权利保留。

公开主线接受短分支 PR。源码合并、平台接入、团队分发和用户启用分别确认。参见[开发与发布边界](CONTRIBUTING.md)。

## Star 趋势

[![MUSH2077/wowgallery-app · GitHub Star History](https://api.star-history.com/svg?repos=MUSH2077/wowgallery-app&type=Date)](https://www.star-history.com/#MUSH2077/wowgallery-app&Date)
