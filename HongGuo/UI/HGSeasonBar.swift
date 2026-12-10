import SwiftUI

/// 剧详情页 / 选集面板共用的季 chip 栏。
/// 只统一布局与可点区域，两处的字号 / 配色差异由 Style 保留，避免视觉回归。
struct HGSeasonBar: View {
    enum Style { case detail, sheet }

    let seasons: [HGSeason]
    let currentID: String
    let style: Style
    let onSelect: (HGSeason) -> Void

    private var spacing: CGFloat { style == .detail ? HGSpace.sm : 8 }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: spacing) {
                ForEach(seasons) { s in
                    let on = s.series_id == currentID
                    let empty = (s.episode_count ?? 0) == 0 && !on
                    if empty {
                        Text("第\(s.season)季 待上线")
                            .font(style == .detail ? HGFont.supporting : .subheadline)
                            .padding(.horizontal, horizontalPadding)
                            .padding(.vertical, verticalPadding)
                            .background(emptyBackground, in: Capsule())
                            .foregroundStyle(emptyForeground)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("hg.season.\(s.season)")
                    } else {
                        Button { onSelect(s) } label: {
                            Text("第\(s.season)季")
                                .font(style == .detail ? HGFont.supporting.weight(on ? .semibold : .regular)
                                                       : .subheadline.weight(on ? .semibold : .regular))
                                .padding(.horizontal, horizontalPadding)
                                .padding(.vertical, verticalPadding)
                                .background(on ? selectedBackground : normalBackground, in: Capsule())
                                .foregroundStyle(on ? selectedForeground : normalForeground)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(on)
                        .accessibilityIdentifier("hg.season.\(s.season)")
                    }
                }
            }
            .padding(.horizontal, style == .detail ? 0 : 16)
            .padding(.bottom, style == .detail ? 0 : 10)
        }
        .accessibilityIdentifier(style == .detail ? "hg.seasons" : "hg.seasons.sheet")
    }

    private var horizontalPadding: CGFloat { style == .detail ? HGSpace.md : 14 }
    private var verticalPadding: CGFloat { style == .detail ? HGSpace.sm : 7 }

    private var selectedBackground: Color { style == .detail ? HGColor.brand : HGTheme.accent }
    private var selectedForeground: Color { style == .detail ? HGColor.onBrand : HGTheme.textPrimary }
    private var normalBackground: Color { style == .detail ? HGColor.surface : HGTheme.surfaceHigh }
    private var normalForeground: Color { style == .detail ? HGColor.secondaryText : HGTheme.textSecondary }
    private var emptyBackground: Color { style == .detail ? HGColor.surface : HGTheme.surfaceHigh }
    private var emptyForeground: Color { style == .detail ? HGColor.tertiaryText : HGTheme.textTertiary }
}
