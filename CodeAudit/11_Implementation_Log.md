# 11 · 本轮实施记录（2026-12-10）

> 本文件记录审计后落地的修改，便于与 01–10 的基线报告对照。  
> 当前未提交 Git；所有改动仍在工作区。**没有真机**，以下 UI / 内存 / 起播数据均为 iOS 模拟器实测。

## 1. 本轮完成清单

### P1

| 问题 | 状态 | 改动 |
|---|---|---|
| STAB-01 播放 index 越界 | 已修（代码） | `HGPlayerRequest` 统一 clamp；`HGPlaybackSession.init` 防御；`HGDetailView.start` 空集/越界保护；stock decode 校验 index |
| PLAYER-01 延迟 stop 清锁屏命令 | 已修（代码，需真机） | 新增 `activeRemote` owner；`stop/suspend` 只清自己的命令；warm session 初始化即 suspended |
| PLAYER-02 详情返回不恢复 | 已修 + 回归测试 | `HGFeedView` 记录 `detailWasPlaying`，详情返回时按原状态 resume |
| BUG-01 handoff 不接下一季 | 已修（代码，待专项） | handoff 设置 `onSeriesEnd`；`continueNextSeason` 在 handoff 下走 `onSwitchSeries` |
| BUG-02 云端历史删除复活 | 已修（代码） | `HGLibrary.hiddenHistory` 按账号持久化；删除只隐藏，重新观看解除 |
| PERF-01 冷启动 | 部分修复 | JS 核心改为后台队列懒启动 + `prewarm()`；`LVCore.prewarm()`；首个候选只准备 1 部。首装仍需等 JS boot / 网络取源，模拟器冷启动 9.0–11.4s，**未确认下降** |
| PERF-02 items 无上限 | 已修（基础） | 8+1+8 窗口；`windowGeneration` 重新锚定；同步清理 source / 后台预下；窗口外封面释放内存缓存 |
| PERF-04 下载回收 / `.part` 预算 | 已修（基础） | 播放消费者计数；`stop` 释放 streamVids；`.part` 计入 1GB 预算；最多 5 路 inflight；`.part` 删除 |
| PERF-05 封面全尺寸解码 | 已修（基础） | `HGImageCache.image(maxPixel:)` 用 ImageIO 按最长边降采样；内存 key 含尺寸；网格/列表/头像/模糊背景都传目标像素 |
| PERF-06 环境光三路取帧 | 已修 | 只有当前页 `active`；standby/prev 用 seed 静态光 |
| PERF-07 弹幕空转 | 已修 | 只有正在飞或下一条 0.5s 内出场才启动 CADisplayLink；无内容即停 |
| NET-01 JS 调用无超时/取消 | 部分修复 | `HGCore.call` 45s 超时 + Task 取消调用 JS `cancel`；source/danmaku/suggest 已有 AbortController；多数短请求仍无 signal |
| NET-02 统计公开页立即兜底 | 已修 | `loadPublicStats` 延迟 700ms；stats 成功取消公开页；失败重试仍立即 |
| STAB-02 整集解密 OOM | 部分修复 | 整集兜底上限 512MB→160MB；未改流式解密 |

### P2

| 问题 | 状态 | 改动 |
|---|---|---|
| PERF-08 自动清晰度 | 已修 | 未测到网速时保守选 720P/最近低档，测速后再按带宽升 |
| PERF-09 存货主线程 I/O | 已修 | 新增 `HGFeedStockStore` actor；init 读取、编码、`hasFile` 全部离开主线程；首次补货等存货解码完 |
| PERF-10 评论 DateFormatter | 已修 | 复用静态 `DateFormatter` |
| PERF-11 详情网格反复重建 | 已修 | `HGDetailBody` 用 `resumeEpisode`，body 不再观察 `library.history` |
| PERF-12 MediaCache 同步扫描 | 已修 | 扫描/清理移到 `bootstrapIfNeeded()` actor 方法 |
| PERF-13 TTL 缓存无界 | 已修（基础） | source/stats/public 统一 `HGTTLCache`；series/detail 有数量上限；rail/suggest memo 有上限 |
| PERF-14 实时模糊全屏封面 | 已修 | 模糊背景只取 360px 缩略图，模糊成本随分辨率下降 |
| PLAYER-03 PiP 释放 | 已修（代码，需真机） | `stop()` 调 `pip.invalidate()`；真机 PiP 回归待做 |
| PLAYER-04 进度上报重复/乱序 | 已修 | `HGProgressReporter` actor 串行 + 同集同位置去重；换集立即上报 |
| PLAYER-05 stop 资源释放 | 已修 | stop 清 currentItem / spare / videoOutput / streamLoader / posters / ambientSeeds |
| STAB-03 HGCore 强解包 | 已修 | JSContext/JSValue 失败走日志降级，不再强解包崩溃 |
| NET-03 suggestCover 取消 | 已修 | 取消不再写 memo，并允许下次重试；关键词联想已有 250ms debounce + 最多 2 条 |
| NET-04 季列表多管线 | 已修 | 选集面板走 `HGSeriesCache.seasons`；自动接季走 `HGSeriesCache.laterSeasons`，统一原生 + JS 兜底/重试 |
| STAB-04 LVCore 并发 | 已修 | `LVCore.call` 加 `callLock` 串行化 Rust 调用 |
| STAB-05 HGProgressive 并发/句柄 | 已修 | `read` 在同一把锁内 seek/read；`variant/plan` 锁内读取；失败/取消关闭 readHandle |
| STAB-06 Swift 6 隔离 | 已修 | `HGMediaCache` init 只建目录，扫描在 actor 内 |
| UI-02 iPad 搜索/我的播放器布局 | 已修（代码） | `chrome` 对 `onClose != nil` 也走 wide；wide chrome 显示返回键 |
| UI-03 详情面板强制深色 | 已修 | 详情面板跟随 `HGAppearance` |
| UI-04 捏合语义 | 已修 | 按 `DYVideoFit.pinchCommit` 切铺满/完整画面，不再持久 zoom |
| UI-05 大字号裁切 | 已修（基础） | 播放器集数/播放量 `ViewThatFits` 换行；我的快捷入口自适应高度；账号头统一 |
| ANIM-01 动画任务清理 | 已修 | `onDisappear` 取消 clean/lockBadge/commentTip/toast/heart 任务 |
| ANIM-02 Reduce Motion | 已修（主要路径） | 推荐翻页、播放器滑入/面板、提示、点赞、Toast、进度环、封面淡入均处理 |
| ARCH-01 环境闭包 | 已修 | `hgPresentPlayer` 闭包改为 `HGPlayerRouter` 环境对象 |
| ARCH-02 巨型 View | 部分修复 | 已拆 `HGFeedStockStore` / `HGAccountHeader` / `HGSeasonBar` / `HGPlaybackLauncher` / 播放器信息块；`HGPlayerScreen` / `HGEpisodePlayer` / `HGMineView` 仍未整体拆分 |
| DOC-01 隐私文档 | 已修 | `PRIVACY.md` 删除反馈/相机/相册描述，补充 Openhongguo 说明 |
| DOC-02 README 起播描述 | 已修 | 起播改为 1–3 秒；release 1.1.8 的“双指双击铺满”改为“双指捏合” |
| TEST-01 测试 | 部分修复 | 新增 `HongGuoTests` 单元测试目标（格式化 / 播放请求 clamp / TTL）；新增推荐窗口回滑 UI 测试；仍无网络桩/性能门槛 |
| DUP-02 季列表管线 | 已修 | 统一到 `HGSeriesCache` |
| DUP-05 播放器 chrome/info | 部分修复 | `info/wideInfo` 共用 `infoContent`；chrome 两套布局仍未完全合并 |
| DUP-06 TTL 缓存原语 | 部分修复 | source/stats/public 统一 `HGTTLCache`；series 仍保留自有 single-flight |

### P3

| 问题 | 状态 | 改动 |
|---|---|---|
| PERF-03 候选日志/ pool | 已修 | 日志只在真正要发起公开片库请求时打印；pool 追加去重，不整体覆盖 |
| PERF-15 热路径日志 | 已修 | Release 默认关闭；`@autoclosure` 关闭时不做字符串拼接；`once` 不跳主线程；seen 有上限 |
| DUP-01/03/04/07/08 | 已修 | `HGFormat`；`HGPlaybackLauncher`；`HGAccountHeader`；`merge(detail:)`；`HGSeasonBar` |
| STAB-07 Combine Timer | 已修 | `HGMineView` 显式 `import Combine` |
| DOC-03 Design System 文档 | 已修 | 删除未使用组件/阴影/触觉示例；加入 `HGSeasonBar` / `HGAccountHeader` / `HGFormat` |
| DEAD-01 未使用 Design System | 已修 | 删除 `HGButtonStyle/HGChip/HGPageHeader/HGStateView/HGShadow` 及未使用 token；文档同步 |
| DEAD-02 播放器移植 API | 已修 | 删除 `DYVideoFit` 未用 API、旧弹幕 layout、`snapshot`、`displayReady`、PiP 未用方法 |
| DEAD-03 旧业务模型/API | 已修 | 删除 `HGSeriesReview(s)`、`HGFind*`、`HGAPI.reviews/find/suggest/cloudHistory/post*`、`HGGenre` |
| DEAD-04 未使用成员/路由 | 已修 | 删除 `HGT`、`HGRootRouter`、`HGHomeModel` 遗留、`HGCore.version`、`HGCoreUpdater.activeVersion`、`HGAppInfo.upstreamURL`、`HGImageCache.data`、`HGMediaCache.cachedFile/usage`、不可达评论锁定 UI |
| DEAD-05 死 JS / 依赖 | 已修 | 删除未用 JS 导出与 `abortcontroller-polyfill`；重新生成 `HongGuo/Resources/hgcore.js` |
| UI-06 iPad 侧栏选中样式 | 已修 | `listRowBackground` 改为圆角 `RoundedRectangle` |
| UI-07 点击目标 | 已修（主要） | 更多 pill / 我的 filter / 选集格 / 季 chip 扩到 44pt 可点区域 |
| NET-05 URLCache 注释 | 已修 | 注释明确系统 URLSession / 封面 / 视频三套缓存边界 |
| NET-06 每次启动热更清单 | 已修 | 6 小时内只查一次；有效清单才记时间，断网下次重试 |
| BUILD-01 CI | 部分修复 | 新增 GitHub Actions build + JS core 构建；仍无性能门槛/真机门禁 |
| SEC-01 隐私清单 | 已修 | 新增 `HongGuo/PrivacyInfo.xcprivacy`，App 包内已包含 |

## 2. 关键代码位置

- `HongGuo/Player/HGEpisodePlayer.swift`
  - `HGPlayerRequest.init` clamp；`HGPlaybackSession.init` 防御
  - `activeRemote` + `clearRemoteCommandsIfActive`
  - `stop()` 资源清理
  - `HGWeakSessionBox`
- `HongGuo/Player/HGPlayerScreen.swift`
  - ambient 仅当前页 active
  - `episodeMeta` ViewThatFits；`infoContent` 共用
  - handoff `onSeriesEnd` + `continueNextSeason`
  - iPad wide chrome
  - Reduce Motion 覆盖
  - `HGProgressRing` 动画
- `HongGuo/UI/HGFeedView.swift`
  - detail resume 状态
  - 首部只准备 1 部
  - 8+1+8 窗口 `trimWindow()` / `windowGeneration`
  - stock 异步加载
  - 非相邻页不加载全屏封面
- `HongGuo/UI/HGFeedStockStore.swift`
  - 存货 JSON 读写 actor
- `HongGuo/Core/HGImageCache.swift`
  - `maxPixel` 缩略图；32MB 内存；窗口外封面释放
- `HongGuo/Core/HGMediaCache.swift`
  - `bootstrapIfNeeded()`；播放消费者；`.part` 预算；5 路 inflight
- `HongGuo/Core/HGCore.swift`
  - JS 懒启动 / prewarm；45s 超时 + 取消
- `HongGuo/Core/HGTrace.swift`
  - Release 关闭 + `@autoclosure`
- `HongGuo/Core/HGTTLCache.swift`
  - 统一 TTL + LRU
- `HongGuo/Player/HGPlaybackLauncher.swift`
  - 详情补全 / clamp / 续播 / 云端分集定位
- `HongGuo/UI/HGSeasonBar.swift` / `HGAccountHeader.swift` / `HGFormat.swift`
- `HongGuoUITests/HGPlayerLifecycleTests.swift`
  - “更多→看全集→返回推荐流继续播放”
- `HongGuoUITests/HGFeedWindowTests.swift`
  - 前进 14 屏再回滑 10 屏，跨窗口边界不崩

## 3. 验证结果

### 构建

`xcodebuild build` 成功；剩余 warning 仅为：
- `Vendor/lvguo/lvguo_core.h` 注释 warning；
- AppIntents 无依赖 warning（系统工具）。

App 自身 Swift warning 已无（`@Entry` 闭包、`HGImageCache` async lock、Combine 均处理）。

### 单元 / UI 回归（全部通过）

| 测试 | 结果 |
|---|---|
| `HongGuoTests`（HGFormat / HGPlaybackLauncher / HGTTLCache） | 5 tests，0 failures |
| `HGPlayerLifecycleTests/testFeedMoreDetailReturnResumes` | 通过 16.6s |
| `HGFeedChromeTests/testChromeStable` | 通过 34.4s |
| `HGFeedWindowTests/testScrollBackAcrossTrimmedWindow` | 通过 56.7s |
| `HGDesignSystemTests/testLightAccessibilityMineAndSettings` | 通过 16.2s |
| iPad `testSearchRecommendationPlays` / `testEpisodePickerSeasons` / `testFullPlayerDetailKeepsPlaying` | 3 tests，0 failures，55.9s |

### 起播 / 内存观察

- 清数据冷启动两次：`feed ep1 起播` **9.0s / 11.4s**（首部详情 0.4–0.5s，取源 1.5s，播放器首帧 1.6–1.7s）。  
  **JS boot 已移出主线程并后台预热，但首装仍受 JS 启动 + 网络取源限制，样本不足以确认下降。**
- 预热后 `feed ep1 起播` 1.1–1.7s，和之前 1.5–2.3s 同量级。
- 180s 自动滑动（8+1+8 窗口，32MB 图片缓存）：
  - footprint 采样 **100 / 129 / 138 / 132 / 130 / 144MB**；
  - 结束时 `footprint` 头部约 **162MB**；
  - `items` 日志稳定 `10/17`；
  - 主要占用：Malloc Small 68MB、WebKit Malloc 41MB、CoreMedia HTTP Cache 12MB。
- 缓存目录：约 **1006MB mp4 + 0.75MB `.part`**，总预算未超 1GB 明显超限。

### 已验证的行为

- 推荐页 14 次前进 + 10 次回滑，窗口裁剪后不跳页/不崩溃。
- 详情返回推荐页继续播放。
- iPad 搜索推荐播放、选集季、完整播放器详情继续播放。
- 大字号“我的”/设置页无裁切崩溃。
- 最新 Debug 构建已安装到 iPhone 18 Pro Max / iPad Pro 11-inch (M5)：
  - `HongGuo.debug.dylib` SHA-256 `f3caa60e87916cac01fd6eb6842bd01795aeec5903d3fdc40815a94ba03be523`
  - `hgcore.js` SHA-256 `4568994dea2a45195c63e5a59c3fe4ba564568f69ec50a7a39b57f363ee8aee6`

## 4. 仍需真机 / 专项验证

- PLAYER-01：锁屏、控制中心、耳机线控、搜索/我的/详情/换季四入口。
- BUG-01：handoff 最后一集接下一季（多季剧 + 真实播放到结尾）。
- NET-01：弱网/JS 异常/取消 100 次后 pending 归零。
- PERF-01：真机 10 次清数据冷启动 P50/P95。
- PERF-02：真机 10 分钟 memory graph；重点看 CG Image / CoreAnimation / 播放器是否仍增长。
- PERF-04：滑走/切集后下载停止、`.part` 预算、低存储设备。
- STAB-02：moov 在尾部的真实片源，160MB 兜底是否仍可能 OOM。
- PLAYER-03：真机 PiP 进入/退出/切集。

## 5. 当前仍未完全关闭（2026-12-10 全部批次后）

### P1（3）

- `PERF-01`：JS 已改后台懒启动 + 预热；首装仍无轻量本地 stock，冷启动 9–11s，未确认改善。
- `STAB-02`：整集兜底上限 160MB，未实现真正的流式解密。
- `NET-01`：Swift 侧超时/取消完整；多数 JS 短请求仍没有 AbortSignal。

### P2（4）

- `ARCH-02`：已拆出 5 个辅助类型，但播放器 / 推荐 model / 我的页仍是大型 View。
- `DUP-05`：播放器信息块已合并；宽/窄 chrome 和面板 frame 仍有重复。
- `DUP-06`：source/stats/public 已统一；series 缓存仍有自己的 single-flight。
- `TEST-01`：有单元 / UI 测试目标；仍无网络桩、性能门槛、内存门槛。

### P3（1）

- `BUILD-01`：已有 CI build；仍无性能门禁 / 真机门禁，本地 `build/` 未清理（已 gitignore）。

## 6. 当前计数

| 状态 | P1 | P2 | P3 | 合计 |
|---|---:|---:|---:|---:|
| 已修（含待真机验证） | 11 | 26 | 19 | **56** |
| 部分修复 / 根因未完全消除 | 3 | 4 | 1 | **8** |
| 完全未修改 | 0 | 0 | 0 | **0** |
| **合计** | **14** | **30** | **20** | **64** |

> 已修不等于已关闭：`PLAYER-01`、`BUG-01`、`STAB-01`、`BUG-02`、`PLAYER-03`、`NET-01` 仍需真机/专项回归。

## 7. 建议下一步

1. 真机回归 PLAYER-01 / BUG-01 / NET-01 / PLAYER-03。
2. 真机跑 PERF-02 10 分钟 memory graph，确认 8+1+8 窗口下图片/播放器是否稳定。
3. 如需继续压内存：优先按显示尺寸继续缩小封面（`maxPixel` 已支持），再评估 `PERF-01` 的本地轻量 stock。
4. 播放器 chrome / 面板 frame 合并（DUP-05）与巨型 View 拆分（ARCH-02）单独立项，避免和播放生命周期改动混在一起。
