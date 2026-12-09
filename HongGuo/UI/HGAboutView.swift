import SwiftUI

/// 「设置」里的「关于」：只留一行入口（右边显示版本号），点进去是详情页
struct HGAboutSection: View {
    var body: some View {
        Section {
            NavigationLink { HGAboutScreen() } label: {
                HGSettingRow(icon: "info.circle.fill", tint: HGTheme.settingGray, title: "关于果多") {
                    Text("v\(HGAppInfo.currentVersion)").font(HGFont.supporting.monospacedDigit())
                        .foregroundStyle(HGTheme.textSecondary)
                }
            }
            .accessibilityIdentifier("hg.about.entry")
        } header: {
            Text("关于")
        }
        .listRowBackground(HGTheme.groupedRow)
    }
}

/// 关于详情：版本、开源仓库、致谢、协议。检查更新已下线。
struct HGAboutScreen: View {
    @Environment(\.openURL) private var openURL

    private struct Credit: Identifiable {
        let name: String
        let repo: String
        let license: String
        let use: String
        var id: String { repo }
    }

    private let credits: [Credit] = [
        Credit(name: "hongguo-drama", repo: HGAppInfo.upstreamRepo, license: "GPL-3.0",
               use: "取源核心：签名、取片源、解密、搜索、分类、弹幕（core/upstream 原样搬运）"),
        Credit(name: "绿果TV", repo: "Amor5207/lvguo-tv", license: "GPL-3.0",
               use: "参考实现：账号推荐流、云端历史 / 收藏、手机号登录、分集评论、头像地址、写接口签名"),
        Credit(name: "DouDuo", repo: "81199000/DouDuo", license: "MIT",
               use: "播放器、手势、弹幕引擎、右侧栏、缓存管理界面"),
    ]

    var body: some View {
        List {
            Section {
                VStack(spacing: HGSpace.sm) {
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(HGColor.brand.gradient, in: RoundedRectangle(cornerRadius: HGRadius.lg, style: .continuous))
                    Text("果多").font(HGFont.pageTitle).foregroundStyle(HGColor.primaryText)
                    Text("版本 \(HGAppInfo.currentVersion)（\(HGAppInfo.currentBuild)）")
                        .font(HGFont.supporting.monospacedDigit())
                        .foregroundStyle(HGColor.secondaryText)
                        .accessibilityIdentifier("hg.about.version")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, HGSpace.sm)
                .listRowBackground(Color.clear)
            }

            Section {
                Button { openURL(HGAppInfo.repoURL) } label: {
                    HGSettingRow(icon: "chevron.left.forwardslash.chevron.right", tint: HGTheme.settingGray,
                                 title: "果多开源仓库", subtitle: HGAppInfo.repo) { link }
                }
                .accessibilityIdentifier("hg.about.repo")
            } header: {
                Text("版本")
            }
            .listRowBackground(HGTheme.groupedRow)

            Section {
                ForEach(credits) { c in
                    Button { if let u = URL(string: "https://github.com/\(c.repo)") { openURL(u) } } label: {
                        VStack(alignment: .leading, spacing: HGSpace.xs) {
                            HStack(spacing: HGSpace.xs) {
                                Text(c.name).font(HGFont.cardTitle).foregroundStyle(HGColor.primaryText)
                                Text(c.license).font(HGFont.caption.weight(.semibold))
                                    .foregroundStyle(HGColor.secondaryText)
                                    .padding(.horizontal, HGSpace.xs)
                                    .padding(.vertical, HGSpace.xxs)
                                    .background(HGColor.surfaceHigh, in: Capsule())
                                Spacer(minLength: HGSpace.xs)
                                link
                            }
                            Text(c.repo).font(HGFont.caption.monospaced()).foregroundStyle(HGColor.tertiaryText)
                            Text(c.use).font(HGFont.supporting).foregroundStyle(HGColor.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.vertical, HGSpace.xs)
                    }
                    .accessibilityIdentifier("hg.about.credit.\(c.name)")
                }
            } header: {
                Text("开源致谢")
            } footer: {
                Text("感谢以上项目的原作者，以及他们致谢的上游贡献者。")
            }
            .listRowBackground(HGTheme.groupedRow)

            Section {
                Text("果多以 GPL-3.0 协议开源。本 App 只做第三方播放，内容版权归红果短剧及原作者所有。")
                    .font(HGFont.supporting)
                    .foregroundStyle(HGColor.secondaryText)
            } header: {
                Text("协议")
            }
            .listRowBackground(HGTheme.groupedRow)
        }
        .scrollContentBackground(.hidden)
        .background(HGTheme.groupedBackground)
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var link: some View {
        Image(systemName: "arrow.up.right")
            .font(HGFont.caption.weight(.semibold))
            .foregroundStyle(HGColor.tertiaryText)
    }
}
