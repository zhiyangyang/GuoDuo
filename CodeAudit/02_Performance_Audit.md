# 02 · 性能专项审计

> 关联问题：PERF-01 ~ PERF-15，以及跨专项引用的 PLAYER-01 / PLAYER-04 / NET-01 / NET-02 / STAB-02。  
> 测试环境：Xcode 27.2（27B52），iPhone 18 Pro Max Simulator（iOS 27.0），Debug 构建，真实网络。  
> 说明：模拟器数据只用于相对定位和热点发现，不能替代真机；所有“未验证”项已在表中标明。

## 1. 测试方法与证据

| 手段 | 命令/方式 | 用途 |
|---|---|---|
| 冷启动日志 | `simctl uninstall/install/launch` + `Documents/hg-trace.log` 时间戳 | 首帧时间、LVCore 初始化、首次取源 |
| Time Profiler | `xctrace record --template 'Time Profiler' --attach` | 主线程热点、帧循环、主线程 I/O |
| Leaks | `leaks <pid>` | 对象根泄漏；区分“泄漏”与“保留增长” |
| footprint | `footprint -p <pid>` 每 5s | 物理内存增长 |
| UI 测试 | `xcodebuild test -only-testing` | 页面可用性、iPad 分栏、大字号；配合 Time Profiler 采集滑动阶段 |
| 代码走查 | 全量 Swift + JS | 解释工具结果、补足未覆盖路径 |

**无法在模拟器执行的项目：**

- `SwiftUI` 模板：`Hitches is not supported on this platform`（原样错误）。
- `Animation Hitches`：同类平台限制。
- `Network` 模板：`Remove the Network Connections instrument and try again`（模拟器上 Network Connections 不可用）。
- `Allocations` 模板：trace 中没有 allocation 统计表，只得到 Points of Interest 表；无法作为内存归因证据。
- 真机 GPU / 温控 / 电池 / 弱网：未测。

## 2. 实测结果

### 2.1 冷启动

测试方法：删除 App 数据后安装、`simctl launch`，从命令发起时刻到日志出现 `feed ep1 起播`，并拆解中间阶段。

| 运行 | 冷启动方式 | 首帧耗时 | 关键中间点 |
|---|---|---:|---|
| 全新安装 | 无缓存/无存货 | **9.54s** | 首个日志 +2.5s；LVCore 就绪 +3.9s；首条详情+取源 +8.3s；会话启动 +8.5s |
| 温启动 1 | 进程被杀、缓存存在 | **2.18s** | 首个日志 +1.17s；首帧 +2.18s |
| 温启动 2 | 进程被杀、缓存存在 | **2.01s** | 首个日志 +1.17s；首帧 +2.01s |

冷启动日志拆解（2026-12-09 17:39）：

- `core hot: v2 低于最低热更版本 3`：JS 核心启动后读取热更清单。
- `lvcore 就绪 1.1.3`：LVCore 首次初始化，日志后 1.34s。
- `fill 元数据就绪 详情366ms 取源3554ms`：首个候选详情/取源完成。
- `player start ep1` → `feed ep1 起播 1009ms`：会话启动到首帧约 1.0s。
- 首次启动同时准备 4 个候选，另外 3 条的取源约 4.1s；它们与首条共享带宽。

**结论：** 温启动可接受；**首次安装/清空数据后的首帧接近 10s**，远超 README 宣称的“0.5 秒”。主要成本在“JS 核心启动 + LVCore 懒初始化 + 首条取源”，而不是 AVPlayer 首帧解码。

### 2.2 推荐流滑动 / 列表

- 自动切换 70 个推荐（约 200s）：
  - 物理内存：**82MB → 213MB**；`leaks` 时达到 259MB，peak 340MB。
  - `items` 从 9 个增长到 70 个；持久化存货只有 9 个，说明内存里的条目没有被回收。
  - 视频缓存目录达到 1.0GB（上限 1GB），每 10–20s 出现一次淘汰日志。
- Time Profiler（30s 自动滑动）：
  - 主线程采样总活跃 **1.847s / 30s（约 6.2%）**。
  - 主线程内 App 代码热点：`DYDanmakuEngineTick.tick` 98ms、`render` 76ms、`spawn` 25ms；`HGFeedModel.persist` 8ms、`HGFeedModel.startPrefetch` 5ms、`fillLoop` 4ms。
  - 说明：当前主线程没有持续卡死；但弹幕帧循环是主线程最大的可归因项，`persist` 是明确的周期主线程 I/O。
- 网络日志：冷启动 11s 内出现 5 次“漫剧账号流无候选，用公开片库兜底”。进一步走查确认 `fillLoop` 是单个 `Task`、`nextCandidate()` 串行调用；这些日志不代表并发请求或同页重复拉取，原 PERF-03 的“网络放大”结论已撤销，仅保留 pool/日志可观测性风险（P3）。

### 2.3 完整播放器 / 连续播放

- `HG_DEMO_SERIES` + `HG_DEMO_EPSWIPE=4` 连续播放 28 集：
  - standby 转正到首帧：**410ms / 446ms / 469ms / 481ms / 484ms**（日志采样）。
  - 物理内存：**138–224MB**，有波动、无单调增长；`ps RSS` 762–1016MB（模拟器共享/解码映射，不能作为真机内存）。
  - 主机 CPU（`ps %cpu`）：29–148%，与解码、加密、下载并发有关。
- Time Profiler（25s）：主线程活跃 1.757s（约 7%）；`DYDanmakuEngine` 75ms；环境光 4ms；AES 解密在 lvguo-core 后台线程（self 35ms）。
- 结论：**“预备好下一集再转正”这条路径首帧表现良好**；主要问题不是切集，而是同时存在的播放器/下载/缓存数量和后台常驻刷新。

### 2.4 详情 / iPad / 页面切换

- iPad `testMineSettingsSection` 21.0s 通过；iPad 分栏正常。
- `testLightAccessibilityMineAndSettings` 17.4s 通过，但截图显示大字号下有明显裁切/重叠（UI-05）。
- `testChromeStable`（真实拖动）通过；完整 xcodebuild 69.5s（包含构建/启动/用例）。
- 未获得可靠的页面切换 hitch 数据：SwiftUI/Hitches Instruments 在模拟器不可用。

## 3. 问题详情

### PERF-01 · 冷启动首帧慢（P1）

- **模块**：启动 / 推荐流 / LVCore / JS 核心
- **位置**：`HongGuo/App/HongGuoApp.swift:17-31`、`HongGuo/Core/HGCore.swift:23-26,80-84`、`HongGuo/Core/LVCore.swift:46-60`、`HongGuo/UI/HGFeedView.swift:290-305`
- **描述**：基线 `_ = HGCore.shared` 在 App init 中同步创建 `JSContext`、读取并 `evaluateScript` 约 311KB 的 `hgcore.js`；LVCore 在第一次 `detail` 时才 `lvguo_init`；全新安装没有可展示的 stock，首条源请求约 3.5s，导致首帧 9.54s。**当前实施：HGCore 改为后台队列懒启动 + `prewarm()`，LVCore 启动并行预热，首个候选只准备 1 部。模拟器清数据冷启动仍 9.0–11.4s，样本不足以确认下降；本地轻量 stock 尚未实现。**
- **触发条件**：首次安装、清除数据、缓存/存货为空、网络一般或服务端取源慢。
- **影响范围**：所有用户首次启动体验；冷启动窗口内白屏/占位。
- **根因**：启动关键路径串行化；主线程同步启动 JS 核心；LVCore 与 JS 核心没有并行预热；没有“轻量 stock 元数据”兜底。
- **优化建议**：
  1. 把 `HGCore` boot 改为异步后台初始化，`call` 通过 async gate 等待；启动只发起，不阻塞首帧。
  2. 启动时并行 `LVCore.prewarm()`（只 init，不取源），与 JS 核心、账号状态并行。
  3. 首装也可持久化“最近推荐详情元数据 + 封面”作为首屏骨架，先显示再取源（不持久化签名 URL）。
  4. 启动后按优先级只请求当前 1 条详情/源，其他候选延迟到首帧之后。
  5. 用 signpost 包住 `App.init / HGCore.boot / LVCore.init / first source / first frame`。
- **修改风险**：异步 boot 可能让早期调用等待更久；需要处理“核心未就绪”的所有入口；LVCore 预热要和后台任务/磁盘初始化互斥。
- **验证方法**：真机 + 模拟器各 10 次，清数据；记录首帧 P50/P95；确认离线启动有占位和重试；对首条失败做回归。

### PERF-02 · 推荐流条目/页面无上限保留（P1）

- **模块**：推荐流 / 内存
- **位置**：`HongGuo/UI/HGFeedView.swift:43,106-113,239-314`、`HongGuo/UI/HGFeedView.swift:672-676`
- **描述**：基线 `items` 只 `append`，没有消费窗口裁剪；被滑过的条目、其 `HGDetail`、源和页面都保留在 `items` / LazyVStack 中。非当前页使用全屏 `HGCover` 并加 `blur(18)`，图片被 `HGCachedImage` 的 `@State` 持有，缓存淘汰无法释放视图持有的解码位图。**当前实施：8+1+8 窗口 + `windowGeneration` 重新锚定；窗口外封面从内存缓存释放；非当前页模糊背景只取 360px 缩略图。180s 自动滑动采样 100–144MB、结束头部约 162MB，`items` 稳定 17。**
- **触发条件**：长时间连续滑动推荐；网络/封面加载正常时更明显。
- **影响范围**：内存持续增长、压缩内存、后台被杀；大屏/大字号更严重。
- **实测**：200s 从 82MB 到 213MB；`items=70`（约 250s）；`leaks` 未发现 App 根泄漏，说明是“保留”而非泄漏。
- **根因**：推荐流把“存货”和“当前可滑列表”混为一个无限数组；图片缓存只有 NSCache 总成本上限，但视图状态持有强引用；LazyVStack 对已加载页面保留时间不可控。
- **优化建议**：
  1. `items` 采用窗口（当前 + 前 1 + 后 `ahead`），消费超过窗口后移到轻量“历史”元数据，不保留 `HGDetail`。
  2. 只保留当前页与相邻页的 `HGCover`；更远的页用低分辨率缩略图/纯色占位。
  3. 图片缓存增加按显示尺寸降采样与显式 `prepareForReuse`/取消；不要在非当前页对全尺寸封面做实时 `blur`。
  4. 在 `didReceiveMemoryWarning` 时清理推荐窗口外的 poster/cover/avatar。
- **修改风险**：返回已看内容时可能重新加载；滚动回看、恢复 stock、`consumed` 索引都需回归；不要破坏“只追加避免滚动跳”的现有修复。
- **验证方法**：真机连续滑动 10 分钟，记录 footprint 曲线；回到已看条目不应崩/空白；XCTest 验证列表位置和“看全集”入口。

### PERF-03 · 候选兜底日志噪声 / pool 覆盖风险（P3，复核降级）

- **模块**：推荐流 / 诊断
- **位置**：`HongGuo/UI/HGFeedView.swift:246-276,358-382`
- **复核结论**：原报告假设“4 个并发 `nextCandidate` 重复拉同一页”。重新走查 `fillLoop` 后确认：`fillLoop` 由单一 `Task` 执行，`start()` 有 `working` 互斥，`nextCandidate()` 是串行 `await`；日志在 `pool` 命中时也会打印“账号流无候选”。因此**没有证据表明存在并发重复 browse 请求**，该 P1 网络放大结论撤销。
- **仍保留的风险**：`nextCandidate` 的日志语义容易误判；`pool` 在多个候选循环中会被 `shuffle/filter` 覆盖，极端情况下可能丢弃已取回的候选；`nextPage` 在请求完成后才推进，重复调用同一函数会重复拉页（但当前没有并发调用）。
- **建议**：把“账号流无候选”日志移到真正发起 fallback 请求之前，仅在 `pool.isEmpty` 时打印；把 `pool` 更新改为追加去重而不是整体覆盖；如需并发候选，再引入 single-flight。**当前实施：日志已移到 fallback 请求前，`pool` 追加去重。**
- **风险**：只改日志/池更新，风险低；不要改变候选顺序/轮次。
- **验证**：冷启动日志不再误导；候选数量与最终片单不变；网络请求计数不变。

### PERF-04 · 播放下载任务无消费者回收 / `.part` 不计预算（P1）

- **模块**：播放器 / 缓存 / 网络 / 磁盘
- **位置**：`HongGuo/Core/HGMediaCache.swift:187-214,244-281,284-296`、`HongGuo/Player/HGEpisodePlayer.swift:556-586`
- **描述**：基线 `HGPlaybackSession.stop()` 只取消 `loadTask`，不取消 `HGMediaCache` 中已经开始的 `HGProgressive`；`stream(for:)` 会把该 vid 从 `backgroundJobs` 移除，导致 `cancelBackgroundPrefetches` 也不能取消它。滑走/停止播放后，整集下载仍继续；`.part` 文件不计入 `totalBytes/maxCount`，并发下载可让实际磁盘明显超过 1GB。**当前实施：播放消费者计数 + stop 取消；`.part` 计入 1GB 预算；最多 5 路 inflight；实测缓存约 1006MB mp4 + 0.75MB `.part`。**
- **触发条件**：推荐流连续滑、完整播放器快速切集、取源失败/重试、弱网。
- **影响范围**：后台网络/磁盘/解密 CPU；低存储设备写满；缓存淘汰策略失真。
- **根因**：下载任务生命周期绑定 `HGMediaCache.inflight`，没有“播放消费者/预取消费者”的引用计数；预算只统计完成文件。
- **优化建议**：为 `HGProgressive` 增加消费者/优先级；`stop()` 时若无 pin 且不在 `keep` 窗口，取消并删除 `.part`；缓存预算纳入 `.part` 字节和并发数上限；给播放中的流最高优先级。
- **修改风险**：取消后再次播放需重新下载；预取窗口和 pin 语义敏感；不要误删当前播放文件。
- **验证方法**：滑走后 10s 内网络/任务应停止；磁盘 `.mp4 + .part` 总量不超过配置；弱网连续切 20 集不写满；缓存管理页数字与磁盘一致。

### PERF-05 · 封面全分辨率解码/视图持有（P1）

- **模块**：图片 / 推荐流 / 详情 / 我的
- **位置**：`HongGuo/Core/HGImageCache.swift:52-84`、`HongGuo/Core/HGImageCache.swift:117-138`、`HongGuo/UI/HGFeedView.swift:672-676`
- **描述**：`UIImage(data:)` 后直接 `preparingForDisplay()`，没有按目标显示尺寸降采样；`HGCachedImage` 把解码后的 UIImage 存在 `@State`，即使 NSCache 淘汰，页面状态仍持有原图。封面在网格 110pt、列表 46pt 上也按原图解码。**当前实施：`HGImageCache.image(maxPixel:)` 用 ImageIO 按最长边降采样，内存 key 含尺寸；内存上限 80→32MB；非相邻推荐页不加载全屏封面；视图消失释放 @State；窗口外封面释放。**
- **触发条件**：封面分辨率高、网格/瀑布流多、自动滑动、长时间使用。
- **影响范围**：峰值内存、滚动时的解码卡顿、`NSCache` 频繁抖动；这是 PERF-02 的重要放大因素。
- **根因**：图片缓存只有 URL→UIImage 一层，没有按请求尺寸的缩略图 key；视图层没有释放策略。
- **优化建议**：按照 `displaySize * UIScreen.main.scale` 生成缩略图（`byPreparingThumbnail` 或 ImageIO）；缓存 key 含目标尺寸；列表复用/离开时释放；对非当前页使用 1/4 尺寸缩略图。
- **修改风险**：清晰度下降、头像/封面模糊；不同尺寸缓存会增大磁盘占用；需要对 iPad 大屏和高分屏调参。
- **验证方法**：滚动 100 张封面记录 footprint 与 hitch；对比同一 URL 在原图/缩略图的解码耗时；缓存管理页图片体积变化可接受。

### PERF-06 · 环境光三路同时取帧（P1）

- **模块**：播放器 / GPU / CPU
- **位置**：`HongGuo/Player/HGPlayerScreen.swift:571-580`、`HongGuo/Player/DYVideoAmbient.swift:54,113-126`
- **描述**：`pageView` 对 `session.slot(for: i)` 的每一页都传 `active: true`。完整播放器同时存在当前集、standby、prevSlot 三页，因此最多 3 个 `DYAmbientFrameView` 各自以 6fps 运行 CADisplayLink，并在后台 CIContext 里做模糊/降饱和。代码注释写的是“只有当前页取帧”，实现与注释相反。
- **触发条件**：完整播放器、环境光开启、非 `aspectFill` 铺满（大多数竖屏视频）。
- **影响范围**：CPU/GPU/电量；切集时 CI 队列堆积；低端机热降频。
- **根因**：调用方没有按 `i == session.index` 传 active；闲置页没有使用首帧 seed。
- **优化建议**：只有当前页 `active=true`；standby/prev 使用 `ambientSeeds` 静态图；当前页切走后立即 stop；在热状态/低电量时停 link；把 6fps 作为上限并可降到 3fps。
- **修改风险**：切集瞬间背景光会先用静态图，可能出现轻微色差；这是可接受的设计。
- **验证方法**：用 signpost 统计同时活跃的 ambient link 数 ≤1；切集视觉无黑边；真机 GPU/电量对比。

### PERF-07 · 弹幕 CADisplayLink 常驻高帧率（P1）

- **模块**：播放器 / 弹幕
- **位置**：`HongGuo/Player/DYDanmakuEngine.swift:95-116,147-156`
- **描述**：`update` 在 `clock.playing` 时无条件 `start()`，即使 `queue` 为空、屏上没有弹幕；`preferredFrameRateRange` 设为 60–120/120。暂停时 `clock.playing` 变 false 才停。播放中即使本集 0 条弹幕，也持续逐帧执行 `render`。
- **实测**：30s 推荐流主线程 98ms/1.85s（约 5.3% 的主线程活跃）；25s 完整播放器 75ms/1.76s（约 4.3%）。
- **影响**：主线程/电量/热；弹幕密集或低端设备会放大；与 SwiftUI 0.25s 的 clock 更新叠加。
- **根因**：帧循环绑定“正在播放”而非“有可渲染内容”；没有按屏幕刷新率和内容量自适应。
- **优化建议**：无 `flying` 且 `queue` 耗尽时 `stop()`；暂停/离开页面立即 stop；帧率按设备/内容量从 60 起，ProMotion 上按需 120；不要把整个 `clock` 放进 SwiftUI body 的观察链，使用引用/独立宿主。
- **修改风险**：弹幕重新出现的时间点、首条弹幕延迟；切集/拖动后的重启逻辑需回归。
- **验证方法**：本集 0 条弹幕时主线程应接近 0；密集弹幕 fps/p95 帧间隔；切后台/回前台、暂停/恢复、拖动 epoch 都正常。

### PERF-08 · 自动清晰度在未测速时直接 1080P（P2）

- **模块**：播放器 / 清晰度
- **位置**：`HongGuo/Core/HGQuality.swift:41-50`、`HongGuo/UI/HGFeedView.swift:298-300`
- **描述**：`pick` 在 `bps == nil` 时返回最高档；冷启动日志明确出现“网速 未测 → 1080P，可选 1080P...”且首条文件 15MB。真机蜂窝网络下首帧/前几秒容易卡顿。
- **触发条件**：首次播放、`HGNetMeter` 无样本、自动档。
- **影响**：首帧、起播卡顿、流量；用户感知“打开了但一直在转”。
- **根因**：用“最高档”作为无信息默认，而不是保守默认。
- **建议**：自动档默认 540P/720P，拿到 256KB/1s 样本后再升级；或首条用低码率 head + 主播放自适应。
- **风险**：画质主观下降；需要与服务端支持的档位/HEVC 兼容性测试。
- **验证**：弱网/4G 模拟 100 次首帧；确认无 1080P 无测速请求；画质切换无黑屏。

### PERF-09 · `persist()` 主线程 JSON + 磁盘 I/O（P2）

- **模块**：推荐流 / 启动
- **位置**：`HongGuo/UI/HGFeedView.swift:86-90,117-132,169-214,309-313`
- **描述**：`persist()` 在 `@MainActor` 上过滤全部 `items`、同步 `HGMediaCache.hasFile`（磁盘 stat）、`JSONEncoder` 编码、`.atomic` 写文件；每插一条、每批预取完成、每次 markWatched 都调用。Time Profiler 在 30s 内捕获 8ms，真机低端机可能更大。
- **触发条件**：插条目、预取完成、观看 3s、下拉刷新。
- **影响**：滑动/播放中偶发掉帧；与首帧/后台任务竞争。
- **根因**：把持久化当成轻量状态更新。
- **建议**：移到 actor/后台队列；节流合并（例如 1–2s debounce）；只持久化“存货窗口”和必要字段；`hasFile` 批量/异步检查；失败重试。
- **风险**：崩溃/切后台时最后状态可能丢失；恢复窗口可能滞后。
- **验证**：主线程 0 次 JSON/磁盘写；杀 App 后推荐恢复符合预期；弱磁盘/满盘不崩。

### PERF-10 · 评论时间格式化每次新建 DateFormatter（P2）

- **模块**：评论面板
- **位置**：`HongGuo/Player/HGPlayerSheets.swift:151-158`
- **描述**：`HGReviewRow.time` 每次渲染且超过 30 天时 `DateFormatter()` 新建格式化器；评论列表滚动/大字号时逐行创建。
- **触发条件**：评论多、滚动、展开面板。
- **影响**：滚动 hitch、CPU 峰值。
- **建议**：静态缓存的 DateFormatter 或 `Date.FormatStyle`；按时间分桶缓存字符串。
- **风险**：时区/本地化变化；用固定 locale/calendar 测试。
- **验证**：评论滚动 Time Profiler 中 DateFormatter 创建消失；时间和旧实现一致。

### PERF-11 · 详情页 body 观察播放进度导致选集网格反复重建（P2）

- **模块**：详情 / 播放器详情面板
- **位置**：`HongGuo/UI/HGDetailView.swift:74-82,115,146,284`
- **描述**：`HGDetailBody.body` 通过 `continueTitle` / `library.progress(for:)` 读取 `HGLibrary.history`；播放时 `save()` 每 5s `record` 一次，整个 `body`（包含最多数百个选集格子）重新计算。
- **触发条件**：播放器右侧详情面板打开、正在播放、历史记录更新。
- **影响**：iPad 侧栏播放时每 5s 掉帧；低端设备更明显。
- **建议**：进度头像/续播按钮拆成独立小视图，只观察需要的 progress；选集网格只在 `detail/index` 变化时更新；用 `Equatable` 子视图。
- **风险**：续播标题/高亮集数不同步；需 UI 测试。
- **验证**：详情面板播放 60s 主线程采样无整页 body；续播按钮仍更新。

### PERF-12 · `HGMediaCache` 首次访问同步扫描 1GB 目录（P2）

- **模块**：缓存
- **位置**：`HongGuo/Core/HGMediaCache.swift:44-89`
- **描述**：actor init 中枚举 `episodes` 目录、读取文件大小/时间、删除 `.part`/孤儿 `.q`、按 1GB/80 集淘汰；首次访问可能来自主线程 `loadTask`，导致卡顿。
- **触发条件**：冷启动首次播放、缓存大、低端存储。
- **影响**：首帧前额外几十到几百 ms；Swift 6 隔离告警。
- **建议**：拆成 `bootstrap()` 异步 actor 方法；启动后台预热；首帧只做必要的 `.part` 清理/预算检查。
- **风险**：缓存统计与淘汰延迟；需要在首帧前保证目标文件可用。
- **验证**：首次访问主线程无目录枚举；缓存数/占用与磁盘一致；冷启动不退化。

### PERF-13 · TTL 缓存无容量上限（P2）

- **模块**：缓存 / 数据层
- **位置**：`HongGuo/Core/HGModels.swift:415-478`、`HongGuo/Core/HGModels.swift:160-188`、`HongGuo/Core/HGSeriesCache.swift:20-27`、`HongGuo/Player/HGPlayerScreen.swift:33-39`、`HongGuo/UI/HGSearchView.swift:378-411`
- **描述**：`sourceCache`/`statsCache`/`HGPublicStat.cache`/`HGSeriesCache`/`HGRailMemo`/`HGSuggestRow.memo` 都有 TTL 或“只写不查过期”，但没有数量/字节上限，过期条目也不删除；`HGSeriesCache.details` 保存完整 `HGDetail`（可能数百/上千集）。
- **触发条件**：长时间浏览、搜索、详情、换剧。
- **影响**：内存缓慢增长；`HGSeriesCache` 的完整详情尤其大；最终仍可能被系统杀。
- **建议**：统一 bounds（如 series 200、source 100、stats 200、suggest 200），LRU + TTL；详情只缓存必要元数据/最近 N 部；定期清理过期。**当前实施：source/stats/public 统一 `HGTTLCache`；series/detail 100/60 上限；rail/suggest memo 300/200 上限。**
- **风险**：缓存命中下降，网络增加；需要监控请求数与 TTL。
- **验证**：构造 1000 次浏览后 footprint 不随时间线性增长；命中率可接受。

### PERF-14 · 非当前页全屏封面实时模糊（P2）

- **模块**：推荐流 / GPU
- **位置**：`HongGuo/UI/HGFeedView.swift:670-677`
- **描述**：非当前页 `HGCover(url:).blur(radius: 18).opacity(0.4)`，对全屏解码图做实时模糊；页面数量多时 GPU 负担明显。
- **触发条件**：滑动过渡、封面大图、iPad。
- **影响**：滑动掉帧/发热；与 PERF-02/05 叠加。
- **建议**：预生成低分辨率模糊占位（CIGaussianBlur 一次，缓存 UIImage），或直接用平均色/小图；Lazy 页面不保留。**当前实施：模糊背景使用 `maxPixel: 360` 缩略图，不再对全屏原图实时模糊。**
- **风险**：占位视觉变化；需要真机对比。
- **验证**：Core Animation/Time Profiler 对比；滑动 p95 帧间隔改善。

### PERF-15 · 诊断日志在 body/热路径写盘（P3）

- **模块**：诊断
- **位置**：`HongGuo/Core/HGTrace.swift:7-33`、`HongGuo/Player/HGPlayerScreen.swift:731,892`
- **描述**：`HGTrace.once` 在视图 body 中入队；每个 poster/railpos 产生字符串+队列 block；`log` 大量调用时串行文件写。2MB trim 会整文件读取/重写。
- **触发条件**：自动滑动、旋转、播放切换。
- **影响**：低端机/Release 也有额外 CPU/IO；日志不可关闭。
- **建议**：Release 默认关闭或用 `OSLog` 采样；`once` 在 body 外/只在 debug；文件日志异步批量写、按日轮转。**当前实施：Release 默认关闭，`@autoclosure` 关闭时不做字符串拼接；`once` 不再跳主线程，seen 上限 5000。**
- **风险**：真机验收日志丢失；保留一个 Debug 开关。
- **验证**：Release 无文件写入；Debug 日志仍可拉取。

## 4. 性能结论与优先级建议

1. **先修 P1-01/02/03**：冷启动、内存增长、重复候选请求是用户最先感知、也最容易回归的三项。
2. **播放侧先修生命周期，再谈优化**：PERF-04/06/07 和 PLAYER-01/04/05 是同一组“播放器常驻资源”问题，统一收口比逐个调参数有效。
3. **图片是内存的第二大来源**：PERF-05 + PERF-14 应与 PERF-02 同批处理。
4. **主线程 I/O 不作为 P1**：当前实测只有 8ms 级别，但它是确定性热点，适合低风险先修（PERF-09/12）。
5. **所有目标值需真机确认**：建议首帧 P95 < 2.5s（温启动）、< 5s（首装/一般网络）；10 分钟推荐流 footprint 增长 < 20%；完整播放器主线程活跃 < 5%；无 `.part` 超预算。

## 5. 待真机验证清单

- SwiftUI / Animation Hitches / Core Animation：滚动、弹幕、环境光、面板转场。
- Allocations / VM Tracker：封面、AVPlayer、CoreMedia、弹幕图层、SwiftUI 页面。
- Network：请求数/字节、首条源耗时、并发下载；弱网/断网。
- 温控/电量：环境光、弹幕、完整播放器连续 30 分钟。
- iPad 分屏 / Stage Manager：安全区、键盘、旋转。

> 以上未验证项不得当作已确认结论；在本报告中标为“风险/待验证”，而不是“已验证性能问题”。
