# 01 · 项目总览与审计基线

> 审计对象：`/Users/zhiyangyang/Workspace/GuoDuo`  
> 分支：`feature/ipad-ui`，基线提交：`5cc760b feat(播放): 搜索/我的点击直接播放，播放器改为右侧滑入`  
> 审计日期：2026-12-09  
> 审计方式：全量代码走查 + 模拟器构建运行 + 指定页面 UI 测试 + Time Profiler / Leaks / footprint 采样  
> 本轮不修改业务代码，不改变接口行为。

## 1. 项目定位

果多（HongGuo）是一个非官方红果短剧 iOS 客户端，同时适配 iPhone / iPad。界面和播放全部原生实现（SwiftUI + AVPlayer），仅把红果取源 / 签名 / 目录等逻辑放在 JavaScriptCore 中运行，播放核心使用绿果 Rust 静态库。

核心特征：

- 单页 App：启动直接进入全屏竖滑漫剧推荐流，不再有独立首页 / Tab 栏。
- 推荐流一屏一部，只放一集；看全集时把当前 `HGPlaybackSession` 直接交给完整播放器（handoff）。
- 播放器支持竖滑切集、横滑快进、长按 2×、倍速、画中画、弹幕、环境光、锁屏信息、听书模式。
- 账号相关：手机号/扫码登录、云端历史、收藏、预约、云端进度上报。
- 内容来源：LVCore（Rust，优先）→ 打包的 JS 核心（`hgcore.js`，兜底）→ 公开页/官网兜底。
- 分发方式：未签名 IPA，非 App Store 上架；最低 iOS / iPadOS 18.4。

## 2. 目录与模块

| 目录 | 职责 | 规模/备注 |
|---|---|---|
| `HongGuo/App/` | App 入口、根路由、播放器承载、全局环境值 | `HongGuoApp.swift` 182 行 |
| `HongGuo/Core/` | JS 核心宿主、LVCore 封装、数据模型、缓存、媒体流、存储、统计 | 最大模块，约 3.7k 行 |
| `HongGuo/UI/` | 推荐流、搜索、详情、我的、关于、Design System | `HGFeedView` 797 行、`HGMineView` 1009 行 |
| `HongGuo/Player/` | 播放会话、播放页、手势、弹幕、环境光、画中画、侧栏 | `HGPlayerScreen` 1899 行、`HGEpisodePlayer` 986 行 |
| `HongGuo/Storage/` | 缓存统计、清理、存储圆环 | 626 行 |
| `Vendor/lvguo/` | 绿果 Rust 静态库及 C 头文件 | 第三方核心，优先取源/解密/本地媒体服务 |
| `Vendor/Openhongguo/` | Openhongguo 统计 SDK（预编译 XCFramework + Swift 包装） | 第三方依赖，仅读统计 |
| `core/` | JS 取源核心、Node 构建脚本、shim、上游搬运代码 | 构建期依赖 Node/esbuild；运行时打包为 `hgcore.js` |
| `HongGuoUITests/` | 6 个 UI 测试文件，网络真实请求 | 无单元测试、无性能测试 |
| `docs/` | Design System 文档、发版说明、安装说明 | `PRIVACY.md` 位于根目录，内容已过期 |

Swift 代码统计：61 个 `.swift` 文件，15,223 行（不含 `build/`、`core/node_modules/`）。其中业务代码约 11k 行，Vendor Swift 约 2.4k 行。

## 3. 架构与关键数据流

```
HongGuoApp
  └─ HGRootView
       └─ HGPlayerHost(content: NavigationStack { HGFeedView })
            ├─ HGFeedModel (shared)  推荐池 / 预取 / 存货 / 账号流
            │    ├─ HGAPI.detail → LVCore.detail → JS episodes
            │    ├─ HGAPI.source → LVCore.source → JS source
            │    └─ HGMediaCache/HGProgressive 边下边解
            ├─ HGPlaybackSession  当前集 + standby + prevSlot + spare
            │    ├─ AVPlayer / AVPlayerItem / AVPlayerItemVideoOutput
            │    ├─ HGAudioSession / HGAudioKeepAlive / DYPictureInPicture
            │    └─ 弹幕 / 环境光 / 锁屏 / 播放进度
            ├─ HGPlayerScreen(feedSession:) 当前页 UI
            └─ HGPlayerScreen(handoff/request) 完整播放器叠层
```

播放相关有三条入口，彼此的状态和生命周期处理不一致：

1. 推荐页内部叠层：`HGFeedView.full = .handoff/.request`，无 modal 动画。
2. 根级 `HGRootView.fullScreenCover(item: $router.player/demo)`；`router.player` 实际未被赋值，属于遗留路由。
3. 搜索 / 我的 / 详情通过 `HGPlayerHost` + `hgPresentsPlayer` 环境闭包呈现播放器。

这造成三套“谁来 suspend / resume / stop / 清理锁屏”的规则，是播放器生命周期问题的主要来源。

## 4. 构建与测试基线

- Xcode：27.2（27B52），iOS 27.0 Simulator。
- 模拟器：iPhone 18 Pro Max（`75BC60D9-...`）、iPad Pro 11-inch M5（`2F106B5B-...`）。
- 构建：`xcodebuild build` 成功；`xcodebuild analyze` 仅有警告，无 error。
- 运行：iPhone 与 iPad 均可启动、登录态/推荐流/播放可用。
- 已跑测试：
  - `HGIpadFeedChannelsTests/testMineSettingsSection`：通过（21.0s）。
  - `HGDesignSystemTests/testLightAccessibilityMineAndSettings`：通过（17.4s）。
  - `HGFeedChromeTests/testChromeStable`（配合 Time Profiler 采集）：通过（整体 xcodebuild 69.5s）。
- 测试结果均来自真实网络环境，存在网络相关波动；未使用固定 mock fixture。

## 5. 基线性能数据（模拟器，详见 02）

| 场景 | 结果 |
|---|---|
| 全新安装冷启动到首帧 | **9.54s**（命令发起时刻到 `feed ep1 起播`，模拟器 + 实网 + Debug） |
| 进程被杀后温启动到首帧 | **2.18s / 2.01s**（三次采样中的两次有效） |
| 首次取详情 + 取源 | 详情约 366ms，取源约 3,554ms |
| LVCore 首次初始化 | 首个日志后约 1.34s（在后台队列，但推荐流等待它） |
| 推荐流自动滑动 200s | 物理内存 82MB → 213MB，peak 约 340MB；items 70 个（约 250s），持久化存货仅 9 个 |
| 完整播放器连续 28 集 | 每集转正到首帧 410–490ms；物理内存 138–224MB，无明显单调增长 |
| Time Profiler 推荐流 30s | 主线程活跃 1.85s（约 6.2%）；弹幕 tick 约 98ms，`HGFeedModel.persist` 约 8ms |
| Time Profiler 完整播放器 25s | 主线程活跃 1.76s（约 7%）；弹幕 tick 约 75ms；环境光约 4ms |
| Leaks（推荐流约 200s） | 815 个 leak / 80.8KB；232 个 `MTLSimSamplerState`（模拟器 Metal 噪声），未发现 App 对象根泄漏 |

> 重要限制：以上均为 **Debug 构建 + Simulator**，不能直接外推为真机数值；SwiftUI、Animation Hitches、Network、Allocations 模板在模拟器上无法产出有效数据，已标注为未验证，真机验收时需重测。

> 实施状态（2026-12-10）：64 项中 56 项已修（含待真机验证）、8 项部分修复、0 项完全未动；详见 `11_Implementation_Log.md`。

## 6. 问题统计与总登记

优先级定义：

- **P0**：已确认的必现崩溃、数据丢失、安全漏洞。
- **P1**：高概率影响主流程/性能/稳定性，发布前应处理。
- **P2**：明确缺陷或高风险技术债，进入近期优化。
- **P3**：清理项、一致性、文档、低风险优化。

| 优先级 | 数量 |
|---|---:|
| P0 | 0 |
| P1 | 14 |
| P2 | 30 |
| P3 | 20 |
| 合计 | **64** |

> 本表是本次审计的主登记表；各专项报告按 ID 展开证据、根因、风险与验证方法。P0 = 0 不代表没有严重问题，只表示没有在本轮环境和代码路径中确认“必现崩溃/数据丢失”。

### P1（14）

| ID | 模块 | 问题 |
|---|---|---|
| PERF-01 | 启动 | 冷启动首帧 9.5s：JS 核心同步启动 + LVCore 懒初始化 + 首次取源串行 |
| PERF-02 | 推荐流 | `items` 无上限、页面全尺寸封面被保留，200s 内存近三倍 |
| PERF-04 | 播放/缓存 | 播完/滑走的下载任务不取消，`.part` 未计入预算，磁盘/网络可超限 |
| PERF-05 | 图片 | 封面按原图解码并保留，无按显示尺寸降采样 |
| PERF-06 | 环境光 | 当前/下一集/上一集三个 `DYAmbientFrameView` 同时 6fps 取帧 |
| PERF-07 | 弹幕 | 无数据/暂停时仍以 120fps CADisplayLink 运行 |
| PLAYER-01 | 播放器 | 0.6s 延迟 stop 会清掉刚恢复的锁屏/耳机命令 |
| PLAYER-02 | 播放器 | 推荐页进详情后 suspend，返回不 resume |
| STAB-01 | 播放器 | `HGPlayerRequest.index` 未校验，越界可在 `episodes[index]` 崩溃 |
| STAB-02 | 播放核心 | 整集下载解密一次读入内存，512MB 上限可造成 >1GB 峰值 |
| NET-01 | 网络 | 大多数 JS 调用不支持取消，continuation 可能永久挂起 |
| NET-02 | 网络 | 每集立即请求公开页兜底；stats 失败重试放大请求 |
| BUG-01 | 播放器 | handoff 完整播放器未设置 `onSeriesEnd`，最后一集不接下一季 |
| BUG-02 | 数据一致性 | 云端历史“删除”只删本地，刷新后复活 |

### P2（30）

| ID | 模块 | 问题 |
|---|---|---|
| PERF-08 | 清晰度 | 未测网速时自动档直接选 1080P（首个 15MB 片源） |
| PERF-09 | 推荐流 | `persist()` 在主线程做 JSON 编码 + 原子写 + 同步文件存在性检查 |
| PERF-10 | 评论 | 每条评论每次渲染新建 `DateFormatter` |
| PERF-11 | 详情 | `HGDetailBody` body 读 `library.progress`，播放时每 5s 重建整个选集网格 |
| PERF-12 | 缓存 | `HGMediaCache` 首次访问同步扫描/清理 1GB 缓存目录 |
| PERF-13 | 缓存 | source/stats/series/public/rail/suggest 等 TTL 缓存无容量上限与淘汰 |
| PERF-14 | 推荐流 | 非当前页全屏 `HGCover` 直接 `blur(radius: 18)` |
| PLAYER-03 | 画中画 | `stop()` 不 `invalidate` 画中画控制器/图层 |
| PLAYER-04 | 播放/账号 | 每集 activate + stop 两次 force 进度上报，可能触发风控/限流 |
| PLAYER-05 | 播放器 | 完整播放入口 stop 不清当前 item / spare，资源释放不确定 |
| NET-03 | 搜索 | 每次输入请求联想；每条无封面联想再发一次完整搜索 |
| NET-04 | 剧集 | 三套季列表加载管线，兜底顺序与结果可能不一致 |
| STAB-03 | 核心 | `HGCore.boot` 强解包 JSContext；脚本缺失时无降级路径 |
| STAB-04 | 核心 | LVCore 使用 concurrent queue 调用未文档化线程安全的 Rust 核心 |
| STAB-05 | 媒体流 | `HGProgressive` 有跨锁读取、readHandle 不关闭等并发/资源风险 |
| STAB-06 | 并发 | `HGMediaCache` actor init 访问隔离状态，Swift 6 模式会升级为错误 |
| UI-02 | iPad | 从搜索/我的打开的完整播放器不使用宽屏 chrome |
| UI-03 | 外观 | 播放器右侧详情强制 `.dark`，与“面板跟随外观”文档冲突 |
| UI-04 | 手势 | 双指捏合变成持久 zoom，不是文档/发版说明的“切铺满” |
| UI-05 | 无障碍 | 大字号下推荐信息行重叠、我的快捷入口副标题被裁切 |
| ANIM-01 | 动画 | `cleanTask` / `lockBadgeTask` / `commentTipTask` / toast 等任务无退出清理 |
| ANIM-02 | 动画 | 多处动画不处理 Reduce Motion（页面滑动、提示循环等） |
| ARCH-01 | SwiftUI | `@Entry var hgPresentPlayer` 存闭包触发依赖失效警告 |
| ARCH-02 | 架构 | `HGPlayerScreen` / `HGEpisodePlayer` / `HGMineView` / `HGFeedModel` 职责过重 |
| DOC-01 | 文档 | `PRIVACY.md` 仍在描述已下线的反馈、相机、相册功能 |
| DOC-02 | 文档 | README / 发版说明的 0.5s 起播、捏合铺满、自动接季与代码不一致 |
| TEST-01 | 测试 | 仅 UI 测试、依赖真实网络、sleep 等待、无单元/性能/内存回归 |
| DUP-02 | 重复 | 三套季列表加载逻辑 |
| DUP-05 | 重复 | 两套播放器信息/chrome 布局与面板 frame 代码 |
| DUP-06 | 重复 | 五套 TTL 缓存原语 |

### P3（20）

| ID | 模块 | 问题 |
|---|---|---|
| DEAD-01 | 死代码 | `HGChip` / `HGPageHeader` / `HGStateView` / HGMotion/HGHaptic/HGShadow/HGMaterial 未使用 |
| DEAD-02 | 死代码 | `DYVideoFit` 大部分 API、弹幕旧布局、`snapshot()`、PiP 多数 API 未使用 |
| DEAD-03 | 死代码 | `HGSeriesReview(s)`、`HGAPI.reviews/find/suggest/postComment/postDanmaku/cloudHistory` 等未使用 |
| DEAD-04 | 死代码 | `HGT`、`HGCore.version`、`HGRootRouter`、若干未读属性/辅助方法 |
| DEAD-05 | 死代码 | JS 电视登录/find/reviews 等导出，`abortcontroller-polyfill` 未被引用 |
| DUP-01 | 重复 | 计数格式化在 4 处重复 |
| DUP-03 | 重复 | 详情→播放请求的“补全 series + 进度定位”在 4 处重复 |
| DUP-04 | 重复 | 我的页 compact / iPad 账号头重复 |
| DUP-07 | 重复 | 搜索/我的/推荐流补全 series 字段的重复代码 |
| DUP-08 | 重复 | 详情页与选集面板两套季 chip 栏 |
| PERF-03 | 诊断/候选 | 原假设“并发重复请求”；复核为串行 `fillLoop` 的日志噪声与 pool 覆盖风险（非 P1 网络放大） |
| PERF-15 | 诊断 | `HGTrace` 全局写日志、`once` 在 body 内入队、无开关 |
| STAB-07 | 编译告警 | `HGMineView` 使用 Combine `Timer.publish` 但未 import Combine |
| UI-06 | iPad | 侧栏选中行是整行粉色矩形，与 iOS 26 侧栏样式不一致 |
| UI-07 | 无障碍 | 多处点击目标 < 44pt（28/32/34pt chips） |
| NET-05 | 缓存 | `URLCache` 配置与存储分类注释过期；实际封面走 HGImageCache |
| NET-06 | 网络 | 每次启动请求热更清单，且当前清单 v2 低于最低热更版本 3 |
| DOC-03 | 文档 | Design System 文档把未使用组件列为使用中 |
| BUILD-01 | 工程 | 本地 `build/` 2.8GB、无 CI、无性能门槛 |
| SEC-01 | 合规 | 未提供 `PrivacyInfo.xcprivacy`，第三方统计 SDK 未在隐私文档披露 |

## 7. 文档审计摘要

| 文档 | 结论 |
|---|---|
| `README.md` | 总体架构/功能描述准确；但“起播大约 0.5 秒”“双指捏合切铺满”“评论只做看”等描述与实际行为或代码残留不一致。 |
| `docs/design-system.md` | Token 定义清晰；但把 `HGChip`/`HGPageHeader`/`HGStateView`/HGMotion/HGHaptic 等未使用组件列为现行组件；页面实际仍大量使用固定字号/非规范间距。 |
| `PRIVACY.md` | **已过期**：仍在描述“问题反馈”“扫电视二维码”“保存到相册”，而 README 明确这些功能已下线；未披露 `Openhongguo` 统计 SDK 的使用。 |
| `docs/releases/*` | 历史发版说明，保留即可；v1.1.8 中“双指双击铺满”、v1.1.7 中“本季播完自动接下一季”与当前代码/发现的问题需核对。 |
| 代码注释 | 多处注释描述与实现不一致：`DYPictureInPicture`、`HGProgressive`、`HGFeedModel`、`HGCore` 等已在本报告逐一指出。 |

## 8. 全项目健康结论

1. 编译、启动、推荐流、搜索、我的、详情、完整播放、iPad 分栏均可运行；基础功能覆盖完整。
2. 当前最大风险不是“无法运行”，而是 **长时间使用的内存增长**、**播放器生命周期分叉**、**网络请求放大与取消缺失**。
3. P1 问题集中在 4 个系统边界：启动链路、推荐流数据生命周期、播放器会话/远程控制、JS 核心调用边界。
4. P2 问题主要是性能与可维护性债：图片解码、弹幕/环境光常驻刷新、重复季节/播放器/缓存实现、文档与测试滞后。
5. P3 清理项很多，但不建议一次性大删；应先补动态调用清单、单元测试和真机性能门槛，再分批清理。

## 9. 审计范围与未覆盖说明

- 已逐文件阅读 `HongGuo/` 下全部 61 个 Swift 文件、`core/entry.js`、`core/build.cjs`、`core/shims/*`、`project.yml`、`README`、`docs/design-system`、`PRIVACY`。`Vendor/Openhongguo` 只审计了对外接口与调用边界，未逐行审计其上游 SDK 内部实现；`core/upstream` 为上游搬运代码，重点审计了传输、签名、设备身份和取消边界。
- 未在真机运行 Instruments SwiftUI / Animation Hitches / Network / Allocations；模拟器明确不支持。
- 未做真实 iPad 分屏 / Stage Manager 多窗口测试；只测了 iPad 全屏 Portrait 与既有 UI 测试场景。
- 未做弱网、断网、磁盘写满、服务端 5xx、账号风控等故障注入；这些在 09 / 10 中列为风险与回归项。
- 01–10 为审计基线；2026-12-10 起已按确认开始实施第一批修复，见 `11_Implementation_Log.md`。未实施项仍需确认后再改。
