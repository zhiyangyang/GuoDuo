import SwiftUI

/// 加载 / 空状态 / 错误统一入口。
struct HGStateView: View {
    enum Kind {
        case loading(String)
        case empty(title: String, message: String?, systemImage: String)
        case error(String, retry: () -> Void)
    }

    let kind: Kind

    var body: some View {
        VStack(spacing: HGSpace.md) {
            switch kind {
            case .loading(let text):
                ProgressView()
                    .tint(HGColor.secondaryText)
                Text(text)
                    .font(HGFont.supporting)
                    .foregroundStyle(HGColor.secondaryText)
            case .empty(let title, let message, let systemImage):
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(HGColor.tertiaryText)
                Text(title)
                    .font(HGFont.sectionTitle)
                    .foregroundStyle(HGColor.primaryText)
                    .multilineTextAlignment(.center)
                if let message {
                    Text(message)
                        .font(HGFont.supporting)
                        .foregroundStyle(HGColor.secondaryText)
                        .multilineTextAlignment(.center)
                }
            case .error(let message, let retry):
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2)
                    .foregroundStyle(HGColor.warning)
                Text(message)
                    .font(HGFont.supporting)
                    .foregroundStyle(HGColor.secondaryText)
                    .multilineTextAlignment(.center)
                Button("重试", action: retry)
                    .buttonStyle(HGButtonStyle(kind: .secondary))
            }
        }
        .padding(HGSpace.xxxl)
        .frame(maxWidth: .infinity)
        .background(HGColor.background)
    }
}
