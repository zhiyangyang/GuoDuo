# 04 · 重复代码审计

> 目标不是“把所有相似代码抽象成公共组件”，而是区分：**完全重复**、**高度相似**、**业务相似但语义不同**。  
> 本轮不做重构；以下统一方案均需确认后执行。  
> 原则：只在有稳定测试、且不会引入过度抽象时合并；播放器/Wide/Compact 的差异优先用参数/子视图隔离，不强行合并成一个巨型组件。

> 实施状态（2026-12-10）：DUP-01 / 02 / 03 / 04 / 07 / 08 已修；DUP-05 播放器 chrome 仍部分重复；DUP-06 source/stats/public 已统一，series 仍保留自有 single-flight。

## 1. 重复概览

| ID | 类型 | 重复点 | 位置 | 相似度 | 优先级 |
|---|---|---|---|---:|---|
| DUP-01 | 完全重复 | 数字格式化（万/亿） | `DDMediaRail.swift:22-26`、`HGDetailView.swift:175-177`、`HGSearchView.swift:108-111`、`HGMineView.swift:356-360` | 高 | P3 |
| DUP-02 | 高度相似 | 季列表加载，多源兜底顺序不同 | `HGSeriesCache.swift:65-99`、`HGPlayerSheets.swift:265-281`、`HGPlayerScreen.swift:1423-1449` | 高 | P2 |
| DUP-03 | 高度相似 | 详情→播放请求（补全 series、定位 index/startAt） | `HGSearchView.swift:322-332`、`HGMineView.swift:526-538,643-658`、`HGDetailView.swift:288-293`、`HGFeedView.swift:301-305` | 高 | P3 |
| DUP-04 | 高度相似 | 我的页 compact header / iPad sidebar header | `HGMineView.swift:172-218,304-354` | 高 | P3 |
| DUP-05 | 高度相似 | 播放器 info / wideInfo / regularChrome / wideFeedChrome / 面板 frame | `HGPlayerScreen.swift:208-242,754-905,792-829,1055-1084` | 高 | P2 |
| DUP-06 | 业务相似 | TTL 缓存原语（锁/时间戳/无淘汰） | `HGModels.swift:415-478,160-188`、`HGSeriesCache.swift:20-27`、`OHGStats.swift:11-46` | 高 | P2 |
| DUP-07 | 高度相似 | 搜索/我的/推荐补全 series 字段（cover/description/episode_count） | `HGSearchView.swift:326-331`、`HGMineView.swift:531-537,652-654`、`HGFeedView.swift:301-305` | 高 | P3 |
| DUP-08 | 高度相似 | 详情页季 chip 栏 / 选集面板季 chip 栏 | `HGDetailView.swift:222-261`、`HGPlayerSheets.swift:236-263` | 高 | P3 |

> 说明：`HGTheme` 与 `HGColor` 的重复属于**有意的兼容层**，不在本轮去重范围；`DYVideoFit` 与 `HGVideoLayer` 的铺满判断有语义重叠，但一个已基本死代码，优先清理而不是合并（见 05）。

## 2. 详细分析与统一方案

### DUP-01 · 数字格式化 4 份（P3）

- **位置**：
  - `HongGuo/Player/DDMediaRail.swift:22-26`：`n>=1e8 → %.1f亿`，`n>=1e4 → %.1fw`
  - `HongGuo/UI/HGDetailView.swift:175-177`：`%.1f亿` / `\(n / 10_000)万`
  - `HongGuo/UI/HGSearchView.swift:108-111`：`%.1f亿播放` / `\(n / 10_000)万播放`
  - `HongGuo/UI/HGMineView.swift:356-360`：`%.1fw`（英文 w），与其他处不一致
- **问题**：同一语义有“万 / w / 亿 / 亿播放”多套输出；`HGMineView` 的英文 `w` 与全局中文文案不一致；边界（9999/10000/1e8）重复实现容易分叉。
- **建议**：建 `HGFormat.count(_:)` / `HGFormat.plays(_:)`，统一中文单位与小数位；测试 0、9999、10000、1e8、负值（防御）。
- **风险**：UI 文案变化可能影响 snapshot/UI 测试；播放量口径需产品确认。
- **验证**：单测边界；截图对比；搜索/详情/我的数值一致。

### DUP-02 · 三套季列表加载（P2）

- **位置**：
  1. `HGSeriesCache.swift:65-99`：`HGAPI.seasons(album:nil)` + `info` 并发 → album → LVCore → OHGStats
  2. `HGEpisodeSheet.loadSeasons`（`HGPlayerSheets.swift:265-281`）：OHGStats → info+album → album nil
  3. `HGPlayerScreen.fetchLaterSeasons`（`1423-1449`）：LVCore（8s 超时）→ JS seriesInfo+album（重试 6 次）
- **问题**：同一部剧在三处可能得到不同的季集合（OHG 含未上线季，LVCore 不含；JS 可能失败），缓存和 UI 状态不一致；每处都有自己的超时/重试/兜底顺序。
- **影响**：详情页显示的季数与选集面板/自动接季不一致；重复请求；某条路径慢时 UI 等待。
- **根因**：季节信息有三个数据源（OHG album、LVCore seasons、JS seriesInfo/seasons），没有统一领域服务；各处按页面需求临时拼装。
- **统一方案**：
  - 新建 `HGSeasonRepository`（actor 或 @MainActor 服务）：唯一入口 `seasons(for:)`，内部固定优先级（产品确认：建议 OHG 完整信息优先，LVCore 校验可播，JS 兜底），统一 TTL、single-flight、错误分类。
  - 返回 `HGSeasonCatalog`，带 `source`、`isComplete`、`updatedAt`；UI 只消费。
  - 对“未上线季”和“可播季”显式建模，避免 `episode_count == 0` 隐式判断。
- **风险**：多季/未上线/专辑信息的产品语义复杂；必须用真实剧集（多季、未上线、单季）回归；缓存策略变化可能让详情首屏变慢。
- **验证**：同一 sid 在详情、选集、自动接季处返回相同列表；请求数下降；弱网/OHG 失败仍能显示可播季。

### DUP-03 · 详情→播放请求 4 份（P3）

- **位置**：`HGSearchView.play`（322-332）、`HGMineView.play(_ s:)`（526-538）、`HGMineView.play(_ r:)`（643-658）、`HGDetailView.start`（288-293）、`HGFeedView.prepare`（301-305）
- **问题**：都做“取 detail → 补 cover/description/episode_count → 用 library.progress 定位 index/startAt → 构造 HGPlayerRequest”。其中 clamp 行为不一致：`HGMineView`/`HGSearchView` clamp，`HGDetailView.start` 不 clamp，`HGFeedView` 用 firstIndex。
- **建议**：`HGPlaybackLauncher` / `HGLibrary.playbackRequest(series:detail:resume:)` 统一：
  - 校验 `episodes` 非空；
  - clamp `index`；
  - 统一 `startAt` 规则；
  - 返回 `HGPlayerRequest`。
- **风险**：续播行为变化；云端/本地进度语义不同，必须保留 `episode_id` 精确匹配能力（见 STAB-01）。
- **验证**：搜索/我的/详情/推荐四入口播放同一部剧，起播集数/进度一致；越界进度不崩。

### DUP-04 · 我的页两套账号头（P3）

- **位置**：`HGMineView.swift:172-218`（iPad sidebarHeader）与 `304-354`（compact header）
- **问题**：头像、昵称、红果号复制、关注/粉丝/获赞、观看时长在两处重复；改动一处容易漏另一处。
- **建议**：抽 `HGAccountHeaderView(style: .compact/.sidebar)`，只通过布局参数区分；订阅/统计行共用。
- **风险**：iPad/iPhone 布局、Dynamic Type；DUP/UI-05 交叉。
- **验证**：两种设备/外观/登录态截图一致；复制红果号功能。

### DUP-05 · 播放器 chrome 与面板 frame（P2）

- **位置**：
  - `HGPlayerScreen.wideInfo`（792-829） vs `info`（1055-1084）：剧名/集数/播放量/描述/观看全集按钮重复。
  - `wideFeedChrome`（754-790） vs `regularChrome`（831-905）：搜索/我的按钮、rail、返回键、进度条重复。
  - 评论/详情面板 frame/overlay/offset/transition 在 208-242 重复 3 次。
- **问题**：两套布局分支已经出现细微差异（宽屏信息 `maxWidth 560`、字号、按钮占位）；改一处容易忘另一处；`HGFeedChrome` 通过 AnyView 再复制 chrome。
- **统一方案**：
  - 抽 `HGPlayerInfoContent`（标题/集数/描述/选集占位）与 `HGPlayerRailContent`（搜索/我的/返回/rail）。
  - 抽 `HGPlayerSidePane` 容器，统一 frame/分隔线/transition/offset。
  - 用 `HGPlayerLayoutMode { feedCompact, feedWide, fullCompact, fullWide }` 控制排布，而不是 `if hSize == .regular && (feed != nil || wideOverlay)`。
- **风险**：播放器是核心页面；任何布局变化都需 iPhone SE/Pro Max、iPad 横竖、大字号、横屏回归；容易引入“跳位”回归。
- **验证**：现有 `HGFeedChromeTests`、iPad player tests + 新增宽/窄快照；对比 UI 截图。

### DUP-06 · 五套 TTL 缓存原语（P2）

- **位置**：`HGAPI.sourceCache/statsCache`（`HGModels.swift:415-478`）、`HGPublicStat.cache`（160-188）、`HGSeriesCache`（20-27）、`OHGStats.cache`（11-46）
- **问题**：每套都手写 `NSLock/actor + 时间戳 + TTL`，但无统一淘汰、无统一 single-flight、无统一统计；`HGSeriesCache` 还有独立的 tasks 合并。
- **影响**：内存无上限、并发语义不一致、难以观测命中率。
- **统一方案**：`HGTTLCache<Key, Value>`（actor 或锁保护）支持：
  - 容量上限 + LRU/过期清理；
  - single-flight（in-flight 合并）；
  - `ttl`、`maxCount`、`onEvict`；
  - 命中/未命中计数（Debug）。
  各业务缓存用 key 组合，保留各自 TTL：source 120s、stats 300s、series 600s、public 60s。
- **风险**：缓存 key 语义（vid/sid/public）不同；统一实现不能误把账号态数据共享；需要并发测试。
- **验证**：并发同名请求只打一次；内存有上限；缓存命中率不下降；缓存清理/账号切换无串数据。

### DUP-07 · series 字段补全 5 份（P3）

- **位置**：`HGSearchView.swift:326-331`、`HGMineView.swift:531-537,652-654`、`HGFeedView.swift:301-305`、`HGDetailView.swift:74-82`
- **问题**：都在“API 返回 detail/cover/description/episode_count 后”手工补齐 HGSeries；`HGDetailView` 的 `resolvedSeries` 还包含 display 逻辑。
- **建议**：`HGSeries.merging(detail:)` / `HGSeries.resolved(with:)`，明确哪些字段优先（detail 覆盖空值，不覆盖已有封面/简介）；配套单测。
- **风险**：字段优先级变化可能影响封面/标题显示；Feed 的 landscape/episode_count 逻辑不同。
- **验证**：搜索/我的/详情/推荐四入口封面、简介、集数一致；不覆盖服务端已有字段。

### DUP-08 · 两套季 chip 栏（P3）

- **位置**：`HGDetailView.swift:222-261`、`HGPlayerSheets.swift:236-263`
- **问题**：都处理“当前季高亮、待上线禁用、横向滚动、当前季/总季数”；样式/文案/空态略有差异。
- **建议**：抽 `HGSeasonBar(seasons:currentID:onSelect:)`，将“待上线”展示策略参数化；不要合并两处的数据加载（见 DUP-02）。
- **风险**：详情页和 sheet 的可用宽度/字号不同；需要 iPad/大字号截图。
- **验证**：单季/多季/未上线/当前季四类剧；点击切季路径不变。

## 3. 不建议合并的“相似代码”

| 代码 | 原因 |
|---|---|
| `HGTheme` vs `HGColor` | 文档明确的兼容门面，合并会扩大改动面；应在迁移完成后删除旧门面。 |
| `DYVideoFit` vs `HGVideoLayer` | `DYVideoFit` 大部分是死代码；先按 05 清理，再判断是否保留唯一实现。 |
| `wideFeedChrome` / `regularChrome` | 差异是产品布局，不是简单重复；用子视图组合，不合并成“巨型 chrome”。 |
| `HGFeedModel` 的 stock 与 `HGLibrary` | 一个是推荐存货，一个是账号历史，语义不同；只共享格式化/序列化工具。 |
| 三套播放器入口 | `handoff` 是同一会话，`request` 是新会话，`feedSession` 是嵌入页；语义不同，不能为了去重强行合并生命周期。 |

## 4. 重构顺序与风险控制

1. **先低风险纯函数**：DUP-01 数字格式化、DUP-07 series 合并；配单测。
2. **再数据层**：DUP-02 季仓库 + DUP-06 缓存原语；先用真实网络日志确认优先级，不要一次换掉所有缓存。
3. **播放器 UI**：DUP-05 最后做；先补快照/UI 测试，按“宽/窄/feed/full”四象限逐块迁移。
4. **不做的抽象**：不要为“看起来相似”的 2 行代码创建协议/泛型；不要合并不同业务语义的 model。
5. **每个合并都必须回答**：是否改变请求次数？是否改变缓存/进度语义？是否改变 iPad/大字号布局？是否有回归测试？

## 5. 重复代码清理收益预估

- DUP-01/03/07：预计减少 100–150 行、消除 3 类不一致；风险低。
- DUP-02/06：预计减少 250–400 行，并顺带解决 PERF-13 的无界缓存；风险中。
- DUP-05：预计减少 300–500 行，但播放器 UI 回归成本最高；收益是可维护性和 iPad/iPhone 一致性。
- DUP-04/08：预计减少 100–200 行；风险低到中。

> 结论：重复代码不是当前最严重的问题；先修 P1 的行为/性能缺陷，再做 DUP-01/02/06，播放器 chrome 统一放到第二阶段。
