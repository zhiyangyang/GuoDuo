import SwiftUI

// 搜索页与搜索卡片：搜索框、联想、热门搜索、瀑布流结果。
// 首页 / 发现 / 排行榜 / 筛选已下线，这里只保留搜索需要的组件。
struct HGWaterfall: View {
    let items: [HGSeries]
    /// 可用宽度（屏幕可见宽度减左右边距），由外层 GeometryReader 给
    let width: CGFloat
    var showRank = false
    /// 第一列顶部插的卡（推荐榜）和它的估高
    var lead: AnyView? = nil
    var leadHeight: CGFloat = 0
    let loadMore: () -> Void
    /// 点卡片：直接播放
    var onSelect: (HGSeries) -> Void = { _ in }
    /// 手机 / iPad 两列时的卡宽
    static let cardWidth: CGFloat = 170
    static let gap: CGFloat = 10

    static func columns(for width: CGFloat) -> Int {
        max(2, Int((width + gap) / (cardWidth + gap)))
    }

    var body: some View {
        let n = Self.columns(for: width)
        let colW = max(60, (width - Self.gap * CGFloat(n - 1)) / CGFloat(n))
        let cols = split(n, colW)
        HStack(alignment: .top, spacing: Self.gap) {
            ForEach(0..<n, id: \.self) { i in
                LazyVStack(spacing: Self.gap) {
                    if i == 0, let lead { lead }
                    ForEach(cols[i]) { s in
                        Button { onSelect(s) } label: { HGBigCard(series: s, showRank: showRank) }
                            .buttonStyle(.plain)
                            .onAppear { if s.id == items.last?.id || s.id == cols[i].last?.id { loadMore() } }
                    }
                }
                .frame(width: colW)
            }
        }
        .frame(width: width, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hg.waterfall.\(n)")
    }

    private func split(_ n: Int, _ w: CGFloat) -> [[HGSeries]] {
        var cols = Array(repeating: [HGSeries](), count: n), h = Array(repeating: CGFloat(0), count: n)
        if lead != nil { h[0] = leadHeight + Self.gap }
        for s in items {
            let i = h.indices.min { h[$0] < h[$1] } ?? 0
            cols[i].append(s)
            h[i] += HGBigCard.estimate(s, width: w) + Self.gap
        }
        return cols
    }
}

struct HGBigCard: View {
    let series: HGSeries
    var showRank = false

    /// 封面 3:4 + 标题 1~2 行 + 标签行
    static func estimate(_ s: HGSeries, width: CGFloat) -> CGFloat {
        let chars = max(1, Int((width - 24) / 15))
        let lines: CGFloat = s.series_title.count > chars ? 2 : 1
        return width * 4 / 3 + 20 + lines * 21 + ((s.tags ?? []).isEmpty ? 0 : 30)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.aspectRatio(3 / 4, contentMode: .fit)
                .overlay { HGCoverFill(url: series.coverURL) }
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).frame(height: 56)
                }
                .overlay(alignment: .bottomLeading) {
                    if let heat = series.heat ?? playsText {
                        Label(heat, systemImage: "flame.fill").labelStyle(HGHeatLabel())
                            .padding(.horizontal, HGSpace.sm).padding(.bottom, HGSpace.sm)
                    }
                }
                .overlay(alignment: .topLeading) { rankBadge }
                .overlay(alignment: .topTrailing) { badge }
                .clipped()
            VStack(alignment: .leading, spacing: HGSpace.sm) {
                Text(series.series_title).font(.subheadline.weight(.medium)).foregroundStyle(HGTheme.textPrimary)
                    .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if let tags = series.tags, !tags.isEmpty {
                    HStack(spacing: HGSpace.xs) {
                        ForEach(tags.prefix(3), id: \.self) { t in
                            Text(t).font(.caption2).foregroundStyle(HGTheme.textSecondary).lineLimit(1)
                                .padding(.horizontal, HGSpace.xs).padding(.vertical, HGSpace.xs)
                                .background(HGTheme.surfaceHigh, in: RoundedRectangle(cornerRadius: HGRadius.xs, style: .continuous))
                        }
                    }
                }
            }
            .padding(.horizontal, HGSpace.md).padding(.top, HGSpace.sm).padding(.bottom, HGSpace.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(HGTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: HGRadius.md, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hg.card")
    }

    private var playsText: String? {
        guard let n = series.plays, n >= 10_000 else { return nil }
        return HGFormat.plays(n)
    }

    @ViewBuilder private var rankBadge: some View {
        if showRank, let r = series.rank {
            Text("\(r)").font(.subheadline.weight(.heavy)).monospacedDigit()
                .frame(minWidth: 28, minHeight: 26).padding(.horizontal, HGSpace.xs)
                .background(r <= 3 ? HGTheme.accent : HGTheme.surfaceHigh.opacity(0.92),
                            in: UnevenRoundedRectangle(bottomTrailingRadius: HGTheme.radius, style: .continuous))
                .foregroundStyle(HGTheme.textPrimary)
                .accessibilityLabel("第 \(r) 名")
        }
    }

    @ViewBuilder private var badge: some View {
        if series.upcoming == true {
            tag("待上线")
        } else if let b = series.badge, !b.isEmpty {
            tag(b)
        }
    }

    private func tag(_ t: String) -> some View {
        Text(t).font(.caption2.weight(.bold)).foregroundStyle(HGTheme.textPrimary)
            .padding(.horizontal, HGSpace.xs).padding(.vertical, HGSpace.xs)
            .background(HGTheme.accent, in: UnevenRoundedRectangle(bottomLeadingRadius: HGTheme.radiusSmall, style: .continuous))
    }
}

/// 封面铺满（不留边）
struct HGCoverFill: View {
    let url: URL?
    var body: some View {
        HGCachedImage(url: url, maxPixel: 600) { Rectangle().fill(HGTheme.surfaceHigh).overlay(Image(systemName: "film").foregroundStyle(HGTheme.textTertiary)) }
    }
}

struct HGHeatLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: HGSpace.xs) {
            configuration.icon.font(.caption2)
            configuration.title.font(.caption.weight(.semibold)).monospacedDigit()
        }
        .foregroundStyle(HGTheme.textPrimary)
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
    }
}

// MARK: - 排行榜（分区 × 榜）

struct HGSearchView: View {
    /// 在标签栏里当根页：不自动弹键盘
    var isTab = false
    /// 从推荐页全屏打开时，左上角关闭
    var onClose: (() -> Void)? = nil
    @State private var query = ""
    @State private var submitted = ""
    @State private var items: [HGSeries] = []
    @State private var page = 1
    @State private var cursor: HGCursor?
    @State private var hasMore = false
    @State private var loading = false
    @State private var error: String?
    /// 边打字边出的联想（红果官方搜索联想，剧名条带封面）
    @State private var suggestions: [HGSuggestItem] = []
    /// 没输入时：热门搜索 + 为你推荐
    @State private var home = HGHomeModel.shared
    @State private var playing: HGPlayerRequest?
    @FocusState private var focused: Bool
    @State private var linked: HGSeries?

    var body: some View {
        GeometryReader { geo in
            let contentWidth = min(geo.size.width, HGLayout.contentMaxWidth)
            ScrollView {
                VStack(alignment: .leading, spacing: HGSpace.md) {
                    HStack(spacing: HGSpace.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(HGColor.tertiaryText)
                        TextField("剧名 / 演员 / 题材 / 分享链接", text: $query)
                            .textFieldStyle(.plain).foregroundStyle(HGColor.primaryText)
                            .focused($focused).submitLabel(.search)
                            .onSubmit { submit(query) }
                            .accessibilityIdentifier("hg.search.field")
                        if !query.isEmpty {
                            Button { query = ""; suggestions = []; focused = true } label: {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(HGColor.tertiaryText)
                            }
                        }
                    }
                    .padding(.horizontal, HGSpace.md).frame(height: HGLayout.searchHeight)
                    .background(HGColor.surface, in: Capsule())
                    .padding(.horizontal, HGSpace.page)
                    if !suggestions.isEmpty && query != submitted {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(suggestions) { t in
                                HGSuggestRow(item: t) { picked in
                                    if let picked { Task { await play(picked) } } else { query = t.text; submit(t.text) }
                                }
                                Divider().overlay(HGColor.separator).padding(.leading, HGSpace.giant)
                            }
                        }
                        .padding(.horizontal, HGSpace.page)
                    } else if submitted.isEmpty {
                        discoverIdle(width: contentWidth)
                    } else {
                        if let error { Text(error).font(HGFont.supporting).foregroundStyle(HGColor.secondaryText).padding(.horizontal, HGSpace.page) }
                        if items.isEmpty && !loading && error == nil {
                            ContentUnavailableView("没有结果", systemImage: "magnifyingglass")
                                .foregroundStyle(HGColor.secondaryText).padding(.top, HGSpace.xxxl)
                        }
                        HGWaterfall(items: items, width: contentWidth - HGSpace.page * 2, loadMore: { Task { await load(more: true) } },
                                    onSelect: { s in Task { await play(s) } })
                            .padding(.horizontal, HGSpace.page)
                        if loading { ProgressView().tint(HGColor.secondaryText).frame(maxWidth: .infinity).padding() }
                    }
                }
                .padding(.vertical, HGSpace.sm)
                .frame(width: contentWidth)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(HGColor.background)
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel("关闭")
                    .accessibilityIdentifier("hg.search.close")
                }
            }
        }
        .onAppear { if submitted.isEmpty && !isTab { focused = true } }
        .navigationDestination(item: $linked) { HGDetailView(series: $0) }
        .task(id: query) {
            // 联想：停手 0.25 秒再请求
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty, q != submitted else { suggestions = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let r = try? await HGAPI.suggestItems(q), q == query.trimmingCharacters(in: .whitespaces) else { return }
            suggestions = r.filter { $0.text != "热搜" }
        }
        .task {
            await home.load("all", "ranklist_hot_search_sc")
            await home.load("all", "ranklist_hot_sc")
        }
        .hgPresentsPlayer($playing)
    }

    /// 没输入时：热门搜索（热搜榜前 10，点了直接搜）+ 为你推荐（推荐榜，左封面 / 中剧名 / 右播放，奈飞搜索页同款）
    @ViewBuilder private func discoverIdle(width: CGFloat) -> some View {
        let hot = Array((home.rows["all|ranklist_hot_search_sc"] ?? []).prefix(10))
        let rec = home.rows["all|ranklist_hot_sc"] ?? []
        if !hot.isEmpty {
            Text("热门搜索").font(HGFont.sectionTitle).foregroundStyle(HGColor.primaryText).padding(.horizontal, HGSpace.page).padding(.top, HGSpace.sm)
            // 一行横滑（不占竖向空间，「为你推荐」留在首屏，奈飞搜索页同款）
            ScrollView(.horizontal, showsIndicators: false) {
              HStack(spacing: HGSpace.sm) {
                ForEach(Array(hot.enumerated()), id: \.element.id) { i, s in
                    Button { query = s.series_title; submit(s.series_title) } label: {
                        HStack(spacing: HGSpace.xs) {
                            Text("\(i + 1)").font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(i < 3 ? HGTheme.accent : HGTheme.textTertiary)
                            Text(s.series_title).font(HGFont.supporting).foregroundStyle(HGColor.primaryText).lineLimit(1)
                        }
                        .padding(.horizontal, HGSpace.md).frame(height: 32)
                        .frame(maxWidth: 220, alignment: .leading)
                        .background(HGTheme.surface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("hg.search.hot")
                }
              }
              .padding(.horizontal, HGSpace.page)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
        Text("为你推荐").font(HGFont.pageTitle).foregroundStyle(HGColor.primaryText).padding(.horizontal, HGSpace.page).padding(.top, HGSpace.sm)
        if rec.isEmpty {
            ProgressView().tint(HGColor.secondaryText).frame(maxWidth: .infinity).padding(.top, HGSpace.xxxl)
        }
        LazyVStack(alignment: .leading, spacing: HGSpace.md) {
            ForEach(rec) { s in
                // 整行点击直接播放；右侧播放图标只做视觉提示
                Button { Task { await play(s) } } label: {
                    HStack(spacing: HGSpace.lg) {
                        HGCachedImage(url: s.coverURL, maxPixel: 280) { Rectangle().fill(HGTheme.surfaceHigh) }
                            .frame(width: 66, height: 88)
                            .clipShape(RoundedRectangle(cornerRadius: HGRadius.sm, style: .continuous))
                        VStack(alignment: .leading, spacing: HGSpace.xs) {
                            Text(s.series_title).font(HGFont.cardTitle).foregroundStyle(HGColor.primaryText).lineLimit(2)
                            if let h = s.heat ?? s.tags?.prefix(2).joined(separator: " · ") {
                                Text(h).font(HGFont.supporting).foregroundStyle(HGColor.tertiaryText).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "play.circle").font(.system(size: 34, weight: .light)).foregroundStyle(HGColor.primaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("hg.search.rec")
            }
        }
        .padding(.horizontal, HGSpace.page)
    }

    private func play(_ s: HGSeries) async {
        // 缓存优先：同一部剧取过详情就不再等接口；失败才退回详情页
        guard let d = try? await HGSeriesCache.shared.detail(s.id), !d.episodes.isEmpty else { linked = s; return }
        let p = HGLibrary.shared.progress(for: s.id)
        playing = HGPlaybackLauncher.request(series: s, detail: d, progress: p)
    }

    private func submit(_ text: String) {
        submitted = text.trimmingCharacters(in: .whitespaces)
        suggestions = []; focused = false
        HGTrace.log("ui 搜索 \(submitted)")
        // 粘的是红果分享链接 / 口令：直接播放那部剧（原来单独的「链接」按钮并进搜索框）
        if submitted.contains("http") || submitted.contains("hongguo") || submitted.contains("红果") {
            let t = submitted
            Task {
                if let id = try? await HGAPI.resolveShare(t), let d = try? await HGAPI.detail(id), !d.episodes.isEmpty {
                    let p = HGLibrary.shared.progress(for: d.series_id)
                    let series = HGSeries(series_id: d.series_id, series_title: d.series_title, cover: d.cover,
                                          episode_count: d.episodes.count, description: d.description)
                    playing = HGPlaybackLauncher.request(series: series, detail: d, progress: p)
                } else {
                    await load(more: false)
                }
            }
            return
        }
        Task { await load(more: false) }
    }

    private func load(more: Bool) async {
        guard !submitted.isEmpty, !loading, !more || hasMore else { return }
        if !more { items = []; page = 1; cursor = nil }
        loading = true; error = nil; defer { loading = false }
        do {
            let r = try await HGAPI.search(submitted, page: page, cursor: cursor)
            let seen = Set(items.map(\.id))
            items += r.results.filter { !seen.contains($0.id) }
            hasMore = r.hasMore ?? false
            cursor = r.cursor; page += 1
        } catch { self.error = error.localizedDescription }
    }
}

/// 换行排布（展开全部分类用）
struct HGSuggestRow: View {
    let item: HGSuggestItem
    /// 点了：传剧（直接播放）或 nil（按这个词搜）
    let pick: (HGSeries?) -> Void
    @State private var found: HGSeries?
    @State private var looked = false
    /// 同一个剧名查过就记住（打字时同一条会反复出现）
    @MainActor static var memo: [String: HGSeries?] = [:]
    /// 同时最多查 2 条无封面剧名，避免一次联想列表打出 10 个完整搜索
    @MainActor static var coverLookups = 0

    private var series: HGSeries? {
        if let id = item.series_id, let c = item.cover { return HGSeries(series_id: id, series_title: item.text, cover: c, episode_count: item.episodes) }
        return found
    }

    var body: some View {
        Button { pick(series) } label: {
            HStack(spacing: HGSpace.md) {
                thumb.frame(width: 38, height: 50).clipShape(RoundedRectangle(cornerRadius: HGRadius.xs, style: .continuous))
                VStack(alignment: .leading, spacing: HGSpace.xs) {
                    Text(item.text).font(.subheadline.weight(series != nil ? .semibold : .regular))
                        .foregroundStyle(HGTheme.textPrimary).lineLimit(1)
                    if let sub = subtitle {
                        Text(sub).font(.caption).foregroundStyle(HGTheme.textTertiary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: series != nil ? "chevron.right" : "arrow.up.left")
                    .font(.caption).foregroundStyle(HGTheme.textTertiary)
            }
            .padding(.vertical, HGSpace.sm).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("hg.search.suggest")
        .task(id: item.text) {
            guard item.kind == "title", item.cover == nil, !looked else { return }
            looked = true
            if let hit = Self.memo[item.text] { found = hit; return }
            guard Self.coverLookups < 2 else { return }
            Self.coverLookups += 1
            defer { Self.coverLookups -= 1 }
            let r = try? await HGAPI.suggestCover(item.text)
            // 视图消失 / 换关键词时不要把已取消的结果写进 memo，否则下次同一条永远查不到封面。
            guard !Task.isCancelled else { looked = false; return }
            Self.memo[item.text] = r
            if Self.memo.count > 200 {
                Self.memo = Dictionary(uniqueKeysWithValues: Array(Self.memo).suffix(150))
            }
            withAnimation(.easeOut(duration: 0.2)) { found = r }
        }
    }

    private var subtitle: String? {
        if let a = item.abstract { return a }
        switch item.kind {
        case "actor": return "演员"
        case "series", "title": return series?.episode_count.map { $0 > 0 ? "共 \($0) 集" : "短剧" } ?? (series != nil ? "短剧" : nil)
        default: return nil
        }
    }

    @ViewBuilder private var thumb: some View {
        if let s = series {
            HGCachedImage(url: s.coverURL, maxPixel: 160) { Rectangle().fill(HGTheme.surfaceHigh) }
        } else {
            Rectangle().fill(HGTheme.surface).overlay {
                Image(systemName: item.kind == "actor" ? "person.fill" : "magnifyingglass")
                    .font(.footnote).foregroundStyle(HGTheme.textTertiary)
            }
        }
    }
}
