# WowGallery 下一代架构演进工单总览（`to-ticket`）

> 基于现有 `wowgallery-app`（`v0.4.0+5`）与 `wowgallery-plugins`（SDK `1.24.0`）双仓渐进演进。

## 已确认架构决策

1. **演进方式**：基于 `wowgallery-app` + `wowgallery-plugins` 增量演进，保留现有核心代码、测试、签名发布链与 11 个已验证插件。
2. **包体目标**：通过分 ABI、开启 APK `.so` 压缩（`useLegacyPackaging = true`）、R8 裁剪、资产压缩与体积门禁，将单架构 `arm64-v8a` APK 从当前的 **181.85 MB（三架构未压缩 Fat APK）** 压缩至 **≤ 30 MB**（接入裁剪版 `libmpv` 后 **≤ 36 MB**）。
3. **插件运行时（方案 A · 双轨平滑演进）**：保留现有 `d4rt` 向下兼容已发布的 `.wgp` Dart 插件；抽象统一插件运行时接口，引入 **Android QuickJS (FFI) + iOS JavaScriptCore (FFI)** 作为新一代高稳定、带内存/超时硬熔断的 JS 插件引擎。
4. **数据源声明式独立界面**：在现有 `source_presentation.dart` 基础上演进为 **「Data-First + Optional Declarative Surface」双层契约**——数据源插件必选实现标准数据协议，并可按需声明独立界面（ViewSpec + ActionSpec），由宿主 Flutter `SurfaceRenderer` 统一原生渲染。
5. **视觉与动效（无 3D）**：暂不引入 3D 效果，聚焦 2D GLSL Fragment Shader（玻璃折射、分级边缘渐进模糊、封面光晕、2D 揭示转场）、莫奈动态取色、弹簧物理与同容器 FLIP 插值。
6. **媒体播放（双引擎）**：保留现有 Android `Media3 / ExoPlayer` + iOS `AVPlayer` 作为低功耗硬解主引擎，新增精简裁剪版 `libmpv` 作为 MKV / FLV / 外挂 ASS 字幕与异常格式兜底引擎，配合本地回环流代理 `proxy()`。
7. **AI-First 插件生态**：提供零依赖 Node.js 20+ CLI、官方模板库、`llms.txt` / `llms-full.txt` 与标准 Agent Skill。

---

## 依赖拓扑

```mermaid
flowchart LR
    E1["Epic 1: 包体与分 ABI<br/>T-01 ~ T-03"]
    E2["Epic 2: 双轨稳定插件运行时<br/>T-04 ~ T-07"]
    E3["Epic 3: 声明式独立界面<br/>T-08 ~ T-10"]
    E4["Epic 4: 2D Shader 与动效<br/>T-11 ~ T-13"]
    E5["Epic 5: 双引擎播放与零拷贝<br/>T-14 ~ T-15"]
    E6["Epic 6: llms-full.txt & Skill<br/>T-16 ~ T-18"]

    E1 --> E2 --> E3 --> E6
    E1 --> E4 --> E3
    E2 --> E5
```

---

## 工单进度表

| ID | 标题 | Epic | 涉及仓库 | 依赖 | 状态 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| [T-01](T-01.md) | 建立 APK 体积基线分析工具与 CI 门禁 | Epic 1 | `wowgallery-app` | — | `done` |
| [T-02](T-02.md) | Android 分 ABI、`.so` 压缩、R8 裁剪与资源瘦身 | Epic 1 | `wowgallery-app` | T-01 | `done` |
| [T-03](T-03.md) | 图标与静态资产轻量化、字体外置/子集化与图标树摇 | Epic 1 | `wowgallery-app` | T-01 | `done` |
| [T-04](T-04.md) | 抽象双轨插件引擎接口与 JS 插件协议 v0.1 | Epic 2 | `wowgallery-app` / `wowgallery-plugins` | T-02 | `done` |
| [T-05](T-05.md) | 双端隔离 JS 运行时（Android QuickJS + iOS JSC） | Epic 2 | `wowgallery-app` | T-04 | `done` |
| [T-06](T-06.md) | 7 组 `host.*` 桥接与 16 MiB 纯内存零拷贝 LRU 缓存 | Epic 2 | `wowgallery-app` | T-05 | `done` |
| [T-07](T-07.md) | 本地回环 HTTP 流代理 `proxy()`（Range / M3U8 / 解密） | Epic 2 | `wowgallery-app` | T-06 | `done` |
| [T-08](T-08.md) | 升级声明式独立界面协议（`surface.schema.json` + ActionSpec） | Epic 3 | `wowgallery-app` / `wowgallery-plugins` | T-04 | `done` |
| [T-09](T-09.md) | 实现 Flutter 宿主 `SurfaceRenderer` 虚拟化渲染引擎 | Epic 3 | `wowgallery-app` | T-08, T-11 | `done` |
| [T-10](T-10.md) | 打通插件独立页面路由、隔离 WebView 鉴权与异常熔断 | Epic 3 | `wowgallery-app` | T-09 | `done` |
| [T-11](T-11.md) | 设备 GPU 分级（Tier 0/1/2）与动态取色主题升级 | Epic 4 | `wowgallery-app` | T-01 | `done` |
| [T-12](T-12.md) | 核心 2D GLSL Fragment Shader 套件（无 3D） | Epic 4 | `wowgallery-app` | T-11 | `done` |
| [T-13](T-13.md) | 可打断弹簧动效、同容器 FLIP 插值与零离屏抓图优化 | Epic 4 | `wowgallery-app` | T-11 | `done` |
| [T-14](T-14.md) | 视频双引擎调度（Media3/AVPlayer 主引擎 + 精简 `libmpv` 兜底） | Epic 5 | `wowgallery-app` | T-02, T-07 | `done` |
| [T-15](T-15.md) | 全局音频会话与本地原位零拷贝目录关联加固 | Epic 5 | `wowgallery-app` | T-07 | `done` |
| [T-16](T-16.md) | 零依赖 Node.js 20+ 插件 CLI 与真机对齐 Host 模拟层 | Epic 6 | `wowgallery-plugins` | T-06, T-08 | `done` |
| [T-17](T-17.md) | 官方示范模板库（纯数据 / 声明式主页 / 代理协议）与单测 | Epic 6 | `wowgallery-plugins` | T-16 | `done` |
| [T-18](T-18.md) | 自动生成 `llms.txt` / `llms-full.txt` 与标准 Agent Skill 包 | Epic 6 | `wowgallery-plugins` | T-17 | `done` |

---

## Phase 2 工单进度表（主播放页 MKV/ASS + 前端交互重构 + 声明式全面升级）

| ID | 标题 | Epic | 涉及仓库 | 依赖 | 状态 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| [T-19](T-19.md) | 主视频播放页接入 `DualVideoEngineRouter` + `MpvVideoEngine` 与真实 MKV/ASS 样片真机验收 | Phase 2 | `wowgallery-app` | T-14 | `done` |
| [T-20](T-20.md) | 图片详情页瘦身（仅漫画显示阅读设置）与纯内嵌搜图重构 | Phase 2 | `wowgallery-app` | — | `done` |
| [T-21](T-21.md) | 侧边收纳「全局来源悬浮球」、点击展开切源面板与顶部黑边清理 | Phase 2 | `wowgallery-app` | — | `done` |
| [T-22](T-22.md) | 顶部通栏长条搜索框、Hero 平滑过渡、全局搜索重构与联想来源 Bug 修复 | Phase 2 | `wowgallery-app` | T-21 | `done` |
| [T-23](T-23.md) | 宿主声明式 Chrome 与 5 大 `layoutPreset` 渲染引擎收口 | Phase 2 | `wowgallery-app` | T-22 | `done` |
| [T-24](T-24.md) | 详情页声明式区块收敛与 `SurfaceScreen` 正式接入源路由 | Phase 2 | `wowgallery-app` | T-23 | `done` |
| [T-25](T-25.md) | 全面补齐既有内容插件的声明式前端配置 | Phase 2 | `wowgallery-app` / `wowgallery-plugins` | T-24 | `done` |
| [T-26](T-26.md) | Phase 2 全量回归、Pixel 9 Pro 真机 `v4` 验收与本地提交整理 | Phase 2 | 双仓 | T-19..T-25 | `done` |
