import SwiftUI

/// 统一圆角。所有圆角使用 `.continuous`。
enum HGRadius {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let sheet: CGFloat = 28
    static let pill: CGFloat = 999

    /// 封面 / 缩略图
    static let cover: CGFloat = 8
    /// 卡片 / 面板
    static let card: CGFloat = 12
    /// 普通按钮
    static let button: CGFloat = 12
    /// 搜索框（胶囊）
    static let search: CGFloat = 999
}
