# 10 · 综合评估与优化路线图

> 输入：01–09 专项报告。  
> 原则：**先确认、再优化；先行为正确，再性能；先可观测，再重构。**  
> 本文件是审计基线路线图；2026-12-10 已开始实施第一批修复，实际进度与已验证项见 `11_Implementation_Log.md`。

## 1. 全项目问题统计

| 优先级 | 数量 | 占比（约） | 说明 |
|---|---:|---:|---|
| P0 | 0 | 0% | 未确认“必现崩溃/数据丢失/安全漏洞” |
| P1 | 14 | 22% | 主流程性能/生命周期/崩溃风险 |
| P2 | 30 | 47% | 明确缺陷、技术债、适配/文档 |
| P3 | 20 | 31% | 死代码、重复、可维护性、文档 |
| **合计** | **64** | 100% | 见 01 主登记表 |

按模块：

| 模块 | P1 | P2 | P3 | 主要问题 |
|---|---:|---:|---:|---|
| 启动/推荐流 | 3 | 4 | 3 | 冷启动、内存增长、候选日志/池、主线程持久化、图片 |
| 播放器 | 3 | 5 | 2 | 远程命令、详情 resume、handoff、PiP、资源释放、多播放器 |
| 网络/缓存 | 4 | 3 | 2 | 取消、统计放大、搜索放大、季管线、缓存无界、`.part` |
| 稳定性/并发 | 2 | 4 | 1 | 索引、OOM、JS continuation、LV core 并发、Swift 6 |
| UI/适配 | 0 | 4 | 2 | iPad 入口、外观、捏合语义、大字号、侧栏、点击区域 |
| 动画/性能常驻 | 2 | 2 | 0 | 环境光、弹幕、任务生命周期、Reduce Motion |
| 架构/重复/死代码 | 0 | 5 | 7 | 巨型 View、缓存/季节/播放器重复、设计系统死代码 |
| 文档/测试/工程 | 0 | 3 | 3 | 隐私文档、README、测试、CI、隐私清单 |
| **合计** | **14** | **30** | **20** | 按主归属统计，跨模块问题不重复计数 |

> 统计口径：跨模块问题只计入主要模块；例如 PERF-04 计入启动/推荐流，同时在播放器/网络报告中交叉引用。

## 2. 各优先级问题列表

### P1（14）

1. **PERF-01** 冷启动首帧 9.54s：JS 核心同步启动 + LVCore 懒初始化 + 首条取源串行。
2. **PERF-02** 推荐流 items/页面无上限，200s 内存 82→213MB。
3. **PERF-04** 滑走/停止后整集下载继续，`.part` 未计入 1GB 预算。
4. **PERF-05** 封面全分辨率解码 + 视图持有，内存/滚动抖动。
5. **PERF-06** 环境光当前/下一集/上一集三路同时 6fps 取帧。
6. **PERF-07** 弹幕无内容/暂停边界仍 120fps CADisplayLink。
7. **PLAYER-01** 0.6s 延迟 stop 清掉新会话的锁屏/耳机命令。
8. **PLAYER-02** 推荐页进详情后 suspend，返回不 resume。
9. **STAB-01** 播放 index 未校验，旧进度/集数变化可越界崩溃。
10. **STAB-02** 整集解密峰值可达 >1GB，低内存设备 OOM。
11. **NET-01** 大多数 JS 调用无取消/超时；pending continuation 可永久挂起。
12. **NET-02** 公开页统计立即兜底 + stats 重试放大请求。
13. **BUG-01** handoff 完整播放器未设置 onSeriesEnd，最后一集不接下一季。
14. **BUG-02** 云端历史“删除”只删本地，刷新复活。

### P2（30）

PERF-08 自动清晰度未测速直接 1080P；PERF-09 persist 主线程 I/O；PERF-10 评论 DateFormatter；PERF-11 详情网格观察进度；PERF-12 MediaCache init 扫描；PERF-13 TTL 缓存无界；PERF-14 全屏模糊封面；PLAYER-03 PiP 不 invalidate；PLAYER-04 进度双写/限流；PLAYER-05 stop 释放不完整；NET-03 搜索联想放大；NET-04 季管线不一致；STAB-03 HGCore boot 强解包/无脚本降级；STAB-04 LVCore 并发线程安全；STAB-05 HGProgressive 数据竞争/句柄；STAB-06 Swift 6 隔离；UI-02 iPad 播放器入口布局；UI-03 详情强制深色；UI-04 捏合语义；UI-05 大字号裁切；ANIM-01 动画任务生命周期；ANIM-02 Reduce Motion；ARCH-01 环境闭包；ARCH-02 巨型 View；DOC-01 隐私文档；DOC-02 README/发版说明；TEST-01 测试体系；DUP-02 季管线；DUP-05 播放器 chrome；DUP-06 缓存原语。

### P3（20）

DEAD-01 ~ DEAD-05；DUP-01/03/04/07/08；PERF-03 候选日志/pool 可观测性（复核降级）；PERF-15 日志；STAB-07 Combine Timer；UI-06 侧栏选中；UI-07 点击目标；NET-05 URLCache/存储分类；NET-06 热更每次启动；DOC-03 Design System 文档；BUILD-01 build/CI；SEC-01 隐私清单。

## 3. 最严重的问题与根因

### 3.1 最严重 Top 5

| 排名 | 问题 | 为什么严重 | 根因一句话 |
|---:|---|---|---|
| 1 | PERF-01 冷启动 9.54s | 首次用户最先感知；首屏空白/等待接近 10s；影响留存 | 启动关键路径串行 + 主线程 JS boot + LVCore 懒初始化 + 首条取源 |
| 2 | PERF-02 / PERF-05 内存增长 | 长时间使用后 82→213MB+；可能被系统杀；图片是主因 | items 无窗口 + 全尺寸图片解码/视图持有 |
| 3 | STAB-01 索引越界 | 可直接崩溃；旧账号/剧集变化是常态 | 请求构造多点、无统一 clamp/不变量 |
| 4 | PLAYER-01 锁屏命令清除 | 用户高频使用锁屏/耳机；关闭播放器后失效，隐蔽且难排查 | 全局 removeTarget(nil) + 0.6s 延迟 stop 与 resume 竞态 |
| 5 | NET-01 取消/超时缺失 | 页面切走后请求继续；可能永久 loading/内存泄漏 | HGCore 没有 timeout/finally；JS 大多数接口无 signal |

### 3.2 根因归纳

1. **生命周期所有者不唯一**：播放器有 3 个入口，Feed/搜索/我的/详情/根路由都能创建/暂停/停止，但远程命令、PiP、音频、缓存 pin 是全局单例。
2. **数据不变量不集中**：index、episodes、season、source、stock 分散构造，clamp/校验/兜底顺序不一致。
3. **“预取/缓存”没有消费者模型**：下载、图片、条目、页面都只有“加”，没有“按使用窗口回收”。
4. **网络调用缺少统一事务边界**：没有 timeout/cancel/finally/retry 分类；请求放大靠 UI 层 guard。
5. **文档/测试滞后于重构**：功能下线后模型/API/文档仍在；UI 测试依赖真实网络，无法守住性能/内存。

## 4. 性能瓶颈与测试证据

### 4.1 已测证据

| 证据 | 数值 | 位置 |
|---|---|---|
| 全新安装首帧 | 9.54s | `02` 冷启动表 |
| 温启动首帧 | 2.18s / 2.01s | `02` |
| 首次取源 | 3,554ms | 日志 |
| LVCore 首初始化 | 1.34s | 日志 |
| 推荐流 200s memory | 82MB → 213MB；items 70（约 250s）；peak 340MB | `02` |
| 推荐流 30s 主线程 | 1.847s（6.2%）；弹幕 98ms；persist 8ms | Time Profiler |
| 完整播放 28 集 | 410–490ms/集；138–224MB | `02/07` |
| Leaks | 815/80.8KB，232 MTLSimSamplerState，无 App 根泄漏 | Leaks |
| 缓存 | 1.0GB，1GB 上限；items 70 vs stock 9 | 日志/磁盘 |

### 4.2 性能瓶颈排序

1. **启动**：JS boot / LVCore init / 首源（PERF-01）。
2. **内存**：feed items + 全尺寸图片 + Lazy 页面 + 可能的 AVPlayer 多实例（PERF-02/05，PLAYER-05）。
3. **网络/后台**：统计/公开页、未取消下载、搜索联想、候选池可观测性（PERF-03/04，NET-01/02/03）。
4. **常驻刷新**：环境光 3 路、弹幕 120fps（PERF-06/07）。
5. **主线程 I/O**：persist、MediaCache init、评论 DateFormatter（PERF-09/10/12）。

### 4.3 性能目标（建议，真机复测后确认）

| 指标 | 目标 |
|---|---|
| 温启动首帧 P95 | < 2.5s |
| 清数据首装首帧 P95 | < 5s（一般网络） |
| 推荐流 10 分钟 footprint 增长 | < 20% |
| 推荐流主线程活跃 | < 5% |
| 完整播放器切集首帧 P95 | < 800ms |
| 关闭播放器后 2s 播放器数 | 回落到当前活动会话 |
| 请求取消 100 次后 pending | 0 |
| `.mp4 + .part` 总量 | ≤ 配置上限（建议 1GB） |

## 5. 动画问题与统一优化建议

| 问题 | 统一方案 |
|---|---|
| 面板双 Bool / 双 transition | `PaneState` 枚举 + 单一 `.animation(value:)` |
| 动画 token 散落 | 所有 withAnimation 走 `HGMotion`；提供 `respectingReduceMotion` |
| 裸 Task 延时改状态 | `HGTransientTaskBag` / `.task(id:)`，退出自动取消 |
| 环境光 3 路 | 只有当前页 active；其余用 seed；热状态降载 |
| 弹幕 120fps 空转 | 无内容/paused stop；60/120 自适应；独立 clock 宿主 |
| Reduce Motion 未覆盖 | 面板/翻页/提示/图片淡入全部降级 |
| iPad 侧栏选中 | 系统 selection 样式（UI-06） |

**验收**：真机 SwiftUI + Animation Hitches + Core Animation；覆盖 Reduce Motion、低电量、后台/前台、转屏、iPad 分栏。

## 6. 重复代码清理建议

| 顺序 | 动作 | 收益 | 风险 |
|---:|---|---|---|
| 1 | `HGFormat` 统一数字/播放量（DUP-01） | 低风险、立即一致性 | 低 |
| 2 | `HGSeries.merging(detail:)`（DUP-07） | 减少字段分叉 | 低 |
| 3 | `HGPlaybackRequest.make`（DUP-03 + STAB-01） | 同时修崩溃风险 | 中 |
| 4 | `HGTTLCache` + 单一 bounds（DUP-06 + PERF-13） | 内存/可观测 | 中 |
| 5 | `HGSeasonRepository`（DUP-02 + NET-04） | 数据一致性 | 中 |
| 6 | 播放器 `Info/Rail/SidePane` 子视图（DUP-05） | 可维护性/iPad 一致性 | 高（核心 UI） |
| 7 | 账号头/季 chip 栏（DUP-04/08） | 减少重复 | 低-中 |

**不做的抽象**：不合并 `handoff/request/feedSession` 生命周期；不为 2 行相似代码建协议；不把播放器不同布局做成巨型 if/else。

## 7. 死代码清理清单

| 批次 | 内容 | 处理建议 |
|---|---|---|
| A 低风险 | HGT、HGCore.version、HGTrace.fileSize、HGImageCache.data、HGMediaCache.cachedFile/usage、HGAppInfo.upstreamURL、HGHomeModel.hasHero/top10/failed/force | 直接删除 + build/UI 冒烟 |
| B 设计系统 | HGChip/HGPageHeader/HGStateView/HGButtonStyle/HGShadow/HGMaterial/HGHaptic + 未用 token | 删除或先迁移；更新 docs/design-system |
| C 播放器 | DYVideoFit 未用 API、DYDanmaku.merged/layout、snapshot/displayReady、PiP 未用 API | 先定 UI-04 语义，再删 |
| D 业务/JS | HGSeriesReview(s)、HGAPI.reviews/find/suggest/post*、HGFind*、JS tvLogin*/find/reviews/post* | 保留一个版本兼容期；同步 Bundle/热更 |
| E 路由/策略 | HGRootRouter、HGCommentPolicy 不可达 UI | 产品确认后处理 |
| 保留 | xifan/hema、offline 清理、HGKeychain/HGNativeCrypto、delegate/@objc/JS 动态方法 | 禁止删除（01/05 已列动态调用清单） |

## 8. 架构改进建议

1. **播放器所有权**：`HGPlaybackCoordinator` 统一管理 active session、suspend reasons（detail/search/mine/full）、远程命令、音频、PiP、缓存 pin；所有入口只调用 coordinator。
2. **数据不变量**：`HGPlaybackRequest`/`HGSeasonCatalog`/`HGCachePolicy` 成为唯一构造入口；index/episodes/season 校验集中在类型初始化。
3. **下载/图片消费者模型**：`HGMediaCache` 用引用计数/优先级；`HGImageCache` 用 display-size key + cancel；推荐流 items 窗口化。
4. **网络事务层**：`HGAPIClient` 统一 timeout/cancel/retry/observability；JS `call` 承诺 `done` once；减少 JS/API 双套兜底。
5. **UI 拆分**：先拆 `HGPlayerScreen` 子视图，再拆 `HGEpisodePlayer` 职责；`HGFeedModel` 拆 pool/prefetch/stock；`HGMineView` 拆书架/设置。
6. **iPad 一致性**：`HGPlayerLayoutMode` 由可用宽度决定，不由入口决定；设置/我的统一 selection 样式。
7. **观测**：Debug HUD（pending/下载/播放器/缓存/首帧 signpost）；真机性能门槛；崩溃/卡顿看板。

## 9. 分阶段优化计划

### Phase 0 · 可观测与防回归（1–2 天）

- 添加 signpost：App init / HGCore boot / LVCore init / first detail / first source / first frame / session start / stop / remote command / PiP。
- 加 Debug HUD：pending 调用、inflight 下载、缓存量、播放器数、当前 source/tier。
- 加单元测试基建（XCTest target），先覆盖 `HGPlaybackRequest`、`HGFormat`、`HGFeedModel` stock、`HGMediaCache` 预算。
- 加冷启动/内存/请求数基线脚本（模拟器 + 真机手工）。

**风险**：低；只在 Debug/内测可见。  
**验收**：能复现 PERF-01/02/03 指标；有一键采集报告。

### Phase 1 · P1 止血（1–2 周）

| 任务 | 解决 | 风险 | 回归 |
|---|---|---|---|
| 1.1 远程命令 coordinator / owner token | PLAYER-01/05 | 中 | 真机锁屏/耳机/控制中心/四入口 |
| 1.2 detail suspend/resume 状态机 | PLAYER-02 | 中 | 四入口→详情→返回；详情内换剧 |
| 1.3 index/episodes clamp + stock 校验 | STAB-01 | 中 | 旧账号/旧版本/空集/跨季 |
| 1.4 handoff onSeriesEnd | BUG-01 | 中 | 最后一集→下一季/待上线 |
| 1.5 HGCore timeout/cancel/finally | NET-01 | 中 | 100 次取消/弱网/JS 异常 |
| 1.6 候选日志/pool 更新 | PERF-03（P3） | 低 | 冷启动日志/候选顺序/网络请求数不变 |
| 1.7 下载消费者 + `.part` 预算 | PERF-04 | 中 | 滑走/切集/磁盘/缓存管理 |
| 1.8 首装启动并行化（JS/LVCore/首源优先级） | PERF-01 | 高 | 冷启动 10 次/离线/失败 |
| 1.9 统计/公开页延后 + 取消 | NET-02 | 中 | 正常/限流/空数字 |
| 1.10 大文件解密分块/降上限 | STAB-02 | 中 | 大文件/低内存/逐字节 |

**Phase 1 退出标准**：P1 中除“内存窗口化”外全部关闭；冷启动 P95 达到目标；锁屏/详情/接季回归通过；无新增崩溃。

### Phase 2 · 内存/图片/推荐流（1–2 周）

- PERF-02 items 窗口化 + 移除已消费详情；保留轻量历史。
- PERF-05 图片按尺寸降采样/缩略图；PERF-14 预生成模糊占位。
- PERF-06/07 环境光/弹幕降载。
- PERF-09/12 主线程 I/O 后台化。
- PERF-13 缓存统一 bounds/LRU。
- 带真机 10 分钟/1 小时内存曲线；目标 footprint 增长 <20%。

**风险**：返回已看内容、滚动位置、图片清晰度；需要“已看列表”产品确认。  
**回归**：推荐流/搜索/详情/我的图片、上下滑、内存、缓存管理。

### Phase 3 · 播放器/UI 架构（2–4 周）

- ARCH-02 拆 `HGPlayerScreen` / `HGEpisodePlayer` / `HGFeedModel` / `HGMineView`；先抽子视图后改状态。
- DUP-05 播放器 chrome 统一；UI-02 iPad 四入口一致；UI-03 外观；UI-04 手势语义。
- PLAYER-03 PiP invalidate；PLAYER-04 进度合并；PLAYER-05 资源释放。
- ANIM-01/02 动画任务/Reduce Motion 统一。
- UI-05 大字号布局修复；UI-06/07。
- 测试：四象限快照、PiP/后台/锁屏、Accessibility。

**风险**：最高；播放器 UI/状态重构容易回归。必须逐块合并，开分支，真机每日回归；不允许一次重写。

### Phase 4 · 清理/文档/工程（1 周，可并行）

- DEAD-01 ~ 05 分批；DUP-01/03/04/07/08。
- DOC-01/02/03；SEC-01 隐私清单；NET-05/06；BUILD-01（CI/性能门槛）。
- 删除 `abortcontroller-polyfill`；JS/Swift API 对照表。
- 最终 `xcodebuild analyze` / Swift 6 严格并发评估。

## 10. 每项优化的风险与回归测试要求

| 优化类 | 主要风险 | 必须回归 |
|---|---|---|
| 启动并行化 | 早期调用拿不到核心；弱网/离线首屏空白 | 冷启动 10 次、离线、热更失败、账号态 |
| 推荐 items 窗口 | 滚动位置/返回已看/存货恢复 | 上下滑 100 次、旋转、刷新、杀进程重启 |
| 图片降采样 | 清晰度/头像/封面变形；缓存 key 冲突 | 所有封面入口、iPad、大字号、缓存清理 |
| 候选 single-flight | 候选顺序/轮次/去重/“只漫剧” | 冷启动、账号流失败、翻页、弱网 |
| 下载取消/预算 | 播放中断、缓存误删、磁盘统计 | 滑走/切集/清晰度/PiP/缓存管理 |
| 远程命令路由 | 多会话抢命令、锁屏信息丢失 | 四入口开关、锁屏/耳机/控制中心/后台 |
| index clamp | 续播集数变化/跨季/空列表 | 旧账号、旧 JSON、跨季、UI 续播 |
| 详情 resume | 详情内换剧后回 feed 的语义 | 四入口→详情→播放/返回 |
| handoff 接季 | feed/full 两个 handler 冲突 | 最后一集/待上线/返回 feed |
| 统计/公开页 | 数字空窗/口径 | 正常/限流/评论按钮/多集 |
| 解密分块 | 解密错误/兼容性 | SHA256 对比、大文件、低内存、老缓存 |
| 播放器 UI 拆分 | 布局跳位/关闭路径/动画 | 四象限快照 + 现有 UI 测试 + 真机 |
| 缓存统一 | 命中下降/账号串数据 | 并发同名、账号切换、清理、TTL |
| 死代码删除 | 动态调用/热更脚本 | 动态清单、Bundle/热更、全量 UI |
| Swift 6 并发 | 编译失败/行为变化 | 严格并发构建、analyze、全量测试 |

## 11. 最终建议（决策摘要）

1. **本轮先确认方案，不直接改代码。** 建议优先批准 Phase 0 + Phase 1（1.1–1.6、1.8、1.9、1.10），它们是低到中风险、对主流程收益最大的。
2. **不要在 Phase 1 同时做播放器 UI 大重构**；先统一远程命令/生命周期，再拆 View。
3. **内存优化必须和图片降采样一起做**；只裁 items 不做图片，收益有限。
4. **性能验收必须在真机**：模拟器的 9.54s/213MB 只能作为方向；SwiftUI/Animation Hitches/Network/Allocations 需真机 Instruments。
5. **每项优化都要有“请求数/内存/首帧/锁屏”四项回归之一**；没有回归的优化不进入主干。
6. **保留用户现有 Git 修改**：本轮审计未修改工作区；后续实施应在独立分支/worktree，逐项提交、可回滚。

---

## 附录：报告索引

- 01 项目总览与审计基线
- 02 性能专项审计
- 03 动画专项审计
- 04 重复代码审计
- 05 死代码审计
- 06 UI 架构审计
- 07 视频播放器专项审计
- 08 网络与缓存审计
- 09 稳定性与潜在 Bug 审计
- 10 综合评估与优化路线图（本文件）
