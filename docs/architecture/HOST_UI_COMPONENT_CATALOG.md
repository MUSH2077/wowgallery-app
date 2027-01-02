# WowGallery Host UI Component & Primitive Catalog (Canonical Registry)

> **Audience**: Human contributors and AI coding agents working on `wowgallery-app`.
> **Mandatory Rule**: Before writing any UI widget for an entity, navigation bar, search bar, settings row, or direct-manipulation gesture, **check this catalog first**. You **MUST** reuse or extend the canonical component below — **never hand-roll a second page-local implementation**.

---

## 1. Anti-Duplication Rules (Hard Constraints)

1. **One Entity → One Canonical Widget**: Every recurring business entity (Creator, Work Card, Source Identity, Search Bar, Settings Group, Dialog, Toast) has exactly one canonical implementation. If a new screen needs a tighter or fuller presentation, **add a declarative `variant` enum value to the canonical widget** rather than writing a private `_buildXxx()` helper inside a screen.
2. **All UI Controls Must Honor Effective `SourceDescription`**: Never read raw plugin JSON directly in business views; always bind buttons/tabs/actions to the capability-projected `SourceDescription` so per-instance Read-Only Mode & capability switches automatically hide disabled controls.
3. **Direct Manipulation Over Modal Menus**: Reordering, removing, and resizing declarative UI items (source switcher orbs, card canvas elements, source bottom bar tabs) MUST use launcher-style long-press jiggle + top-right red `×` delete with confirmation + 2D shatter (`WowJiggleDeleteBadge` + `WowShatterBurst`) and magnetic drag-snap — never modal popup action sheets.
4. **2D Calm Symmetric Motion Only**: Do NOT introduce 3D transforms/perspective animations or exaggerated slide/bounce-back motions. Peer root switches use calm crossfade (`PrimaryNavigationViewport`), and pushed routes use short, subtle symmetric transitions (`wowBidirectionalRoute`).

---

## 2. Canonical Business Entity Widgets

| Entity / Concept | Canonical Component | File Path | Variants / Key Props | Covered Surfaces | Forbidden Pattern |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **作者条目 / 创作者项** | `WowCreatorTile` (`GalleryCreatorCard` alias) & `WowCreatorAvatar` | `client/lib/features/source_host/wow_creator_tile.dart` | `variant`: `card` / `detailRow` / `compactCard`; `canFollow`, `followSettings`, `workRef`, `revealActions` | 插件作者列表、单源搜索、全局聚合搜索、作品详情页、视频详情页 | 禁止在详情页/搜索页手写 `ListTile` 或 `ClipOval(SourceImage(...))` 拼作者行 |
| **创作者数据格式化** | `galleryCreatorDisplayName`, `galleryCreatorPublicIdentity`, `galleryCreatorCardMetrics` | `client/lib/features/source_host/gallery_creator_display.dart` | `isZh`, `instanceId`, `pluginId` | `WowCreatorTile`、`GalleryCreatorHeader` | 禁止直接读取 `creator['totalWorks']` 或拼接未经清洗的 `displayName` |
| **作品网格/瀑布流卡片** | `GalleryCardView` & `GalleryCardSliver` / `SourceWorkSliver` | `client/lib/shared/widgets/gallery_card_view.dart`, `client/lib/features/source_host/gallery_grid.dart`, `client/lib/features/source_host/gallery_card_fields.dart` | `layout`: `masonry` / `grid` / `image` / `list` / `post` / `timeline`；统一由 `galleryCardAllComponents` 驱动（核心字段 + 细粒度标签 `showPageCount` / `showRatingBadge` / `showAiBadge` / `showAnimationBadge` / `showSeriesBadge` + 插件 `work.card` 声明） | 首页混排、来源浏览、本地图库、浏览历史、搜索结果、系列弹窗、时间线、帖子流、浏览体验编辑页 | 禁止另建自定义作品网格、硬编码未入画布的卡片标签或重复角标/缩略图恢复逻辑 |
| **系列 / 合集入口条与弹窗** | `GallerySeriesBannerBar` & `showGallerySeriesSheet` | `client/lib/features/source_host/gallery_series_sheet.dart`, `client/lib/features/source_host/gallery_episode_picker.dart` | 统一细长横条点击弹出底部列表（复用 `SourceWorkSliver.mixed` + `GalleryOptionsButton.declarative`，`hostDisplay('series')` 默认 `list` 视图），兼容 `{series, items}` 与 `{records}` | 作品详情、视频合集选集、卡片系列标签、扩展区域 `series` 块、系列列表记录 | 禁止另开独立系列浏览页或另写合集列表项 |
| **来源主题头像** | `SourceIdentityIcon` / `SourceIdentityIcon.branding` | `client/lib/features/source_host/source_identity_icon.dart` | `size`, `circular`, `enabled`（基于 `wowgallery_avatar.png` 256px 动态着色） | 悬浮球轨道、插件与仓库、设置页、来源标签 | 禁止硬编码静态图标替代来源身份头像 |
| **来源身份/品牌标签** | `SourceIdentityTag`, `GallerySourceLabel` | `client/lib/features/source_host/source_branding.dart`, `client/lib/shared/widgets/gallery_source_label.dart` | `maxWidth`, `foreground`, `background` | `WowCreatorTile`、作品卡片、搜索结果 | 禁止手写无对比度校验的彩色 Chip |
| **入库与关注按钮** | `AuthorLibraryButton`, `WorkLibraryActions`, `GalleryFollowButton` | `client/lib/features/source_host/creator_library_actions.dart`, `host_library_actions.dart`, `gallery_catalog.dart` | `compact`, `enabled`, `settings`, `WorkLibraryActionsVariant.floatingDock`, `AuthorLibraryButton(floatingDock: true)` | `WowCreatorTile`、`GalleryCreatorHeader`、各类详情页右下角悬浮本机图库栏 | 禁止手写关注/收藏 RPC 按钮绕过 `InteractionJournal`，禁止在详情页重复放置内联本机图库条 |
| **长按单/多选预览框与操作栏** | `WorkSelectionHost` / `_SelectionStackPreviewOverlay` / `GalleryWorkPeekActionBar` | `client/lib/features/source_host/work_selection_overlay.dart`, `work_selection_deck.dart`, `external_entity_actions.dart` | 顶部右上角圆玻分享键 `card-preview-share`；底部统一玻璃操作条（移除 `host-star` 标星与底部重复 `share`，单选带「继续多选」，多选同列附带批处理动作） | 来源浏览、浏览历史、搜索结果、混合作者流 | 禁止单选/多选分别维护两套底部按钮规范或在底部栏放标星/分享 |

---

## 3. Canonical Navigation, Chrome & Search Primitives

| Role | Canonical Component | File Path | Notes |
| :--- | :--- | :--- | :--- |
| **来源根页动态底栏** | `SourcePrimaryPages` + `SourceBottomBarResolver` + `PrimaryNavigationViewport` | `client/lib/features/source_host/primary_navigation_pages.dart`, `source_bottom_bar_resolver.dart`, `primary_navigation_view.dart` | 解析 `1..5` 声明式槽位（`sec:` / `dst:` / `ent:`），自动隐藏空分区、仅 1 项隐藏底栏、无设置项时顶栏自动补 `⚙`；根页切换复用克制淡入淡出 `PrimaryNavigationViewport` |
| **本地四子页导航与分页** | `SourceLocalScope` + `SourceLocalScreen` | `client/lib/features/source_host/source_local_scope.dart`, `source_local_screen.dart` | `SourceLocalScope.tabs()` 复用可长按编排的 `WowEditorialTabStrip`（抖动红 `×` 隐藏 + 拖拽换位 + `+` 恢复，接入 `SourceTabBarStore`）；`SourceLocalScreen` 复用 `PrimaryNavigationViewport` 懒加载并隔离四子页 |
| **宿主/来源统一脚手架** | `SourceScaffold` & `WowNavigationScaffold` | `client/lib/features/source_host/source_widgets.dart`, `client/lib/shared/widgets/wow_navigation_bar.dart` | 统一 AppBar、悬浮/贴底导航栏、沉浸式左下/右下悬浮操作栏（`immersiveBottomLeft` / `immersiveBottomRight`）、零锁死设置兜底按钮 |
| **全局悬浮来源切换球** | `SourceSwitchOverlay` (`FloatingSourceOrb`) | `client/lib/features/source_host/source_switcher.dart` | 62dp 环绕卫星圆球 + 56dp 中心球、一体化按住即拖换位磁吸 + 抖动 `×` 粉碎删除；禁止在顶栏自绘来源切换器 |
| **顶栏胶囊搜索入口** | `WowPillSearchTrigger` | `client/lib/shared/widgets/wow_components.dart` | 携带 `heroTag`（全局 `kGlobalSearchHeroTag`、单源 `wow_source_search_<id>`），支持内嵌搜图入口 |
| **实时搜索输入框** | `WowSearchBar` | `client/lib/shared/widgets/wow_components.dart` | 用于全局搜索、单源搜索顶栏（共享 Hero）及设置页内联过滤 |
| **零浪费集成编辑栏** | `WowIntegratedScopeHeader` | `client/lib/shared/widgets/wow_hierarchy_rails.dart` | `SourceBrowser` L1+L2 自适应单行（`推荐 发现 │ 插画推荐 漫画推荐 推荐用户 +`，~38dp）及多频道/大字号自动双行回退；支持长按进入抖动编辑、拖拽换位、红 `×` 粉碎隐藏（联动 `SourceTabBarStore` 与 `SourceCapabilityPolicyStore`）、单一防锁死 `+` 与“完成”按钮 |
| **编辑排版频道条** | `WowEditorialTabStrip` | `client/lib/shared/widgets/wow_hierarchy_rails.dart` | 左对齐无框文字 Tab + 2D 弹簧底线指示条；原生支持长按抖动编辑、水平拖拽换位、右上角红 `×` 粉碎隐藏（`WowJiggleDeleteBadge` + `WowShatterBurst`）、零锁死 `minVisibleItems`、紧跟末项 `+` 与“完成”退出胶囊（用于 `SourceBrowser` L1、`SourceLocalScreen`、`GalleryCreatorPages`、声明式 Surface `tabs`） |
| **二级无框流体子轨** | `WowSubScopeRail` & `WowRailAddButton` | `client/lib/shared/widgets/wow_hierarchy_rails.dart` | L2 子栏目、作者分页子筛选与声明式 Surface `filter_bar`（柔和主题底丸、紧跟末项 `+`、原生支持长按抖动编辑/拖拽换位/红 `×` 隐藏与恢复） |
| **详情与作者页 TabBar** | `buildWowDetailTabBar` & `GalleryCreatorPages` | `client/lib/shared/widgets/wow_hierarchy_rails.dart`, `client/lib/features/source_host/gallery_creator_pages.dart` | 作品/漫画详情（作品/评论）复用 `buildWowDetailTabBar`；`GalleryCreatorPages` 由 `StatefulWidget` 持有 `TabController` 保持 `NestedScrollView` 与 `GalleryCreatorHeader` 常驻不重建（零闪烁），并复用可编辑 `WowEditorialTabStrip` |
| **紧凑分段药丸切换** | `WowSegmentedPillBar` | `client/lib/shared/widgets/wow_hierarchy_rails.dart` | 适用于少量独立切换选项组（左对齐紧凑版，不再作为 `SourceBrowser` 居中主头栏） |
| **声明式浏览选项弹窗** | `GalleryOptionsButton.declarative` / `GalleryOptionsSpec` / `WowOptionSectionCard` | `client/lib/shared/widgets/gallery_options_sheet.dart` | 按页面模板声明式裁剪筛选/排序/显示页签（无筛选或无排序自动隐藏），卡片化分组容器提升显著度 |
| **作品卡片动态取色** | `GalleryCardColorCache` / `harmonizeCardSurface` | `client/lib/shared/widgets/gallery_card_color.dart` | 纯 Flutter 256 项 LRU 缩略图主色提取，驱动 `cardStyle: dynamicColor` 与 `frostedOverlay` 模糊卡片 |

---

## 4. Canonical Settings, Motion & Direct-Manipulation Primitives

| Role | Canonical Component | File Path | Notes |
| :--- | :--- | :--- | :--- |
| **设置分组与条目** | `SettingsPageBody`, `SettingsGroup`, `SettingsMenuTile`, `SettingsValueRow`, `SettingsStatusBanner` | `client/lib/features/source_host/settings_template.dart` | 宿主设置与单源设置统一风格；所有搜索可达项包裹 `SettingAnchor` |
| **通用视觉组件** | `WowSurfaceCard`, `WowStatusBadge`, `WowEmptyState`, `showWowConfirmDialog`, `showWowToast` | `client/lib/shared/widgets/wow_components.dart`, `wow_toast.dart` | 统一卡片圆角、边框、空态、确认弹窗与 Toast 反馈 |
| **双向对称 2D 路由** | `wowBidirectionalRoute<T>` | `client/lib/shared/widgets/wow_motion_kit.dart` | 克制轻快进入 `180ms easeOutCubic` / 返回 `160ms easeInCubic`（peer 仅淡入淡出，push 仅微幅 `0.025` 位移），尊重减动效 |
| **桌面级抖动删除徽章** | `WowJiggleDeleteBadge` | `client/lib/shared/widgets/wow_motion_kit.dart` | 2D 微摆 + 右上角完整可点击红色 `×` 徽章（用于悬浮球、卡片画布、底栏编排） |
| **2D 粉碎消散动效** | `WowShatterBurst` | `client/lib/shared/widgets/wow_motion_kit.dart` | 18 碎片 380ms 重力消散（纯 2D） |
| **两段式浏览体验编辑器** | `BrowsingExperienceEditorScreen` → `CardCanvasEditorScreen` | `client/lib/features/source_host/browsing_experience_editor.dart` | 示例流双指缩放 + 双击卡片 Hero 进入单卡画布；支持全 6 种作品布局（`masonry` / `grid` / `image` / `list` / `post` / `timeline`）、3 种卡片样式、5 槽磁吸拖拽与插件 `work.card` 字段 |
| **插件内部底栏编排器** | `SourceBottomBarEditor` | `client/lib/features/source_host/source_bottom_bar_editor.dart` | 实时模拟底栏 + 抖动删除 + 磁吸换位 + 底部可用入口库 |

---

## 5. Canonical Hero & Shared-Element Continuity Rules

All Hero and shared-element flights MUST remain strictly 2D, honor `MediaQuery.disableAnimationsOf(context)`, and use unique scoped tags to prevent duplicate-tag crashes across stacked routes.

### Already Implemented (Mandatory Reuse — Do Not Wrap With a Second `Hero`)

| Transition Flow | Canonical Mechanism | File Path | Key Rules |
| :--- | :--- | :--- | :--- |
| **顶栏搜索胶囊 → 搜索页** | `WowSearchHero` (`kGlobalSearchHeroTag` / `sourceSearchHeroTag(instanceId)`) | `client/lib/shared/widgets/wow_components.dart` | 必须使用无交互 `flightShuttleBuilder` 占位，禁止把可编辑 `TextField`/`FocusNode` 同时挂进飞行 Overlay |
| **作品卡片 → 作品详情页** | `GalleryDetailTransition` + `GalleryDetailTransitionSurface` | `client/lib/features/source_host/gallery_detail_transition.dart` | 禁止在 `GalleryCardView` 外再套一层 Flutter `Hero`；宿主转场负责裁剪比例连续像素、R-18 遮罩、代理与会话失效校验 |
| **详情 / 作者图片 → 全屏查看器** | `GalleryViewerLink` + `GalleryViewerHandoff` | `client/lib/features/source_host/gallery_viewer_transition.dart` | 仅锚定被点击的单张媒体，排除邻近图片和 chrome |
| **浏览体验编辑器 → 单卡画布** | `Hero` | `client/lib/features/source_host/browsing_experience_editor.dart` | 保持纯 2D 双向对称进入/返回 |
| **创作者头像 → 作者主页头卡** | `CreatorAvatarHero` (`creatorAvatarHeroTag(instanceId, creatorId)`) + `CreatorRoutePreview` | `client/lib/features/source_host/wow_creator_tile.dart`, `gallery_creator_header.dart`, `creator_route_preview.dart`, `source_detail.dart`, `core/router.dart` | 同路由防重 claim；无论是否声明头图均统一采用有头图模板（`224dp` 槽位、头像固定左 `16dp` 跨边重叠）；`AssetRef` 优先以 `CreatorRef` 建键并用 `creatorAvatarDecodeWidth` 解码；`shuttleChild` 复用纯静态 `buildCreatorAvatarShuttle` 并包在 `Material(type: MaterialType.transparency)` + `ClipOval` 中；导航通过 `extra` 透传 `CreatorRoutePreview.capture(...)` 使 `SourceCreator` 首帧零全屏转圈渲染，并等路由动画结束后再挂载重型分页树，尊重减动效 |
| **插件身份图标 → 插件设置 / 外观 / 账号** | `SourceIdentityIcon(heroTag: sourceIdentityHeroTag(instanceId))` | `client/lib/features/source_host/source_identity_icon.dart`, `plugin_manager.dart`, `source_settings.dart`, `source_appearance_settings.dart` | 同路由防重 claim，飞行期保留 `ClipOval`/`ClipRRect` 圆角 |
| **设置内联搜索 → 设置搜索页** | `WowSearchHero` (`settingsSearchHeroTag` / `sourceSettingsSearchHeroTag(instanceId)`) | `client/lib/features/source_host/settings_search.dart`, `host_settings.dart`, `source_settings.dart` | 跳转统一走 `wowBidirectionalRoute` |
| **声明式 2D Surface** | `SurfaceRenderer` / `SurfaceScreen` / `SourceDeclarativeSurfaceHost` | `client/lib/features/source_host/surface/surface_renderer.dart`, `surface_screen.dart`, `source_surface_host.dart` | `search_header` 复用 `WowSearchHero` + `WowSearchBar`；`media_card` 与 `hero_header` 头像通过 `SurfaceImageBuilder` 绑定真实 `SourceImage` 并接入 `GalleryPreviewAnchor`；支持 1.5 屏自动预取（`shouldPrefetchNextPage`）、`ScrollCacheExtent.viewport(0.45)` 与刷新/翻页失败保留旧数据；`hero_header` 按钮 ≥48dp，跳转走 `wowBidirectionalRoute` |
| **以图搜图预览 → 裁剪页** | `GalleryPreviewAnchor` + `GalleryMediaHandoff.openForResult` | `client/lib/features/image_search/image_search_screen.dart`, `image_search_crop_screen.dart`, `image_search_home_screen.dart` | 无预览图或减动效时平滑回退 `wowBidirectionalRoute` |

### Standardized Hero Reuse Candidates (New / Updated Screens)

1. **壁纸编辑器及其他媒体二级入口 (`WallpaperClipEditorScreen` 等)**: 复用 `GalleryMediaHandoff` / `GalleryMediaHandoff.openForResult` 实现当前媒体画幅连续过渡（`SourceImageEditorScreen` 已接入）。
2. **声明式 Surface 作品详情预览直通**: 当 `SourceWorkDetail` 支持仅凭 `GalleryPreviewOrigin` 的无预加载过渡时，直接消费 `SourceDeclarativeSurfaceHost.onOpenMediaDetail` 传入的 `origin`。

---

## 6. Canonical Media Pipeline & Pagination Primitives

| Role | Canonical Primitive | File Path | Forbidden Pattern |
| :--- | :--- | :--- | :--- |
| **远端图片请求与渲染** | `SourceImage` + `SourceRegistry.media` / `SourceRegistry.peekCachedMediaSync` | `client/lib/features/source_host/source_widgets.dart`, `client/lib/plugins/source_media_cache.dart` | 禁止使用 `Image.network`、`NetworkImage` 或绕过 `SourceRegistry` 的并行 HTTP 图片加载 |
| **创作者路由首帧预览** | `CreatorRoutePreview` + `creatorAvatarDecodeWidth` | `client/lib/features/source_host/creator_route_preview.dart` | 禁止在 Hero 目标路由首帧只渲染全屏 `CircularProgressIndicator`，或以 `WorkRef` 抢占头像缓存键 |
| **分页状态机与预取** | `PagedMediaFeedController<T>` + `shouldPrefetchNextPage` | `client/lib/core/paged_feed_controller.dart` | 禁止在业务页面手写零散游标/去重/空页节流循环，或刷新/翻页失败时清空已有列表 |
| **滚动预渲染缓冲** | `ScrollCacheExtent.viewport(0.45)` | `source_browser.dart`, `surface_renderer.dart` | 禁止无缓冲或随意硬编码超大像素预缓存 |
| **自动化护栏** | `reuse_guardrails_test.dart` | `client/test/architecture/reuse_guardrails_test.dart` | 禁止提交违反以上管线/Hero/文档去硬编码规则的改动 |
