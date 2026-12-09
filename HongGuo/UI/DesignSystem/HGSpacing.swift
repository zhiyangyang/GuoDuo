import SwiftUI

/// 4pt 基础间距体系。布局里不要出现 13 / 15 / 17 / 22 这类非规范值。
enum HGSpace {
    /// 极紧间距，只用于图标 / 角标的视觉微调
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
    static let huge: CGFloat = 40
    static let massive: CGFloat = 48
    static let giant: CGFloat = 64
    static let emptyState: CGFloat = 80

    /// 页面左右边距（iPad 由 HGLayout 自适应放大）
    static let page: CGFloat = 16
    /// 大区块之间
    static let section: CGFloat = 24
    /// 卡片之间
    static let cardGap: CGFloat = 12
    /// 行内元素之间
    static let rowGap: CGFloat = 8
}
