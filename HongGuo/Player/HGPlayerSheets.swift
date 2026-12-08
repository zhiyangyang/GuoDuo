import SwiftUI

/// 本集热评面板（DouDuo DYCommentPanel 经典样式）：标题「N 条评论」居中 + 右侧关闭、分隔线、
/// 头像 32 / 昵称 caption 次要色 / 正文 subheadline / 时间 caption2 / 右侧点赞列。
/// 内容只放官网公开的前 15 条热评；总数取 App 详情接口的本集评论数。
enum HGCommentPolicy {
    /// 以前走官网公开页只有前 5 集有评论；现在走 App 分集评论接口（同绿果TV），每一集都能看
    static let publicEpisodes = Int.max
}

struct HGCommentPanel: View {
    let series: HGSeries
    let episode: HGEpisode
    var total: Int?
    /// 发评论关掉（红果把非官方客户端发的评论降成「仅自己可见」）；参数先留着
    var session: HGPlaybackSession? = nil
    let onClose: (() -> Void)?
    var fillsPane = false
    var trailingInset: CGFloat = 0
    var horizontalStatus = false
    /// 横屏侧滑面板：整块（含列表）右滑都能关；标题栏顶部让出状态栏，关闭键放左边不被信号 / 电量挡
    var swipeRightClosesAnywhere = false
    @State private var data: HGComments?
    @State private var error: String?

    private var count: Int? { total ?? data?.total }

    var body: some View {
        VStack(spacing: 0) {
            heading
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if let data {
                        ForEach(data.items) { HGReviewRow(review: $0) }
                        if data.items.isEmpty {
                            Text("本集还没有评论").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                        } else if data.hasMore == true {
                            // 滑到底自动加载下一页
                            ProgressView().frame(maxWidth: .infinity)
                                .task(id: "\(data.next ?? 0)|\(data.cursor ?? "")") { await loadMore() }
                        }
                    } else if let error {
                        Text(error).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.trailing, trailingInset)
                .padding(.vertical, 16)
            }
            .accessibilityIdentifier("hg.comments.list")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(fillsPane ? Color(uiColor: .secondarySystemBackground) : .clear)
        .environment(\.colorScheme, .dark)
        .clipped()
        .modifier(DYPanelDismissGesture(isAtTop: false, allowsSwipeRight: swipeRightClosesAnywhere,
                                        onClose: swipeRightClosesAnywhere ? onClose : nil))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hg.comments.panel")
        .task(id: episode.vid) { await load() }
    }


    private var title: some View {
        Text(count.map { $0 > 0 ? "\(DDMedia.count($0)) 条评论" : "评论" } ?? "评论")
            .font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .accessibilityIdentifier("hg.comments.title")
    }

    @ViewBuilder private var closeButton: some View {
        if let onClose {
            Button(action: onClose) {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭评论")
            .accessibilityIdentifier("hg.comments.close")
        }
    }

    private var heading: some View {
        VStack(spacing: 0) {
            Group {
                if horizontalStatus {
                    // 关闭键在左（右上角是信号 / 电量），整行压在状态栏下面
                    HStack(spacing: 4) { closeButton; title; Spacer(minLength: 0) }
                        .frame(minHeight: 44)
                        .padding(.top, DYDuoMetrics.windowSafeTop)
                } else {
                    ZStack(alignment: .trailing) { title.frame(maxWidth: .infinity); closeButton }
                        .frame(minHeight: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.trailing, trailingInset)
            Divider()
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
        .modifier(DYPanelDismissGesture(allowsSwipeRight: true, onClose: onClose))
    }

    private func load() async {
        error = nil; data = nil
        do { data = try await HGAPI.comments(series: series.series_id, vid: episode.vid) }
        catch { self.error = "评论暂时打不开，稍后再试" }
    }

    private func loadMore() async {
        guard let cur = data, cur.hasMore == true, let next = cur.next else { return }
        let cursor = cur.cursor.flatMap { $0.isEmpty ? nil : $0 }
        guard let page = try? await HGAPI.comments(series: series.series_id, vid: episode.vid, offset: next, cursor: cursor) else {
            data?.hasMore = false; return
        }
        guard data?.next == next, data?.cursor == cur.cursor else { return }   // 换集了
        data?.cursor = page.cursor
        let seen = Set(cur.items.map(\.id))
        data?.items += page.items.filter { !seen.contains($0.id) }
        data?.next = page.next
        data?.hasMore = page.hasMore == true && !page.items.isEmpty
    }
}

/// DouDuo rowBody 同款
private struct HGReviewRow: View {
    let review: HGReview
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            HGCachedImage(url: review.avatar.flatMap(URL.init(string:))) { Color.primary.opacity(0.08) }
                .frame(width: 32, height: 32).clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(review.author.isEmpty ? "红果用户" : review.author).font(.caption.weight(.semibold)).foregroundStyle(.primary.opacity(0.72))
                Text(review.content).font(.subheadline).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                if let t = review.created_at { Text(Self.time(t / 1000)).font(.caption2).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            if let likes = review.likes {
                VStack(spacing: 2) {
                    Image(systemName: "heart").font(.caption)
                    Text(DDMedia.count(max(0, likes))).font(.caption2)
                }
                .foregroundStyle(.secondary)
                .frame(minWidth: 32, minHeight: 36)
            }
        }
    }

    /// DouDuo DYFormat.time
    static func time(_ ts: Double) -> String {
        let d = Date().timeIntervalSince1970 - ts
        if d < 3600 { return "\(max(1, Int(d / 60)))分钟前" }
        if d < 86400 { return "\(Int(d / 3600))小时前" }
        if d < 86400 * 30 { return "\(Int(d / 86400))天前" }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970: ts))
    }
}

struct HGEpisodeSheet: View {
    let session: HGPlaybackSession
    let close: () -> Void
    /// 书本半折叠常驻：铺满右半屏、深色、让开右侧系统栏
    var fillsPane = false
    var trailingInset: CGFloat = 0
    /// 推荐流：点当前季的某一集不在本会话里换集，而是打开整部剧
    var onPick: ((Int) -> Void)? = nil
    /// 快速看全集：显示同一系列的多季；其他季的某一集由父视图负责播放
    var showsSeasons = false
    var onPickSeason: ((HGSeries, HGDetail, Int) -> Void)? = nil

    @State private var seasons: [HGSeason] = []
    @State private var selected: HGSeason?
    @State private var otherDetail: HGDetail?
    @State private var loadingSeason = false
    @State private var seasonError: String?

    private var currentID: String { session.series.series_id }
    private var selectedID: String { selected?.series_id ?? currentID }
    private var isCurrent: Bool { selectedID == currentID }
    private var episodes: [HGEpisode] { isCurrent ? session.episodes : (otherDetail?.episodes ?? []) }
    private var episodeCount: Int { isCurrent ? session.episodes.count : (otherDetail?.episodes.count ?? selected?.episode_count ?? 0) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isCurrent ? session.series.series_title : (selected?.series_title ?? session.series.series_title))
                    .font(.headline).lineLimit(1)
                Spacer()
                Text("共 \(episodeCount) 集").font(.caption).foregroundStyle(HGTheme.textSecondary)
            }
            .padding(.horizontal, 18).padding(.trailing, trailingInset).padding(.top, 20).padding(.bottom, 12)

            if showsSeasons && seasons.count > 1 { seasonBar }

            if loadingSeason {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let seasonError {
                VStack(spacing: 10) {
                    Text(seasonError).font(.footnote).foregroundStyle(HGTheme.textSecondary)
                    Button("重试") { if let s = selected { select(s) } }.buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 8)], spacing: 8) {
                            ForEach(Array(episodes.enumerated()), id: \.element.id) { i, ep in
                                Button { pick(i) } label: {
                                    Text("\(ep.number)").font(.subheadline.monospacedDigit())
                                        .frame(maxWidth: .infinity, minHeight: 40)
                                        .background(i == session.index && isCurrent ? HGTheme.accent : HGTheme.surfaceHigh,
                                                    in: RoundedRectangle(cornerRadius: HGTheme.radiusSmall, style: .continuous))
                                        .foregroundStyle(i == session.index && isCurrent ? Color.white : (ep.locked == true ? HGTheme.textTertiary : HGTheme.textPrimary))
                                        .overlay(alignment: .topTrailing) {
                                            if ep.locked == true { Image(systemName: "lock.fill").font(.system(size: 8)).padding(4).foregroundStyle(HGTheme.textTertiary) }
                                        }
                                }
                                .id(i)
                                .accessibilityIdentifier("hg.ep.\(ep.number)")
                            }
                        }
                        .padding(.horizontal, 16).padding(.trailing, trailingInset).padding(.bottom, 24)
                    }
                    .onAppear { if isCurrent { proxy.scrollTo(session.index, anchor: .center) } }
                    .onChange(of: session.index) { _, i in if isCurrent { withAnimation(.snappy) { proxy.scrollTo(i, anchor: .center) } } }
                }
            }
        }
        .padding(.trailing, 0)
        .background(fillsPane ? Color(uiColor: .secondarySystemBackground) : HGTheme.surface)
        .environment(\.colorScheme, .dark)
        .task { if showsSeasons { await loadSeasons() } }
    }

    private var seasonBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(seasons) { s in
                    let on = s.series_id == selectedID
                    let empty = (s.episode_count ?? 0) == 0 && s.series_id != currentID
                    if empty {
                        Text("第\(s.season)季 待上线").font(.subheadline)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(HGTheme.surfaceHigh, in: Capsule())
                            .foregroundStyle(HGTheme.textTertiary)
                            .accessibilityIdentifier("hg.season.\(s.season)")
                    } else {
                        Button { select(s) } label: {
                            Text("第\(s.season)季").font(.subheadline.weight(on ? .semibold : .regular))
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(on ? HGTheme.accent : HGTheme.surfaceHigh, in: Capsule())
                                .foregroundStyle(on ? HGTheme.textPrimary : HGTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(on)
                        .accessibilityIdentifier("hg.season.\(s.season)")
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 10)
        }
    }

    private func loadSeasons() async {
        guard seasons.isEmpty else { return }
        let sid = session.series.series_id
        // openhongguo 的 album 接口对多季剧最稳；旧 JS 核心再兜底
        var list = (try? await OHGStats.shared.seasons(series: sid)) ?? []
        if list.count <= 1, let info = try? await HGAPI.seriesInfo(sid), let album = info.album,
           let r = try? await HGAPI.seasons(sid, album: album) {
            list = r.results
        }
        if list.count <= 1, let r = try? await HGAPI.seasons(sid, album: nil) {
            list = r.results
        }
        let sorted = list.sorted { $0.season < $1.season }
        guard sorted.count > 1 else { return }
        seasons = sorted
        selected = sorted.first { $0.series_id == currentID }
    }

    private func select(_ s: HGSeason) {
        guard s.series_id != selectedID else { return }
        selected = s
        otherDetail = nil
        seasonError = nil
        if s.series_id == currentID {
            loadingSeason = false
            return
        }
        loadingSeason = true
        Task {
            do {
                let d = try await HGAPI.detail(s.series_id)
                guard selected?.series_id == s.series_id else { return }
                otherDetail = d
                loadingSeason = false
            } catch {
                guard selected?.series_id == s.series_id else { return }
                loadingSeason = false
                seasonError = "这一季加载失败"
            }
        }
    }

    private func pick(_ i: Int) {
        if isCurrent {
            if let onPick { onPick(i) } else { session.go(to: i) }
            close()
        } else if let s = selected, let d = otherDetail, let onPickSeason {
            onPickSeason(s.series, d, i)
            close()
        }
    }
}
