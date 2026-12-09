import SwiftUI

/// iPhone / iPad 共用的布局尺寸与最大宽度。
enum HGLayout {
    /// 内容最大宽度，避免 iPad 上列表 / 网格无限拉伸
    static let contentMaxWidth: CGFloat = 1080
    /// 长文本可读宽度
    static let readableMaxWidth: CGFloat = 720

    static let buttonHeight: CGFloat = 50
    static let secondaryButtonHeight: CGFloat = 44
    static let iconButtonSize: CGFloat = 44
    static let searchHeight: CGFloat = 44

    static func pagePadding(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? HGSpace.xxl : HGSpace.page
    }

    static func contentWidth(_ available: CGFloat, max maxWidth: CGFloat = contentMaxWidth) -> CGFloat {
        Swift.min(Swift.max(0, available), maxWidth)
    }
}
