# 03 · 动画专项审计

> 关联问题：ANIM-01、ANIM-02、UI-03、UI-04、UI-06、PERF-06、PERF-07、PLAYER-01、PERF-14。  
> 说明：本轮无法在模拟器运行 SwiftUI / Animation Hitches Instruments；以下结论来自代码路径、真实 UI 测试截图、Time Profiler 主线程热点与日志。未标注“已实测”的项均为代码确认或风险。

> 实施状态（2026-12-10）：ANIM-01 / ANIM-02 / UI-03 / UI-04 / UI-06 / UI-07 已修；详见 11。

## 1. 动画清单

| 动画/动效 | 位置 | 驱动方式 | 生命周期 | 风险 |
|---|---|---|---|---|
| 推荐流翻页 | `HGFeedView.swift:721,726` | `withAnimation(.easeInOut 0.35)` + `scrollPosition` | 受 `current` 状态驱动 | 与用户拖动/自动翻页竞争；无 Reduce Motion |
| 完整播放器叠层打开/关闭 | `HGFeedView.swift:735-760` | `Transaction.disablesAnimations`（无动画） | 会话 handoff | 设计正确；避免转场冲突 |
| 播放器右侧滑入 | `HongGuoApp.swift:152-160` | `HGPlayerPaneMotion.open = .snappy 0.30` + `.move(edge:.trailing)` | 受 request 状态 | 与页面内 `.animation` 双重声明；无 Reduce Motion |
| 评论/详情右侧面板 | `HGPlayerScreen.swift:217,225,240,246` | 同一条 `.snappy`；`.move + .opacity` | `showComments/detailShown` | 视频缩窄、栏左移、面板滑入共用；切换 detail↔comments 时同时改变分支 |
| 更多面板 detent | `HGPlayerScreen.swift:258-269` | `.snappy` + sheet detents | `moreSub`/`moreDetent` | 两层动画嵌套；旋转后高度可能过期 |
| 沉浸式菜单隐藏 | `HGPlayerScreen.swift:343-350` | `.easeOut 0.3` + 延迟 Task | `cleanTask` | Task 未在消失时取消 |
| 提示/Toast/爱心 | `HGPlayerScreen.swift:1405-1414,1820` | 短 Task + spring/easeOut；提示 `repeatForever` | 非结构化 Task | 视图退出后仍可能改状态；无 Reduce Motion |
| 进度环/进度条 | `HGPlayerScreen.swift:1828-1871` | `.linear 0.25`/`0.25` | 独立小视图 | 设计良好；避免整页刷新 |
| 环境光 | `DYVideoAmbient.swift:113-126` | CADisplayLink 4–8fps + CoreImage | `active`/window/热状态 | 三路同时运行；热状态恢复不重启 |
| 弹幕 | `DYDanmakuEngine.swift:147-156` | CADisplayLink 60–120fps | `clock.playing`/window | 无内容仍跑；暂停/离开停止不完整 |
| 弹幕弹入/清屏 | `DYDanmakuEngine.swift:128-140,174-197` | CALayer 手动位置 + CATransaction 禁用隐式动画 | epoch/seek | 正确避免了隐式动画；位置在 CPU 上每帧计算 |
| 缓存圆环 | `HGStorageRing.swift:32-55` | `TimelineView(.animation)` + animation | `clearing` | 清理中 60/120fps 重建；但仅在清理时 |
| 图片淡入 | `HGImageCache.swift:137` | `.easeOut 0.2` | `.task` | 列表/网格大量并发淡入；无 Reduce Motion |
| 手势提示 | `HGPlayerScreen.swift:1819-1821` | `repeatForever` | `onAppear` 一次 | 无 Reduce Motion；不会因 Reduce Motion 停 |
| 收起键盘/滚动 | 系统 | 系统 | 系统 | 无自定义 |

## 2. 问题详情

### ANIM-01 · 非结构化动画任务无退出清理（P2）

- **模块**：播放器 / UI 动画
- **位置**：
  - `HongGuo/Player/HGPlayerScreen.swift:343-350`（`cleanTask`）
  - `HongGuo/Player/HGPlayerScreen.swift:464-473`（`lockBadgeTask`）
  - `HongGuo/Player/HGPlayerScreen.swift:1026-1035`（`commentTipTask`）
  - `HongGuo/Player/HGPlayerScreen.swift:1405-1414`（`likeBurst` / `flash` 内 `Task`）
  - `HongGuo/Player/HGPlayerScreen.swift:1820`（提示 `repeatForever`）
- **描述**：这些 `Task` 不是 `.task` 修饰符创建的，不随视图消失自动取消；`onDisappear` 只处理 orientation / session hide，没有取消 `cleanTask` / `lockBadgeTask` / `commentTipTask`。任务在视图退出后仍会在主 actor 上改 `clean`、`lockBadgeExpired`、`commentTip`、`toast`。
- **触发条件**：打开沉浸式后 5s 内关闭播放页；显示 2× 锁定提示；点击评论锁定提示；快速双击点赞/多次 toast；切集/转屏。
- **影响**：视图延迟释放、动画状态串入下一次出现、退出后仍有主线程调度；在快速开关播放器时可能看到上一个页面的 toast/提示残留。
- **根因**：用裸 `Task` 管理 UI 生命周期，而不是与 View 生命周期绑定的 `.task(id:)` 或 `onDisappear` 清理。
- **建议**：创建统一的 `HGTransientTaskBag`（`@State` + cancel on disappear）；或把这些延迟收敛到 `HGPlayerScreen` 的 `.task(id: state)`，让 SwiftUI 负责取消。
- **风险**：取消过早会截断正常提示；需保留“视图仍在前台”的判断。
- **验证**：快速进出播放页 20 次；无残留提示、无内存增长；在 Instruments 中 Task 数回落。

### ANIM-02 · Reduce Motion 覆盖不完整（P2）

- **模块**：动画 / 无障碍
- **位置**：`HongGuo/App/HongGuoApp.swift:152-160`、`HongGuo/UI/HGFeedView.swift:721-726`、`HongGuo/Player/HGPlayerScreen.swift:1505-1511,1819-1821`、`HongGuo/Core/HGImageCache.swift:137`
- **描述**：只有 `HGStorageScreen` / `HGStorageRing` / `HGButtonStyle` 使用 `accessibilityReduceMotion`；播放器滑入、推荐翻页、双指提示循环、图片淡入等都没有。`HGMotion.respectingReduceMotion` 存在但未被这些路径使用。
- **触发条件**：系统开启“减弱动态效果”。
- **影响**：违背无障碍预期；页面滑动/弹层动画可能引起眩晕。
- **建议**：统一在 `HGMotion` 提供 `animation(_:reduceMotion:)`，所有自定义 withAnimation 走它；对 `repeatForever` 在 Reduce Motion 下改为静态/淡入淡出。
- **风险**：动效减少后用户对状态变化的感知降低，需要保留瞬时反馈。
- **验证**：打开 Reduce Motion 后逐页检查；UI 测试注入该设置。

### UI-03 · 详情面板强制深色，外观语义不一致（P2）

- **模块**：播放器 / 外观
- **位置**：`HongGuo/Player/HGPlayerScreen.swift:684-700`（`.environment(\.colorScheme, .dark)`）
- **描述**：右侧详情面板无论全局浅色/深色都强制 dark；同一播放器的“更多”面板使用 `HGAppearance.resolvedScheme` 跟随外观，评论面板不强制。`docs/design-system.md` 明确“播放器面板、选集、评论、详情跟随全局外观”。
- **触发条件**：白天外观 + iPad/横屏右侧详情。
- **影响**：视觉不一致；浅色主题下用户看到突兀的深色详情；文字/图标对比按暗色设计，若去掉强制需要重新调色。
- **根因**：详情面板背景是黑色渐变，实现者用强制 dark 简化对比度。
- **建议**：让面板背景使用 `HGMediaPalette` 的 panel 色，跟随 `HGAppearance`；或在文档中明确“详情固定深色”，并统一评论/更多。
- **风险**：浅色下背景视频透出，文字可读性；需要暗色/浅色两套截图。
- **验证**：浅色/深色/系统三态，iPhone/iPad 详情可读性；UI 测试截图对比。

### UI-04 · 捏合是持久缩放，不是“切铺满”（P2）

- **模块**：播放器手势 / 文案
- **位置**：`HongGuo/Player/HGPlayerScreen.swift:625-633`、`HongGuo/Player/DYVideoFit.swift:64-75`
- **描述**：`onPinchEnded` 只计算 `userScale = max(1, min(3, userScale * s))`，把视频 `scaleEffect` 放大并保留；没有调用 `fillWidth.toggle()`，没有使用 `DYVideoFit.pinchCommit/applyPinchEnd`。README / 设置 footer / v1.1.8 发布说明写的是“双指捏合切铺满”。用户捏合后画面会一直放大，无法明确回到完整画面（只能用“更多→完整画面”重置）。
- **触发条件**：双指捏合。
- **影响**：手势行为与文档不符；画面裁切/无法恢复；用户迷惑。
- **根因**：从 DouDuo 移植时保留了临时 zoom 设计，但文案沿用了旧“铺满”语义；`DYVideoFit` 的 pinch API 成为死代码。
- **建议**：明确产品语义：要么恢复“捏合提交 fillWidth”，要么改文案为“缩放”，并增加双击/按钮复位；同时统一 `DYVideoFit` 与 `HGVideoLayer` 的实现。
- **风险**：改变现有用户手势习惯；需回归双击点赞、长按 2×、横滑快进。
- **验证**：双指捏合放大/缩小/取消；重启保持设置；文档与 UI 文案一致。

### UI-06 · iPad 侧栏选中行样式不一致（P3）

- **模块**：我的 / iPad
- **位置**：`HongGuo/UI/HGMineView.swift:220-247`（`.listRowBackground(section == item ? HGTheme.accent.opacity(0.16) : Color.clear)`）
- **描述**：iPad 侧栏选中的“设置”显示为整行粉色矩形，直角、宽度到 row inset 边界，不是 iOS 26 侧栏的圆角 selection/capsule；截图见审计附件 `ipad-mine-settings`。
- **触发条件**：iPad 竖屏/横屏，选中任一侧栏项。
- **影响**：视觉廉价/不一致；不影响功能。
- **建议**：使用 `List(selection:)` 或 `.listRowBackground` 的圆角 `RoundedRectangle`，颜色用系统 `tint`/`selection`。
- **风险**：低；只影响样式。
- **验证**：iPad 浅色/深色截图；选中行圆角与系统设置一致。

### UI-07 · 多处点击目标小于 44pt（P3）

- **模块**：全局 / 无障碍
- **位置**：`HGPlayerScreen.swift:1233-1246`（弹幕选项 pill 高 34）、`HGMineView.swift:413-429`（filter 28）、`HGPlayerSheets.swift:208-224`（选集按钮 minHeight 40）、`HGChip` 32。
- **描述**：Design System 文档要求 44×44，但多个 chip/filter/episode 按钮实际 28–40pt；大字号下更容易误触。
- **触发条件**：触摸操作、辅助功能。
- **影响**：可用性/无障碍问题。
- **建议**：视觉高度可保留 28–34，但可点击区域用 `.contentShape`/`frame(minHeight:44)` 扩展；列表行整体可点。
- **风险**：布局变高；需要视觉回归。
- **验证**：Accessibility Inspector 点击区域；iPhone SE/大字号。

## 3. 动画冲突与生命周期分析

1. **推荐流翻页与手势竞争**：`advance/step` 用 `withAnimation` 修改 `scrollPosition`，同时外层 `ScrollView` 支持用户拖动。用户正在拖动时自动翻页（视频播完）可能产生回弹/跳页；`HGFeedView.advance` 没有检查 `ScrollView` 是否正在拖动。属于 P3 风险，建议在自动翻页前判断 `scrollPhase`。当前 `HGPlayerScreen` 有 `pagerMoving`，推荐流没有等价状态。
2. **播放器面板切换**：`openComments()`/`openAllEpisodes()` 在同一个 withAnimation 里同时改两个状态；ZStack 分支从详情切到评论会插入/移除两个视图，两个 `.move(.trailing)` transition 重叠，可能出现内容交叉淡入而不是单一滑动。建议统一为“一个 pane 状态枚举”而不是两个 Bool。
3. **转屏与动画**：`HGPlayerScreen` 用 `resizeGuard` 防误切集，推荐流 `HGFeedView` 没有；旋转时 `current` 可能被重置到 `items.first`（`onChange(of: posture)` 中如果 current 不在列表），需要真机回归。
4. **重复动画**：`HGTwoFingerHint` 的 `repeatForever` 只在首次出现时启动，但 `HGTrace.once` / `HGGestureHint` 状态分散；如果视图被重建而未重置 `go`，可能重新播放。当前 `playerShown` 只防止第二次出现，不防止同一实例重建。
5. **动画生命周期**：`DYAmbientFrameView`、`DYDanmakuEngine` 都有 `didMoveToWindow` stop，但 ambient 不会在热状态恢复后重启；`DYDanmakuEngine` 在 App 进入后台时依赖 window 变化停止，若 window 保持非 nil 可能继续运行（播放器后台听书场景）。
6. **过渡与 Reduce Motion**：所有自定义 `withAnimation` 都没有统一入口；未来应把 `HGMotion` 变成唯一动画工厂，而不是留着未使用的 token。

## 4. 统一优化建议

1. **建立动画层级**：系统转场（页面 push）→ 容器转场（玩家滑入/面板）→ 局部反馈（toast、进度、点赞）→ 内容动效（弹幕、环境光）。每层只允许一个驱动者。
2. **统一动画 token**：`HGPlayerPaneMotion`、`HGMotion`、硬编码 0.2/0.25/0.3/0.35 合并为 `HGMotion.fast/standard/emphasized/sheet`，并提供 `respectingReduceMotion`。
3. **面板状态枚举化**：`HGPlayerScreen` 用 `PaneState { none, comments, detail }` 替代两个 Bool，避免两套 transition 同时生效。
4. **所有延迟任务绑定生命周期**：用 `.task(id:)` 或统一 cancellation bag；禁止裸 `Task` 在 View 内延时后改状态。
5. **环境光/弹幕按“可见且有内容”启停**：active 只给当前页；无弹幕停止 DisplayLink；热状态/低电量降帧。
6. **动画验收**：真机 Animation Hitches + SwiftUI + Core Animation 三套；必须覆盖 Reduce Motion、低电量模式、后台切换、转屏。

## 5. 本轮未验证的动画风险

| 风险 | 原因 | 后续验证 |
|---|---|---|
| 面板滑入/评论打开 hitch | SwiftUI/Animation Hitches 模拟器不支持 | 真机 Instruments；iPad 侧栏 |
| 弹幕 120fps 对主线程影响 | 已测主线程 tick 98ms/30s，但无 GPU 数据 | 真机 Time Profiler + Core Animation |
| 环境光三路 GPU 负载 | 未取得 GPU 数据 | 真机 Metal System Trace/Power Profiler |
| 转屏时推荐流位置跳变 | 没有专项 UI 测试 | 转屏 UI test / 真机录像 |
| 大字号下动画布局 | 仅截图验证 | Accessibility Inspector + 视频 |
