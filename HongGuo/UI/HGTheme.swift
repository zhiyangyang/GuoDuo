import SwiftUI

/// 兼容门面：旧页面继续使用 `HGTheme.xxx`，新代码直接使用 DesignSystem 的 `HGColor` / `HGFont` / `HGSpace` / `HGRadius`。
/// 这里不要再新增颜色或字号，所有值来自 `HongGuo/UI/DesignSystem`。
enum HGTheme {
    static let background = HGColor.background
    static let surface = HGColor.surface
    static let surfaceHigh = HGColor.surfaceHigh
    static let headerBar = HGColor.headerBar
    static let accent = HGColor.brand

    static let textPrimary = HGColor.primaryText
    static let textSecondary = HGColor.secondaryText
    static let textTertiary = HGColor.tertiaryText

    static let tileOnFill = HGColor.tileOnFill
    static let tileOnText = HGColor.tileOnText
    static let tileOffFill = HGColor.tileOffFill
    static let tileOffStroke = HGColor.tileOffStroke

    /// 设置类列表：苹果「设置」同款分组底色 / 行底色 / 开关绿 / 图标灰块
    static let groupedBackground = HGColor.background
    static let groupedRow = HGColor.secondaryBackground
    static let toggleOn = HGColor.success
    static let settingIconFill = Color(uiColor: .systemGray)

    /// 设置图标块只用这 5 个系统色（苹果设置同款），按分组定色，不一行一个色
    static let settingGray = Color(uiColor: .systemGray)
    static let settingBlue = Color(uiColor: .systemBlue)
    static let settingOrange = Color(uiColor: .systemOrange)
    static let settingGreen = Color(uiColor: .systemGreen)
    static let settingRed = Color(uiColor: .systemRed)

    /// 旧名兼容；新代码使用 HGRadius。
    static let radius: CGFloat = HGRadius.card
    static let radiusSmall: CGFloat = HGRadius.sm
}

/// 外观：跟随系统 / 白天 / 夜晚（默认跟随系统）。只设在窗口上，窗口下所有界面（含已弹出的页面）一起变。
enum HGAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "hg.appearance.v1"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "白天"
        case .dark: "夜晚"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    /// 当前实际外观（跟随系统时取系统）：给不跟窗口走的局部界面（如播放页弹出的玻璃面板）对齐用
    @MainActor static func resolvedScheme(_ raw: String) -> ColorScheme {
        switch HGAppearance(rawValue: raw) ?? .system {
        case .light:
            return .light
        case .dark:
            return .dark
        case .system:
            let style = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first?.traitCollection.userInterfaceStyle
                ?? UITraitCollection.current.userInterfaceStyle
            return style == .light ? .light : .dark
        }
    }

    @MainActor static func applyToWindows(_ raw: String) {
        let style = (HGAppearance(rawValue: raw) ?? .system).interfaceStyle
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

struct HGCover: View {
    let url: URL?

    var body: some View {
        // 本地缓存（HGImageCache）：翻回来 / 重开 App 不再重新加载
        Color.clear
            .overlay {
                HGCachedImage(url: url) {
                    Rectangle()
                        .fill(HGColor.surfaceHigh)
                        .overlay {
                            Image(systemName: "film")
                                .foregroundStyle(HGColor.tertiaryText)
                        }
                }
            }
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: HGRadius.cover, style: .continuous))
    }
}


struct HGErrorView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: HGSpace.md) {
            Image(systemName: "wifi.exclamationmark")
                .font(.title2)
                .foregroundStyle(HGColor.tertiaryText)
            Text(message)
                .font(HGFont.supporting)
                .foregroundStyle(HGColor.secondaryText)
                .multilineTextAlignment(.center)
            Button("重试", action: retry)
                .buttonStyle(.bordered)
                .tint(HGColor.brand)
        }
        .padding(HGSpace.xxxl)
        .frame(maxWidth: .infinity)
    }
}
