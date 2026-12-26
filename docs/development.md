# 可复现开发与验收 / Reproducible checks

## 开始开发 / Start here

从公开 main 创建短分支。宿主、基础插件和 SDK 在本仓维护，站点源码在 wowgallery-plugins 维护。依赖与私有验证材料分开，普通开发不需要签名密钥或历史仓。先按 [REBUILD](../REBUILD.md) 准备固定的 Flutter、工具链补丁与 Android SDK。测试只用合成数据，报告仅提交脱敏摘要。

Start with a short branch from public main. Follow [REBUILD](../REBUILD.md)
including the pinned Flutter patch. Use the Dart executable inside that
Flutter SDK. Keep credentials, protected fixtures, raw logs and device evidence
out of source control.

## 资源协调 / Shared workstation

同一工作站的所有检出共用同一个持久 Git 工作区作为资源锚点。首次搭建可选宿主根目录。已有队列时必须沿用其所在的 Git 工作区。不要在各仓分别建立队列。切换前先核清暂停、中断、排队和子进程情况。以下示例在每个检出的根目录运行一次，替换为同一绝对路径。

Configure each checkout locally with the **same** persistent Git checkout
root. On an existing workstation reuse the current queue owner. A fresh
workstation can choose the host checkout. Never create a new queue to work
around a paused queue or an uncertain lease.

```sh
git config --local wowgallery.queueRepository "/absolute/path/to/shared-checkout"
```

Run these commands from the host checkout. Choose `WOWGALLERY_LANE=a` or
`b` for one host worker. Two workers total may run on a workstation.
A device lease is exclusive across packages, serials and repositories.
A pause cancels waiting requests and lets the current owner finish safely.
Inspect interrupted jobs and their children. Never reclaim a lease by age.

```sh
dart scripts/dev_execution.dart prepare
python -I scripts/check_sdk_snapshot.py --peer ../wowgallery-plugins
dart scripts/dev_execution.dart plugins ../wowgallery-plugins
dart scripts/dev_execution.dart verify
```

`prepare` resolves the lockfile and regenerates localized strings, bundled
sources and host messages. Review any diff. `verify` checks formatting,
analysis, Flutter tests, native Android unit tests, Debug and unsigned
Release APKs and both isolation reports. The plugin command verifies a
separate checkout's locked dependencies, build, catalog and admission tests.
It never stages or publishes a catalog. Use a clean, trusted checkout.
Public CI uses separate hosted machines and read-only permissions.

After `prepare`, run `dart scripts/dev_execution.dart check-format` from the
host root for a quick, read-only check. It uses the same formatter options
and paths as `verify`. Full CI runs this check before Flutter analysis and tests.

## 真机 / Device

在准备、验证通过的干净提交上运行。配置 ANDROID_HOME，使用已授权设备序号。smoke 检查独立窗口、基础插件离线加载、后台引擎和合成 SQLite 写入。download-commit 检查提交失败、队列、翻页、设置及浏览位置。正式包只比较安装信息与 APK 摘要。失败即停止，禁止卸载、清数据、自动恢复或修改网络设置。

```sh
dart scripts/dev_execution.dart qa-build smoke
dart scripts/dev_execution.dart qa-run smoke SERIAL
dart scripts/dev_execution.dart qa-build download-commit
dart scripts/dev_execution.dart qa-run download-commit SERIAL
```

Only the registered profile targets with `wowgalleryQa=true` may use this
entry point. The driver checks the revision, APK digest and Android package
before installation. Preserve the protection receipt under `.qa/`. A failed
installation, changed production fingerprint or missing completion receipt
fails the candidate. Stop and investigate. Never uninstall, clear, repair or
replace production during acceptance. Keep network configuration unchanged.

## 最终签收 / Final acceptance

公开检查只证明实际运行的范围。签收前仍须在受控环境以同一宿主输入通过三组离线 AOT、历史签名目录兼容和受影响的受保护设备流程。记录两仓提交、测试、APK 摘要、正式包保护回执及未测项。缺少证据不得记作通过。源码、签发和上线分别决定。

The protected acceptance record must also cover the three offline AOT suites,
previous signed catalogs, and affected device navigation, browsing, media
and settings on the same executable inputs. A public run may explicitly
skip the signed snapshot when none was supplied. Keep that case outstanding
until a controlled run passes. Keep the existing activation and rollback
rules. Source verification grants no signing or deployment authority.
