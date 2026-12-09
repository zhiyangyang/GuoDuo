import SwiftUI

/// 剧详情入口。选季在本页内原地切换，不再往导航栈里压新的详情：
/// 栈里同时有「条件式」和「按值」两种去向时，每压一层前面的详情会被整个重建、重复请求，选季没反应还越点越卡
struct HGDetailView: View {
    let series: HGSeries
    /// 从播放页打开时：点播放交回播放页自己切集，不再开一个新播放页
    var onPlay: ((HGPlayerRequest) -> Void)? = nil
    /// 推荐页进来的：双指左滑回推荐页那部剧接着放
    var fromFeed = false
    /// 右侧详情面板：双指右滑 / 关闭键收起，不再走系统导航返回
    var onClose: (() -> Void)? = nil
    /// 播放页右侧面板：不铺页面底色，露出后面画面
    var transparentBackground = false
    /// 从播放页进来：当前会话的剧集先直接当详情种子，选集网格不用等接口
    var detailSeed: HGDetail? = nil
    @State private var switched: HGSeries?
    @State private var seasonSeed: [HGSeason] = []

    var body: some View {
        let shown = switched ?? series
        // 切到别的季后：播放请求带着那一季的剧集交回播放页，由播放页换会话；
        // 集数种子只对原来的那季有效，别的季走缓存 / 接口
        HGDetailBody(series: shown, onPlay: onPlay, fromFeed: switched == nil && fromFeed,
                     onClose: onClose, seasonSeed: seasonSeed,
                     transparentBackground: transparentBackground,
                     detailSeed: shown.series_id == series.series_id ? detailSeed : nil) { next, list in
            seasonSeed = list
            switched = next
        }
        .id(shown.series_id)
    }
}

private struct HGDetailBody: View {
    let series: HGSeries
    var onPlay: ((HGPlayerRequest) -> Void)? = nil
    var fromFeed = false
    var onClose: (() -> Void)? = nil
    var seasonSeed: [HGSeason] = []
    var transparentBackground = false
    var detailSeed: HGDetail? = nil
    var onSwitchSeason: (HGSeries, [HGSeason]) -> Void
    @State private var detail: HGDetail?
    @State private var error: String?
    @State private var playing: HGPlayerRequest?
    @State private var library = HGLibrary.shared
    @State private var info: HGSeriesInfo?
    @State private var seasons: [HGSeason] = []
    @Environment(\.dismiss) private var dismiss

    init(series: HGSeries, onPlay: ((HGPlayerRequest) -> Void)? = nil, fromFeed: Bool = false,
         onClose: (() -> Void)? = nil, seasonSeed: [HGSeason] = [],
         transparentBackground: Bool = false, detailSeed: HGDetail? = nil,
         onSwitchSeason: @escaping (HGSeries, [HGSeason]) -> Void) {
        self.series = series
        self.onPlay = onPlay
        self.fromFeed = fromFeed
        self.onClose = onClose
        self.seasonSeed = seasonSeed
        self.transparentBackground = transparentBackground
        self.detailSeed = detailSeed
        self.onSwitchSeason = onSwitchSeason

        // 首帧直接读缓存 / 种子：季栏和选集网格不再等接口回来才出现
        let cachedList = HGSeriesCache.shared.cachedSeasons(series.series_id)
        _detail = State(initialValue: HGSeriesCache.shared.cachedDetail(series.series_id) ?? detailSeed)
        _info = State(initialValue: HGSeriesCache.shared.cachedInfo(series.series_id))
        _seasons = State(initialValue: seasonSeed.isEmpty ? (cachedList ?? []) : seasonSeed)
    }

    private let grid = [GridItem(.adaptive(minimum: 56), spacing: HGSpace.sm)]

    private var resolvedSeries: HGSeries {
        var s = series
        if let d = detail {
            if (s.cover ?? "").isEmpty { s.cover = d.cover }
            if (s.description ?? "").isEmpty { s.description = d.description }
            s.episode_count = d.episodes.count
        }
        return s
    }

    var body: some View {
        regular
        .background(transparentBackground ? Color.clear : HGTheme.background)
        .accessibilityIdentifier("hg.detail")
        // 从视频进来的详情（播放页 / 推荐页）：双指左滑或右滑 = 回视频接着放。播放页右侧面板由 onClose 收起
        .overlay {
            if onPlay != nil || fromFeed || onClose != nil {
                HGTwoFingerSwipeCatcher { if let onClose { onClose() } else { dismiss() } }
                    .allowsHitTesting(false)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .task { HGTrace.log("ui 打开详情 \(series.series_title)"); await load() }
        .task { if !seasonSeed.isEmpty { seasons = seasonSeed }; await loadExtras() }

        .hgPresentsPlayer($playing)
    }

    private var regular: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HGSpace.lg) {
                HStack(alignment: .top, spacing: HGSpace.md) {
                    HGCover(url: resolvedSeries.coverURL).frame(width: 112)
                    VStack(alignment: .leading, spacing: HGSpace.sm) {
                        Text(series.series_title).font(HGFont.pageTitle).foregroundStyle(HGColor.primaryText)
                        if let n = detail?.episodes.count ?? series.episode_count, n > 0 {
                            Text("全 \(n) 集").font(HGFont.supporting).foregroundStyle(HGColor.secondaryText)
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: HGSpace.md) {
                            Button { start(at: library.progress(for: series.id)?.episodeIndex ?? 0, resume: true) } label: {
                                Label(continueTitle, systemImage: "play.fill").font(HGFont.label.weight(.semibold))
                                    .padding(.horizontal, HGSpace.lg).padding(.vertical, HGSpace.sm)
                                    .background(HGColor.brand, in: Capsule()).foregroundStyle(HGColor.onBrand)
                            }
                            .disabled(detail == nil)
                            .accessibilityIdentifier("hg.detail.play")
                            Button { library.toggleFavorite(resolvedSeries) } label: {
                                Image(systemName: library.isFavorite(series.id) ? "heart.fill" : "heart")
                                    .font(.title3).foregroundStyle(library.isFavorite(series.id) ? HGColor.brand : HGColor.secondaryText)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .fixedSize(horizontal: false, vertical: true)

                infoBlock
                if !seasons.isEmpty || (info?.season ?? 0) > 0 { seasonBar }

                if let text = resolvedSeries.description, !text.isEmpty {
                    Text(text).font(HGFont.supporting).foregroundStyle(HGColor.secondaryText).lineSpacing(3)
                }

                if let error { HGErrorView(message: error) { Task { await load() } } }

                if let d = detail {
                    HStack {
                        Text("选集").font(HGFont.sectionTitle).foregroundStyle(HGColor.primaryText)
                        Spacer()
                    }
                    let current = library.progress(for: series.id)?.episodeIndex
                    LazyVGrid(columns: grid, spacing: HGSpace.sm) {
                        ForEach(Array(d.episodes.enumerated()), id: \.element.id) { i, ep in
                            Button {
                                start(at: i, resume: i == current)
                            } label: {
                                let on = i == current
                                Text("\(ep.number)").font(HGFont.numeric)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(on ? HGColor.brand.opacity(0.18) : HGColor.surface,
                                                in: RoundedRectangle(cornerRadius: HGRadius.sm, style: .continuous))
                                    .foregroundStyle(on ? HGColor.brand : (ep.locked == true ? HGColor.tertiaryText : HGColor.primaryText))
                                    .overlay(alignment: .topTrailing) { badge(ep) }
                            }
                            .accessibilityIdentifier("hg.episode.\(ep.number)")
                        }
                    }
                } else if error == nil {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, HGSpace.xxxl)
                }
            }
            .padding(HGSpace.lg)
            .frame(maxWidth: HGLayout.readableMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: 补充信息 / 选季 / 剧评

    private static func count(_ n: Int) -> String {
        n >= 100_000_000 ? String(format: "%.1f亿", Double(n) / 1e8) : n >= 10_000 ? "\(n / 10_000)万" : "\(n)"
    }

    @ViewBuilder private var infoBlock: some View {
        if let info {
            VStack(alignment: .leading, spacing: HGSpace.sm) {
                HStack(spacing: HGSpace.lg) {
                    if let h = info.heat, h > 0 { stat("flame.fill", Self.count(h) + "热度") }
                    if let p = info.plays, p > 0 { stat("play.fill", Self.count(p) + "播放") }
                    if let f = info.followers, f > 0 { stat("heart.fill", Self.count(f) + "在追") }
                    if let b = info.badge {
                        Text(b).font(.caption2.weight(.bold)).foregroundStyle(HGTheme.textPrimary)
                            .padding(.horizontal, HGSpace.xs).padding(.vertical, HGSpace.xxs).background(HGTheme.accent, in: Capsule())
                    }
                }
                if let tags = info.tags, !tags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: HGSpace.sm) {
                            ForEach(tags, id: \.self) { t in
                                Text(t).font(.caption).foregroundStyle(HGTheme.textSecondary)
                                    .padding(.horizontal, HGSpace.sm).padding(.vertical, HGSpace.xs)
                                    .background(HGTheme.surface, in: RoundedRectangle(cornerRadius: HGTheme.radiusSmall, style: .continuous))
                            }
                        }
                    }
                }
                if let a = info.actors, !a.isEmpty {
                    Text("演员：\(a)").font(.caption).foregroundStyle(HGTheme.textTertiary).lineLimit(1)
                }
            }
            .accessibilityIdentifier("hg.detail.info")
        }
    }

    private func stat(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.caption.weight(.medium)).foregroundStyle(HGTheme.textSecondary).labelStyle(.titleAndIcon)
    }

    private var currentSeason: Int {
        seasons.first { $0.series_id == series.series_id }?.season ?? info?.season ?? 1
    }

    private var totalSeasons: Int {
        max(seasons.count, currentSeason, 1)
    }

    private var seasonBar: some View {
        VStack(alignment: .leading, spacing: HGSpace.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("季").font(HGFont.sectionTitle).foregroundStyle(HGColor.primaryText)
                Spacer()
                Text("第\(currentSeason)季 · 共\(totalSeasons)季")
                    .font(HGFont.supporting)
                    .foregroundStyle(HGColor.secondaryText)
                    .accessibilityIdentifier("hg.seasons.current")
            }
            if seasons.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: HGSpace.sm) {
                        ForEach(seasons) { s in
                            let on = s.series_id == series.series_id
                            // 已公布但还没有分集的季：点进去是空列表，只标「待上线」不让点
                            if s.episode_count == 0 && !on {
                                Text("第\(s.season)季 待上线").font(HGFont.supporting)
                                    .padding(.horizontal, HGSpace.md).padding(.vertical, HGSpace.sm)
                                    .background(HGColor.surface, in: Capsule())
                                    .foregroundStyle(HGColor.tertiaryText)
                                    .accessibilityIdentifier("hg.season.\(s.season)")
                            } else {
                                Button { onSwitchSeason(s.series, seasons) } label: {
                                    Text("第\(s.season)季").font(HGFont.supporting.weight(on ? .semibold : .regular))
                                        .padding(.horizontal, HGSpace.md).padding(.vertical, HGSpace.sm)
                                        .background(on ? HGColor.brand : HGColor.surface, in: Capsule())
                                        .foregroundStyle(on ? HGColor.onBrand : HGColor.secondaryText)
                                }
                                .buttonStyle(.plain)
                                .disabled(on)
                                .accessibilityIdentifier("hg.season.\(s.season)")
                            }
                        }
                    }
                }
                .accessibilityIdentifier("hg.seasons")
            }
        }
    }

    private func loadExtras() async {
        // 缓存 / 种子命中就当场显示，不再等接口
        if info == nil { info = HGSeriesCache.shared.cachedInfo(series.series_id) }
        if seasons.isEmpty { seasons = HGSeriesCache.shared.cachedSeasons(series.series_id) ?? [] }
        if !seasonSeed.isEmpty { seasons = seasonSeed }

        if info == nil { info = try? await HGSeriesCache.shared.info(series.series_id) }
        if seasons.isEmpty {
            seasons = (try? await HGSeriesCache.shared.seasons(series.series_id)) ?? []
        }
        if !seasonSeed.isEmpty { seasons = seasonSeed }
        seasons.sort { $0.season < $1.season }
    }

    @ViewBuilder private func badge(_ ep: HGEpisode) -> some View {
        if ep.locked == true {
            Image(systemName: "lock.fill").font(.system(size: 8)).padding(HGSpace.xs).foregroundStyle(HGTheme.textTertiary)
        }
    }

    private var continueTitle: String {
        if let p = library.progress(for: series.id) { return "续播第 \(p.episodeIndex + 1) 集" }
        return "播放"
    }

    private func start(at index: Int, resume: Bool) {
        guard let d = detail else { return }
        let pos = resume ? (library.progress(for: series.id)?.position ?? 0) : 0
        let r = HGPlayerRequest(series: resolvedSeries, episodes: d.episodes, index: index, startAt: pos)
        if let onPlay { onPlay(r) } else { playing = r }
    }

    private func load() async {
        error = nil
        // 会话种子先顶上，选集网格立即出现；缓存命中就不再打接口
        if detail == nil, let detailSeed { detail = detailSeed }
        if let cached = HGSeriesCache.shared.cachedDetail(series.series_id) { detail = cached; return }
        do { detail = try await HGSeriesCache.shared.detail(series.series_id) }
        catch { self.error = error.localizedDescription }
    }
}
