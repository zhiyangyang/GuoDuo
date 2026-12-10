import SwiftUI

/// iPhone / iPad 共用的账号头：头像、昵称、红果号、关注 / 粉丝 / 获赞、累计观看。
/// 只有尺寸和文案随布局变化，避免两套 header 改一处漏一处。
struct HGAccountHeader: View {
    enum Style { case compact, sidebar }

    let style: Style
    let signedIn: Bool
    let name: String
    let uid: String?
    let avatar: URL?
    let follows: Int
    let fans: Int
    let likes: Int
    let watchMinutes: Int?
    let onLogin: () -> Void

    private var avatarSize: CGFloat { style == .compact ? 60 : 48 }
    private var spacing: CGFloat { style == .compact ? HGSpace.lg : HGSpace.md }

    var body: some View {
        VStack(alignment: .leading, spacing: style == .compact ? HGSpace.lg : HGSpace.md) {
            HStack(spacing: spacing) {
                HGCachedImage(url: signedIn ? avatar : nil, maxPixel: 180) {
                    Circle().fill(HGTheme.surfaceHigh).overlay(
                        Image(systemName: "person.fill")
                            .font(style == .compact ? .title : .title3)
                            .foregroundStyle(HGTheme.textTertiary)
                    )
                }
                .frame(width: avatarSize, height: avatarSize)
                .clipShape(Circle())

                VStack(alignment: .leading, spacing: HGSpace.xs) {
                    if signedIn {
                        Text(name)
                            .font(.headline).foregroundStyle(HGTheme.textPrimary).lineLimit(1)
                        if let uid {
                            Button { UIPasteboard.general.string = uid } label: {
                                HStack(spacing: HGSpace.xs) {
                                    Text("红果号：\(uid)")
                                        .font(.caption).foregroundStyle(HGTheme.textTertiary).lineLimit(1)
                                    if style == .compact {
                                        Image(systemName: "doc.on.doc")
                                            .font(.caption2).foregroundStyle(HGTheme.textTertiary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Button(action: onLogin) {
                            Text("登录红果账号").font(.headline).foregroundStyle(HGTheme.textPrimary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("hg.mine.login")
                        Text(style == .compact
                             ? "手机号登录后同步推荐、观看记录、收藏、预约"
                             : "同步推荐、观看记录、收藏、预约")
                            .font(.caption).foregroundStyle(HGTheme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }

            if signedIn {
                HStack(alignment: style == .compact ? .bottom : .center, spacing: style == .compact ? HGSpace.xxl : HGSpace.xl) {
                    stat(follows, "关注"); stat(fans, "粉丝"); stat(likes, "获赞")
                    Spacer()
                    if let m = watchMinutes, m > 0 {
                        Text(watchText(m)).font(.caption2.monospacedDigit())
                            .foregroundStyle(HGTheme.textTertiary)
                    }
                }
            }
        }
    }

    private func watchText(_ m: Int) -> String {
        let value = m >= 60 ? "\(m / 60)小时" : "\(m)分钟"
        return style == .compact ? "累计观看 \(value)" : value
    }

    private func stat(_ n: Int, _ title: String) -> some View {
        VStack(spacing: HGSpace.xxs) {
            Text(HGFormat.count(n)).font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(HGTheme.textPrimary)
            Text(title).font(.caption2).foregroundStyle(HGTheme.textSecondary)
        }
    }
}
