# 网络与数据处理 / Privacy

- 本机相册、系统文件夹、下载及壁纸使用用户所选的权限。图库、配置、历史、缓存和登录状态留在设备上。备份和诊断可能包含私人信息，请在分享前逐项检查。撤销插件信任不删除这些数据。
- 启用团队仓会请求 GitHub 的 `raw.githubusercontent.com`。自建仓会访问用户填写的地址。服务端可见网络地址、时间和请求路径。订阅和检查更新发送索引请求，版本在设备上比较。手动安装请求相应插件包。进入管理页可刷新，后台检查有 24 小时缓存。自动检查可以关闭。
- 使用远端来源、登录、查看外部网页、分享或搜图时，所选服务可能收到账号信息、查询、媒体请求或主动提交的图片。请先确认服务的条款、隐私和内容限制。局域网明文 HTTP 缺少传输保密性，优先使用 HTTPS。
- The app stores library state, settings, credentials and caches locally. Handle backups and diagnostics privately. Enabling a repository contacts its server for a signed catalog. Requests expose the IP address, timing and paths. Version comparison is local. Plugin downloads disclose the requested package. Management can refresh on open and background checks use a 24-hour cache. Automatic checks can be disabled.
- Configured network sources, sign-ins, web destinations, sharing and image searches may disclose account information, queries, requests or submitted images to the selected services. Review their terms before use. Prefer HTTPS. Trust revocation does not erase accounts or files. Use [private reporting](SECURITY.md) for sensitive concerns.

- 开启作者新作提醒后，Android 后台任务可以使用所选实例的登录状态读取该作者的更新。关闭提醒会停止后续对应检查。后台播放仅在用户选择时继续读取播放所需的媒体。
- Enabling creator alerts allows scheduled reads for the selected creator with the corresponding account. Turning alerts off stops future checks for that subscription. Playback in the background can keep requesting media when enabled.
