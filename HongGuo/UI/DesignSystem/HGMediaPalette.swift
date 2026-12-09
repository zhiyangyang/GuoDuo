import SwiftUI

/// 播放器媒体配色。视频区域保持沉浸深色；面板、选集、评论、详情跟随全局浅色 / 深色。
struct HGMediaColors {
    /// 视频区域固定黑底
    let backdrop: Color
    /// 视频上的主 / 次文字
    let onVideoPrimary: Color
    let onVideoSecondary: Color
    /// 视频上的按钮 / 玻璃
    let chromeFill: Color
    let chromeStroke: Color
    /// 视频文字遮罩
    let scrim: Color
    /// 播放器面板 / Sheet
    let panelBackground: Color
    let panelSurface: Color
    let panelPrimaryText: Color
    let panelSecondaryText: Color
    let panelSeparator: Color
    /// 面板中的选项块
    let tileOnFill: Color
    let tileOnText: Color
    let tileOffFill: Color
    let tileOffStroke: Color
}

enum HGMediaPalette {
    /// 视频叠层固定使用深色媒体配色；面板仍由 HGColor / HGTheme 跟随外观。
    static let video = make(.dark)

    static func make(_ scheme: ColorScheme) -> HGMediaColors {
        switch scheme {
        case .light:
            return HGMediaColors(
                backdrop: HGColor.mediaBackdrop,
                onVideoPrimary: .white,
                onVideoSecondary: .white.opacity(0.72),
                chromeFill: .black.opacity(0.26),
                chromeStroke: .white.opacity(0.16),
                scrim: .black.opacity(0.42),
                panelBackground: HGColor.background,
                panelSurface: HGColor.surface,
                panelPrimaryText: HGColor.primaryText,
                panelSecondaryText: HGColor.secondaryText,
                panelSeparator: HGColor.separator,
                tileOnFill: HGColor.tileOnFill,
                tileOnText: HGColor.tileOnText,
                tileOffFill: HGColor.tileOffFill,
                tileOffStroke: HGColor.tileOffStroke
            )
        default:
            return HGMediaColors(
                backdrop: HGColor.mediaBackdrop,
                onVideoPrimary: .white,
                onVideoSecondary: .white.opacity(0.72),
                chromeFill: .black.opacity(0.34),
                chromeStroke: .white.opacity(0.12),
                scrim: .black.opacity(0.60),
                panelBackground: HGColor.background,
                panelSurface: HGColor.surface,
                panelPrimaryText: HGColor.primaryText,
                panelSecondaryText: HGColor.secondaryText,
                panelSeparator: HGColor.separator,
                tileOnFill: HGColor.tileOnFill,
                tileOnText: HGColor.tileOnText,
                tileOffFill: HGColor.tileOffFill,
                tileOffStroke: HGColor.tileOffStroke
            )
        }
    }
}
