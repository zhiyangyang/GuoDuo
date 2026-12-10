# 07 · 视频播放器专项审计

> 关联问题：PERF-04、PERF-06、PERF-07、PLAYER-01 ~ PLAYER-05、STAB-01、STAB-02、STAB-05、NET-01、NET-02、BUG-01。  
> 重点：实例数量、生命周期、资源释放、监听器、连续播放、后台切换、异常恢复、画中画、锁屏控制。

## 1. 播放器模型

### 1.1 会话 `HGPlaybackSession`

`HGEpisodePlayer.swift:132-986` 中的 `@MainActor @Observable final class HGPlaybackSession` 同时负责：

| 职责 | 相关成员/方法 |
|---|---|
| AVPlayer 当前集 | `player`、`videoOutput`、`timeObserver` |
| 预载下一集 | `standby: Slot?`、`prepareStandby` |
| 保留上一集画面 | `prevSlot: Slot?`、`swapIn` |
| 回收播放器 | `spare`、`recycle` |
| 加载/进度/失败状态 | `status`、`failed`、`position`、`duration`、`isPlaying`、`userPaused`、`frameReady` |
| 弹幕 | `danmaku`、`clock`、`danmakuTask` |
| 统计 | `stats`、`statsTask`、`episodeFallback`、`publicStatsTask` |
| 历史/云端 | `library`、`save`、`reportCloud` |
| 锁屏/远程 | `setupRemoteCommands`、`updateNowPlaying` |
| 音频/后台/常亮 | `HGAudioSession`、`HGAudioKeepAlive`、`HGScreenAwake`、通知观察者 |
| 画中画 | `DYPictureInPicture` |
| 推荐流/完整模式 | `feedMode`、`onFeedEnd`、`onSeriesEnd`、`suspended` |
| 多季 | `onSeriesEnd` 由播放页设置 |

`HGPlaybackSession` 是全项目最复杂的类之一；一个会话可能持有 **当前 AVPlayer + standby + prevSlot + spare = 最多 4 个 AVPlayer**，再加上推荐页 `HGFeedView.warm` 的预热会话，最坏情况下 5 个。顶部注释“只有一个 AVPlayer”已经过时。

### 1.2 页面 `HGPlayerScreen`

`HGPlayerScreen` 有三种初始化：

1. `init(request:)`：普通完整播放，`HGPlaybackSession.session(for:)` 从静态 `live` 取/建会话。
2. `init(handoff:)`：从推荐页接手同一个会话，不新建。
3. `init(feedSession:)`：推荐流中的一页，不自己 start。

三种入口的 `onAppear/onDisappear` 行为不同，是 PLAYER-01/02/BUG-01 的根因。

### 1.3 播放状态机（当前代码）

```
创建 session
  ├─ feedSession: HGFeedView.focus -> suspend()/start()
  └─ request/handoff: HGPlayerScreen.onAppear -> start()

播放中
  ├─ 下一集: prepareStandby -> load 时 swapIn
  ├─ 上一集: prevSlot 保留 -> load 时 swapIn
  ├─ 快速切换: standby/prevSlot/spare 反复 recycle
  └─ 结束: feedMode ? onFeedEnd : hasNext ? next : onSeriesEnd

页面消失
  ├─ feedSession: 不 hide（外层接管）
  ├─ handoff: 不 hide（同一会话）
  └─ request: hide() -> 0.6s 后 stop()

stop()
  ├─ 取消 load/danmaku/ahead/stats/publicStats
  ├─ pause + 清 standby/prevSlot item
  ├─ feedMode 才 clear current item
  ├─ 移除 timeObserver / endObserver / 通知观察者
  ├─ 清 nowPlaying + remote targets（未 suspended 时）
  └─ 清 pin
```

## 2. 实测结果

- 28 集连续播放：standby 转正首帧 410–490ms；切集没有明显黑屏。
- 物理内存 138–224MB；无单调增长（但 RSS 在模拟器上因共享/解码映射可达 1GB，不可外推）。
- `TIME PROFILER` 25s：主线程 1.757s（7%）；弹幕 75ms；环境光 4ms；AES 解密在后台。
- 日志显示：在 DEBUG `HG_DEMO_SERIES` 测试路径下，**推荐流会话与完整播放器会话同时播放**（`feed ep2 起播` 与 `full ep28 转正` 同屏日志）。这是测试钩子的路径，不是正式入口，但说明根级播放器与 Feed 没有统一生命周期；如果未来恢复根级路由，会复现。

## 3. 问题详情

### PLAYER-01 · 延迟 stop 清掉新会话的锁屏/远程命令（P1）

- **位置**：`HongGuo/Player/HGEpisodePlayer.swift:556-586`、`HongGuo/Player/HGPlayerScreen.swift:299-302`、`HongGuo/UI/HGFeedView.swift:747-760`
- **调用链**：
  1. 从推荐页打开 `.request` 完整播放器（换季/搜索/我的等），推荐页 session 被 `suspend()`。
  2. 关闭完整播放器：`HGFeedView.closeFull` 在 0.2s 后调用 feed `resumeIfSuspended()`，feed 的 `setupRemoteCommands()` 安装自己的锁屏命令。
  3. 被关闭的完整播放器 `HGPlayerScreen.onDisappear` 调用 `session.hide()`，`hide()` 暂停并安排 **0.6s 后 stop()**。
  4. `stop()` 在 0.6s 时执行 `MPNowPlayingInfoCenter.nowPlayingInfo = nil` + `[playCommand...].removeTarget(nil)`，把 feed 刚安装的 targets 一起清掉。
- **影响**：关闭某类播放器后，锁屏/控制中心/耳机线控的播放/暂停/下一集失效，直到下次重新挂载；`nowPlaying` 也被清空。属于高概率用户可见功能缺陷。
- **根因**：远程命令中心是全局单例，代码用 `removeTarget(nil)` 无差别清理；没有 owner/generation；延迟 stop 与 resume 存在竞态。
- **建议**：
  1. 建 `HGRemoteCommandRouter` 单例，统一管理命令和当前活动会话；会话只注册/注销自己。
  2. 或每个 session 保存自己的 command target token，只移除自己的；`nowPlaying` 用 owner 判断。
  3. `stop()` 延迟执行前检查“当前活动会话是否还是我”；不是则只释放资源，不碰全局命令。
- **风险**：多会话（feed/handoff/request/PiP）顺序敏感；需要真机锁屏、耳机、控制中心测试；不要引入 retain cycle。
- **验证**：路径矩阵：feed→handoff→关闭、feed→换季 request→关闭、搜索→播放→关闭、我的→播放→关闭；每次关闭后锁屏播放/暂停/下一集都应由当前 feed 接管；用真机 + 控制中心。

### PLAYER-02 · 推荐页详情返回后不恢复播放（P1）

- **位置**：`HongGuo/UI/HGFeedView.swift:729-733,584`、`HGPlayerScreen.swift:292-295`
- **逻辑**：`openDetail()` 调用 `s.suspend()` 后 `detailSeries = s.series`；详情页通过 `navigationDestination` 推进。详情页 pop 后 `detailSeries` 变 nil，但没有任何 `resumeIfSuspended()`；`.onChange(of: prefetchPaused)` 只恢复预取，不恢复会话。
- **影响**：从推荐页点剧名/“观看全集”进入详情再返回，视频停在暂停帧，没有播放图标（`userPaused` 仍 false），用户需要再点一次；与搜索/我的的 `onDismiss: resumeAfterPanel` 行为不一致。
- **根因**：详情路由与播放器生命周期没有绑定；缺少 `.onChange(of: detailSeries)`。
- **建议**：在 `HGFeedView` 对 `detailSeries` 的 nil→non-nil→nil 做 suspend/resume；或让详情页 `onDisappear` 回调 notice；用统一 `HGPresentationState` 管理 suspend 原因（detail/search/mine/full）。
- **风险**：详情页内播放了另一部剧/另一集时，返回推荐页应恢复原推荐集还是保留新播放？需要产品定义，不能简单 resume。
- **验证**：推荐→详情→返回；推荐→详情→选集播放→关闭→返回；搜索/我的同样路径；播放状态和锁屏一致。

### STAB-01 · 播放请求 index 越界崩溃（P1）

- **位置**：`HongGuo/Player/HGEpisodePlayer.swift:247-251,319`、`HongGuo/Player/HGPlayerScreen.swift:154-174`、`HongGuo/UI/HGDetailView.swift:115,288-293`、`HongGuo/UI/HGFeedView.swift:106-113`
- **描述**：
  - `HGPlaybackSession.init` 直接 `index = r.index`，没有 `episodes.indices` 校验；`var episode: HGEpisode { episodes[index] }` 会被 `title`、`chrome`、`rail`、`load`、`stats` 等大量调用。
  - `HGDetailView.start(at:resume:)` 用 `index` 或 `library.progress(for:)?.episodeIndex` 直接构造请求；续播按钮（`HGDetailView.swift:115`）没有 clamp；如果历史中的集数大于当前详情集数（服务端减少集数、旧账号数据、跨季切换），就会越界。
  - `HGFeedModel.init` 从磁盘 stock decode 后只检查 id/文件/看过，不检查 `episode.index` 是否仍在 `detail.episodes` 内；`Item.episode` 在 `persist`/`pinStock` 中调用。
- **触发条件**：旧观看记录、剧集数量变化、切换季/账号、损坏/旧版本 stock。
- **影响**：`Fatal error: Index out of range`，首屏/播放/详情均可能崩。
- **根因**：模型没有把“有效 index”作为不变量；请求构造分散在 4-5 处，clamp 规则不一致。
- **建议**：
  1. `HGPlaybackSession.init`：校验 `!episodes.isEmpty`，clamp/拒绝非法 index；`episode` 用安全下标并返回占位。
  2. 抽出 `HGPlaybackRequest.make(...)` 统一 clamp；`HGDetailView` 续播按钮使用它。
  3. stock 解码后校验 `saved.episodes.indices.contains(index)`，非法条目丢弃。
  4. `HGPlayerScreen` 初始 `page` 也 clamp。
- **风险**：用户原本的进度可能被截到最后一集；需要 UI 提示“从第 N 集开始”而不是静默；跨季时 index 语义要确认。
- **验证**：构造 index=-1/超大/空 episodes 的单测；用旧账号历史；UI 测试续播按钮；崩溃日志监控。

### STAB-02 · 整集下载解密的内存峰值（P1）

- **位置**：`HongGuo/Core/HGStream.swift:364-398`、`HGCencDecryptor.swift:9,20-83`
- **描述**：`whole()` 使用 `Data(contentsOf: file)` 把整集读入 `plain`，`HGCencDecryptor.decrypt` 内部 `var d = [UInt8](input)` 再复制一份，输出 `Data` 再写盘；`maxBytes = 512MB`。最坏峰值约为 `file(512MB) + input(512MB) + d(512MB) + out(512MB)`，远超多数设备安全水位，可能 OOM。
- **触发条件**：moov 不在文件头、流式解析失败、老缓存/特殊片源走整集兜底。
- **影响**：低内存设备崩溃/被系统杀；后台下载时更明显。
- **根因**：整集解密按“内存数组”设计，没有流式/分块解密。
- **建议**：优先保证 progressive 路径；对 `whole` 使用分块解密（按样本/区间写文件），或把上限降到 128–200MB 并给出错误提示；避免 `input + d + out` 三份并存。
- **风险**：改动解密正确性；需要与 JS 核心/绿果输出的逐字节一致性测试。
- **验证**：512MB/200MB 样本；Instruments Allocations peak；与现实现输出 SHA256 对比；低内存模拟。

### PERF-04 · 下载任务消费者回收不足（P1）

- 详见 02。这里补充播放器视角：`stop()` 只取消 `loadTask`，而 `HGProgressive` 仍由 `HGMediaCache.inflight` 持有；`feedMode` 切换/滑走不会取消整集下载；`syncPlaybackPins` 清 pin 后缓存可能淘汰正在读取的文件。需要“播放消费者”引用计数与取消策略。

### PERF-06 / PERF-07 · 环境光/弹幕常驻刷新（P1）

- 详见 02/03。播放器视角：完整播放器同时有 3 个 slot 页面，环境光在每个 slot 都运行；弹幕面板即使空数据也保持 120fps 帧循环。二者是播放期间最大的非解码主线程/GPU 常驻成本。

### PLAYER-03 · 画中画停止不 invalidate（P2）

- **位置**：`HongGuo/Player/HGEpisodePlayer.swift:556-586`、`HongGuo/Player/DYPictureInPicture.swift:110-125`
- **描述**：`stop()` 没有调用 `pip.invalidate()` / `pip.stop`，没有移除 `HGPlayerLayerView` 的 PiP 关联；控制器/观察者/weak layer 可能继续存在；`DYPictureInPicture.invalidate` 已实现但 stop 不用。
- **触发条件**：手动进入画中画后关闭播放页、切剧、停止会话。
- **影响**：PiP 小窗可能停留/黑屏/无法再次进入；控制器和观察者延迟释放；音频会话状态不一致。
- **建议**：stop 末尾调用 `pip.invalidate()`（或在 `deinit`/页消失时）；确保 `controller.stopPictureInPicture` 回调后再清；在 `HGVideoLayer` 移除时解除关联。
- **风险**：关闭播放页时用户可能希望 PiP 继续；需要产品定义“关闭页面是否结束 PiP”。若继续，则不能停音频/会话。
- **验证**：真机 PiP 进入→关闭→再进入；切集/切剧；后台/前台；控制中心。

### PLAYER-04 · 云端进度的双写与限流风险（P2）

- **位置**：`HongGuo/Player/HGEpisodePlayer.swift:926,945-952`、`HongGuo/Core/HGLibrary.swift:95-103`
- **描述**：`activate()` 调用 `save(force: true)`，`stop()` 再调用 `save(force: true)`；`reportCloud` 的 30s 节流只在 `force == false` 时生效，所以每集至少 2 次 force 上报；切集快时 28 集可产生 50+ 次官方进度请求。
- **触发条件**：连续播放、快速切集、完整播放器/推荐流切换。
- **影响**：账号接口限流/风控；网络/电量；服务端进度可能乱序（旧请求后到）。
- **建议**：合并为“本集结束/离开时一次 + 30s 心跳一次”；用序号/时间戳防乱序；失败退避；不要每个 activate 都 force。
- **风险**：云端续播进度可能滞后；需要与服务端语义确认。
- **验证**：连续 20 集抓包统计请求数；服务端最终进度正确；弱网不重复风暴。

### PLAYER-05 · `stop()` 资源释放不完整（P2）

- **位置**：`HongGuo/Player/HGEpisodePlayer.swift:556-586`
- **描述**：
  - 非 feed 模式不清 `player.currentItem`；如果 session 被 SwiftUI/`live` 延迟释放，item/asset/decoder 仍存活。
  - `spare` 不置 nil（虽然已被 `replaceCurrentItem(nil)`，但 player 对象仍在）。
  - 不取消 `laterSeasonsTask` / `preview` 相关任务。
  - 不重置 `posters` / `ambientSeeds`（会话释放才释放）。
- **影响**：关闭播放器后内存/解码资源延迟释放；快速重开可能叠加。
- **建议**：stop 后统一清 item/spare/posters/ambientSeeds；`deinit` 兜底移除观察者/时间观察者；把 `live` 字典从“按 request id”改为弱引用/活动 owner 表。
- **风险**：handoff 需要保留会话；stop 只应在真正结束时调用，不能影响 handoff/feed。
- **验证**：关闭后 `HGPlaybackSession` 数量/AVPlayer 数量回落；Instruments Allocations；快速开关 20 次。

### BUG-01 · handoff 完整播放器不接下一季（P1）

- **位置**：`HongGuo/UI/HGFeedView.swift:735-744`、`HongGuo/Player/HGPlayerScreen.swift:274-277`、`HongGuo/Player/HGEpisodePlayer.swift:895-901`
- **描述**：推荐页 `makeSession` 只设置 `onFeedEnd`；`enterFullMode()` 只改 `feedMode=false`。`HGPlayerScreen.onAppear` 对 handoff 不设置 `session.onSeriesEnd`（guard `!handoffMode`）。播到本季最后一集时 `activate` 的 end observer 走 `else { save; isPlaying=false; onSeriesEnd?() }`，而 `onSeriesEnd == nil`，所以不查下一季。
- **影响**：主路径“推荐页→观看全集”看到最后一集直接停住；与 README/v1.1.7 “本季播完自动接下一季”不一致。
- **建议**：为 handoff 设置 `onSeriesEnd`（复用 `continueNextSeason`）；或让 `HGPlaybackSession` 在 `enterFullMode()` 时保存/转发一个 series-end handler；保证 feedMode 切回时恢复 `onFeedEnd`。
- **风险**：同一 session 同时有 `onFeedEnd` 和 `onSeriesEnd`；切换模式时要按 feedMode 分派，不能两个都触发。
- **验证**：推荐→观看全集→最后一集→自动下一季；下一季待上线提示；返回推荐页后 feed 仍按“一集一换”行为。

### BUG-02 · 云端历史删除会复活（P1，跨数据/播放）

- 详见 08/09：`HGMineView` 管理删除只删 `library.history` 和本地 `cloud` 数组；`refreshAccount()` 重新拉云端就回来。因为红果没有删除历史接口，需要本地“隐藏/墓碑”策略；否则用户会认为删除无效。

## 4. 连续播放/异常恢复测试矩阵（建议）

| 场景 | 期望 | 当前风险 |
|---|---|---|
| 播完当前集自动下一集 | 无缝、无黑屏、无重复声音 | standby 路径已实测 410–490ms；正常 |
| 快速连续上滑 10 集 | 不崩、不重复播放、内存不线性增长 | standby/prevSlot/spare 回收；PERF-04/05 风险 |
| 当前集网络中断 | 显示错误 + 重试/跳过；进度不丢 | `failed` 显示；feed 自动跳；重试路径 |
| 清晰度切换 | 当前集重载、进度保持；下一集重备 | `setQuality` 异步；旧 job 取消；风险 |
| 画中画进入/退出 | 小窗继续、回内联不黑屏 | PLAYER-03 风险 |
| 锁屏/耳机控制 | 播放/暂停/下一集可用 | PLAYER-01 已确认风险 |
| 后台听书 | 退出 App 继续音频；无画面 | 依赖 `HGBackgroundPlayback` + layer detach；需真机 |
| 来电/音频中断 | 暂停/恢复符合系统 | HGAudioKeepAlive/interruption；部分未验证 |
| 剧集完结 | 下一季或提示 | BUG-01 handoff 失败 |
| 无网络启动 | 不崩；显示已有缓存/错误 | stock 路径；HGCore boot 强解包风险 |
| 多季切换 | 新会话/旧会话停止；进度正确 | 播放页 `playSeason` 正常；feed handoff 需回归 |
| 删除 App 缓存/存储 | 不崩；重下 | `clearForStorage` 风险；pins |

## 5. 播放器优化建议（按优先级）

1. **统一会话所有权/远程命令**：建 `HGRemoteCommandRouter` + `HGPlaybackOwner`，消除 PLAYER-01/05；所有入口遵循同一 suspend/resume/stop 规则。
2. **补全不变量**：index clamp、episodes 非空、stock 校验（STAB-01）；handoff onSeriesEnd（BUG-01）。
3. **下载消费者生命周期**：`HGProgressive` 增加 consumer/priority，stop 时取消未保护下载（PERF-04）。
4. **常驻刷新降载**：环境光只当前页、弹幕无内容停帧（PERF-06/07）。
5. **资源释放**：PiP invalidate、current item/spare/picture outputs 清理（PLAYER-03/05）。
6. **进度上报**：每集一次 + 30s 心跳（PLAYER-04）；保留锁屏实时进度但不 force 云端。
7. **真机验收**：锁屏/耳机/画中画/后台/弱网/18 小时长播；Instruments Allocations/Leaks/Time Profiler。

> 播放器是本次审计风险最高的模块：不是“播放不了”，而是“多个入口/多个播放器/全局单例”的组合导致难以预测的状态。任何优化必须先统一生命周期，再动具体参数。
