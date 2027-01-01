# 声明式接入与版本兼容 / Declarative plugins

插件按签名包、实例、账号与当前内容分别声明可用能力。宿主读取描述，结合当前启用状态、权限与用户选择生成设置、搜索和操作。可用操作、来源声明、媒体用途和当前实例必须同时匹配。自定义栏目与操作名应通过 SDK 已有类型和引用绑定。标签或翻译不授予权限。

- 声明基础播放并返回可播放媒体即可使用播放器。仅在具备弹幕读取操作、声明了对应映射且当前媒体支持时显示相关控件。回退后保留用户偏好并停止请求。
- 插件只读取已授权用途。预览不自动授予下载、原图、编辑、壁纸或离线访问。只读流不能派发写入，后台检查还需要用途声明和用户启用。登录变化和实例切换会使过期请求失效。
- 新插件复用已支持的协议即可独立发行。新增宿主交互类型、原生操作或权限时需要协议升级，并用 SDK 范围和 `requiredHostCapabilities` 约束。未知的必需能力会阻止安装。
- 插件可通过 `domainSlots`（需 `http` 权限与 `http.userConfiguredDomains` 能力）声明面向用户的可选域名槽位（如媒体镜像、社区服务或镜像站）。用户逐实例授予的额外域名严格遵循槽位凭据策略与禁止重定向规则，插件更新不会静默扩大用户域名授权。
- `steamWorkshop` 权限（需同时声明 `auth`、`secrets` 与 `steam.workshopClient` 宿主能力）仅授权面向 Steam AppID `431960`（Wallpaper Engine）的创意工坊认证、查询与原生 Depot 下载管线，不开放通用二进制长连接或任意域名下载；`media.wallpaperPackage` 声明支持向宿主壁纸模块交付 Video、Web 与 Scene `.mpkg` 作品包。
- 源码包含 `manifest.json`、`i18n.json`、`build.json` 和实现文件。`main.dart` 由工具生成。完整例子见本仓 `plugins/` 下的插件目录。构建声明只允许有序的同目录输入与受控共享模块。不得使用目录跳转、链接、任意命令或递归包含。

```json
{"schema":1,"format":"content","parts":["implementation.dart"]}
```

每次修改已发布的包内容都要升版。在独立临时目录生成并校验签名。锁包含发布者公钥摘要、包版本、摘要、SDK 范围、必需宿主能力、权限和域名。`--proposal` 只输出候选，维护者逐项核对后单独提交审核锁。不得把构建产物直接写入审核锁。

## English

The host combines the signed package, instance, current account, selected item, user preferences and granted operations. Settings, search and player controls follow the same capability declarations. A basic video source needs no overlay track. A track requires an available read operation, a valid binding and a compatible item. Preview access never grants editing, original downloads or background work.

Each plugin owns its manifest, translations, restricted build recipe and implementation. Generate `main.dart` from the ordered local inputs and allowed SDK modules. Use `dart scripts/build_source_plugins.dart --check` with the repository's package configuration to detect stale outputs. Bump versions before changing signed bytes. Review the proposed lock separately, including publisher, hashes, SDK range, required host capabilities, domains and permissions. Compatible additions are independently installable. New host primitives require a protocol update. Plugins may declare `domainSlots` (requiring `http` and `http.userConfiguredDomains`) for per-instance user-configured HTTPS domains; non-credential slots always strip auth headers and reject redirects, and plugin updates never silently expand user-granted domains. The `steamWorkshop` permission (requiring `auth`, `secrets`, and `steam.workshopClient`) grants narrow native access scoped strictly to Steam AppID `431960` (Wallpaper Engine) authentication, Workshop queries, and Depot downloads without exposing general binary sockets or arbitrary downloads; `media.wallpaperPackage` declares support for delivering Video, Web, and Scene `.mpkg` packages to the host wallpaper module.
