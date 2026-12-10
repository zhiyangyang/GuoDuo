# 05 · 死代码审计

> 目标：识别未使用方法/变量/属性/文件/资源/依赖，同时**排除**反射、协议、通知、依赖注入、系统回调、JS 动态调用等场景。  
> 本轮不删除代码；所有清单均需确认后分批清理。  
> 结论：**没有发现整个文件完全未被任何入口引用**（`HGKeychain`/`HGNativeCrypto` 等由 JS 动态调用，不能按静态引用删除）。死代码主要是设计系统组件、播放器移植 API、旧业务模型和未使用的辅助成员。

> 实施状态（2026-12-10）：DEAD-01 ~ DEAD-05 已清理并重新生成 hgcore.js；`HGStorageFiles.Category.offline` 作为老数据迁移保留。

## 1. 动态调用排除清单

以下符号静态引用少或为 0，但**不能删除**：

| 符号/文件 | 动态入口 |
|---|---|
| `HGKeychain.get/set/delete` | `HGCore.boot` 注册为 JS `Native.kvGet/kvSet/kvDel`，由 `entry.js` 通过字符串调用 |
| `HGNativeCrypto.*` | `Native.random/digest/crypt/gzip/gunzip` JS 桥 |
| `HGCore` `Native.*` block、`urlSession(_:task:willPerformHTTPRedirection:)` | JavaScriptCore + URLSession delegate |
| `HGAppDelegate.application(_:supportedInterfaceOrientationsFor:)` | UIApplicationDelegate 系统回调 |
| `PlayerGestureView.Coordinator` 的 `@objc handle*` | UIGestureRecognizer target/action |
| `HGPictureInPicture` 的 `pictureInPictureController*` | AVKit delegate |
| `HGStreamLoader.resourceLoader(_:shouldWaitForLoadingOfResource:)` / `didCancel` | AVAssetResourceLoader delegate |
| `DYDanmakuEngineTick` / `DYAmbientTick` 的 `@objc tick` | CADisplayLink target/action |
| `DYStorageFiles` / `HGStorageFiles` 的 offline 分类 | 老版本离线数据迁移；有历史用户数据 |
| `xifan:` / `hema:` 过滤 | 老版本片源/存货兼容；有历史 UserDefaults/文件 |
| `HGMediaCache` / `HGSeriesCache` 的 `Codable` 模型 | JSON 持久化/恢复；动态 decode |
| UI 测试使用的 `accessibilityIdentifier` | XCUITest 字符串查询 |

## 2. 死代码清单

### DEAD-01 · 未使用的 Design System 组件/Token（P3）

- **文件**：`HongGuo/UI/DesignSystem/Components/HGButtonStyle.swift`、`HGChip.swift`、`HGPageHeader.swift`、`HGStateView.swift`；`HGMotion.swift`、`HGHaptic`、`HGShadow.swift`、`HGMaterial`；`HGSpacing.swift`、`HGFont.swift`、`HGLayout.swift` 中的若干 token。
- **证据**：
  - `HGChip` / `HGPageHeader` / `HGStateView` 全项目仅声明，无调用。
  - `HGHaptic` / `HGShadow` / `HGMaterial` 仅声明；`HGMotion` 只被 `HGButtonStyle` 使用，而 `HGButtonStyle` 只被未使用的 `HGStateView` 使用。
  - `HGLayout.pagePadding`、`HGSpacing.cardGap/rowGap/massive`、`HGFont.pageLargeTitle/mediaCaption`、`HGMotion.emphasized` 无引用。
  - `HGTheme.settingBlue/settingRed/settingIconFill` 未被使用（设置图标只用了 gray/orange/green）。
- **影响**：文档误导（docs/design-system 把它们列为现行组件）；维护者以为页面在使用统一组件；增加编译/认知成本。
- **建议**：二选一：
  1. 保留并真正迁移页面到这些组件（工作量大，且会改变 UI）；
  2. 删除未使用文件/Token，并更新文档。
  推荐先删除 `HGChip/HGPageHeader/HGStateView/HGButtonStyle/HGMotion/HGHaptic/HGShadow/HGMaterial` 中确认无用的部分，但**保留 `HGMotion` 作为后续统一动画入口**（见 03），先不删除；其余分两批。
- **风险**：`HGStateView`/`HGChip` 可能被未来分支使用；删除前需确认没有未提交/其他分支依赖。`HGMotion` 建议保留并补 `respectingReduceMotion`。
- **验证**：全量 build + UI 测试；无 `cannot find`；设计文档与代码一致。

### DEAD-02 · 播放器移植 API / 旧弹幕布局（P3）

- **文件/位置**：
  - `HongGuo/Player/DYVideoFit.swift`：`title`、`moreIdentifier`、`releasedScale`、`Surface` 的 `showsLabeledControl`、`moreSurface`、`storedFillWidth`、`setFillWidth`、`pinchCommit`、`applyPinchEnd`、`contentSize`、`commentPlacement`、`vlcScale`、`feedPlaysLandscape` 等；只有 `presentation` 被使用。
  - `HongGuo/Player/DYDanmakuSupport.swift:13-18`：`DYDanmaku.merged`。
  - `HongGuo/Player/DYDanmakuSupport.swift:40-41,56,71-102`：`laneHeight`、`gap`、`Placed`、`layout` 整套旧布局算法；新引擎改用 `DYDanmakuEngine.spawn`。
  - `HongGuo/Player/HGEpisodePlayer.swift:431-440`：`snapshot()`。
  - `HongGuo/Player/HGEpisodePlayer.swift:219`：`displayReady` getter（只用 `isDisplayReady`）。
  - `HongGuo/Player/DYPictureInPicture.swift:24-27,66-78,102-108`：`keepsVideoLayer`、`keepsPlaybackOnExit`、`didEnterBackground`、`returnToInline`。
- **证据**：`grep` 全项目仅声明/自身引用；`HGPictureInPicture` 实际只使用 `supported/active/starting/prepareManual/start/invalidate`。
- **影响**：阅读者误以为有“双指捏合铺满/自动画中画/PiP 后台”能力；`DYVideoFit` 与 `HGVideoLayer` 的铺满逻辑分叉，容易改错。
- **建议**：删除确定不用的 API；保留 `DYDanmakuPolicy.Density/region/normalized` 和 `DYVideoFit.presentation`。如果产品要恢复“捏合切铺满”，应优先复用 `DYVideoFit.pinchCommit`，而不是保留当前临时 zoom（见 UI-04）。
- **风险**：`DYVideoFit` 移植自 DouDuo，未来合并上游时可能再次出现；删除会让后续同步冲突。建议在 `Vendor`/README 注明“已裁剪”。
- **验证**：双指/更多铺满/画中画/后台音频路径回归；编译无警告。

### DEAD-03 · 旧业务模型 / API（P3）

- **文件/位置**：
  - `HongGuo/Core/HGModels.swift:341-350`：`HGSeriesReview`、`HGSeriesReviews`。
  - `HGModels.swift:565-567`：`HGAPI.reviews`（无调用）。
  - `HGModels.swift:301-315`：`HGFindOption`、`HGFindFilter`、`HGFindPage`；`HGModels.swift:540-543` `HGAPI.find`。
  - `HGModels.swift:545-548`：`HGAPI.suggest(_:)`（UI 只用 `suggestItems`）。
  - `HGModels.swift:509-511`：`HGAPI.cloudHistory(refresh:)`（UI 用 `cloudHistoryAll`）。
  - `HGModels.swift:456-461`：`HGAPI.postComment/postDanmaku`（UI 只读评论）。
  - `HGModels.swift:29-43`：`HGGenre` / `HGPage.genres`；`HGModels.swift:378-392` `HGCategory.real/ai/hotReal`、`supportsGenres`。
  - `HGModels.swift:358` `activeDays`、`359` `vip`、`361` `signature`（解析后未展示）。
  - `HGAPI.cloudHistory` 之外的 `HGAPI.suggest` / `reviews` / `find` / `post*` 未使用。
- **证据**：静态 `grep` 无调用；`README` 已说明“剧评列表、发评论、筛选、TV 登录”下线；`docs/design-system` 也列“已下线页面不再迁移”。
- **影响**：模型/API 留存造成误判；JS 核心仍导出 `reviews/find/postComment/postDanmaku/tvLoginScan/tvLoginConfirm/isLoginQR`，增加维护面。
- **建议**：分两步：
  1. 删除 Swift 死 model/API 与对应 JS 导出（先确认无热更脚本依赖；Swift 与 Bundle JS 同步发版）。
  2. 若未来要恢复评论/剧评，应从产品需求重新设计，不要复活这些半成品。
- **风险**：`HGCore.call("reviews")` 可能被外部调试脚本/热更脚本使用；删除前搜索 `hgcore.js`/热更清单。`HGFeedModel` 使用 `HGAPI.browse`，不要删 `browse`。
- **验证**：搜索/评论/详情/我的全部路径；旧账号数据 decode 不崩；JS 热更版本兼容。

### DEAD-04 · 未使用成员 / 遗留路由 / 旧属性（P3）

| 符号 | 位置 | 说明 |
|---|---|---|
| `HGRootRouter` + `router` + `.fullScreenCover(item: $router.player)` | `HongGuoApp.swift:44-47,58,71` | `router.player` 从未赋值；实际播放走 `HGPlayerHost`/`HGFeedView`，根级路由是遗留 |
| `HGT` 计时 enum | `HongGuo/UI/HGFeedView.swift:779-782` | 无调用 |
| `HGCore.version` | `HGCore.swift:87` | 只写不读；热更诊断未使用 |
| `HGCoreUpdater.activeVersion` | `HGCoreUpdater.swift:48-51` | 无调用 |
| `HGAppInfo.upstreamURL` | `HGAppInfo.swift:10` | 无调用 |
| `HGTrace.fileSize` | `HGTrace.swift:31-34` | 无调用 |
| `HGMediaCache.cachedFile/usage` | `HGMediaCache.swift:314-320` | 无调用 |
| `HGImageCache.data` | `HGImageCache.swift:42-49` | 无调用 |
| `HGFeedModel.isReady/personal` | `HGFeedView.swift:45,74` | 只写/恒真，无 UI/测试读取 |
| `HGHomeModel.hasHero/top10/failed/force` | `HGHomeModel.swift:11,33,53,58` | 首页下线后的遗留；`load(force:)` 无调用方 |
| `HGDetailBody` 的 `row(_:subtitle:)` | `HGMineView.swift:577-585` | 无调用 |
| `HGPlayerScreen.rateText/fmt/setOrientation/landscape/_ = wide` | `HGPlayerScreen.swift:833,1505-1518` | 无调用/写入未读 |
| `HGCommentPolicy` 锁定分支 | `HGPlayerSheets.swift:8`、`HGPlayerScreen.swift:1026-1052,1130-1135,1309-1312` | `publicEpisodes = Int.max`，锁定判断永远 false；评论提示/气泡全部不可达 |
| `HGStorageFiles.Category.offline` 若不再有老数据 | `HGStorageFiles.swift:33-40` | 迁移代码，**暂不删除**，等老用户覆盖多个版本后再评估 |

- **建议**：先清理确定无风险的 `HGT`、`HGCore.version`、`HGTrace.fileSize`、`HGImageCache.data`、`HGMediaCache.cachedFile/usage`、`HGAppInfo.upstreamURL`、`HGHomeModel.hasHero/top10/failed/force`。`HGRootRouter` 与 `HGCommentPolicy` 涉及播放/评论行为，需单独确认。
- **风险**：`HGRootRouter` 可能是未来根级播放恢复的入口；`HGCommentPolicy` 的 `Int.max` 可能是“临时全开”的产品开关，删除会丢失恢复能力。建议保留一个 policy 常量但删掉不可达 UI（或把 policy 改成真正的配置）。
- **验证**：全量 build + UI 测试；`xcodebuild analyze` 无新增 warning；播放/评论路径快速回归。

### DEAD-05 · 死 JS API / 未引用依赖 / 调试残留（P3）

- **JS 导出未使用**：`core/entry.js:447-450` `tvLoginScan/tvLoginConfirm/isLoginQR`、`core/entry.js:565-567` `reviews`、`core/entry.js:540-543` `find`、`456-461` `postComment/postDanmaku`（Swift 无入口）。`core/entry.js:342-353` 评论旧接口仍用于兜底，**不能删**。
- **未引用 npm 依赖**：`core/package.json:6` `abortcontroller-polyfill` 未被 `entry.js`/shims/upstream 引用；`core-js` 在 `core/shims/env.js` 使用；`buffer` 使用。
- **调试残留**：
  - `HongGuo/UI/HGFeedView.swift:779-782` `HGT`.
  - `HongGuo/UI/HGMineView.swift:698` `Timer.publish`（Combine 未 import；见 STAB-07）。
  - 多处 `#if DEBUG` 测试钩子（`HG_DEMO_*`）保留是合理的，**不算死代码**。
- **建议**：删除未使用 JS 导出与 `abortcontroller-polyfill`；保留 `HG_DEMO_*`；把 `entry.js` 的导出表与 Swift `HGAPI` 做一张对照表，防止再次出现“只有 JS 没有调用方”。
- **风险**：热更脚本可能仍调用旧导出；删除 JS 需同步发版/热更，并保留一个版本的兼容期；`abortcontroller-polyfill` 可能被上游间接依赖（需 `npm ls`/bundle grep 验证）。
- **验证**：`core/npm ci && node build.cjs`；`grep abortcontroller` bundle；冷启动/取源/评论/搜索回归。

## 3. 资源与依赖审计

| 资源/依赖 | 结论 |
|---|---|
| `HongGuo/Assets.xcassets/AppIcon*`、`AppLogo` | 使用中（AppIcon、HGMineView footer、About 页） |
| `HongGuo/Resources/hgcore.js` | 使用中；构建产物，保留 |
| `Vendor/lvguo/*` | 静态库使用中；补丁/脚本用于重编，保留 |
| `Vendor/Openhongguo/*` | `OHGStats` 使用中；未发现直接调用的多余 API |
| `core/node_modules/` | 构建依赖，`.gitignore` 已忽略；`abortcontroller-polyfill` 未使用 |
| `build/` 2.8GB | 本地构建产物，已忽略；不属于仓库，但应清理开发机空间（BUILD-01） |
| `docs/install`、`docs/brand` | README/文档图片，保留 |
| `docs/source/*.json` | 软件源配置，发布用，保留 |
| `PRIVACY.md` | 内容过期（DOC-01），不是死文件，需要重写 |

## 4. 清理批次与验证

| 批次 | 内容 | 风险 | 前置条件 |
|---|---|---|---|
| A（低风险） | `HGT`、`HGCore.version`、`HGTrace.fileSize`、`HGImageCache.data`、`HGMediaCache.cachedFile/usage`、`HGAppInfo.upstreamURL`、`HGHomeModel.hasHero/top10/failed/force` | 低 | 全量 build + 快速 UI 冒烟 |
| B（设计系统） | `HGChip/HGPageHeader/HGStateView/HGButtonStyle`、`HGShadow/HGMaterial/HGHaptic`、未用 token | 低-中 | 确认无其他分支/未来组件依赖；更新 docs/design-system |
| C（播放器移植） | `DYVideoFit` 未用 API、`DYDanmaku.merged/layout`、`snapshot/displayReady`、PiP 未用 API | 中 | 先决定 UI-04 手势语义；真机回归播放/手势/PiP |
| D（业务模型/JS） | `HGSeriesReview(s)`、`HGAPI.reviews/find/suggest/post*`、`HGFind*`、JS `tvLogin*` | 中 | 热更脚本回归；评论/详情/搜索回归；保留兼容期 |
| E（遗留路由/策略） | `HGRootRouter`、`HGCommentPolicy` 不可达 UI | 中 | 产品确认“根级播放路由/评论全开”是否仍需要 |

**最终验收标准**：

- `xcodebuild build` 0 error；`analyze` 不新增 warning。
- 全量 UI 测试通过（网络可用时）；冷启动/播放/搜索/我的/详情冒烟。
- `grep` 确认删除符号无残留；动态调用清单（第 1 节）仍完整。
- 删除 JS 导出时，Bundle `hgcore.js` 与热更版本兼容；至少保留一个版本的降级路径。
