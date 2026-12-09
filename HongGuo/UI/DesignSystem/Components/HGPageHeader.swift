import SwiftUI

/// 页面标题行：大标题 + 可选副标题 + 右侧操作。
/// 导航栏内容复杂的页面可以用它替代自定义标题。
struct HGPageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: HGSpace.md) {
            VStack(alignment: .leading, spacing: HGSpace.xs) {
                Text(title)
                    .font(HGFont.pageTitle)
                    .foregroundStyle(HGColor.primaryText)
                if let subtitle {
                    Text(subtitle)
                        .font(HGFont.supporting)
                        .foregroundStyle(HGColor.secondaryText)
                }
            }
            Spacer(minLength: HGSpace.sm)
            trailing()
        }
        .padding(.horizontal, HGSpace.page)
        .padding(.top, HGSpace.lg)
        .padding(.bottom, HGSpace.sm)
    }
}

extension HGPageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}
