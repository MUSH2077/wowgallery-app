# WowGallery Host Capability Catalog, Declarative Spec & Plugin Development Workflow

> **Audience**: Contributors and AI agents extending the WowGallery host (`wowgallery-app`) or authoring plugins (`wowgallery-plugins`).
> **SDK Compatibility**: Current SDK version is defined in `packages/source_plugin_sdk/pubspec.yaml` and verified across host and plugins via `python -I scripts/check_sdk_snapshot.py --peer ../wowgallery-plugins`. All host-side policies and editors extend the host layer without breaking existing plugins.

---

## 1. Host Capability & Store Catalog (Already Implemented — Do Not Rebuild)

| Subsystem | Canonical Class / Store | File Path | Persistence / Scope | What It Provides |
| :--- | :--- | :--- | :--- | :--- |
| **插件包与仓库管理** | `PluginPackages`, `PluginRepositories`, `DistributionPolicy` | `client/lib/plugins/plugin_packages.dart`, `plugin_repositories.dart`, `distribution_policy.dart` | 本地包目录 + 签名校验 | `.wgp` 解包（支持 `d4rt` 与 `js-0.1` QuickJS）、Ed25519 发布者指纹固定、官方仓与自定义仓 |
| **来源实例与凭据存储** | `SourceStore`, `SourceSecrets` | `client/lib/plugins/source_store.dart` | SharedPreferences + SecureStorage | 实例 CRUD、安全凭据隔离、悬浮球顺序 `switcherOrder` |
| **实例粒度能力策略与投影** | `SourceCapabilityPolicyStore`, `SourceCapabilityProjector` | `client/lib/plugins/source_capability_policy.dart` | `wowgallery_instance_capability_policy_v1`（按 `instanceId`） | 一键只读模式、10 个语义能力域、单操作与单分区开关；在 `_SourceDescriptionCoordinator` 自动裁剪输出有效 `SourceDescription` |
| **运行时双层拦截** | `_SourceOperationExecutor`, `SourceHostBridge`, `SourceDownloads` | `source_operation_executor.dart`, `host_bridge.dart`, `source_downloads.dart` | 运行时内存强拦截 | 禁止已关闭操作/分区执行；只读模式拦截非 `GET/HEAD/OPTIONS` HTTP 写请求与上传（保留 OAuth 认证刷新）；`media_download` 联动 `SourceMediaPolicy` |
| **插件内部声明式底栏** | `SourceBottomBarStore`, `SourceBottomBarResolver` | `source_bottom_bar_policy.dart`, `source_bottom_bar_resolver.dart` | `wowgallery_source_bottom_bar_v1`（按 `instanceId`） | 1..5 声明式底栏槽位（`sec:` / `dst:` / `ent:`）、智能隐藏空分区、随能力策略自动裁剪、无设置项时顶栏自动补 `⚙` |
| **声明式分页栏布局存储** | `SourceTabBarStore`, `SourceTabBarLayout` | `client/lib/plugins/source_tab_bar_policy.dart` | `wowgallery_source_tab_bar_v1`（按 `(instanceId, scope)`） | 持久化 `browse:dest`、`browse:entry`、`local:tabs`、`creator:tabs`、`creator:variants` 顺序与隐藏项；自动保留新增插件声明项并强制 `minVisible` 零锁死 |
| **来源默认首页设置** | `SourceDefaultHomeSettings`, `SourceStartHomeConfig`, `resolveStartHome` | `source_default_home_settings.dart`, `surface/source_surface_host.dart` | `instance.config`（`startDestination` / `startEntry` / `startSurface`） | 按实例设置默认启动栏目、直达入口或插件通过 `renderSurface` 声明的独立首页，能力禁用或移除时安全回退 |
| **来源外观与主题色头像** | `PluginAppearanceStore`, `SourceIconCache` | `client/lib/plugins/plugin_appearance_store.dart`, `client/lib/core/source_icon_tint.dart` | `<pluginRoot>/avatars/` + `wowgallery_avatar.png`（256px） | 基于品牌主题色动态重着色角色头像与用户自定义头像，首帧同步零闪烁 |
| **分层边界与包准入校验** | `validateSourcePackageAdmission`, `layer_boundaries_test.dart`, `reuse_guardrails_test.dart` | `client/lib/plugins/source_registry.dart`, `client/test/architecture/layer_boundaries_test.dart`, `client/test/architecture/reuse_guardrails_test.dart` | 准入校验 + 架构单测 | `shared/` 零依赖 `plugins/` 与 `features/`，`plugins/` 零依赖 `shared/` 与 `features/`；阻止 `Image.network` / `NetworkImage` 与文档硬编码 SDK 补丁版本；强制复用 `CreatorRoutePreview`、`SurfaceImageBuilder` 与 `PagedMediaFeedController`；内容源包准入拒绝悬空浏览导航及非法 `surfaces` 映射，合法无图库搜图服务正常放行 |
| **统一媒体同步热缓存** | `SourceRegistry.peekCachedMediaSync` + `_cachedByLocator`（头像域）+ `SourceImage(gaplessPlayback: true)` | `client/lib/plugins/source_media_cache.dart`, `client/lib/plugins/source_registry.dart`, `client/lib/features/source_host/source_widgets.dart` | 内存热缓存 + 权限校验 | 默认纯内存 O(1) 热命中（`verifyDisk: false`，避免 UI 线程同步磁盘 `stat()`），首帧渲染并保持 `gaplessPlayback`，头像按 `(mediaKey, locator)` 二级索引去重且不跨实例/不跨普通作品资产 |
| **统一分页与声明式图片桥接** | `PagedMediaFeedController<T>`, `shouldPrefetchNextPage`, `SurfaceImageBuilder` | `client/lib/core/paged_feed_controller.dart`, `client/lib/features/source_host/surface/surface_renderer.dart`, `client/lib/features/source_host/surface/source_surface_host.dart` | 通用控制器 + 渲染桥接 | 统一游标去重/防死循环/空页节流/失败保留旧数据与 1.5 屏自动预取；声明式 Surface 封面与头像统一委托 `SourceImage` |
| **声明式布局与 Surface** | `resolveDeclarativeDisplayOverrides`, `SourceSurfaceHost` | `gallery_declarative_layouts.dart`, `surface/source_surface_host.dart` | 插件 `presentation` 字段 | 布局预设（不覆盖用户手动设置）与 2D 声明式插件独立界面宿主 |
| **跨站作者库与映射** | `CreatorLibraryStore`, `CreatorLibraryService` | `creator_library.dart`, `creator_library_service.dart` | SQLite + 前台串行队列 | 多来源作者聚合、支持匿名/在线 `discoverCreatorLinks` 跨站身份映射 |
| **媒体画质与播放引擎** | `SourceMediaPolicy`, `PlaybackCapabilities` | `source_media_policy.dart`, `playback_capabilities.dart` | Media3 + libmpv 双引擎 | 媒体用途控制（`preview/download/offline/edit`）、DASH/MKV/ASS 回放回退 |

---

## 2. Declarative Capability Domains (Per-Instance Policy Contract)

When adding a new plugin operation or host feature, classify it into the matching `CapabilityDomain` in `client/lib/plugins/source_capability_policy.dart`:

1. `remote_write` — All mutating operations (`requiresIsolatedExecution`), `interactions`, `externalActions.submit`, `boundActions(writes=true)`, `commentEditor`. **Locked OFF when `readOnly == true`.**
2. `browse_feed` — `browse` and `entries`.
3. `search` — `search`, `searchSuggestions`, `trendingTags`, `relatedTags`, `tagAliases`, `tagImplications*`.
4. `comments_read` — `comments`, `commentReplies`, `commentFeed`.
5. `creator_profile` — `creator`, `getCreator`, `creatorWorks`, `creatorVideos`, `creatorBookmarks`, `creatorFavorites`.
6. `creator_mapping` — `discoverCreatorLinks`, `resolveCreator`, `creatorIntegration.discoveryOperation` (works anonymously when plugin supports it, even under `readOnly == true`).
7. `mixed_participation` — `creatorIntegration.streams`, `followingUsers`, `followingCreators`, `followingGroups`, `subscriptions`.
8. `relations_wiki` — `related`, `series`, `pool*`, `parentWork`, `childWorks`, `pgcSeason`, `wiki`, `commentary`, `notes`, `annotations`.
9. `media_download` — Download & offline save via `SourceMediaPolicy` (`preview` always remains allowed).
10. `personal_remote` — Remote `personal` / `activity` destinations and bookmark/folder reads.

**Lifecycle Exemption**: `describe`, `accountInfo`, `beginAuth`, `completeAuth`, `refreshAuth`, `signOut`, `revokeAuth`, and declared `auth.refreshOperation / identityOperation / statusOperation` are never blocked by capability policies so signed-in read-only instances remain healthy.

---

## 3. Declarative Source Bottom Bar Contract

- Every source instance resolves its internal bottom bar exclusively through `SourceBottomBarResolver.resolve(effectiveDescription, config)`.
- **Smart Default**: Only renders `browse / activity / personal` sections that actually have valid destinations in `effectiveDescription`, plus `local` and `settings`.
- **Promotable Slots**: Users can pin any plugin-declared `SourceDestination` (`dst:<id>`) or browse entry (`ent:<id>`) directly onto the bottom bar (max **5** tabs).
- **Zero-Lockout Invariant**: Removing `sec:settings` from the bottom bar automatically surfaces a top-right `Icons.settings_outlined` action button in `SourceScaffold`. Leaving `<= 1` tab automatically hides the bottom bar.

---

## 4. End-to-End Plugin Development Workflow (Host + Plugins Repos)

When authoring or updating a plugin (preferred runtime: **`js-0.1`** in `wowgallery-plugins`; legacy `d4rt` plugins remain supported):

1. **Read Contracts First**:
   - Host UI & Capabilities: `docs/architecture/HOST_UI_COMPONENT_CATALOG.md` and this document.
   - Plugin Protocol & CLI: `../wowgallery-plugins/PLUGIN_CONTRACT.md`, `../wowgallery-plugins/docs/llms-full.txt`, and `../wowgallery-plugins/skills/wowgallery-plugin-dev/SKILL.md`.
2. **Design Declaratively (Do Not Create Redundant Read-Only Forks)**:
   - Author **one** canonical plugin per site. Declare read vs write operations cleanly (`operations`, `interactions`, `boundActions`, `commentEditor`, `navigation.destinations`, `entries`).
   - Users toggle Read-Only Mode or individual capabilities per instance in the host — do not split a separate `*-read` plugin solely to suppress writes.
   - **Hero & Shared-Element Continuity**:
     - Layer 1 plugins automatically inherit host Hero & shared-element transitions (`WowSearchHero`, `GalleryDetailTransition`, `GalleryViewerLink`) **only if** they emit stable, list-unique `work.id` / `asset.id` / `creator.id` and accurate media `width`/`height` (or `aspectRatio`).
     - Layer 2 `js-0.1` declarative surfaces MUST provide stable unique `itemId` and accurate `cover.aspectRatio` on `media_card` / `hero_header` and MUST NOT attempt custom animation hacks.
3. **Scaffold, Validate & Smoke-Test (`wowgallery-plugins`)**:
   - Scaffold from `templates/js-0.1/` via `tooling/js-sdk` CLI (`npm run create`, `npm run validate`, `npm run smoke`, `npm run pack`).
   - Verify `dart scripts/build_source_plugins.dart --check` & `dart scripts/catalog_contract.dart` for Dart plugins.
4. **Integrate & Verify in Host (`wowgallery-app`)**:
   - Never mutate `packages/source_plugin_sdk` without an explicit SDK version bump; verify via `python -I scripts/check_sdk_snapshot.py --peer ../wowgallery-plugins`.
   - Ensure all UI changes reuse canonical widgets from `HOST_UI_COMPONENT_CATALOG.md`.
   - Run `dart format`, `flutter analyze --no-pub`, unit/widget tests, `python -I scripts/check_leaks.py --staged`, and split-ABI `arm64-v8a` QA APK size gate (`<= 38 MiB`) + live QA verification (never modifying production `io.wowgallery.wowgallery`).

---

## 5. Declarative Actions & Creator Page Placement Contract (`DECL-03`)

- **Hidden Combo Targets (`actions[].hidden` + `longPressAction`)**:
  - When an action bar item declares `longPressAction: "<targetId>"` (for example, holding Like to trigger a multi-action combo), the referenced `<targetId>` action MUST explicitly declare `hidden: true` so it does not render as a duplicate standalone button.
  - Enforced by `scripts/catalog_contract.dart` in `wowgallery-plugins`.
- **Creator Page Placement (`creator.pages[].placement`)**:
  - Creator relation/list pages (`creatorFollowing`, `creatorFans`, `followingCreators`, `creatorFollowers`) MUST explicitly declare `placement: "profile"` so they render inside the Profile sub-tab instead of adding top-level creator tabs.
  - Note: `_profileCreatorOperations` in `client/lib/plugins/source_browse_policy.dart` exists strictly as a backward-compatibility fallback for previously installed older plugins; all source plugins in `wowgallery-plugins` MUST declare `placement: "profile"` explicitly (enforced by `scripts/catalog_contract.dart`).
