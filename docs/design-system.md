# 果多 Design System

> 适用版本：iOS 18.4+，iPhone / iPad。  
> 目标：现代 iOS 原生风格、浅色优先、内容优先、克制使用模糊与玻璃。

## 1. 原则

- 颜色、字体、间距、圆角、阴影、动效只有一个来源：`HongGuo/UI/DesignSystem/`。
- 页面不直接写 `Color(red:)`、`Color(white:)`、`.font(.system(size:))`、非规范圆角。
- 普通页面使用纯色 Surface，不滥用 `.ultraThinMaterial` / `.glassEffect`。
- 视频播放器允许保留沉浸式深色视频区域；播放器面板、选集、评论、详情跟随全局外观。
- 所有文本使用系统语义字体，支持 Dynamic Type。
- 最小点击区域 44×44pt。

## 2. 颜色 Token

文件：`HGColor.swift`

| Token | 浅色 | 深色 | 用途 |
|---|---|---|---|
| `background` | `#F2F2F7` | `#0B0B0F` | 页面底色 |
| `secondaryBackground` | `#FFFFFF` | `#151519` | 分组区域 / 次级页面底 |
| `surface` | `#FFFFFF` | `#1C1C21` | 卡片、列表行、面板 |
| `surfaceHigh` | `#E9E9EE` | `#2A2A30` | Chip、选中底、次级按钮 |
| `primaryText` | `#1C1C1E` | `#F5F5F7` | 标题、正文 |
| `secondaryText` | `#6C6C70` | `#A1A1A8` | 辅助说明 |
| `tertiaryText` | `#AEAEB2` | `#6E6E76` | 弱提示、占位 |
| `separator` | `#3C3C43` 18% | `#FFFFFF` 12% | 分割线 / 描边 |
| `brand` | `#ED3B45` | `#FF5A63` | 主操作、链接、选中 |
| `onBrand` | `#FFFFFF` | `#FFFFFF` | 品牌色上的文字 |
| `success` | `#34C759` | `#30D158` | 成功 |
| `warning` | `#FF9F0A` | `#FFD60A` | 警告 |
| `error` | `#FF3B30` | `#FF453A` | 错误 |
| `scrim` | black 45% | black 60% | 视频文字遮罩 |
| `mediaBackdrop` | `#000000` | `#000000` | 播放器视频区 |

### 使用规则

- 页面背景：`HGColor.background`
- 卡片 / 列表行 / Sheet：`HGColor.surface`
- 分组表单 / 次级区域：`HGColor.secondaryBackground`
- Chip / 选中底：`HGColor.surfaceHigh`
- 主按钮 / 链接 / 选中：`HGColor.brand`
- 状态色只表达状态，不做装饰。
- 视频上的文字使用 `HGMediaPalette`，不要直接使用页面颜色。

## 3. 字体 Token

文件：`HGFont.swift`

| Token | 系统样式 | 默认字号 | 用途 |
|---|---|---:|---|
| `pageLargeTitle` | `.largeTitle.bold` | 34 | 我的 / 设置大标题 |
| `pageTitle` | `.title2.bold` | 22 | 页面标题 |
| `sectionTitle` | `.headline` | 17 | 模块 / 分组标题 |
| `cardTitle` | `.subheadline.semibold` | 15 | 卡片标题、剧名 |
| `body` | `.body` | 17 | 正文、简介 |
| `supporting` | `.footnote` | 13 | 集数、播放量、说明 |
| `label` | `.caption.medium` | 12 | Chip、标签、按钮小字 |
| `caption` | `.caption2` | 11 | 角标、极弱信息 |
| `numeric` | `.subheadline.monospacedDigit` | 15 | 数字 |

规则：

- 文本不使用固定 `.system(size:)`。
- 数字统一 `.monospacedDigit()`。
- 图标尺寸用 `HGLayout.iconButtonSize` 或 `@ScaledMetric`，不要和字号混用。

## 4. 间距

文件：`HGSpacing.swift`

| Token | 值 |
|---|---:|
| `xxs` | 2（仅图标 / 角标微调） |
| `xs` | 4 |
| `sm` | 8 |
| `md` | 12 |
| `lg` | 16 |
| `xl` | 20 |
| `xxl` | 24 |
| `xxxl` | 32 |
| `huge` | 40 |
| `massive` | 48 |
| `giant` | 64 |
| `emptyState` | 80 |

语义间距：

- 页面左右：iPhone 16，iPad 24（`HGLayout.pagePadding`）
- 区块之间：24
- 卡片之间：12
- 行内元素：8
- 卡片内边距：12 / 16
- 空状态 / 大区块：32 / 40

## 5. 圆角

文件：`HGRadius.swift`

| Token | 值 | 用途 |
|---|---:|---|
| `xs` | 4 | 小标签 |
| `sm` | 8 | 小图 / 小控件 |
| `md` | 12 | 卡片、按钮 |
| `lg` | 16 | 大卡片 |
| `xl` | 20 | 面板 |
| `sheet` | 28 | 弹窗 / Sheet |
| `pill` | 999 | 胶囊 |
| `cover` | 8 | 封面 |
| `card` | 12 | 卡片 |
| `button` | 12 | 按钮 |
| `search` | 999 | 搜索框 |

统一 `.continuous`。

## 6. 阴影与材质

文件：`HGShadow.swift`

- 卡片：黑色 6%，radius 12，y 4。深色下阴影几乎不可见，用 `separator` 描边区分。
- 浮层：黑色 12%，radius 20，y 8。
- Sheet：使用系统阴影。
- 普通卡片、列表行不使用模糊材质。
- 导航：`.bar`；Sheet：`.regular`；浮层控件：`.thin`；播放器媒体层：`HGMediaPalette`。

## 7. 动效

文件：`HGMotion.swift`

| Token | 值 |
|---|---|
| `fast` | easeOut 0.15 |
| `standard` | easeInOut 0.25 |
| `emphasized` | spring response 0.35 / damping 0.86 |
| `sheet` | spring response 0.35 / damping 0.88 |

- 按钮按下：scale 0.97、opacity 0.9。
- 页面淡入：200–250ms。
- Toast：200ms。
- 使用 `HGMotion.respectingReduceMotion` 处理 Reduce Motion。
- 触觉反馈：`HGHaptic.light / medium / success / error`，不要每个滚动都触发。

## 8. 组件

| 组件 | 文件 | 说明 |
|---|---|---|
| `HGButtonStyle` | `Components/HGButtonStyle.swift` | primary / secondary / ghost / icon |
| `HGChip` | `Components/HGChip.swift` | 统一 Chip |
| `HGStateView` | `Components/HGStateView.swift` | loading / empty / error |
| `HGPageHeader` | `Components/HGPageHeader.swift` | 页面标题 + 副标题 + 右侧操作 |

### 用法

```swift
Button("播放") { play() }
    .buttonStyle(.hgPrimary)

HGChip(title: "漫剧", isSelected: true) { select() }

Text(series.series_title)
    .font(HGFont.cardTitle)
    .foregroundStyle(HGColor.primaryText)

VStack(spacing: HGSpace.md) { ... }
    .padding(.horizontal, HGSpace.page)
    .background(HGColor.background)
```

## 9. 播放器媒体层

文件：`HGMediaPalette.swift`

- 视频区域：`backdrop` 固定黑色。
- 视频上的文字 / 按钮：`onVideoPrimary`、`onVideoSecondary`、`chromeFill`、`chromeStroke`、`scrim`。
- 播放器面板 / 选集 / 评论 / 详情：`panelBackground`、`panelSurface`、`panelPrimaryText`、`panelSecondaryText`、`panelSeparator`。
- 面板里的选项块：`tileOnFill` / `tileOnText` / `tileOffFill` / `tileOffStroke`。
- 浅色模式下视频区仍为黑色沉浸，面板跟随浅色。
- 深色模式下保持视频沉浸感。

## 10. 主题管理

- `HGAppearance`：`system / light / dark`，默认 `.system`。
- `HGTheme` 是旧页面兼容层，不再新增值。
- 新代码直接使用 DesignSystem Token。
- 播放器视频区域固定深色；其他页面跟随全局外观。
- 不强制 `.environment(\.colorScheme, .dark)`，媒体面板使用 `HGMediaPalette`。

## 11. 迁移规则

优先迁移当前活跃页面：

- `HGFeedView`
- `HGPlayerScreen`
- `HGDetailView`
- `HGSearchView`
- `HGMineView`
- `HGMineSettings`
- `DYStorageScreen`
- `HGAboutScreen`

已下线的页面不再迁移：

- 首页、发现、排行榜、筛选
- 剧评列表
- 旧货架 / 旧网格
- 电视、投屏、反馈、更新
- Duo 折叠屏触控台 / 桌面半折

允许的例外：

- `HongGuo/UI/DesignSystem/`
- `HGMediaPalette.swift`
- `HGVideoLayer` / UIKit 渲染层 / 系统控件桥接
- 播放器视频区内部的必要固定尺寸

## 12. 禁止写法

```swift
// 不要
Text("标题").font(.system(size: 17))
Color(red: 0.93, green: 0.23, blue: 0.27)
.padding(13)
RoundedRectangle(cornerRadius: 7)
.background(.ultraThinMaterial) // 普通卡片
```

```swift
// 要
Text("标题").font(HGFont.body)
HGColor.brand
.padding(HGSpace.md)
RoundedRectangle(cornerRadius: HGRadius.card, style: .continuous)
.background(HGColor.surface)
```
