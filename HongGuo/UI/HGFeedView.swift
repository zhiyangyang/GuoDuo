import SwiftUI
import QuartzCore
import Observation

/// 漫剧：登录了红果账号 → 先用红果「漫剧」推荐流（channel 36，同绿果TV forYou）；
/// 没登录 / 推荐流失败或翻完 → 公开漫剧片库兜底。
/// 竖滑一屏一部，每部只放第 1 集；放完自动滑到下一部。感兴趣点「看全集」进整部剧。
@MainActor @Observable
final class HGFeedModel {
    /// 全 App 一份：打开 App 就在后台备详情和片源，整集继续预下
    static let shared = HGFeedModel()

    /// 一部推荐：哪部剧、放第几集（剧池放完了改放第 2 集）、画幅
    struct Item: Identifiable, Hashable, Codable {
        let series: HGSeries
        let detail: HGDetail
        let index: Int
        let landscape: Bool
        var id: String { series.series_id }
        var episode: HGEpisode { detail.episodes[index] }
    }

    /// 当前这部后面始终备好几部（详情 + 取源完成即可插入；整集在后台继续下）。
    /// 没有数量门槛、不分横竖，推荐键一直能点。
    static let ahead = 8
    /// 同时取几部的详情 + 片源（不等待整集下载）
    static let parallel = 4
    /// 后台整集预下并发：播放中 2 路，空闲 4 路
    private static let prefetchPlaying = 2
    private static let prefetchIdle = 4
    /// 正在备元数据的剧（并行时别重复备同一部）
    private var preparing = Set<String>()
    /// 每部片源：插入后后台整集预下直接用，不再重复取源
    @ObservationIgnored private var sourceByVid: [String: HGSource] = [:]
    /// 正在后台整集预下的 vid
    @ObservationIgnored private var prefetching = Set<String>()
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var prefetchQueued = false
    @ObservationIgnored private var prefetchGen = 0
    @ObservationIgnored private var playbackActive = false
    @ObservationIgnored private var prefetchPaused = false
    /// 推荐列表：元数据就绪的都在这里；整集在后台预下，没下完的播放时边下边播（看过的也留着）
    private(set) var items: [Item] = []
    /// 当前前后保留的窗口：前 8 + 当前 + 后 8。超过前 8 的旧条目会从 items 裁掉。
    static let windowBefore = 8
    /// 窗口裁剪计数：让推荐页在删掉前面的页后重新锚定当前页
    private(set) var windowGeneration = 0
    private(set) var wantLandscape = false
    private(set) var error: String?
    /// 第一部还没下完时先显示它的封面 / 剧名，不再整屏干转圈
    private(set) var placeholder: HGSeries?

    // 漫剧片池
    private var pool: [HGSeries] = []
    private var poolSeen = Set<String>()
    private var nextPage: [HGCategory: Int] = [:]
    private var exhausted = Set<HGCategory>()
    /// 第一轮（第 1 集）用完了：改从第 2 集推荐
    private var round = 0
    private var working = false
    /// 漫剧页是否在前台。不在前台时只轻量预下 1 部，别和播放抢带宽
    @ObservationIgnored private var front = false
    private var parallelLimit: Int { front ? Self.parallel : 1 }
    /// 不在漫剧页时也备 2 部（当前 + 1），切回来不至于空白；但只用单路下载
    private var aheadLimit: Int { front ? Self.ahead : 1 }

    // 账号推荐流（红果首页「推荐」，带登录 cookie）
    private var signedIn = false
    private var checkedAccount = false
    private var forYouPool: [HGSeries] = []
    private var forYouOffset = 0
    private var forYouSession = ""
    private var forYouFails = 0
    /// 连续失败 3 次 / 翻完：本次启动不再走推荐流，全用片库随机
    private var forYouDown = false
    /// 只保留漫剧频道（红果频道 36）
    static let comicChannel = "36"

    // MARK: 看过的（跨次启动记住，下次不再推荐同一部的同一集）

    private static let watchedKey = "hg.feed.watched.v1"
    /// "seriesID#集序号"
    private var watched: Set<String> = Set(UserDefaults.standard.stringArray(forKey: watchedKey) ?? [])
    private func key(_ id: String, _ index: Int) -> String { "\(id)#\(index)" }

    /// 推荐页里真正看过（开播超过 3 秒）才记
    func markWatched(_ item: Item) {
        guard watched.insert(key(item.id, item.index)).inserted else { return }
        UserDefaults.standard.set(Array(watched), forKey: Self.watchedKey)
        persist()
    }

    // MARK: 存货持久化（下次打开不用重新下）

    /// 存货写盘：JSON 编码 + 文件存在性检查放到独立 actor，别在推荐页主线程做。
    init() {
        // 这个版本只保留漫剧：清一次旧频道的推荐存货，避免推荐 / 真人剧内容混进来
        let comicKey = "hg.feed.comicOnly.v1"
        if !UserDefaults.standard.bool(forKey: comicKey) {
            try? FileManager.default.removeItem(at: HGFeedStockStore.url)
            UserDefaults.standard.set(true, forKey: comicKey)
        }
        UserDefaults.standard.set(Self.comicChannel, forKey: "hg.feed.channel")
        try? FileManager.default.createDirectory(at: HGFeedStockStore.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 存货文件可能包含上百部完整详情，JSON 解码 / 磁盘 stat 不再放在首帧主线程。
        stockLoading = true
        Task { [weak self] in
            await self?.loadStock()
            self?.stockLoading = false
            self?.start()
        }
        pinStock()
    }

    private var stockLoaded = false
    private var stockLoading = false
    private func loadStock() async {
        guard !stockLoaded else { return }
        let saved = await HGFeedStockStore.shared.load()
        stockLoaded = true
        guard let saved, items.isEmpty else { return }
        var seenIDs = Set<String>()
        items = saved.filter {
            !$0.id.hasPrefix("xifan:") && !$0.id.hasPrefix("hema:") &&
            $0.detail.episodes.indices.contains($0.index) &&
            HGMediaCache.hasFile($0.episode.vid) && !watched.contains(key($0.id, $0.index)) && seenIDs.insert($0.id).inserted
        }
        trimWindow()
        pinStock()
    }

    /// 存货变了：后台写盘 + 告诉缓存这些文件别淘汰
    private func persist() {
        let snapshot = items
        let watchedSnapshot = watched
        Task { await HGFeedStockStore.shared.save(snapshot, watched: watchedSnapshot) }
        pinStock()
    }

    private func pinStock() {
        guard !items.isEmpty else {
            Task { await HGMediaCache.shared.setFeedPins([]) }
            return
        }
        let start = min(max(0, consumed), items.count - 1)
        let vids = items.dropFirst(start).prefix(Self.ahead + 1).map(\.episode.vid)
        Task { await HGMediaCache.shared.setFeedPins(vids) }
    }

    // MARK: 后台整集预下

    /// 播放中降为 2 路，空闲恢复 4 路
    func setPlaybackActive(_ on: Bool) {
        guard playbackActive != on else { return }
        playbackActive = on
        guard on else { requestPrefetch(); return }
        // 从 4 路降到 2 路：停掉当前循环，只保留正在看和下一部，再按 2 路重排
        prefetchQueued = false
        prefetchGen += 1
        prefetchTask?.cancel(); prefetchTask = nil
        prefetching.removeAll()
        let keep = Set(items.dropFirst(min(consumed, max(0, items.count - 1))).prefix(2).map(\.episode.vid))
        Task { await HGMediaCache.shared.cancelBackgroundPrefetches(except: keep) }
        requestPrefetch()
    }

    /// 打开完整播放器 / 详情 / 搜索 / 我的时暂停推荐预下
    func setPrefetchPaused(_ paused: Bool) {
        guard prefetchPaused != paused else { return }
        prefetchPaused = paused
        guard paused else { requestPrefetch(); return }
        prefetchQueued = false
        prefetchGen += 1
        prefetchTask?.cancel(); prefetchTask = nil
        prefetching.removeAll()
        Task { await HGMediaCache.shared.cancelBackgroundPrefetches() }
    }

    private func requestPrefetch() {
        guard !prefetchPaused else { return }
        guard prefetchTask == nil else { prefetchQueued = true; return }
        startPrefetch()
    }

    private func startPrefetch() {
        prefetchQueued = false
        let start = min(items.count, consumed + 1)
        guard start < items.count else { return }
        let vids = items[start...].prefix(Self.ahead).map(\.episode.vid)
        guard !vids.isEmpty else { return }
        let limit = playbackActive ? Self.prefetchPlaying : Self.prefetchIdle
        prefetchGen += 1
        let g = prefetchGen
        prefetchTask = Task { [weak self] in
            guard let self else { return }
            await self.runPrefetch(vids, limit: limit)
            guard self.prefetchGen == g else { return }
            self.prefetchTask = nil
            // 一批下完后把真正落地的文件写进存货，并重新 pin 当前窗口
            self.persist()
            if self.prefetchQueued { self.requestPrefetch() }
        }
    }

    /// 只下当前窗口里的整集；每部都走 HGMediaCache.prefetch，和播放共用同一个下载任务
    private func runPrefetch(_ vids: [String], limit: Int) async {
        await withTaskGroup(of: String.self) { group in
            var queue = vids
            var running = 0
            while !Task.isCancelled {
                while running < limit, !queue.isEmpty {
                    let vid = queue.removeFirst()
                    guard !prefetching.contains(vid), !HGMediaCache.hasFile(vid) else { continue }
                    prefetching.insert(vid)
                    running += 1
                    let src = sourceByVid[vid]
                    group.addTask {
                        _ = await HGMediaCache.shared.prefetch(vid, source: src)
                        return vid
                    }
                }
                guard running > 0 else { break }
                guard let vid = await group.next() else { break }
                running -= 1
                prefetching.remove(vid)
            }
            group.cancelAll()
            prefetching.removeAll()
        }
    }

    // MARK: 后台备片

    /// 推荐页在前台时才全力预下；离开后只保留一条轻量预下，避免和首页抢带宽
    func setFront(_ on: Bool) {
        guard front != on else { return }
        front = on
        guard on else { return }
        start()
        Task { [weak self] in await self?.refreshAccountMode() }
    }

    /// App 启动调一次；之后每放掉一部就自动补。
    /// 第一次等存货后台解码完再补货，避免新推荐先到把上次的断点存货覆盖掉。
    func start() {
        guard stockLoaded else {
            if !stockLoading {
                stockLoading = true
                Task { [weak self] in
                    await self?.loadStock()
                    self?.stockLoading = false
                    self?.start()
                }
            }
            return
        }
        guard !working else { return }
        working = true
        Task { await fillLoop(); working = false }
    }

    /// 漫剧页当前划到第几部
    var consumed = 0
    private var stockAhead: Int { items.count - consumed - 1 }

    /// 一部一部来：取集列表 → 取源 → 进列表。拿到什么放什么，不按横竖挑
    private func fillLoop() async {
        // 账号状态不阻塞首项：先用匿名 / 现有存货开始，登录态回来后再换后续推荐流
        if !checkedAccount {
            checkedAccount = true
            Task { [weak self] in await self?.refreshAccountMode() }
        }
        // 最多 parallel 部同时备；哪部先下完先进列表
        await withTaskGroup(of: (String, Item?).self) { group in
            var running = 0
            var drained = false
            while true {
                // 首屏第一部的取源优先：还没有任何条目时只准备 1 部，避免 4 路并发和第一集抢带宽；
                // 首部插入后恢复 parallelLimit（4 路）。
                let limit = items.isEmpty ? 1 : parallelLimit
                while !drained && running < limit && stockAhead + running < aheadLimit {
                    guard let s = await nextCandidate() else {
                        if running == 0 {
                            // 第一轮第 1 集用完了：改推第 2 集
                            if round == 0 { round = 1; poolSeen = []; pool = []; nextPage = [:]; exhausted = []; continue }
                            drained = true
                        }
                        break
                    }
                    if inStock(s.series_id) || preparing.contains(s.series_id) { continue }
                    if items.isEmpty, placeholder == nil { placeholder = s }
                    preparing.insert(s.series_id)
                    let r = round
                    group.addTask { @MainActor in (s.series_id, await self.prepare(s, round: r)) }
                    running += 1
                }
                guard running > 0, let (id, item) = await group.next() else { break }
                running -= 1
                preparing.remove(id)
                if let item, !inStock(item.id) {
                    insert(item)
                    error = nil
                    persist()
                }
            }
        }
        if items.isEmpty { error = "漫剧加载失败" }
    }

    /// 账号状态放后台查：切换登录态时只重置后续推荐流，不阻塞当前正在准备的片子
    private func refreshAccountMode() async {
        guard let status = try? await HGAPI.accountStatus() else { return }
        let nowSignedIn = status.signedIn
        guard nowSignedIn != signedIn else { return }
        signedIn = nowSignedIn
        forYouPool = []; forYouOffset = 0; forYouSession = ""; forYouFails = 0; forYouDown = false
        start()
    }

    /// 备一部：取集列表 + 取源就返回，不再等整集下载。整集由后台预下任务继续，播放时共用同一个下载。
    private func prepare(_ s: HGSeries, round: Int) async -> Item? {
        let t0 = CACurrentMediaTime()
        guard let d = try? await HGAPI.detail(s.series_id) else { HGTrace.log("fill 详情失败 \(s.series_title)"); return nil }
        let t1 = CACurrentMediaTime()
        let idx = round == 0 ? d.episodes.firstIndex { $0.locked != true }
                             : d.episodes.indices.dropFirst().first { d.episodes[$0].locked != true }
        guard let idx, !watched.contains(key(s.series_id, idx)) else { return nil }
        let vid = d.episodes[idx].vid
        guard let src = try? await HGAPI.source(vid) else { HGTrace.log("fill 取源失败 \(s.series_title)"); return nil }
        sourceByVid[vid] = src
        HGTrace.log(String(format: "fill 元数据就绪 详情%.0fms 取源%.0fms 余%d %@", (t1 - t0) * 1000,
                           (CACurrentMediaTime() - t1) * 1000, stockAhead, s.series_title))
        let series = HGPlaybackLauncher.merge(s, merging: d)
        return Item(series: series, detail: d, index: idx, landscape: src.isLandscape ?? false)
    }

    /// 只往列表末尾追加：在中间插会让分页滚动位置跳（真机：补货插进来，推荐页一路滚回第 1 部）
    private func insert(_ item: Item) {
        items.append(item)
        persist()
        requestPrefetch()
    }

    private func inStock(_ id: String) -> Bool { items.contains { $0.id == id } }

    /// 首项 / 补货失败后重试
    func retry() {
        error = nil
        placeholder = nil
        if round > 0 { round = 0; poolSeen = []; pool = []; nextPage = [:]; exhausted = [] }
        start()
    }

    /// 账号推荐流里下一部（第一轮才用：推荐流每部都从第 1 集放，看过第 1 集的跳过）
    private func nextForYou() async -> HGSeries? {
        guard round == 0 else { return nil }
        #if DEBUG
        if ProcessInfo.processInfo.environment["HG_FEED_NO_FORYOU"] == "1" { return nil }
        #endif
        for _ in 0..<6 {
            // 上一页可能已经标记没有更多，但池子里剩下的几部仍要先用完
            while !forYouPool.isEmpty {
                let s = forYouPool.removeFirst()
                if !watched.contains(key(s.series_id, 0)) && !inStock(s.series_id) { return s }
            }
            guard !forYouDown else { return nil }
            let page = try? await HGAPI.forYou(offset: forYouOffset, session: forYouSession, channel: Self.comicChannel)
            guard let page else {
                forYouFails += 1
                if forYouFails >= 3 { forYouDown = true }
                return nil
            }
            forYouFails = 0
            forYouSession = page.session
            // 推荐流每次请求都会变，去重靠 poolSeen（片库随机那边也不会再出同一部）
            forYouPool = page.results.filter { poolSeen.insert($0.series_id).inserted }
            if !page.hasMore || page.next <= forYouOffset { forYouDown = true }
            forYouOffset = page.next
            if forYouPool.isEmpty && forYouDown { return nil }
        }
        return nil
    }

    /// 漫剧片池里下一部（没看过的、红果来源）；不够就翻下一页。登录了先从账号推荐流里拿，
    /// 账号流失败 / 翻完后用公开漫剧片库兜底
    private func nextCandidate() async -> HGSeries? {
        if let s = await nextForYou() { return s }
        let categories: [HGCategory] = [.comic]
        for _ in 0..<6 {
            if let i = pool.firstIndex(where: { _ in true }) { return pool.remove(at: i) }
            var fresh: [HGSeries] = []
            await withTaskGroup(of: [HGSeries].self) { group in
                for c in categories where !exhausted.contains(c) {
                    let page = nextPage[c] ?? 1
                    group.addTask { (try? await HGAPI.browse(c, page: page))?.results ?? [] }
                }
                for await batch in group { fresh += batch }
            }
            for c in categories where !exhausted.contains(c) {
                let p = (nextPage[c] ?? 1) + 1
                if p > 20 { exhausted.insert(c) } else { nextPage[c] = p }
            }
            let unique = fresh.filter { poolSeen.insert($0.series_id).inserted }
            // 追加去重，不整体覆盖已有 pool；第一轮：看过第 1 集的直接不要；第二轮全要。
            let known = Set(pool.map(\.id))
            pool += unique.shuffled().filter {
                !known.contains($0.id) && (round > 0 || !watched.contains(key($0.series_id, 0)))
            }
            if fresh.isEmpty { return nil }
        }
        return nil
    }

    // MARK: 推荐页取片

    /// 进推荐 / 换姿态：当前这部之后，同画幅的往前排
    func setWant(landscape want: Bool, keep currentID: String?) {
        wantLandscape = want
        let keepIdx = currentID.flatMap { id in items.firstIndex { $0.id == id } } ?? -1
        let from = keepIdx + 1
        if from < items.count {
            let tail = items[from...]
            items = Array(items[..<from]) + tail.filter { $0.landscape == want } + tail.filter { $0.landscape != want }
        }
        start()
        requestPrefetch()
    }

    /// 推荐页划到第 idx 部：后面不够就补
    func advanced(to idx: Int) {
        if idx != consumed { HGTrace.log("feed 划到 \(idx + 1)/\(items.count) 余\(items.count - idx - 1) 补货中=\(working)") }
        consumed = idx
        pinStock()
        start()
        requestPrefetch()
    }

    /// 保留当前前 8 / 后 8；从前面裁掉旧条目并清理对应的 source/预下任务。
    /// 当前 item 的 ID 不变，推荐页通过 windowGeneration 重新 scrollTo 当前页。
    func trimWindow() {
        let drop = max(0, consumed - Self.windowBefore)
        var removed: [Item] = []
        if drop > 0 {
            removed.append(contentsOf: items.prefix(drop))
            items.removeFirst(drop)
            consumed -= drop
        }
        // 兼容旧版本 stock 一次恢复很多部：当前之后最多也保留 8 部，超出的尾部让 fillLoop 重新补。
        let maxEnd = min(items.count, consumed + 1 + Self.ahead)
        if items.count > maxEnd {
            removed.append(contentsOf: items[maxEnd...])
            items.removeSubrange(maxEnd..<items.count)
        }
        guard !removed.isEmpty else { return }
        let keepVids = Set(items.map(\.episode.vid))
        sourceByVid = sourceByVid.filter { keepVids.contains($0.key) }
        // 窗口外旧条目的封面从内存缓存里释放；磁盘缓存保留，回看时仍可快速加载。
        let removedCovers = Set(removed.compactMap(\.series.coverURL))
        if !removedCovers.isEmpty { HGImageCache.shared.removeMemory(urls: removedCovers) }
        prefetchTask?.cancel(); prefetchTask = nil
        prefetchQueued = false
        prefetching.removeAll()
        windowGeneration &+= 1
        persist()
        Task { await HGMediaCache.shared.cancelBackgroundPrefetches(except: keepVids) }
        requestPrefetch()
    }

    /// 下拉刷新：没看过的打乱重排
    func reshuffle() {
        items = items.filter { !watched.contains(key($0.id, $0.index)) }.shuffled()
        consumed = 0
        setWant(landscape: wantLandscape, keep: nil)
    }
}

/// 推荐要哪种画幅：横屏 = 横屏片；竖屏 = 竖屏片
enum HGFeedPosture {
    static func wantsLandscape(_ geo: GeometryProxy) -> Bool {
        let w = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
        let h = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
        return w > h
    }
}

/// 叠在推荐流上的完整播放器：观看全集交棒正在播的会话；换季 / 换剧才新建会话
private enum HGFeedFullPlayer: Identifiable {
    case handoff(HGPlaybackSession)
    case request(HGPlayerRequest)

    var id: String {
        switch self {
        case .handoff: "handoff"
        case .request(let r): "request-\(r.id.uuidString)"
        }
    }
}

struct HGFeedView: View {
    @State private var model = HGFeedModel.shared
    @State private var current: String?
    /// 当前一屏的播放会话（只有一个 AVPlayer 在跑）；下一部的第 1 集提前下好
    @State private var session: HGPlaybackSession?
    @State private var sessionID: String?
    /// 下一部的播放器：提前建好并开始加载、停在第一帧（只备 1 个，不抢解码）
    @State private var warm: HGPlaybackSession?
    @State private var warmID: String?
    /// 默认完整画面（不裁切）；用户可在「更多」里主动切铺满
    @AppStorage("hg.fillWidth") private var fillWidth = false
    /// 清晰度改了：预备好的下一部按旧档位开的，作废重备
    @AppStorage(HGQuality.key) private var qualityRaw = HGQuality.auto.rawValue
    @State private var full: HGFeedFullPlayer?
    /// 「全集」→ 推进这部剧的详情页（推荐页自己的导航栈里，返回就回推荐）
    @State private var detailSeries: HGSeries?
    /// 进详情前是否处于“用户没暂停”的播放状态：返回时按原状态恢复，不把用户主动暂停的视频重新播起来
    @State private var detailWasPlaying = false
    @State private var active = false
    @State private var showSearch = false
    @State private var showMine = false
    @Environment(\.hgFeedFront) private var front
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var prefetchPaused: Bool { full != nil || showSearch || showMine || detailSeries != nil }
    /// 观看全集：直接接过推荐页的播放会话
    private var handoffSession: HGPlaybackSession? {
        if case .handoff(let s) = full { return s }
        return nil
    }

    var body: some View {
      ZStack {
        GeometryReader { outer in
          let geo = CGSize(width: max(0, outer.size.width + outer.safeAreaInsets.leading + outer.safeAreaInsets.trailing),
                           height: outer.size.height + outer.safeAreaInsets.top + outer.safeAreaInsets.bottom)
          let posture = HGFeedPosture.wantsLandscape(outer)
          HStack(spacing: 0) {
            ZStack {
                Color.black
                if model.items.isEmpty {
                    VStack(spacing: HGSpace.md) {
                        if let s = model.placeholder {
                            HGCover(url: s.coverURL, maxPixel: 420).frame(width: 148)
                            Text(s.series_title).font(HGFont.sectionTitle).foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        if let e = model.error {
                            Text(e).foregroundStyle(.white.opacity(0.7)).font(HGFont.supporting)
                                .multilineTextAlignment(.center).padding(.horizontal, HGSpace.xxxl)
                            Button("重试") { model.retry() }.buttonStyle(.bordered).tint(HGColor.brand)
                        } else {
                            ProgressView().tint(.white)
                            Text(model.placeholder == nil ? "正在准备漫剧…" : "正在准备这一部…")
                                .font(HGFont.supporting).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) {
                            LazyVStack(spacing: 0) {
                                ForEach(model.items) { item in
                                    page(item, size: geo)
                                        .frame(width: geo.width, height: geo.height)
                                        .id(item.id)
                                }
                            }
                            .scrollTargetLayout()
                            .hgDisableScrollToTop()   // 点屏幕顶部不再跳回第一部
                        }
                        .scrollTargetBehavior(.paging)
                        .scrollPosition(id: $current)
                        .scrollIndicators(.hidden)
                        // 窗口裁掉前面的旧页后保持当前这一页不动，避免内容缩短导致跳页
                        .onChange(of: model.windowGeneration) { _, _ in
                            guard let current else { return }
                            DispatchQueue.main.async { proxy.scrollTo(current, anchor: .top) }
                        }
                        .refreshable {
                            session?.stop(); session = nil; sessionID = nil
                            warm?.stop(); warm = nil; warmID = nil
                            model.reshuffle(); current = model.items.first?.id
                        }
                        .accessibilityIdentifier("hg.feed")
                    }
                }
            }
            .frame(width: geo.width, height: geo.height)
            // 加载失败时给重试，不把旧内容清掉
            .overlay(alignment: .top) { feedStatusBar }
            // 当前视频的菜单栏：固定层，不在滚动内容里（滑视频时不跟着跑、不跳）
            .overlayPreferenceValue(HGFeedChromeKey.self, alignment: .topLeading) { c in
                if let c {
                    c.view
                        .frame(width: c.size.width, height: c.size.height, alignment: .bottom)
                        // 评论 / 详情面板打开时视频缩窄：按钮栏跟面板同一条动画左移，不先跳位
                        .animation(HGPlayerPaneMotion.open, value: c.size)
                        .id(c.id)
                }
            }
            .clipped()
          }
          .ignoresSafeArea()
          .onChange(of: posture, initial: true) { _, want in
              model.setWant(landscape: want, keep: current)
              if current == nil || !model.items.contains(where: { $0.id == current }) { current = model.items.first?.id }
          }
        }
        .ignoresSafeArea()
        // 完整播放器叠上来时，推荐页整体退出无障碍树 / 不再接收触摸
        .accessibilityHidden(full != nil)
        .allowsHitTesting(full == nil)

        // 观看全集：完整播放器直接叠在推荐流上，不用 modal 转场；观看全集还直接接手同一个播放器
        fullPlayerOverlay
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .zIndex(10)
            .transition(.identity)
      }
      .ignoresSafeArea()
        .toolbarVisibility(.hidden, for: .navigationBar)
        // 推荐页不显示系统主菜单
        .toolbarVisibility(.hidden, for: .tabBar)
        .onChange(of: current) { _, id in focus(id) }
        .onChange(of: qualityRaw) { _, _ in warm?.stop(); warm = nil; warmID = nil }
        // 播放时整集预下降到 2 路；打开完整播放器 / 详情 / 搜索 / 我的时完全暂停推荐预下
        .onChange(of: session?.isPlaying ?? false, initial: true) { _, playing in model.setPlaybackActive(playing) }
        .onChange(of: prefetchPaused, initial: true) { _, paused in model.setPrefetchPaused(paused) }
        // 列表从空到有 / 切频道换了整列：落到合法的第一部
        .onChange(of: model.items.first?.id) { _, first in
            if current == nil || !(current.map { id in model.items.contains { $0.id == id } } ?? false) {
                current = first
            }
        }
        // 开播 3 秒算看过：下次启动不再推荐同一集
        // （读进度放在小视图里：推荐页 body 不跟着每 0.25 秒重算）
        .background {
            if let session {
                HGWatchedProbe(session: session) {
                    if let id = sessionID, let it = model.items.first(where: { $0.id == id }) { model.markWatched(it) }
                }
            }
        }
        // 只有推荐真的在前台才放：切到别的 tab 暂停，切回来接着放
        .onChange(of: front, initial: true) { _, f in
            active = f
            model.setFront(f)
            if f { if session == nil { focus(current) } else { session?.resumeIfSuspended() } }
            else { session?.suspend() }
        }
        .onDisappear { if !front { active = false; session?.suspend() } }
        .onChange(of: scenePhase) { _, p in
            if p == .background, !HGBackgroundPlayback.enabled, let s = session, !s.pip.active, !s.pip.starting { s.pauseForBackground() }
        }
        .navigationDestination(item: $detailSeries) { HGDetailView(series: $0, fromFeed: true) }
        .onChange(of: detailSeries) { old, new in
            // openDetail() 会 suspend；从详情 pop 回来后要恢复。只恢复进详情前本来就在播的视频，
            // 用户主动暂停 / 加载失败的会话保持原状。
            guard old != nil, new == nil else { return }
            let shouldResume = detailWasPlaying
            detailWasPlaying = false
            guard shouldResume, active, full == nil, !showSearch, !showMine else { return }
            session?.resumeIfSuspended()
        }
        #if DEBUG
        .task {
            guard let n = Double(ProcessInfo.processInfo.environment["HG_DEMO_AUTOSWIPE"] ?? "") else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let s = session, s.position > n, let id = sessionID else { continue }
                step(+1, from: id)
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task {
            guard ProcessInfo.processInfo.environment["HG_DEMO_DETAIL"] == "1" else { return }
            for _ in 0..<40 {
                try? await Task.sleep(for: .seconds(1))
                if let s = session, s.isPlaying, s.position > 3 { openDetail(); return }
            }
        }
        #endif
        .fullScreenCover(isPresented: $showSearch, onDismiss: resumeAfterPanel) {
            HGPlayerHost { NavigationStack { HGSearchView(onClose: { showSearch = false }) } }
        }
        .fullScreenCover(isPresented: $showMine, onDismiss: resumeAfterPanel) {
            HGPlayerHost { HGMineView(onClose: { showMine = false }) }
        }
    }

    private func resumeAfterPanel() {
        if active { session?.resumeIfSuspended() }
    }

    /// 叠在推荐流上的完整播放器：观看全集交棒同一个会话，换季 / 换剧才新建
    @ViewBuilder private var fullPlayerOverlay: some View {
        if case .handoff(let s) = full {
            HGPlayerScreen(handoff: s, onClose: closeFull, wideOverlay: true,
                           onSwitchSeries: { series, episodes, index in
                               openFull(series: series, episodes: episodes, index: index)
                           })
        } else if case .request(let request) = full {
            HGPlayerScreen(request: request, onClose: closeFull, wideOverlay: true)
        }
    }

    @ViewBuilder private var feedStatusBar: some View {
        if let error = model.error, !model.items.isEmpty {
            Button { model.retry() } label: {
                Text(error)
                    .font(HGFont.mediaLabel)
                    .foregroundStyle(.white)
                    .padding(.horizontal, HGSpace.md).padding(.vertical, HGSpace.sm)
                    .background(.black.opacity(0.7), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, max(HGWindowMetrics.safeTop, 12) + 48)
            .accessibilityIdentifier("hg.feed.error")
        }
    }

    @ViewBuilder private func page(_ item: HGFeedModel.Item, size: CGSize) -> some View {
        if item.id == sessionID, let session {
            if handoffSession != nil {
                // 会话已交给上面的完整播放器：推荐页这一页先空着，等返回时再把画面挪回来
                Color.black
            } else {
                HGPlayerScreen(feedSession: session, hooks: HGFeedHooks(
                    openSeries: { _ in openDetail() },
                    openEpisode: { i, pos in openFull(item, episode: i, at: pos) },
                    back: {},
                    next: { step(+1, from: item.id) },
                    previous: { step(-1, from: item.id) },
                    search: { session.suspend(); showSearch = true },
                    mine: { session.suspend(); showMine = true },
                    openSeason: { series, detail, i in
                        openFull(series: series, episodes: detail.episodes, index: i)
                    },
                    showsBack: false))
                    .id(item.id)
            }
        } else if item.id == warmID, let warm {
            // 下一部：真画面停在第一帧，滑的过程中就能看到
            ZStack {
                Color.black
                HGVideoLayer(player: warm.player, fillWidth: fillWidth, pip: warm.pip)
            }
            .clipped()
            .allowsHitTesting(false)
        } else {
            // 相邻页：封面占位（已下完的本地播，没下完的滑过去边下边播）。
            // 只给当前前后各 2 页加载封面：远页只留标题，避免 LazyVStack 长时间保留几十张全屏封面位图。
            let currentIndex = model.items.firstIndex { $0.id == current } ?? model.consumed
            let itemIndex = model.items.firstIndex { $0.id == item.id } ?? currentIndex
            let near = abs(itemIndex - currentIndex) <= 2
            ZStack {
                if near {
                    HGCover(url: item.series.coverURL, maxPixel: 360).blur(radius: 18).opacity(0.4)
                } else {
                    Color.black
                }
                Text(item.series.series_title).font(.headline).foregroundStyle(.white.opacity(0.85))
            }
            .clipped()
            .allowsHitTesting(false)
        }
    }

    /// 滑到某一部：停掉上一部、给这部建会话。整集已下完就本地播，没下完就 stream 边下边播
    private func focus(_ id: String?) {
        guard let id, let idx = model.items.firstIndex(where: { $0.id == id }) else { return }
        model.advanced(to: idx)
        guard sessionID != id, active else { return }
        session?.stop()
        if warmID == id, let w = warm {
            // 预热好的那部直接转正：已经打开、首帧已解，接着放
            warm = nil; warmID = nil
            session = w; sessionID = id
            if active && full == nil { w.resumeIfSuspended() }
        } else {
            warm?.stop(); warm = nil; warmID = nil
            let new = makeSession(model.items[idx])
            if !active || full != nil { new.suspend() }
            session = new; sessionID = id
            new.start()
        }
        // 当前这部开播后再备下一部（不跟它抢解码）
        let next = model.items[safe: idx + 1]
        // 先记下 next，再裁旧窗口；next 是值类型，裁掉前面的条目不影响它。
        model.trimWindow()
        Task { @MainActor in
            // 当前这部稳定播过 2 秒再备下一部（真机：一开播就预热下一部，两个播放器抢解码，当前这部会跳回开头）
            for _ in 0..<100 where sessionID == id && (session?.position ?? 0) < 2 { try? await Task.sleep(for: .milliseconds(100)) }
            guard sessionID == id, warmID == nil, let next, next.id != id else { return }
            let w = makeSession(next, suspended: true)
            w.suspend()
            warm = w; warmID = next.id
            w.start()
        }
    }

    private func makeSession(_ it: HGFeedModel.Item, suspended: Bool = false) -> HGPlaybackSession {
        let s = HGPlaybackSession(HGPlayerRequest(series: it.series, episodes: it.detail.episodes, index: it.index, startAt: 0),
                                  feedMode: true, suspended: suspended)
        s.onFeedEnd = { [id = it.id] in advance(from: id) }
        return s
    }

    private func advance(from id: String) {
        guard active, full == nil, detailSeries == nil, current == id, let idx = model.items.firstIndex(where: { $0.id == id }),
              let next = model.items[safe: idx + 1] else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { current = next.id }
    }

    private func step(_ d: Int, from id: String) {
        guard let idx = model.items.firstIndex(where: { $0.id == id }), let t = model.items[safe: idx + d] else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { current = t.id }
    }

    private func openDetail() {
        guard let s = session else { return }
        detailWasPlaying = !s.userPaused && s.failed == nil
        s.suspend()
        detailSeries = s.series
    }

    private func openFull(_ item: HGFeedModel.Item, episode: Int, at pos: Double) {
        guard let s = session else { return }
        if episode != s.index { s.go(to: episode) }
        // 观看全集：不暂停、不新建会话，同一个播放器直接交给完整播放器
        // 切到完整模式：自动连播下一集、预载后续集（返回推荐页时再切回 feed 模式）
        s.enterFullMode()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { full = .handoff(s) }
    }

    /// 关闭叠在推荐流上的完整播放器
    private func closeFull() {
        HGTrace.log("观看全集叠层关闭，回到推荐流")
        var transaction = Transaction()
        transaction.disablesAnimations = true
        let handoff = handoffSession
        // 交还推荐页：恢复推荐流的一次只放一集
        handoff?.leaveFullMode()
        withTransaction(transaction) { full = nil }
        // 新建会话的完整播放器：等叠层消失后再恢复推荐页声音，避免两个会话重叠出声
        if handoff == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if active, full == nil { session?.resumeIfSuspended() }
            }
        }
    }

    /// 从选集面板切到别的季 / 别的剧：打开完整播放页，推荐流暂停
    private func openFull(series: HGSeries, episodes: [HGEpisode], index: Int) {
        if let s = handoffSession {
            s.leaveFullMode()
            s.suspend()
        } else {
            session?.suspend()
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            full = .request(HGPlayerRequest(series: series, episodes: episodes, index: index, startAt: 0))
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// 开播满 3 秒回调一次；只有它读播放进度
struct HGWatchedProbe: View {
    let session: HGPlaybackSession
    let onWatched: () -> Void
    var body: some View {
        Color.clear
            .onChange(of: session.position >= 3) { _, w in if w { onWatched() } }
            .allowsHitTesting(false)
    }
}
