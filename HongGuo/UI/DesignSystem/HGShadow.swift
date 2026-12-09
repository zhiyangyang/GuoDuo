import SwiftUI

/// 轻量阴影与材质规范。
/// 普通卡片 / 列表行用纯色 Surface，不使用模糊材质。
struct HGShadowStyle {
    let color: Color
    let radius: CGFloat
    let x: CGFloat
    let y: CGFloat

    func apply<Content: View>(to content: Content) -> some View {
        content.shadow(color: color, radius: radius, x: x, y: y)
    }
}

enum HGShadow {
    static let none = HGShadowStyle(color: .clear, radius: 0, x: 0, y: 0)

    /// 卡片：浅色下极轻，深色下阴影几乎不可见，靠 Separator 描边区分
    static let card = HGShadowStyle(color: .black.opacity(0.06), radius: 12, x: 0, y: 4)

    /// 浮层 / 浮起按钮
    static let floating = HGShadowStyle(color: .black.opacity(0.12), radius: 20, x: 0, y: 8)

    /// Sheet 使用系统自带阴影，不叠加自定义阴影
    static let sheet = HGShadowStyle(color: .clear, radius: 0, x: 0, y: 0)
}

/// 只允许给导航、Sheet、浮层控件使用材质；页面卡片不用。
enum HGMaterial {
    static let navigation: Material = .bar
    static let sheet: Material = .regular
    static let floating: Material = .thin
    static let media: Material = .ultraThin
}
