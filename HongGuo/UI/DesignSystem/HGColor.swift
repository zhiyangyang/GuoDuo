import SwiftUI
import UIKit

/// 全局颜色 Token。新代码统一从这里取色，页面里不再写 `Color(red:)` / `Color(white:)`。
/// 颜色都是动态色，跟随窗口外观（跟随系统 / 白天 / 夜晚）。
enum HGColor {
    // MARK: - 页面结构

    /// 页面底色（分组列表 / 搜索 / 我的 / 设置）
    static let background = dynamic(light: 0xF2F2F7, dark: 0x0B0B0F)
    /// 次级页面底 / 分组区域
    static let secondaryBackground = dynamic(light: 0xFFFFFF, dark: 0x151519)
    /// 卡片、列表行、面板
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x1C1C21)
    /// Chip、选中底、次级按钮
    static let surfaceHigh = dynamic(light: 0xE9E9EE, dark: 0x2A2A30)

    // MARK: - 文字

    static let primaryText = dynamic(light: 0x1C1C1E, dark: 0xF5F5F7)
    static let secondaryText = dynamic(light: 0x6C6C70, dark: 0xA1A1A8)
    static let tertiaryText = dynamic(light: 0xAEAEB2, dark: 0x6E6E76)
    static let separator = dynamic(
        light: UIColor(red: 60 / 255, green: 60 / 255, blue: 67 / 255, alpha: 0.18),
        dark: UIColor(white: 1, alpha: 0.12)
    )

    // MARK: - 语义色

    /// 红果品牌红；浅色保持原有识别度，深色略提亮
    static let brand = dynamic(light: 0xED3B45, dark: 0xFF5A63)
    static let onBrand = Color.white
    static let success = dynamic(light: 0x34C759, dark: 0x30D158)
    static let warning = dynamic(light: 0xFF9F0A, dark: 0xFFD60A)
    static let error = dynamic(light: 0xFF3B30, dark: 0xFF453A)

    /// 视频上的文字遮罩；不用页面底色
    static let scrim = dynamic(
        light: UIColor(white: 0, alpha: 0.45),
        dark: UIColor(white: 0, alpha: 0.60)
    )
    /// 播放器视频区域固定黑底，不跟浅色主题变化
    static let mediaBackdrop = Color.black

    // MARK: - 兼容 / 次级语义

    /// 滚动后顶栏底色
    static let headerBar = dynamic(light: 0xFAFAFA, dark: 0x232327)
    /// 视频播放器弹窗的液态玻璃 tint：浅色用低透明白，深色用低透明黑
    static let popupGlassTint = dynamic(
        light: UIColor(white: 0.98, alpha: 0.52),
        dark: UIColor(white: 0.03, alpha: 0.52)
    )

    /// 玻璃面板选项块：选中 = 实心反色块
    static let tileOnFill = dynamic(
        light: UIColor(white: 0.10, alpha: 0.88),
        dark: UIColor(white: 1, alpha: 0.92)
    )
    static let tileOnText = dynamic(light: 0xFFFFFF, dark: 0x000000)
    static let tileOffFill = dynamic(
        light: UIColor(white: 0, alpha: 0.06),
        dark: UIColor(white: 1, alpha: 0.10)
    )
    static let tileOffStroke = dynamic(
        light: UIColor(white: 0, alpha: 0.08),
        dark: UIColor(white: 1, alpha: 0.08)
    )

    // MARK: - 构建

    static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        dynamic(light: UIColor(rgb: light), dark: UIColor(rgb: dark))
    }
}

private extension UIColor {
    convenience init(rgb: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}
