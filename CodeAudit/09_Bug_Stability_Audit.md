# 09 · 稳定性与潜在 Bug 审计

> 关联问题：STAB-01 ~ STAB-07、PLAYER-01/02/03/05、BUG-01/02、PERF-02/04、NET-01、STAB-02。  
> 分级：**已确认**（有明确代码路径/实测证据）、**高概率风险**（代码路径确定但触发条件依赖运行时）、**待验证**（需要真机/故障注入）。  
> 审计基线生成本文件时未修改代码；2026-12-10 起已开始实施部分修复，见 `11_Implementation_Log.md`。以下“修复建议”中未标为已实施的项目仍未改。

> 实施状态（2026-12-10）：STAB-01 / 02（上限）/ 03 / 04 / 05 / 06 / 07 已处理；STAB-02 仍是整集兜底而非流式解密。

## 1. 结论摘要

- 未发现 P0 级“必现崩溃/数据丢失”；但存在 **一个可导致崩溃的索引不变量缺失**（STAB-01）和 **一个可导致 OOM 的内存峰值**（STAB-02），应视为发布前必须处理。
- 播放器生命周期有两个已确认的功能缺陷：**锁屏命令被延迟 stop 清掉**（PLAYER-01）和 **推荐页详情返回后不恢复播放**（PLAYER-02）。
- 推荐流内存 200s 从 82MB 到 213MB，`leaks` 无 App 根泄漏，属于“保留增长”而非传统泄漏；需要按 PERF-02/05 处理。
- JS 调用取消/完成保证缺失（NET-01），是长期运行任务泄漏/页面卡 loading 的根因。
- 多季/云端历史/收藏存在数据一致性问题（BUG-01/02、PLAYER-04）。

## 2. 确认/风险矩阵

| ID | 等级 | 状态 | 触发 | 后果 |
|---|---|---|---|---|
| STAB-01 | P1 | 代码确认 | 旧进度/集数变化/损坏 stock | 数组越界崩溃 |
| STAB-02 | P1 | 代码确认 | moov 在尾部/流式失败/大文件 | OOM/被杀 |
| PLAYER-01 | P1 | 代码确认 | 关闭 request 完整播放器/搜索我的播放器 | 锁屏/耳机控制失效 |
| PLAYER-02 | P1 | 代码确认 | 推荐页→详情→返回 | 视频停在 paused，无播放图标 |
| PERF-02 | P1 | 实测 | 连续滑动 200s+ | 内存近三倍、最终被杀 |
| PERF-04 | P1 | 实测日志 | 滑走/快速切集 | 下载继续、`.part` 超预算 |
| NET-01 | P1 | 代码确认 | 取消/JS 异常/网络挂起 | pending 泄漏、页面永久 loading |
| BUG-01 | P1 | 代码确认 | handoff 播到最后一集 | 不接下一季 |
| BUG-02 | P1 | 代码确认 | 管理删除云端历史后刷新 | 记录复活 |
| STAB-03 | P2 | 代码风险 | JSContext 创建失败/脚本缺失 | 启动崩溃或核心不可用 |
| STAB-04 | P2 | 待验证 | 并发 lvguo_call | Rust 核心数据竞争/崩溃 |
| STAB-05 | P2 | 代码风险 | 网络失败/重试/取消 | 文件句柄/数据竞争 |
| STAB-06 | P2 | 编译告警 | Xcode 27 build/analyze | Swift 6 模式编译失败 |
| STAB-07 | P3 | 编译告警 | 编译 HGMineView | Combine 未导入警告；未来错误 |
| PLAYER-03 | P2 | 代码确认 | PiP 中关闭/切集 | 小窗黑屏/控制器泄漏 |
| PLAYER-05 | P2 | 代码确认 | 关闭播放器 | item/AVPlayer 延迟释放 |
| PERF-06/07 | P1 | 代码+实测 | 完整播放器/弹幕 | CPU/GPU/电量 |

## 3. 已确认问题详情

### STAB-01 · 索引不变量缺失（崩溃）

- **位置**：`HongGuo/Player/HGEpisodePlayer.swift:247-251,319`、`HongGuo/Player/HGPlayerScreen.swift:154-174`、`HongGuo/UI/HGDetailView.swift:115,288-293`、`HongGuo/UI/HGFeedView.swift:106-113`
- **证据**：
  - `HGPlaybackSession.init` 的 `index = r.index` 没有校验；`var episode: HGEpisode { episodes[index] }` 是无保护下标。
  - `HGDetailView.start(at:resume:)` 接受任意 index；续播按钮把 `library.progress?.episodeIndex` 直接传入。
  - `HGFeedModel.init` 对 stock 只做 id/文件/观看过滤，不校验 `episode.index`。
- **触发路径**：
  1. 用户上次看到第 30 集，剧集更新后只剩 20 集；详情页续播传入 29。
  2. 切季/换账号后旧 progress 索引仍存在。
  3. 旧版本 stock JSON 的 index 与当前 detail 不一致。
  4. 请求构造时 `episodes` 为空/被过滤。
- **影响**：`Index out of range` 崩溃；可能发生在首屏（stock）或点播放时。
- **建议**：
  - 所有构造 `HGPlaybackRequest` 的入口统一 clamp；`HGPlaybackSession.init` 加 `precondition` 以外的安全降级（空 episodes 时进入失败态，不崩溃）。
  - `HGEpisode` 访问改为 `episodes.indices.contains(index) ? ... : placeholder`，或把 index 变成 `Episode.ID`。
  - stock decode 后验证并丢弃非法条目。
- **验证**：单测 -1 / count / count+1 / 空数组；旧版本 JSON fixture；UI 测试续播按钮；真机安装旧版本升级。

### STAB-02 · 整集解密 OOM

- **位置**：`HongGuo/Core/HGStream.swift:364-398`、`HGCencDecryptor.swift:9,20-83`
- **证据**：`Data(contentsOf:)` + `[UInt8](input)` + `Data(capacity:)` + 输出；`maxBytes = 512 * 1024 * 1024`。
- **触发**：moov 在 mdat 后、`streamPlan` 失败、片源不支持 Range、特殊加密。
- **影响**：峰值 >1GB，低内存设备 OOM；后台下载更危险。
- **建议**：分块解密/流式文件写出；或降低 `maxBytes` 至 128–200MB，超限明确报错并提示。
- **验证**：大文件 fixture、Allocations peak、与旧实现逐字节比对。

### PLAYER-01 · 延迟 stop 清远程命令

- 详见 07。核心证据：`HGFeedView.closeFull` 0.2s resume，`HGPlayerScreen.onDisappear` hide 0.6s stop，`stop()` `removeTarget(nil)`/`nowPlayingInfo=nil`。
- **修复建议**：远程命令路由/owner token；stop 只释放自己；在真机锁屏/耳机回归。

### PLAYER-02 · 详情返回不恢复

- 详见 07/06。`openDetail` suspend 后无 resume；建议 `.onChange(of: detailSeries)` 管理 suspend 原因，注意“详情内播了别的剧”的语义。

### BUG-01 · handoff 不接下一季

- 详见 07。`HGPlaybackSession` end observer 的 `onSeriesEnd` 对 handoff 为 nil；`HGPlayerScreen.onAppear` guard `!handoffMode`。建议给 handoff 设置 series-end handler，按 feedMode 分派。
- **验证**：推荐页“观看全集”→最后一集→下一季；下一季待上线提示；返回 feed 后行为不变。

### BUG-02 · 云端历史删除复活

- 详见 08。建议 tombstone/隐藏时间戳，按账号隔离。
- **验证**：删除→刷新→重启→换账号；不误删、不过期失效。

### NET-01 · JS 调用无超时/取消保障

- **位置**：`HGCore.swift:185-200`、`entry.js:455`、`transport.js`。
- **影响**：`pending` 泄漏、Task 不结束、页面 loading、后台请求；如果 JS 热更脚本错误，可能永久卡住。
- **建议**：超时 + `finally done` + 全接口 signal + Debug pending 计数。

## 4. 高风险代码问题（需进一步验证）

### STAB-03 · `HGCore.boot` 强解包与无脚本降级（P2）

- **位置**：`HongGuo/Core/HGCore.swift:28-33,80-84`
- **描述**：`JSContext()!`、`JSValue(newObjectIn:)!`、`native` 强解包；`Bundle.main.url(...) ?? overrideScript` 若都不存在，`log("找不到 hgcore.js")` 后 `context` 有效但无 `HG`，后续所有调用抛“核心未加载”。启动不会崩溃，但整个 App 内容不可用，且没有 UI 降级/重试。
- **建议**：`JSContext` 失败时进入可诊断状态；脚本缺失时显示错误页/重试/热更恢复；不要在主线程强解包。
- **验证**：删除/损坏 `hgcore.js`、热更脚本验签失败、JSC 初始化失败（可注入模拟）。

### STAB-04 · LVCore 并发调用未文档化线程安全（P2）

- **位置**：`HongGuo/Core/LVCore.swift:10,62-72`
- **描述**：`queue` 是 `.concurrent`，多个 UI/预取/详情/源同时 `lvguo_call`；Rust 核心是否线程安全未在头文件/内存模型中说明。若内部有全局可变状态，可能数据竞争/崩溃/错误结果。
- **建议**：在拿到核心作者确认前，把队列改为 serial 或加外部互斥；或压测并发。注意 serial 会影响详情/源并行，需要性能权衡。
- **验证**：并发 100 次 detail/source/seasons 压测；Thread Sanitizer（若可用）；与 serial 结果对比；真机压力。

### STAB-05 · `HGProgressive` 并发/资源（P2）

- **位置**：`HongGuo/Core/HGStream.swift:9-137,846`（`readHandle`）
- **描述**：
  - `variant` 在锁外读取（`fetchDecrypted`）；`readHandle` 在锁内取出后锁外使用；虽有注释 `@unchecked Sendable`，不是严格数据竞争安全。
  - `stream()` 创建 `FileHandle(forReadingFrom:)` 后没有 `deinit`/finish/fail 关闭；重试/换源会创建新 handle，旧的泄漏。文件句柄是有限资源。
- **建议**：给 `readHandle` 加 `close()`（deinit/finish/fail/reset），用锁保护 variant；Thread Sanitizer 验证。
- **验证**：模拟 100 次取源失败/重试；句柄数（`lsof`）不增长；并发读写压测。

### STAB-06 · Swift 6 隔离告警（P2）

- **证据**：`xcodebuild analyze`：
  - `HGMediaCache.swift:82-85`：actor 隔离属性在 nonisolated init 中访问；“this is an error in the Swift 6 language mode”。
  - `HGMineView.swift:698`：Combine `Autoconnect/Publishers` 泛型类未导入 Combine。
  - `HongGuoApp.swift:53`：环境闭包不可比较警告（ARCH-01）。
- **影响**：升级 Swift 6 / 更严格并发检查会失败；当前 Swift 5 运行不受影响，但技术债已到期。
- **建议**：`HGMediaCache` init 改为 `init` 只初始化不可变/局部变量，然后在 `bootstrap()` actor 方法中扫描；`HGMineView` 显式 `import Combine` 或改用 `TimelineView/.task`；环境闭包改为 observable router。
- **验证**：`SWIFT_STRICT_CONCURRENCY=complete` / Swift 6 模式编译；analyze 0 新增告警。

### STAB-07 · Combine Timer 未导入（P3）

- **位置**：`HGMineView.swift:698`
- **描述**：`Timer.publish(...).autoconnect()` 使用了 Combine 类型，但文件只 import SwiftUI；当前编译器通过 SwiftUI 的 re-export，产生警告，未来可能变错误。
- **建议**：显式 `import Combine`，或改为 `.task` 每秒更新 `now`。
- **验证**：build/analyze 无警告；登录倒计时仍正常。

## 5. 并发/内存/通知问题清单

| 风险 | 位置 | 说明 | 优先级 |
|---|---|---|---|
| `HGCore.pending` 无限增长 | `HGCore.swift:185-200` | 无 timeout/finally；见 NET-01 | P1 |
| `HGPlaybackSession.live` 静态持有 | `HGEpisodePlayer.swift:236-242` | 只靠 stop 移除；延迟/漏 stop 会保留会话 | P2 |
| `HGFeedModel.sourceByVid` 无清理 | `HGFeedView.swift:34` | 每部源常驻 | P2 |
| `HGRailMemo` 无上限 | `HGPlayerScreen.swift:33-39` | 每个剧/集/数字 key 常驻 | P3 |
| `HGSuggestRow.memo` 无上限 | `HGSearchView.swift:378-411` | 每个搜索词常驻 | P3 |
| `HGTrace.seen` 无上限 | `HGTrace.swift:16-27` | 每次 once 字符串常驻 | P3 |
| `HGTrace` 文件写 | `HGTrace.swift:7-33` | 无开关/轮转 | P3 |
| `HGAudioKeepAlive`/`HGScreenAwake` | `HGEpisodePlayer.swift:39-130` | 若 stop 未执行，常亮/音频状态可能残留 | P3 |
| `HGPlayerLayerView` KVO/通知 | `HGPlayerScreen.swift:1564-1604` | deinit 移除 bgObs；KVO token 自动；基本正确 | P3 |
| `DYAmbientFrameView.working` 无重置 | `DYVideoAmbient.swift:64,142` | self 释放后无影响；若 CI 队列卡住会停止更新 | P3 |
| `DYDanmakuEngine` 帧循环 | `DYDanmakuEngine.swift:147-156` | 无内容仍跑；后台/暂停边界 | P1（性能） |
| `HGMediaCache` actor init 扫描 | `HGMediaCache.swift:44-89` | 首次访问同步 I/O；Swift 6 告警 | P2 |
| `HGMediaCache` `.part` 不计预算 | `HGMediaCache.swift:21-27,56-89` | 并发下载可超 1GB | P1 |

## 6. 错误处理与异常恢复审计

| 场景 | 当前行为 | 风险/建议 |
|---|---|---|
| 无网络启动 | HGCore 调用失败；feed 显示错误/重试；stock 可显示 | 错误文案/重试；HGCore 启动失败无独立 UI |
| 取源失败（feed） | `failed` + `onFeedEnd` 自动跳下一部 | 可能快速连续失败/请求风暴；需退避 |
| 取源失败（full） | `failed` + 重试/下一集按钮 | 重试是否有次数/退避？建议 |
| 解密失败 | `failed` 文本 | 可诊断性差；日志 |
| JSON 解析失败 | 通用“核心返回无效数据” | 需要 schema/字段上下文 |
| 磁盘写满 | 下载/缓存失败，UI 无专门提示 | 建议检测可用空间 |
| 账号会话过期 | `keepAlive` 登出；Mine 空 | 正常；需要提示 |
| 评论接口失败 | “评论暂时打不开” | 可重试；loadMore 失败直接 hasMore=false |
| 统计风控 | 指数退避 + 公开页 | 请求放大；见 NET-02 |
| JS 热更脚本错误 | 启动时回退自带核心/删除热更 | `boot` 强解包/无脚本无降级 |
| PiP 启动失败 | 关闭控制器/回退暂停 | 已处理 callback；stop 不 invalidate |
| 音频中断 | 恢复路由/暂停 | 未真机验证 |
| App 挂起后本地媒体服务失效 | LVCore 回前台 revive | 只在 foreground 通知；取源前 `ensureMediaAlive` 仅 whole 路径 |

## 7. 回归测试清单（必须先补）

### 7.1 单元测试（新增）

- `HGPlaybackRequest`/`HGPlaybackSession`：index clamp、空 episodes、旧 progress。
- `HGFeedModel` stock decode：损坏/缺失/越界/重复/旧版本。
- `HGCore` call：超时、取消、JS 异常、done 重复。
- `HGMediaCache` 预算：`.mp4 + .part`、pins、并发下载。
- `HGSeriesCache`/season repository：多季/未上线/失败。
- `HGImageCache`：尺寸 key、清理、并发同名。
- `HGFormat`：数字边界。
- `HGProgressive`：取消、重试、句柄关闭、解密正确性。

### 7.2 集成/UI 测试

- 冷启动首帧（清数据/温启动），阈值 signpost。
- 推荐→看全集→最后一集→下一季；BUG-01。
- 推荐→详情→返回；PLAYER-02。
- 搜索→播放→关闭；锁屏命令；PLAYER-01。
- 我的→历史删除→刷新/重启；BUG-02。
- 快速切集/清晰度切换/PiP/后台听书/来电中断。
- iPad 四入口播放器布局；大字号；Reduce Motion。
- 弱网/断网/5xx/磁盘满（网络桩/故障注入）。

## 8. 稳定性验收门槛

1. 无 `Index out of range`、`EXC_BAD_ACCESS`、OOM 崩溃；崩溃率 < 0.1%（灰度）。
2. 10 分钟推荐流 footprint 增长 < 20%，无持续线性增长；峰值 < 300MB（真机目标，按机型）。
3. 关闭播放器后 2s 内 AVPlayer/播放会话数回落；锁屏命令仍由当前会话接管。
4. 快速搜索/切页 100 次后 `HGCore.pending == 0`；无永久 loading。
5. 弱网/断网/风控下均有可行动错误和重试；不无限重试/不风暴。
6. PiP/后台/锁屏/耳机/来电中断回归通过。
7. Swift 6 严格并发模式构建通过（或明确记录例外）。
