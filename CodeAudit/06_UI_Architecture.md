# 06 · UI 架构审计

> 关联问题：ARCH-01、ARCH-02、UI-02 ~ UI-07、PERF-11、PERF-02、PERF-14。  
> 重点：SwiftUI 状态管理、View 层级、组件职责、页面复用、iPhone/iPad 适配、Dynamic Type、可测试性。

> 实施状态（2026-12-10）：UI-02 / 03 / 04 / 05 / 06 / 07 已修；ARCH-02 已拆出 5 个辅助类型，播放器/推荐 model/我的页仍未整体拆分。

## 1. 当前 View 树

```
HongGuoApp (Scene)
 └─ HGRootView
     ├─ .task accountStatus / keepAlive
     ├─ HGRootRouter  (dead)
     ├─ HGPlayerHost(content:)
     │   ├─ NavigationStack
     │   │   └─ HGFeedView  (root, 797 行)
     │   │       ├─ GeometryReader → HStack
     │   │       │   └─ ZStack
     │   │       │       ├─ ScrollView(.vertical) + LazyVStack
     │   │       │       │   └─ HGPlayerScreen(feedSession:)  (每部一页，仅当前页有 session)
     │   │       │       ├─ overlayPreferenceValue(HGFeedChromeKey)
     │   │       │       └─ fullPlayerOverlay
     │   │       │           └─ HGPlayerScreen(handoff:/request:)
     │   │       ├─ fullScreenCover → HGPlayerHost { NavigationStack { HGSearchView } }
     │   │       ├─ fullScreenCover → HGPlayerHost { HGMineView }
     │   │       └─ navigationDestination → HGDetailView(series:)
     │   └─ (player overlay if request)
     ├─ fullScreenCover(demo) → HGPlayerScreen  (DEBUG)
     └─ fullScreenCover(router.player)  (dead)
```

播放器页面（`HGPlayerScreen`，1899 行）内部：

```
GeometryReader
 └─ ZStack
     ├─ pager
     │   ├─ feed: GeometryReader → pageView(index)
     │   └─ full: ScrollView + LazyVStack(episodes) + scrollPosition
     ├─ 右侧 panel（评论 / 详情）
     ├─ sheet(showMore) / sheet(showEpisodes)
     └─ overlay(toast/hint)
```

## 2. 状态管理评估

### 2.1 做得好的部分

- `HGPlaybackSession` / `HGFeedModel` / `HGLibrary` 使用 `@Observable`，并对内部实现大量 `@ObservationIgnored`，避免不必要观察。
- 播放进度被拆到 `HGProgressBar` / `HGProgressRing` / `HGDanmakuHost` / `HGWatchedProbe` 小视图，`HGPlayerScreen.body` 不直接读 `session.position`，这是正确的性能设计。
- 播放器菜单栏通过 `HGFeedChromeKey` preference 从滚动页抽到外层固定层，避免滚动时按钮跟手；这是有价值的架构决策。
- `HGSeriesCache` 用并发任务合并（in-flight）避免详情页重复请求。

### 2.2 问题

#### ARCH-01 · 环境闭包导致依赖失效警告（P2）

- **位置**：`HongGuo/App/HongGuoApp.swift:49-54,137-162`、`HongGuo/UI/HGDetailView.swift:100`、`HGSearchView.swift:261`、`HGMineView.swift:85`
- **代码**：
  ```swift
  @Entry var hgPresentPlayer: (HGPlayerRequest) -> Void = { _ in }
  ```
- **分析**：`@Entry` 存储不可比较的闭包；编译器警告“Storing a closure in @Entry may invalidate dependents on every update”。`HGPlayerHost` 每次 body 更新都会生成新的 `present` 闭包，环境值变化会 invalidation 读取该值的详情/搜索/我的视图，即使播放器并未打开。`HGPlayerHost` 位于根上，推荐流插入新条目可能触发其 body 更新，从而让全套页面重新求值。
- **建议**：用 `@Observable` 的 `HGPlayerRouter` 对象/环境值（引用稳定，属性变化才通知），或把 present 包成 `@Observable` class；避免在环境里存闭包。
- **风险**：播放器呈现/关闭的调用链变化；需要回归搜索/我的/详情三入口。
- **验证**：SwiftUI 视图 body 计数（真机 Instruments）；打开/关闭播放器；确认无重复 present。

#### ARCH-02 · 巨型 View / 状态爆炸（P2）

| 文件 | 行数 | 主要职责 | 建议拆分 |
|---|---:|---|---|
| `HGPlayerScreen.swift` | 1899 | 播放器布局、手势、面板、弹层、更多、评论、详情、选集、手势提示、环境值、A11y、辅助视图 | `PlayerContainerView` / `PlayerPager` / `PlayerChrome` / `PlayerPanels` / `PlayerSheets` / `PlayerOverlays` |
| `HGEpisodePlayer.swift` | 986 | 播放会话、AVPlayer、锁屏、音频、统计、弹幕、预取、进度、历史、画中画、后台 | `HGPlaybackEngine` / `HGRemotePlayback` / `HGStatsLoader` / `HGDanmakuController` / `HGProgressRecorder` |
| `HGMineView.swift` | 1009 | 账号头、快捷入口、四个书架、管理、iPad 分栏、登录、设置、关于 footer、缓存大小 | `HGMineHeader` / `HGMineShelves` / `HGMineSidebar` / `HGLoginSheet`（已分）/ `HGSettings`（已分） |
| `HGFeedView.swift` | 797 | 推荐池、账号模式、预取、存货、gesture/chrome、full overlay、demo hooks | `HGFeedPool` / `HGFeedPrefetchController` / `HGFeedViewController` / `HGFeedStockStore` |

- **状态数量**：`HGPlayerScreen` 约 30 个 `@State`（showComments/showEpisodes/showMore/moreSub/detailShown/clean/pagerMoving/seeking/...），多个布尔可能互斥；容易出现“两个面板同时为 true”的非法状态。
- **建议**：将互斥面板收敛为 `enum Pane { none, comments, detail }`，将 sheet 收敛为 `enum Sheet { none, more(MoreSub), episodes }`；把“是否显示”与“为什么显示”分离。
- **风险**：状态重构会改变动画/转场；需要逐场景 UI 测试。不要一次重写，先抽子视图再改状态模型。

#### PERF-11 · 详情 body 观察播放进度（P2）

- 见 02。UI 层根因是 `HGDetailBody` 在 body 里读 `library.progress`，导致播放时整个网格重建；应把“续播按钮/当前集高亮”拆成子视图。

## 3. iPad 适配审计

### 3.1 已实现

- `HGMineView` 用 `NavigationSplitView` 做设置式分栏；iPad 截图正常（侧栏 + 详情）。
- `HGPlayerPaneMetrics` 在宽度 ≥700 时把评论/详情做成右侧 pane，视频缩窄；`HGDetailView` 最大可读宽度 720；搜索瀑布流按宽度自适应列数。
- `HGFeedView` 在 iPad regular 下用 `wideFeedChrome`，菜单在右侧底部；视频铺满，信息在左下；截图正常。
- 横屏/竖屏、iPhone/iPad 的 `HGOrientation` 通过 AppDelegate 控制；iPad 全方向放开。
- `HGLayout.contentMaxWidth = 1080`，避免 iPad 列表无限拉伸。

### 3.2 问题

#### UI-02 · 从搜索/我的打开的完整播放器不使用宽屏 chrome（P2）

- **位置**：`HGPlayerScreen.swift:744-751`、`HGPlayerScreen.swift:154-174`
- **逻辑**：`chrome(_:)` 仅在 `hSize == .regular && (feed != nil || wideOverlay)` 时走 `wideFeedChrome`。搜索/我的/详情入口的 `HGPlayerScreen(request:)` 默认 `wideOverlay = false`，`feed == nil`，因此 iPad 上也走 `regularChrome`（手机布局：右下 rail、左下信息）。
- **影响**：同一台 iPad 上，从推荐流“看全集”和从搜索/我的开始播放，布局不同；README 宣称“完整 iPad 适配”，但播放器入口不一致。
- **建议**：把“是否宽屏”从“入口”改为“可用宽度 + 设备”；提供 `HGPlayerLayoutMode`，所有入口一致；或明确 product decision。
- **风险**：推荐流/搜索/我的三入口的关闭按钮位置、返回到哪里都会变；需要 UI 测试。
- **验证**：iPad 四入口截图；`hg.player.close`/search/mine 可达性。

#### UI-03 · 详情面板强制 dark（P2）

- 见 03。位置 `HGPlayerScreen.swift:684-700`。建议统一全局外观；文档已声明面板跟随外观。

#### UI-05 · Dynamic Type 布局问题（P2，已实测）

- **截图证据**：`testLightAccessibilityMineAndSettings`（Accessibility L）：
  - 推荐页 `HGPlayerScreen.info` 的“漫剧 · 第 1 集”与“885.0w次播放”在同一 `HStack` 且没有换行/优先级，文字重叠；
  - 我的页 `quickRow` 的四个卡片固定 86×50，副标题“0 部 / 登录 / 清理 / 主题 /”被裁切；
  - 底部 GitHub 文本正常换行，但整体信息密度高。
- **位置**：`HGPlayerScreen.swift:1055-1084`（info）、`HGMineView.swift:365-394`（quickRow/quickLabel）、`HGPlayerScreen.swift:792-829`（wideInfo）。
- **根因**：固定宽高 + 多个 Text 横向并排 + 不限制行数；`HGFont` 使用语义字号，但容器没有自适应。
- **建议**：
  - 信息行改为 `ViewThatFits` 或 `VStack`，播放量单独一行；
  - 快捷入口用 `minWidth` + `fixedSize(horizontal:false, vertical:true)`，高度自适应；
  - 在 Accessibility 大小下切为单列/两列；
  - 添加 UI 测试断言无重叠（frame intersection）。
- **风险**：大字号下页面变长；iPad 宽屏可保持横排。
- **验证**：Accessibility L/XXXL 截图；VoiceOver 阅读顺序；iPhone SE。

#### UI-06 · iPad 侧栏选中样式（P3）

- 见 03。`HGMineView.swift:220-247`。截图见审计附件（`ipad-mine-settings`）。建议使用系统 selection/capsule。

#### UI-07 · 点击目标 < 44pt（P3）

- 见 03。全局问题；建议用 `.contentShape`/最小高度扩展，不改视觉。

## 4. 组件复用与职责

| 组件 | 复用情况 | 建议 |
|---|---|---|
| `HGCover` / `HGCachedImage` | 全 App 使用 | 增加缩略图尺寸、失效取消；见 PERF-05 |
| `HGBigCard` | 搜索瀑布流使用 | 与 Mine grid 卡片相似但尺寸不同；可抽 `HGSeriesCard` 的封面/角标/标题子视图 |
| `HGEpisodeSheet` | 完整播放器/推荐流使用 | 与详情季 chip 栏重复；见 DUP-08 |
| `HGCommentPanel` | iPad pane + iPhone sheet | 同一组件承载两种容器，参数较多但合理；建议把 pane/sheet 的 frame/gesture 外置 |
| `DDActionRail` | 播放器右栏 | 设计良好；宽/窄尺寸参数化 |
| `HGSettingRow` | 设置/关于 | 设计良好 |
| `HGButtonStyle` 等 | 未使用 | 见 DEAD-01；先决定是否迁移 |
| `HGStateView` | 未使用 | 可替代各页临时 `ContentUnavailableView/ProgressView`，但迁移会改 UI |

## 5. 可测试性与可维护性

- **优点**：大量 `accessibilityIdentifier`，UI 测试可定位；播放器有 `hg.player.surface` 的 `playing-N`/`pos=` 状态；iPad 有专门测试文件。
- **问题**：
  - 没有 ViewModel 单元测试；`HGFeedModel`/`HGPlaybackSession`/`HGSeriesCache` 的关键逻辑（候选、进度、缓存）只能靠 UI/真机。
  - 测试依赖真实网络和真实剧集 ID；服务端变动会让测试失败。
  - `sleep()` 等待和 `waitForExistence` 超时较长；测试慢且不稳定。
  - 没有快照测试；iPad/大字号回归靠人工截图。
- **建议**：
  - 抽出 `HGPlaybackIntent`/`HGSeasonRepository`/`HGFeedCandidateSource` 后可做纯单测；
  - 引入 `URLProtocol`/JS native stub 作为网络桩；
  - 加一个 `HGLaunchSignpost`（DEBUG）供 XCTest 测首帧/内存；
  - 增加快照测试（iPhone SE/Pro Max、iPad 11/13、浅/深、Accessibility L）。

## 6. UI 架构结论

1. 基础方向正确：SwiftUI 原生、单一 Feed、播放器小视图隔离进度、iPad 有真实分栏。
2. 主要债务是 **职责集中** 和 **入口分叉**：`HGPlayerScreen`/`HGEpisodePlayer`/`HGMineView`/`HGFeedModel` 过大；播放器有三种入口、三种生命周期。
3. 优先做 ARCH-01（环境闭包）和 UI-05（大字号），它们是低风险、可验证的收益；ARCH-02（拆 View）要分阶段，不要一次重写。
4. iPad 适配已“能用”，但还不是“统一”：UI-02/03/06 显示不同入口/外观下的不一致。
5. 任何 UI 重构都必须以现有 UI 测试 + 新增四象限快照为门槛；不要为了抽象而引入过度通用的组件。
