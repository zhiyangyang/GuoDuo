import SwiftUI

/// 全局字体 Token。全部使用系统语义字号，自动支持 Dynamic Type。
enum HGFont {
    /// 页面大标题：我的 / 设置
    static let pageLargeTitle = Font.largeTitle.weight(.bold)
    /// 页面标题：搜索 / 详情 / 二级页
    static let pageTitle = Font.title2.weight(.bold)
    /// 模块 / 分组标题
    static let sectionTitle = Font.headline
    /// 卡片标题、剧名
    static let cardTitle = Font.subheadline.weight(.semibold)
    /// 正文
    static let body = Font.body
    /// 辅助说明、集数、播放量
    static let supporting = Font.footnote
    /// 标签、Chip、按钮小字
    static let label = Font.caption.weight(.medium)
    /// 极弱信息、角标
    static let caption = Font.caption2
    /// 数字：播放量 / 集数 / 时间
    static let numeric = Font.subheadline.monospacedDigit()

    // 播放器媒体层可用的固定语义字号。视频叠层需要稳定布局，
    // 但仍走同一套系统字体，页面新代码不要直接用 `.system(size:)`。
    static let mediaTitle = Font.subheadline.weight(.semibold)
    static let mediaBody = Font.subheadline
    static let mediaLabel = Font.caption.weight(.medium)
    static let mediaCaption = Font.caption2
}
