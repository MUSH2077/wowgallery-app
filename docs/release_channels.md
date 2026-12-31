# 更新与离线发行 / Updates and offline releases

## 用户升级 / Installing an update

默认使用[最新正式版](https://github.com/MUSH2077/wowgallery-app/releases/latest)。只有主动参加预览时才在[发行列表](https://github.com/MUSH2077/wowgallery-app/releases)选择标有 Pre-release 的 Beta。先核对版本、支持起点、已知风险和备份，再手动安装。应用不申请自动安装权限。

- 公开版从 v0.2.0 开始沿用同一应用身份。Beta 与正式版共用数据库、下载和授权。退出预览时停止选择 Beta，保留当前应用并等待兼容且更高版本的正式版。
- 不要通过卸载、清数据或强制降级排障。旧开发签名安装不适用本升级路径。出现签名不符时保留原安装，向维护者反馈版本、设备系统与脱敏错误。
- 应用安装仅包含三个基础插件。站点目录的开放、订阅、安装和权限确认都有独立的决定流程。

Use the [latest stable release](https://github.com/MUSH2077/wowgallery-app/releases/latest)
by default. Only opt into a Beta by selecting a prerelease manually. Confirm
your current version is supported and keep a backup. Beta and stable share
one application ID, certificate and data. To leave Beta, keep your installation
until a newer compatible stable build is available. Never uninstall, clear
storage or downgrade to repair a signature mismatch. Development-signed
builds require separate handling. Site distribution and consent remain separate.

## 应用内更新 / In-app updates

设置 → 应用更新会匿名查询 [GitHub Releases API](https://docs.github.com/en/rest/releases/releases)。默认只看正式版，可选同时检查最近 30 条发行记录中的正式和 Beta 版本。页面会显示版本说明、架构、检查时间及可用操作。可以推迟一天或跳过单个版本，恢复提醒不会更换渠道。切回正式渠道不会降级。上次成功结果在当前会话内复用十分钟，手动检查可立即刷新。

自动检查默认关闭。开启后在启动或回到前台时按 6、24 或 72 小时间隔检查。不会创建常驻后台服务。检查只使用宿主匿名请求，不发送来源账号、图库或插件凭据。可另行选择在非计费网络上自动预下载。应用进入后台时取消自动传输。错误、限流、空间不足或验证失败时可手动重试。

官方签名且匹配当前架构的 Android 10 及以上设备，可以下载版本和构建号同时递增的 APK。核对附件路径、文件大小、GitHub 提供的 SHA-256、应用包名、版本和签名后，点按保存才将文件写入系统下载目录。根据发行说明检查升级起点和备份，使用系统文件管理器手动确认安装。若缺少校验信息、签名不匹配或系统不支持，使用发行说明核对兼容性。开发签名用户不要为安装公开版而卸载原应用。本功能不替换站点插件和信任设置。

Settings → App updates checks the public GitHub Releases API. Stable is the default. Opting into previews includes beta releases among the 30 most recent entries. Snooze a reminder for one day or skip a version. Refresh manually to bypass the ten-minute session cache. The host sends no account or library data.

Automatic checks start disabled. On launch or resume they run when the selected 6, 24 or 72 hour interval has elapsed. Optional foreground prefetch uses unmetered connections. Only official builds on Android 10 or newer can save an eligible, verified APK to Downloads. Review release notes, backup requirements and supported upgrade paths, then confirm installation in Android. Switching back to stable never downgrades. A development signature cannot accept an official APK in place. Site subscriptions and installation decisions remain separate.

## 什么时候发行 / Release decisions

日常开发只推送、合并并验证主线，不随功能 PR 提升宿主发行版本。仅在所有者明确要求本次发行后，才单独准备版本和发布说明。正式版按需集中，通常间隔 2–4 周。公开 Beta 按需安排，通常每周至多一次。没有值得发布的变更就跳过。两种渠道均无定时发行任务。

涉及打包与裁剪、登录、迁移、插件运行时或播放器的大改动先走 Beta。通常观察 3–7 天，记录真实反馈和未覆盖场景，复测受影响流程及升级路径。没有足够覆盖或仍有阻断问题时延期。只有严重回归、安全或数据风险才考虑提前发紧急补丁，记录影响和针对性验证，仍需所有者明确要求和全部适用检查。每次大版本/次版本更新时，须在发布准备 PR 中按需复核并更新 `README.md`、`README.en.md` 与 `docs/assets/` 展示资源。

Routine PRs end with verified source on main. Prepare a separate version PR only when the owner requests a particular delivery. Aim for stable releases every 2–4 weeks as needed and at most one public beta per week. These are planning guidelines. High-risk changes go through beta first, normally for 3–7 days with user feedback, regression and upgrade checks. Urgent fixes still need explicit authorization and verification. Beta approval never grants stable approval. For every major/minor version update, review and update `README.md`, `README.en.md`, and `docs/assets/` showcase assets as needed in the release preparation PR.

## 维护流程 / Maintainer procedure

上传宿主草稿和公开发行前都要等对应标签 CI 全部通过。核对标签指向的提交与已验证的 main 提交一致，逐项确认该标签所有推送工作流、作业和步骤均成功。失败、跳过、未完成或无法核实就停下，禁止先公开再补验。重跑会使旧确认失效。此规则适用于 Beta、正式版和紧急修复。

遵守[分级规则](../scripts/distribution/POLICY.md)。日常发行由项目所有者明确要求并逐项确认，每次只批准列明的动作。修改发行流程和保护工具按 L4 执行所有者决定、AI 复审和自动验证。换钥、扩权等须另行决定。宿主仓只操作应用和基础插件身份，站点签名由站点仓处理。签名和上传入口不传确认摘要时仅返回请求。记录使用中的版本码，不能为重试再次签发。

Use a separate [private review](../scripts/distribution/POLICY.md) per operation.
For signing, supply `-Review` alone first. After confirming the request and recording
the decision, rerun with `-ConfirmRequest` and the approved digest. Apply this to
both signers. The draft wrapper uses the same options with `-UploadDraft`.
Offline checks and the published audit need no approval and do not write remotely.
Use the Python CLI with the same repository, APK, tools, source and notes options
plus `--tag-handoff` or `--publish-handoff` and `--review`. Inspect the plan before
supplying `--confirm`. These record manual handoffs only. Before executing the
manual step, verify the window, decision, exact tag or draft and target again.
Record the actual remote result separately and run the read-only audit.


同一公开 main 开发，使用短分支和 PR。发行前单独决定精确的提交、渠道、版本、输入摘要、证书、允许的操作、有效期和失败处置。构建、签名、草稿、发布和回读分别执行。任何一步的批准都不能代替下一步。签名设备只使用受信任的审核后代码，凭据、账本和产物放在检出目录之外。

1. Use Python 3.11+, PowerShell 7, JDK 17 and the [pinned toolchain](../REBUILD.md).
   Update the single version in `client/pubspec.yaml`. Accept only `X.Y.Z+C`
   or `X.Y.Z-beta.N+C`. Reserve increasing integer codes across both channels
   on one designated offline signing station. Check all past official and
   unreleased signed artifacts before choosing the previous high-water mark.
   Never reuse an occupied code or a tag. Keep the ledger with the archive.
2. Review the exact source and verified [development gates](development.md).
   Set the expected tag from the approved record, independently of the checkout.
   Check the build against a supported starting version. Supply each
   `--compatible-from` only after an isolated upgrade test of that pair.
   Omit `--previews` for stable-only users. A larger code alone is insufficient
   for an older maintenance line. Missing compatibility evidence stops the check.
3. Build unsigned Release using the documented process. Inspect its actual
   Android manifest and isolation report. Record SHA-256 independently.
   Verify the reviewed checkout again. Keep all source kits, recordings,
   notes and logs outside the tree. Do not send secrets to CI.
4. Run the separate signing command only with a specific local approval.
   Verify the signed output and exercise upgrades on a designated blank
   environment. Retain the exact signed bytes. A synthetic certificate pair
   cannot satisfy a final production upgrade gate.
5. Generate the four public assets using the canonical names below (`arm64-v8a` and
   `armeabi-v7a` APKs, corresponding source archive, and checksums). Supply matching
   notes beginning with `# WowGallery vX.Y.Z-beta.N (+C) [beta]` or
   `# WowGallery vX.Y.Z (+C) [stable]` and the two headings `## 中文` and
   `## English` with content on subsequent lines. Include compatibility,
   backup, exit steps, limitations and reporting instructions.
6. Require the exact merged main push to pass before the tag handoff.
   Wait for every push workflow on that version tag at the same commit.
   Every job and step must succeed, including the APK checks and tag-only
   artifact upload. The tool checks GitHub read-only before draft upload
   and again before publication handoff. Stop on incomplete results or
   changed attempts. Reconfirm any new attempt before proceeding.
   Verify local assets first. Only when separately approved, confirm the
   protected tag, run `-UploadDraft` on the same station and inspect the
   remote draft. All drafts start with latest disabled. Keep Beta marked
   prerelease and never promote it to latest. A stable release requires
   explicit selection as latest at publication. The script cannot publish.
   After an independently authorized publication, use `-AuditPublished`
   to compare the release, latest status and anonymous downloads with the
   exact approved local files. If state is ambiguous or an attachment is
   missing, stop, inspect readback and keep the original. Never delete
   the attempt marker, overwrite assets or repeat signing as a retry.
7. Check both languages of the app and plugin READMEs. For major/minor releases,
   update feature highlights, `docs/assets/` animated showcase/architecture
   SVGs, ABI/upgrade guidance, and links as needed. Confirm that
   `releases/latest` points to the intended stable release, the ABI choices
   and checksums match Assets, and the catalog remains a separate opt-in.
   Correct stale guidance through a source PR.

```powershell
$v = python -I scripts/distribution/release.py --tag $approvedTag | ConvertFrom-Json
if ($LASTEXITCODE) { throw 'Version mismatch' }
$apkArm64 = Join-Path $outputDirectory $v.apks.'arm64-v8a'
$apkArm32 = Join-Path $outputDirectory $v.apks.'armeabi-v7a'
$kit = Join-Path $outputDirectory $v.source
# Example compatibility check for a separately verified preview path
python -I scripts/distribution/release.py --previews --installed 0.2.0+2 --compatible-from 0.2.0+2
if ($LASTEXITCODE) { throw 'Unsupported upgrade' }
# Only after passing isolated real-device QA (.qa/device/$approvedCommit) and exact signing approval
./scripts/distribution/sign_apk.ps1 -ApkArm64 $unsignedArm64 -ApkArm32 $unsignedArm32 -OutputDir $outputDirectory -Dart $dart -BuildTools $tools -PreviousCode $highest -ExpectedSha256Arm64 $approvedDigestArm64 -ExpectedSha256Arm32 $approvedDigestArm32 -Revision $approvedCommit -DeviceQaDir ".qa/device/$approvedCommit" -Tag $approvedTag -Review $signingReview
# Repeat only after owner confirmation with -ConfirmRequest $approvedSignRequest
# Obtain the native inputs and classpath as described in REBUILD
./scripts/distribution/source_kit.ps1 -NativeInputs $inputs -Classpath $classpath -Apk @($apkArm64, $apkArm32) -Stage $newDirectory -Output $kit
./scripts/distribution/create_draft.ps1 -Repository MUSH2077/wowgallery-app -Apk @($apkArm64, $apkArm32) -BuildTools $tools -SourceKit $kit -Notes $releaseNotes
```

Use one trusted checkout and canonical filenames returned by the parser.
The attachments are the `arm64-v8a` and `armeabi-v7a` APKs, corresponding
source archive and `checksums.txt`. The source kit command creates the manifest
beside the archive. Keep all three individual `.sha256` files locally for
preflight verification. The upload step excludes them. Each LF-terminated line
contains a lowercase SHA-256 digest, two spaces and the exact asset basename.
Only the two signed APKs and the archive are listed, in that order. Keep signing claims, isolation reports and recovery material private.
The Windows account vault is only a working copy. Maintain an independently
encrypted, authenticated backup and keep its recovery material on separately
controlled media. Restore in isolation, verify all three pinned identities
and keep the legacy development certificate separate. Never commit recovery
material. A same-machine drill cannot establish off-site availability.
