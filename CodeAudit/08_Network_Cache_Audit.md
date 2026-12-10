# 08 · 网络与缓存审计

> 关联问题：NET-01 ~ NET-06、PERF-03（P3 复核项）、PERF-13、BUG-02、PLAYER-04、STAB-02、STAB-04。  
> 重点：请求冗余、请求取消、缓存策略、数据一致性、磁盘预算、错误恢复。

> 实施状态（2026-12-10）：NET-01 Swift 超时/取消已做、JS signal 仍部分；NET-02 / 03 / 04 / 05 / 06 已修。

## 1. 网络请求全景

### 1.1 传输层

| 层 | 实现 | 配置 | 问题 |
|---|---|---|---|
| JS 核心 | `HGCore` + `URLSessionConfiguration.ephemeral` | 30s 请求超时；不自动跟随重定向；无 cookie 存储；`tasks[id]` 可取消 | 只取消 source/danmaku；大多数调用没有 AbortSignal |
| LVCore | Rust 静态库，内部 HTTP/本地媒体服务 | `lvguo_call` 阻塞；`concurrent` queue | 核心线程安全未文档化；取消不支持 |
| 媒体下载 | `HGMediaCache` 的 `URLSession` | 30s request / 300s resource；默认缓存 | `.part` 不计预算；任务生命周期不清 |
| 图片 | `HGImageCache` 的 `URLSession` | `urlCache=nil`、20s、同 host 6 连接 | 全尺寸解码；下载不随视图取消 |
| 统计 SDK | `OpenhongguoClient` | 内部自定义签名/设备 | 独立请求，未纳入统一限流/观测 |
| 热更新 | `HGCoreUpdater` | `URLSession.shared` 15s | 每次启动请求清单；v2 被最低版本 3 拒绝 |
| 公开页兜底 | `HGPublicStat` / JS `fetchPublicFallback` | 10s / 15s | 兜底请求频繁；HTML 解析在主/后台？ |

### 1.2 主要业务请求

| 场景 | Swift → JS/核心 | 频率 | 缓存 |
|---|---|---|---|
| 推荐流 | `HGAPI.forYou` → JS `forYou` | 每页/账号 | 无 |
| 公开片库 | `HGAPI.browse` → JS `browse` | 补货/兜底 | 无 |
| 详情 | `HGAPI.detail` → LVCore `detail` → JS `episodes` | 每部一次（多处重复） | `HGSeriesCache` 仅部分入口 |
| 取源 | `HGAPI.source` → LVCore `source` → JS `source` | 每集 | `sourceCache` 120s，但内存无淘汰 |
| 弹幕 | `HGAPI.danmaku` → JS `danmaku` | 每集 | `hgtrace` 不缓存；`dmRetried` Set |
| 评论 | `HGAPI.comments` → JS `comments` | 打开评论/翻页 | 无 |
| 统计 | `OHGStats` / `HGAPI.stats` / `HGPublicStat` | 每部/每集 | 300s/60s，无淘汰 |
| 季 | LVCore / JS / OHG | 详情/选集/接季 | `HGSeriesCache` 600s |
| 搜索 | `HGAPI.search` | 提交/翻页 | 无文本搜索缓存 |
| 联想 | `HGAPI.suggestItems` / `suggestCover` | 每次输入/每条 | 内存 memo 无上限 |
| 账号 | status/history/favorites/info/reservations | 启动/我的/刷新 | JS keychain 会话；无列表缓存 |
| 播放进度 | `HGAPI.syncProgress` | 每集 activate/stop + 5s | 无服务端去重 |
| 收藏/点赞 | `HGAPI.syncFavorite/syncLike` | 用户操作 | 无重试/排序 |
| 热更新 | `HGCoreUpdater` | 每次启动 | 本地 manifest/script |

## 2. 缓存层次与预算

| 缓存 | 位置 | 上限/策略 | 问题 |
|---|---|---|---|
| L1 图片内存 | `HGImageCache.memory` NSCache | 32MB cost（本轮 80→32MB；窗口外封面主动释放） | 视图仍持有 UIImage；全尺寸解码 |
| 图片磁盘 | `Caches/hg-covers` SHA256 | 300MB，启动时 trim 到 80% | 长会话不 trim；只启动清理 |
| 媒体磁盘 | `Caches/episodes` | 1GB / 80 集，LRU + pins | `.part` 不计；pin 规则复杂 |
| source | `HGAPI.sourceCache` | 120s，无上限 | 过期条目不清；无命中统计 |
| stats | `HGAPI.statsCache` | 300s，空 episodes 不缓存 | 无上限；与 OHG cache 重复 |
| public stat | `HGPublicStat.cache` | 60s，无上限 | 无淘汰 |
| series | `HGSeriesCache` | 600s，details/infos/seasons | 无上限；完整 detail 可能上千集 |
| home | `HGHomeModel` | 5min + 磁盘；最多 80 榜 | 只用于搜索热榜，大部分能力遗留 |
| feed stock | `hg-feed-stock.json` | 只存有视频文件的条目 | 与内存 items 不一致；无 index 校验 |
| URLCache | `URLCache.shared` | 32MB/200MB | 实际自定义会话多数 `urlCache=nil`，配置基本未使用 |
| 账号库 | `Application Support/library-*.json` | 200 历史 / 收藏 | 主线程写；无并发保护（MainActor） |

## 3. 问题详情

### NET-01 · 请求取消未贯穿 / continuation 可能永久挂起（P1）

- **位置**：`HongGuo/Core/HGCore.swift:185-200`、`core/entry.js:455`、`core/shims/transport.js`、`HongGuo/Core/HGModels.swift` 各 `HGAPI` 方法
- **描述**：
  - `HGCore.call` 用 `withCheckedThrowingContinuation`；`pending[callId]` 只在 JS `Native.done` 时移除。取消时只 `HG.cancel(callId)`；JS 的 `cancel` 只对 `source`/`danmaku` 注册了 `AbortController`，`browse/search/forYou/comments/suggest/...` 没有 signal。
  - 如果 JS 方法抛异常（或未来新增方法未调用 `wrap`/`done`），或者底层 Promise 永不 settle，Swift continuation 永久挂起，`pending` 泄漏，调用方 Task 永远不结束；没有超时兜底。
  - JS `wrap` 的 `.then` 一般会 `Native.done`；但 `hg.invokeMethod` 本身没有返回值检查，方法名拼错/上下文重载时可能不执行。
- **触发条件**：快速切换页面/搜索输入/关闭播放器导致 Task 取消；网络挂起；JS 热更脚本错误；方法名错误。
- **影响**：内存/任务泄漏、状态更新延迟、后台请求继续；严重时页面永久 loading。
- **建议**：
  1. `HGCore.call` 加 `withTaskCancellationHandler` + 超时（业务超时 15–30s），超时后移除 pending 并 throw。
  2. JS `wrap` 使用 `finally` 保证 `Native.done` 只调用一次；为所有上游调用传 `AbortSignal`（至少 browse/search/forYou/comments）。
  3. `HG.cancel` 统一按 callId 取消所有 axios config；transport 已支持 signal。
  4. 加 pending/task 计数诊断（Debug HUD）。
- **风险**：超时可能截断慢请求；取消后 UI 需要区分“已取消”和“失败”；不能把已完成的 done 再 resume。
- **验证**：取消 100 次快速搜索/切换；`pending` 最终为 0；无内存增长；弱网超时可控；JS 异常后调用能失败退出。

### NET-02 · 统计/公开页兜底请求放大（P1）

- **位置**：`HongGuo/Player/HGEpisodePlayer.swift:366-428,602`、`HongGuo/Core/HGModels.swift:122-157,468-483`
- **描述**：
  - 每集 `load()` 时如果 `stats == nil` 立即 `loadPublicStats(vid:)`；注释声称“给 App 接口 0.7 秒优先”，但实际没有延迟。OHG 统计通常 <1s，公开页请求成为纯冗余；评论按钮的数字也优先用 App stats。
  - `loadStatsIfNeeded` 对 OHG 和 JS 各重试最多 6 次，指数退避最多 25.6s；每部剧可能产生 12 次请求。
  - `HGStatsLimiter` 全局 1s 间隔 + 20s 冷却，会阻塞后续剧集统计；用户快速切剧时排队。
- **触发条件**：每集播放、统计接口慢/限流/风控。
- **影响**：额外网络/HTML 解析/电量；公开页可能反爬；统计数字到达慢。
- **建议**：
  1. 先等 App 统计 0.7–1s，再决定是否公开页兜底；拿到 stats 后取消 fallback。
  2. 每部剧只跑一个统计任务（已有），失败后 30–60s 再重试，不要每集重新发起。
  3. 公开页只在评论/点赞按钮需要且 App stats 为空时请求，和播放解耦。
  4. 上报缓存命中/请求数。
- **风险**：数字空窗期；公开页兜底可能仍需要；不要改变显示口径。
- **验证**：正常网络下每部剧公开页请求为 0；限流时最多 1–2 次；数字到达时间 <1s；评论按钮无空数字。

### NET-03 · 搜索联想/封面查询放大（P2）

- **位置**：`HongGuo/UI/HGSearchView.swift:249-256,371-412`
- **描述**：
  - `.task(id: query)` 在每次输入变化后 250ms 发 `HGAPI.suggestItems`，旧请求没有取消；快速输入会并发多个请求，只靠 `q == query` 丢弃结果。
  - `HGSuggestRow` 对 `kind == "title" && cover == nil` 的每一行调用 `suggestCover(title)`，而 `suggestCover` 内部执行一次完整搜索；联想列表最多约 10 条 → 10 个搜索请求。`memo` 无上限。
- **触发条件**：输入中文/长词、联想返回无封面条目。
- **影响**：请求数成倍、首屏联想慢、电量；服务端风控。
- **建议**：输入防抖 + 取消（`Task` 保存/取消）；一次联想请求返回足够封面，缺封面时批量/懒加载（滚动到再查），限制并发 2；memo LRU。
- **风险**：联想延迟/封面出现时机；需要搜索 UI 回归；不要阻塞输入。
- **验证**：模拟快速输入 10 次，网络请求 ≤2；联想列表首屏 <1s；无封面条目不会一次发 10 个搜索。

### NET-04 · 季信息多管线/不一致（P2）

- **位置**：`HongGuo/Core/HGSeriesCache.swift:65-99`、`HongGuo/Player/HGPlayerSheets.swift:265-281`、`HongGuo/Player/HGPlayerScreen.swift:1423-1449`
- **描述**：三处加载季列表，优先级/超时/重试不同；同一部剧可能在不同页面得到不同结果。详见 04-DUP-02。
- **影响**：详情显示的季与选集/自动接季不一致；用户选到空季；重复请求。
- **建议**：统一 `HGSeasonRepository`，固定产品优先级，返回带 `source/isComplete` 的 catalog；TTL/single-flight。
- **风险**：多季/未上线语义；需真实剧回归。
- **验证**：详情/选集/接季结果一致；请求数减少；OHG 失败仍可播。

### NET-05 · URLCache 配置与存储分类过期（P3）

- **位置**：`HongGuo/App/HongGuoApp.swift:27-30`、`HongGuo/Storage/HGStorageFiles.swift:152-161`
- **描述**：启动把 `URLCache.shared` 设为 32MB/200MB，但 `HGImageCache` 的 session `urlCache=nil`，HGCore 是 ephemeral，媒体用自己的 session；URLCache 实际几乎不被封面使用。`HGStorageFiles` 注释/分类仍把 `Caches/<bundle>/fsCachedData` 当作封面缓存，而实际封面在 `hg-covers`。
- **影响**：文档/缓存统计误导；清缓存可能清错目录；URLCache 配置无效。
- **建议**：确认各 URLSession 的缓存策略；不需要 URLCache 就移除配置，或让图片使用它；更新存储分类/清理逻辑和注释。
- **风险**：清理范围变化；需要缓存管理页数字与磁盘一致。
- **验证**：下载 100 张封面，观察 `hg-covers` 与 `fsCachedData` 的实际占用；清理后两者状态；缓存管理页数字。

### NET-06 · 热更新清单每次启动请求（P3）

- **位置**：`HongGuo/Core/HGCoreUpdater.swift:83-111`、`HongGuo/App/HongGuoApp.swift:22`
- **描述**：每次启动 `Task.detached` 拉 manifest；当前线上 v2 低于 `minimumHotVersion=3`，仍会下载/验签后拒绝。没有 last-check 时间/ETag；离线时等 15s 超时。
- **影响**：少量流量/启动后台任务；日志噪音。
- **建议**：本地记录上次检查时间（例如 6h），manifest 支持 ETag；低版本直接跳过下载；失败静默退避。
- **风险**：热更响应变慢；发布新核心需要等待检查窗口；保留手动强制检查。
- **验证**：连续启动 5 次只有 1 次 manifest 请求；离线启动不等待；热更 v3 正常。

## 4. 数据一致性审计

### BUG-02 · 云端历史“删除”复活（P1）

- **位置**：`HongGuo/UI/HGMineView.swift:505-512,599-640`
- **流程**：管理态点击历史 → `library.removeHistory(c.id)` + `cloud.removeAll`（仅本地数组）。`refreshAccount()` / 下拉刷新 / 重进页面 → `cloudHistoryAll()` 重新拉云端 → 记录回来。
- **影响**：用户认为删除无效；隐私/体验问题；如果后续提供“清除观看记录”会误导。
- **根因**：没有服务端删除 API，也没有本地 tombstone/隐藏时间戳。
- **建议**：本地保存 `hiddenHistoryIDs` 或 `hiddenAt`，合并云端时过滤；如果账号切换，按账号隔离；提供“仅本机隐藏”说明；未来若有官方删除 API 再接。
- **风险**：用户换设备仍看到记录；需要产品文案；tombstone 清理策略。
- **验证**：删除→刷新→重启→换账号；记录不复活且不误删云端其他人的数据。

### 播放进度乱序（风险，关联 PLAYER-04）

- 每集 activate/stop 双写 + 快速切集可能让旧请求后到，覆盖新进度。目前 `HGLibrary.reportCloud` 只做 30s 节流，没有序号/时间戳。建议服务端按 `updatedAt` 或客户端串行队列合并；真机抓包验证。

### 收藏/点赞写回顺序（风险）

- `HGLibrary.toggleFavorite` 每次操作 `Task.detached` 发 `syncFavorite`；快速开关可能乱序。建议串行 actor + 最后一次状态收敛；失败重试/对账。
- `syncLike` 同理；`likedSeries` 本地与云端可能不一致。

### source/清晰度缓存一致性

- `HGAPI.sourceCache` 以 vid 为 key、TTL 120s；`HGQuality` 变更由 `HGProgressive.pref`/`HGMediaCache.isStale` 处理。若用户切换清晰度时旧源仍在缓存，播放会用 `HGQuality.ordered` 选择档位，不直接复用 URL；逻辑基本正确，但缓存没有记录清晰度/过期原因，排障困难。

## 5. 网络/缓存优化优先级

| 顺序 | 动作 | 解决 |
|---:|---|---|
| 1 | `HGCore` 超时/取消/`done` 保证 | NET-01 |
| 2 | 统计/公开页延后与取消 | NET-02 |
| 3 | 候选日志/pool 更新（复核非并发请求） | PERF-03（P3） |
| 4 | 下载消费者与 `.part` 预算 | PERF-04 |
| 5 | 缓存统一 bounds/LRU | PERF-13 |
| 6 | 搜索联想取消/批量 | NET-03 |
| 7 | 季仓库统一 | NET-04/DUP-02 |
| 8 | 历史 tombstone / 写回串行 | BUG-02/PLAYER-04 |

## 6. 错误处理与恢复建议

- **统一错误分类**：超时 / 网络不可达 / HTTP 非 2xx / 业务 code / 解析失败 / 取消。UI 只展示可行动信息。
- **重试**：只对幂等 GET（browse/search/detail/source）做有限重试；POST（发评论）不自动重试；收藏/进度串行。
- **熔断**：LVCore/JS/源接口连续失败时短期跳过，避免每次重试；记录失败率。
- **离线**：播放缓存可用时优先本地；无缓存显示明确错误，不无限转圈。
- **可观测**：Debug HUD 显示 pending 请求数、inflight 下载、缓存命中、当前播放器数；真机日志脱敏。

## 7. 本轮未验证

- 真实蜂窝/弱网/断网/5xx/限流下的请求数与恢复时间。
- 服务端对频繁进度上报/搜索联想的风控阈值。
- URLCache 实际命中率。
- iPad 多窗口/Stage Manager 的网络/缓存共享。
- 公开页解析在不同 HTML 版本下的稳定性。
