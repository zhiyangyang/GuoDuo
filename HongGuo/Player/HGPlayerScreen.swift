import SwiftUI
import AVKit

/// 只放行第一次（监听状态回调可能多次进来，continuation 只能 resume 一次）
private final class HGOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func take() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
}

/// DouDuo 式竖滑短剧播放页：一集一页，上下滑切集；手势层原样用 DouDuo 的 PlayerGestureView。
/// 推荐流把一屏播放页嵌进来时提供的回调
struct HGFeedHooks {
    /// 进整部剧（带上当前进度，第 1 集接着放）
    var openSeries: (Double) -> Void
    /// 推荐流：点击“观看全集”，从当前集和当前进度打开完整播放器
    var openEpisode: (Int, Double) -> Void
    /// 横屏返回键：推荐页回到发现
    var back: () -> Void = {}
    /// 桌面姿态触控板上下滑：下一部 / 上一部
    var next: () -> Void = {}
    var previous: () -> Void = {}
    /// 漫剧右侧栏上方的搜索 / 我的
    var search: () -> Void = {}
    var mine: () -> Void = {}
    /// 快速选集里切到别的季 / 别的集：交给推荐页打开完整播放页
    var openSeason: (HGSeries, HGDetail, Int) -> Void = { _, _, _ in }
    /// 漫剧流作为 App 根页面时没有上一层，隐藏返回键
    var showsBack = true
}

/// 右侧栏数字的上一次值：划到下一部、新数字还没读到时先显示上一部的，读到了再换
enum HGRailMemo {
    nonisolated(unsafe) private static var last: [String: String] = [:]
    static func text(_ key: String, _ value: String?) -> String {
        if let value, !value.isEmpty {
            last[key] = value
            if last.count > 300 {
                last = Dictionary(uniqueKeysWithValues: Array(last).suffix(200))
            }
            return value
        }
        return last[key] ?? ""
    }
}

/// 推荐页当前视频的菜单栏（右侧按钮栏 / 标题 / 返回键）：由当前这部交出来，推荐页画在滚动视图上面，滑动时不动
struct HGFeedChrome { let id: String; let size: CGSize; let paneProgress: CGFloat; let view: AnyView }
/// 沉浸式开关：右侧栏「沉浸式」按钮（本次打开 App 有效）+ 设置里的「自动沉浸式」。
/// 开着时：播放满 5 秒自动藏菜单；暂停立刻出菜单；继续播放再过 5 秒又藏起来。
@MainActor @Observable final class HGImmersive {
    static let shared = HGImmersive()
    /// v2：默认关。只有用户主动点右侧栏「沉浸式」或在设置里打开「自动沉浸式」才进入，不再自动隐藏菜单。
    static let autoKey = "hg.immersive.auto.v2"
    static let delay: Double = 5
    /// 手动点过按钮就以它为准；设置里改了自动开关时清掉
    var override: Bool?
    /// 推荐页上一部是不是正处在沉浸式：滑到下一部接着沉浸，不先闪 5 秒菜单
    var lastClean = false
    func isOn(auto: Bool) -> Bool { override ?? auto }
}

/// 可动画的 frame：让 UIViewRepresentable / AVPlayerLayer 的容器在侧栏动画中逐帧改变宽度。
private struct HGAnimatableFrame: ViewModifier, Animatable {
    var width: CGFloat
    var height: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(width, height) }
        set { width = newValue.first; height = newValue.second }
    }
    func body(content: Content) -> some View {
        content.frame(width: width, height: height).clipped()
    }
}

struct HGFeedChromeKey: PreferenceKey {
    static var defaultValue: HGFeedChrome? { nil }
    static func reduce(value: inout HGFeedChrome?, nextValue: () -> HGFeedChrome?) { if let n = nextValue() { value = n } }
}

struct HGPlayerScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var session: HGPlaybackSession
    @State private var page: Int?
    @State private var library = HGLibrary.shared

    @AppStorage("hg.danmaku.on") private var danmakuOn = true
    @AppStorage(HGAppearance.key) private var appearance = HGAppearance.system.rawValue
    @AppStorage(DYDanmakuPolicy.densityKey) private var danmakuDensity = DYDanmakuPolicy.Density.standard.rawValue
    @AppStorage(DYDanmakuStyle.opacityKey) private var danmakuOpacity = 1.0
    @AppStorage(DYDanmakuStyle.fontKey) private var danmakuFont = 17.0
    /// 默认完整画面（不裁切）；用户可在「更多」里主动切铺满
    @AppStorage("hg.fillWidth") private var fillWidth = false
    @AppStorage(DYVideoAmbient.key) private var ambientLevel = DYVideoAmbient.defaultLevel
    /// 极简模式（DouDuo 同款）：不显示菜单栏和标题，只留右下一颗带进度外圈的返回圆键；
    /// 单击圆键弹菜单、按住看标题，点屏幕暂停时显示详情
    @AppStorage("hg.minimal") private var minimal = false
    /// 菜单栏顶边（屏幕坐标，未下推前）；外屏竖屏信号圈比安全区伸得更下，栏顶要躲开它
    @State private var railTopY: CGFloat = 999
    /// 播放层自己的安全区（量出来的，不读窗口）
    @State private var layerInsets = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0)
    @State private var railPush: CGFloat = 0
    @State private var peek = false

    @State private var clean = false               // 沉浸式（原「全屏」）：只留画面
    @AppStorage(HGImmersive.autoKey) private var autoImmersive = false
    @State private var immersive = HGImmersive.shared
    @State private var cleanTask: Task<Void, Never>?
    /// 首次进视频：双指左滑进全集的动画提示（只出一次，几秒后自动消失）
    @State private var twoFingerHint = false
    /// 播放页右侧剧详情面板：和评论一样把画面缩到左边，视频继续播
    @State private var detailShown = false
    /// 沉浸式下 2× 锁定提示只显示 5 秒
    @State private var lockBadgeExpired = false
    @State private var lockBadgeTask: Task<Void, Never>?
    @State private var showComments = false
    /// 右侧面板动画进度：0 = 收起，1 = 展开；和视频宽度、按钮栏共用同一条动画。
    @State private var paneProgress: CGFloat = 0
    /// 关闭侧栏时等动画走完再移除内容，避免面板先消失、视频/按钮栏后归位。
    @State private var paneCloseTask: Task<Void, Never>?
    /// 打开侧栏时先让“收起态”渲染一帧，再动画到展开态；否则 SwiftUI 会把两次状态合并成一次。
    @State private var paneAnimationGeneration = 0
    @State private var showEpisodes = false
    /// 选集面板关闭后再切集 / 换季，避免 sheet 还没收完就换会话
    private struct SeasonPick { let series: HGSeries; let detail: HGDetail; let index: Int }
    @State private var pendingEpisode: Int?
    @State private var pendingSeason: SeasonPick?
    @State private var showMore = false
    @State private var moreSub: MoreSub?
    @State private var moreDetent: PresentationDetent = .height(360)
    /// 清晰度设置（全局记住，HGQuality.current 同一个键）
    @AppStorage(HGQuality.key) private var qualityRaw = HGQuality.auto.rawValue
    private var quality: HGQuality {
        get { HGQuality(rawValue: qualityRaw) ?? .auto }
        nonmutating set { qualityRaw = newValue.rawValue }
    }
    /// 「更多」里清晰度那行右边：这集实际在放的档位
    private var qualityNote: String {
        let t = session.playingTier
        guard t > 0 else { return "" }
        let now = t >= 1000 ? "1080P" : "\(t)P"
        if quality == .auto { return "自动 · 当前 \(now)" }
        return t == quality.rawValue ? "当前 \(now)" : "当前 \(now)（本集无 \(quality.title)）"
    }
    /// 转屏后一小段时间内，滚动位置变化不当成翻页
    @State private var resizeGuard = Date.distantPast
    /// 选集分页正在滑 / 刚停 0.3 秒内：相邻集可见；停稳后只显示当前集（DouDuo DYFeedPager 同款，防页高和视口差几点时漏出下一集）
    @State private var pagerMoving = false
    @State private var pagerIdleTask: Task<Void, Never>?
    /// 完整播放器首帧先把分页滚到当前集再显示，避免从第 1 集滚到当前集时闪一下
    @State private var pagerPositioned = false
    @State private var seeking = false
    @State private var seekPreview: Double = 0
    @State private var seekAnchor: Double = 0
    @State private var pinchScale: CGFloat = 1
    @State private var userScale: CGFloat = 1
    @State private var edgeOffset: CGFloat = 0
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var heartBurst = false
    @State private var heartTask: Task<Void, Never>?

    private static let rates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    /// 推荐流：外面传进来的会话（一部剧一个），竖滑由外层推荐页接管，本页只画一屏
    private let feed: HGFeedHooks?
    /// 推荐页把完整播放器直接叠在推荐流上时用：关闭回调（不走 modal dismiss）
    private let onClose: (() -> Void)?
    /// 从推荐流无动画叠上来的完整播放器：iPad 沿用推荐页的大屏菜单位置，切换时不跳
    private let wideOverlay: Bool
    /// 直接接过推荐流的播放会话（同一个 AVPlayer）：不新建会话、不断音、不黑屏
    private let handoffMode: Bool
    /// 完整播放器里切到别的季 / 别的剧：推荐页用它开新的完整播放器
    private let onSwitchSeries: ((HGSeries, [HGEpisode], Int) -> Void)?

    init(request: HGPlayerRequest, onClose: (() -> Void)? = nil, wideOverlay: Bool = false) {
        _session = State(initialValue: HGPlaybackSession.session(for: request))
        _page = State(initialValue: request.index)
        feed = nil
        self.onClose = onClose
        self.wideOverlay = wideOverlay
        handoffMode = false
        onSwitchSeries = nil
    }

    /// 观看全集：沿用推荐页正在放的会话，画面层直接挪过来，播放不中断
    init(handoff session: HGPlaybackSession, onClose: (() -> Void)? = nil, wideOverlay: Bool = false,
         onSwitchSeries: ((HGSeries, [HGEpisode], Int) -> Void)? = nil) {
        _session = State(initialValue: session)
        _page = State(initialValue: session.index)
        feed = nil
        self.onClose = onClose
        self.wideOverlay = wideOverlay
        handoffMode = true
        self.onSwitchSeries = onSwitchSeries
    }

    init(feedSession: HGPlaybackSession, hooks: HGFeedHooks) {
        _session = State(initialValue: feedSession)
        _page = State(initialValue: feedSession.index)
        feed = hooks
        onClose = nil
        wideOverlay = false
        handoffMode = false
        onSwitchSeries = nil
    }

    /// iPad 宽屏：点评论或剧名 → 视频缩窄，右侧滑出评论 / 详情面板。
    /// iPhone / 窄屏：评论和详情都走底部面板，视频不缩；底部面板支持左滑或顶部叉号退出。
    var body: some View {
        playerBody
    }

    private var playerBody: some View {
        GeometryReader { outer in
            let showsComments = showComments
            let showsDetail = detailShown
            let layout = HGPlayerPaneMetrics(outer, isPresented: showsComments || showsDetail, paneProgress: paneProgress)
            let commentsSheet = Binding<Bool>(
                get: { showsComments && !layout.showsPane },
                set: { value in
                    guard !layout.showsPane else { return }
                    if value { openComments() } else { closeComments() }
                }
            )
            let detailSheet = Binding<Bool>(
                get: { showsDetail && !layout.showsPane },
                set: { value in
                    guard !layout.showsPane else { return }
                    if value { openAllEpisodes() } else { closeDetail() }
                }
            )
            ZStack(alignment: .topLeading) {
                pager
                    // 用 Animatable frame 驱动视频宽度：部分 iPad 上 AVPlayerLayer 直接改 frame 会跳到最终宽度。
                    .modifier(HGAnimatableFrame(width: layout.videoSize.width, height: layout.videoSize.height))
                if feed == nil {
                    // 完整播放器：页面信息/按钮栏固定在视频上方，不随选集分页滚动。
                    chromeLayer(session.episode)
                        .frame(width: layout.videoSize.width, height: layout.videoSize.height)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .animation(reduceMotion ? nil : HGPlayerPaneMotion.open, value: layout.videoSize.width)
                        .zIndex(1)
                }
                if showsDetail && layout.showsPane {
                    // 剧详情：右侧面板，视频缩到左边继续播
                    detailPane(layout)
                        .frame(width: layout.paneSize.width, height: layout.paneSize.height)
                        .clipped()
                        .overlay(alignment: .leading) {
                            Color(uiColor: .separator).frame(width: 0.5)
                        }
                        .offset(x: layout.paneOrigin.x + (1 - paneProgress) * layout.paneSize.width,
                                y: layout.paneOrigin.y)
                        .animation(reduceMotion ? nil : HGPlayerPaneMotion.open, value: paneProgress)
                        .transition(.identity)
                        .accessibilityIdentifier("hg.detail.pane")
                } else if layout.showsPane {
                    HGCommentPanel(series: session.series, episode: session.episode, total: commentTotal,
                                   session: session,
                                   onClose: closeComments,
                                   fillsPane: true, trailingInset: layout.trailingInset,
                                   horizontalStatus: true)
                        .id(session.episode.vid)
                        .frame(width: layout.paneSize.width, height: layout.paneSize.height)
                        .clipped()
                        .overlay(alignment: .leading) {
                            Color(uiColor: .separator).frame(width: 0.5)
                        }
                        .offset(x: layout.paneOrigin.x + (1 - paneProgress) * layout.paneSize.width,
                                y: layout.paneOrigin.y)
                        .animation(reduceMotion ? nil : HGPlayerPaneMotion.open, value: paneProgress)
                        .transition(.identity)
                        .accessibilityIdentifier("hg.comments.side")
                }
            }
            .frame(width: outer.size.width, height: outer.size.height, alignment: .topLeading)
            .background(Color.black.ignoresSafeArea())
            .hgBottomSheet(isPresented: commentsSheet, kind: .comments) {
                commentsBottomPanel
            }
            .hgBottomSheet(isPresented: detailSheet, kind: .detail) {
                detailBottomPanel
            }
        }
        .background {
            GeometryReader { g in Color.clear.onChange(of: g.safeAreaInsets, initial: true) { _, v in layerInsets = v } }
        }
        .ignoresSafeArea()
        .statusBarHidden(clean)
        .persistentSystemOverlays(clean ? .hidden : .automatic)
        .overlay(alignment: .top) { toastView }
        .sheet(isPresented: $showMore) {
            // 更多面板做液态玻璃——底透出视频，按钮 / 选项是玻璃小块
            moreSheet
                // 展开清晰度 / 倍速 / 弹幕选项时面板自动长高，收起回到两行按钮的高度
                .presentationDetents([.height(moreSheetHeight), .height(moreSheetHeight + 220), .large], selection: $moreDetent)
                .onChange(of: moreSub) { _, sub in
                    let want: PresentationDetent = sub == nil ? .height(moreSheetHeight) : .height(moreSheetHeight + 220)
                    if moreDetent != .large { withAnimation(reduceMotion ? nil : .snappy) { moreDetent = want } }
                }
                .onDisappear { moreSub = nil; moreDetent = .height(moreSheetHeight) }
                .presentationDragIndicator(.visible)
                .hgGlassPanelBackground()
        }
        .sheet(isPresented: $showEpisodes, onDismiss: playPendingSelection) {
            episodePicker
        }
        .onAppear {
            if feed == nil {
                session.onSeriesEnd = { continueNextSeason() }
                if !handoffMode { session.start() }
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["HG_DEMO_PAUSE"] == "1" {
                Task {
                    for _ in 0..<40 {   // 等真正开播（取源 + 下载要几秒），再播 3 秒后暂停
                        try? await Task.sleep(for: .seconds(1))
                        if session.isPlaying && session.position > 3 { session.togglePlay(); return }
                    }
                }
            }
            if ProcessInfo.processInfo.environment["HG_DEMO_MORE"] == "1" {
                Task { try? await Task.sleep(for: .seconds(6)); showMore = true }
            }
            if ProcessInfo.processInfo.environment["HG_DEMO_COMMENTS"] == "1" {
                Task { try? await Task.sleep(for: .seconds(6)); openComments() }
            }
            #endif
        }
        .onAppear {
            HGOrientation.playerAppeared()
        }
        .onDisappear {
            cleanTask?.cancel(); cleanTask = nil
            lockBadgeTask?.cancel(); lockBadgeTask = nil
            toastTask?.cancel(); toastTask = nil
            heartTask?.cancel(); heartTask = nil
            // 交还推荐页的会话不能收：画面层直接挪回去继续播
            if feed == nil && !handoffMode { session.hide() }
            HGOrientation.playerDisappeared()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background, !HGBackgroundPlayback.enabled, !session.pip.active, !session.pip.starting { session.pauseForBackground() }
        }
        .onChange(of: session.lockedBoost) { _, _ in restartLockBadgeTimer() }
        .onChange(of: session.index, initial: true) { _, _ in prefetchLaterSeasons() }
        .onChange(of: clean) { _, v in restartLockBadgeTimer(); immersive.lastClean = v }
        // 沉浸式：播放满 5 秒藏菜单；暂停立刻出菜单
        .onChange(of: wantsAutoClean, initial: true) { _, want in scheduleClean(want) }
        .onChange(of: pausedByUser) { _, paused in
            // 桌面触控板：单击就是暂停 / 继续，沉浸式只由双指右滑开关，暂停不退出
            if paused && clean { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { clean = false } }
        }
        .onAppear {
            // 推荐页滑到下一部：上一部在沉浸式就直接接着沉浸
            if feed != nil, immersiveOn, immersive.lastClean { clean = true }
        }
        .overlay {
            if twoFingerHint {
                HGTwoFingerHint(text: "双指左滑：剧集详情", lines: ["双指右滑：返回", "双击点赞　长按 2 倍速", "左右滑快进快退"])
                    .transition(.opacity)
            }
        }
        .task { await showTwoFingerHintOnce() }
        // 开播后预热当前剧的剧信息和季列表：第一次点剧名不用等网络
        .task(id: session.series.series_id) {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await HGSeriesCache.shared.prefetch(session.series.series_id)
        }
    }

    private var immersiveOn: Bool { immersive.isOn(auto: autoImmersive) }

    /// 该开始数 5 秒了：沉浸式开着、菜单还在、正在播、没开着面板 / 没在拖进度
    private var wantsAutoClean: Bool {
        immersiveOn && !clean && session.isPlaying && !pausedByUser && !seeking
            && !showMore && !showComments && !showEpisodes && !detailShown
    }

    private func scheduleClean(_ want: Bool) {
        cleanTask?.cancel(); cleanTask = nil
        guard want else { return }
        cleanTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(HGImmersive.delay))
            guard !Task.isCancelled, wantsAutoClean else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { clean = true }
        }
    }

    /// 右侧栏 / 更多里的「沉浸式」：没开 → 开并立刻藏菜单；开着（菜单露着）→ 关掉
    private func toggleImmersive() {
        showMore = false
        if immersiveOn && !clean {
            immersive.override = false
            cleanTask?.cancel(); cleanTask = nil
            flash(autoImmersive ? "已关闭沉浸式（自动沉浸式可在设置里关）" : "已退出沉浸式")
        } else {
            immersive.override = true
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { clean = true }
            flash("沉浸式：暂停时显示菜单，播放 5 秒后自动隐藏")
        }
    }

    /// 当前设备/宽度是否使用右侧并排面板；其他情况走底部 Sheet。
    private var usesSidePane: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && hSize == .regular
    }

    /// 统一打开侧栏：先插入到收起位置，再用同一条动画推到展开位置。
    private func presentPane(showDetail: Bool) {
        paneCloseTask?.cancel(); paneCloseTask = nil
        let wasOpen = showComments || detailShown
        if showDetail {
            detailShown = true
            showComments = false
        } else {
            detailShown = false
            showComments = true
        }
        guard usesSidePane else {
            paneProgress = 1
            return
        }
        if wasOpen {
            withAnimation(reduceMotion ? nil : HGPlayerPaneMotion.open) { paneProgress = 1 }
            return
        }
        paneProgress = 0
        paneAnimationGeneration &+= 1
        let generation = paneAnimationGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            guard self.paneAnimationGeneration == generation,
                  self.showComments || self.detailShown else { return }
            withAnimation(reduceMotion ? nil : HGPlayerPaneMotion.open) { self.paneProgress = 1 }
        }
    }

    /// 点剧名 / 双指左滑：右侧滑出详情，画面缩到左边继续播，不打断播放
    private func openAllEpisodes() {
        HGGestureHint.markUsed()
        twoFingerHint = false
        presentPane(showDetail: true)
    }

    /// 评论面板：打开时和视频缩窄、按钮栏左移共用同一条动画。
    private func openComments() {
        presentPane(showDetail: false)
    }

    /// 再次点击评论按钮 = 关掉评论；宽屏侧栏时按钮仍在视频右侧。
    private func toggleComments() {
        if showComments { closeComments() } else { openComments() }
    }

    /// 关闭侧栏：先让进度归零，动画结束后再移除内容。
    private func dismissPane() {
        paneCloseTask?.cancel()
        paneAnimationGeneration &+= 1
        guard usesSidePane else {
            showComments = false
            detailShown = false
            paneProgress = 0
            return
        }
        withAnimation(reduceMotion ? nil : HGPlayerPaneMotion.open) { paneProgress = 0 }
        let delay = reduceMotion ? 0.05 : 0.30
        paneCloseTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            showComments = false
            detailShown = false
            paneCloseTask = nil
        }
    }

    private func closeComments() { dismissPane() }

    /// 关闭右侧详情：播放不暂停，直接露出缩在左边的画面
    private func closeDetail() { dismissPane() }

    /// 详情里点了某一集：同一季直接切集，别的季换会话 / 推荐流打开完整播放页
    private func playFromDetail(_ r: HGPlayerRequest) {
        closeDetail()
        if r.series.series_id != session.series.series_id {
            let d = HGDetail(series_id: r.series.series_id, series_title: r.series.series_title,
                             cover: r.series.cover, description: r.series.description, episodes: r.episodes)
            if let feed { feed.openSeason(r.series, d, r.index) }
            else { playSeason(SeasonPick(series: r.series, detail: d, index: r.index)) }
        } else if r.index != session.index {
            session.go(to: r.index)
        } else if !session.isPlaying {
            session.togglePlay()
        }
    }

    /// 选集面板收完后再执行，避免 sheet 还没消失就换播放器
    private func playPendingSelection() {
        if let p = pendingSeason {
            pendingSeason = nil
            if let feed { feed.openSeason(p.series, p.detail, p.index) } else { playSeason(p) }
            return
        }
        if let i = pendingEpisode {
            pendingEpisode = nil
            if let feed { feed.openEpisode(i, session.position) } else { session.go(to: i) }
        }
    }

    /// 完整播放页里从选集面板切到另一季 / 另一集：换一个新会话，不经过推荐流
    private func playSeason(_ p: SeasonPick) {
        guard !p.detail.episodes.isEmpty else { return }
        // 推荐页交过来的会话：换季 / 换剧得换成独立完整播放器，交给推荐页开新会话
        if handoffMode, let onSwitchSeries {
            onSwitchSeries(p.series, p.detail.episodes, p.index)
            return
        }
        if p.series.series_id == session.series.series_id {
            session.go(to: p.index)
            return
        }
        let old = session
        old.stop()
        let fresh = HGPlaybackSession.session(for: HGPlayerRequest(series: p.series, episodes: p.detail.episodes,
                                                                  index: p.index, startAt: 0))
        fresh.onSeriesEnd = { continueNextSeason() }
        pagerPositioned = false
        session = fresh
        page = p.index
        fresh.start()
    }

    /// 第一次进视频：开播后弹一次双指左滑提示，4 秒后自动收
    /// 没用过双指手势时，每次启动 App 后第一次看视频提示一次
    private func showTwoFingerHintOnce() async {
        guard !HGGestureHint.used, !HGGestureHint.playerShown else { return }
        for _ in 0..<30 {
            if session.isPlaying && session.position > 0.5 { break }
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return }
        }
        guard !HGGestureHint.used, !HGGestureHint.playerShown, !Task.isCancelled else { return }
        HGGestureHint.playerShown = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { twoFingerHint = true }
        try? await Task.sleep(for: .seconds(4))
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { twoFingerHint = false }
    }

    /// 沉浸式下锁定 2× 后，提示只留 5 秒；退出沉浸式或重新锁定会重新显示
    private func restartLockBadgeTimer() {
        lockBadgeTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { lockBadgeExpired = false }
        guard clean, session.lockedBoost else { return }
        lockBadgeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { lockBadgeExpired = true }
        }
    }

    @ViewBuilder private var pager: some View {
        if feed != nil {
            GeometryReader { geo in
                pageView(session.index, session.episode, size: geo.size)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .ignoresSafeArea()
            .background(Color.black)
        } else {
            // 换季后换了一部剧：分页整个重建，从新一季第 1 集开始
            episodePager.id(session.series.series_id)
        }
    }

    private var episodePager: some View {
        GeometryReader { geo in
          ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(session.episodes.enumerated()), id: \.element.id) { i, ep in
                        pageView(i, ep, size: geo.size)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .opacity(i == session.index || pagerMoving ? 1 : 0)
                            .id(i)
                    }
                }
                .scrollTargetLayout()
                .hgDisableScrollToTop()   // 点屏幕顶部不再跳回第 1 集
            }
            // 按页对齐（不是按视口高度整倍数翻）：页高和视口差零点几点时，翻多集也不会越积越偏
            .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            .scrollPosition(id: $page)
            .scrollIndicators(.hidden)
            .scrollDisabled(seeking)
            .opacity(pagerPositioned ? 1 : 0)
            .onScrollPhaseChange { _, phase in
                pagerIdleTask?.cancel()
                if phase != .idle {
                    if !pagerMoving { pagerMoving = true }
                } else {
                    pagerIdleTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(300))
                        guard !Task.isCancelled else { return }
                        pagerMoving = false
                    }
                }
            }
            .ignoresSafeArea()
            .background(Color.black)
            .offset(x: edgeOffset)
            // 翻页即切集：下一集的播放器早已挂在它那一页上，切集只是转正，不拆不装
            .onChange(of: page) { _, p in
                guard let p, p != session.index else { return }
                // 刚转屏：页高变了，滚动位置会落到别的页上，不是用户翻页——滚回当前集，不切
                if Date() < resizeGuard {
                    HGTrace.log("转屏中 page \(p) ≠ ep\(session.index + 1)，滚回去不切集")
                    proxy.scrollTo(session.index, anchor: .top); page = session.index; return
                }
                session.go(to: p)
            }
            .onChange(of: geo.size.height) { _, h in
                // 侧栏打开只改变宽度，不能当成转屏翻页；否则评论/详情缩放动画会被 scrollTo 打断。
                resizeGuard = Date().addingTimeInterval(0.8)
                HGTrace.log("pager 高度变了 \(Int(h))，停在 ep\(session.index + 1)")
                proxy.scrollTo(session.index, anchor: .top); page = session.index
            }
            .onChange(of: session.index) { _, i in if page != i { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { page = i } } }
            // scrollPosition 的初值对 LazyVStack 不生效：先滚到起始集，再显示分页
            .onAppear {
                proxy.scrollTo(session.index, anchor: .top)
                page = session.index
                DispatchQueue.main.async { pagerPositioned = true }
            }
            #if DEBUG
            // 真机自动化：每集播到 N 秒就上滑（走和手滑一样的 page 路径）
            .task {
                guard let n = Double(ProcessInfo.processInfo.environment["HG_DEMO_EPSWIPE"] ?? "") else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard session.position > n, session.hasNext else { continue }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { page = session.index + 1 }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            #endif
          }
        }
    }

    // MARK: 一页

    @ViewBuilder
    private func pageView(_ i: Int, _ ep: HGEpisode, size: CGSize) -> some View {
        ZStack {
            Color.black
            // DouDuo 同款：有播放器的页（当前集 / 预备好的下一集 / 刚滑走的上一集）各自挂着自己的环境光和画面层，
            // 这一块不放在「是不是当前集」的分支里——切集时视图身份不变，滑动途中不拆不装、不重新淡入
            if let s = session.slot(for: i) {
                if ambientLevel > 0 {
                    DYAmbientBackdrop(player: s.player, output: s.output, active: i == session.index,
                                      dim: Double(ambientLevel) / 100, fillWidth: fillWidth,
                                      seed: session.ambientSeeds[ep.vid])
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityIdentifier(i == session.index ? "hg.player.ambient" : "hg.player.ambient.side")
                }
                HGVideoLayer(player: s.player, fillWidth: fillWidth, pip: session.pip, container: size,
                             isCurrent: i == session.index,
                             onReadyForDisplay: { [session, p = s.player] in session.setDisplayReady($0, for: p) })
                    .scaleEffect(i == session.index ? userScale * pinchScale : 1)
                    .clipped()
            } else if let poster = session.posters[ep.vid], ambientLevel > 0, let seed = session.ambientSeeds[ep.vid] {
                Image(uiImage: seed).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height).clipped()
                    .overlay(Color.black.opacity(Double(ambientLevel) / 100))
                    .ignoresSafeArea().allowsHitTesting(false)
                    .overlay { posterView(poster, size: size).allowsHitTesting(false) }
            }
            // 画面层还没出第一帧：盖首帧海报（有的话），没有就模糊封面
            if !session.isDisplayReady(i), session.slot(for: i) != nil || session.posters[ep.vid] == nil {
                if let poster = session.posters[ep.vid] {
                    posterView(poster, size: size).allowsHitTesting(false)
                } else {
                    // 首帧没出来时只留黑底，不再用模糊封面占位；封面在推荐页/海报位展示，不糊在播放画面中间。
                    Color.black
                    if i != session.index {
                        Text("第 \(ep.number) 集").font(.headline).foregroundStyle(HGMediaPalette.video.onVideoSecondary)
                    }
                }
            }
            if i == session.index {
                // 沉浸式只藏菜单，弹幕照常
                if danmakuOn && !detailShown {
                    HGDanmakuHost(session: session, topInset: safeTop, fullPane: false)
                }
                PlayerGestureView(
                    onSingleTap: { session.togglePlay() },
                    onDoubleTap: { _, _ in doubleTapLike() },
                    onLongPress: { pressing in session.setBoost(pressing) },
                    onLongPressLock: { session.lockBoost(); flash("已锁定 2× 倍速") },
                    onLongPressUnlock: { session.unlockBoost(); flash("已解锁") },
                    onSeekBegan: { seekAnchor = session.position; seekPreview = session.position; seeking = true },
                    onSeekChanged: { dx, w in
                        seekPreview = max(0, min(session.duration, seekAnchor + dx / max(w, 1) * session.duration * 0.9))
                    },
                    onSeekEnded: { if seeking { session.seek(to: seekPreview); seeking = false } },
                    onEdgeChanged: { if feed == nil { edgeOffset = $0 } },
                    onEdgeEnded: { dx, v, w in
                        if feed == nil, dx > w * 0.3 || v > 800 { goBack() } else { withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) { edgeOffset = 0 } }
                    },
                    verticalFirst: true,
                    onPinchBegan: {},
                    onPinchChanged: { pinchScale = $0 },
                    onPinchEnded: { s in
                        pinchScale = 1
                        if let fill = DYVideoFit.pinchCommit(magnitude: s) {
                            fillWidth = fill
                            userScale = 1
                            flash(fill ? "铺满" : "完整画面")
                        } else {
                            withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) { userScale = 1 }
                        }
                    },
                    onPinchCancelled: { pinchScale = 1; withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) { userScale = 1 } },
                    onTwoFingerSwipeLeft: { openAllEpisodes() },
                    onTwoFingerSwipeRight: { HGGestureHint.markUsed(); goBack() })
                    .modifier(HGSurfaceA11y(session: session, current: page == i, number: ep.number))
                if heartBurst { Image(systemName: "heart.fill").font(.system(size: 96)).foregroundStyle(HGTheme.accent).transition(.scale.combined(with: .opacity)).allowsHitTesting(false) }
                if pausedByUser {
                    Image(systemName: "play.fill").font(.system(size: 54)).foregroundStyle(HGMediaPalette.video.onVideoSecondary).allowsHitTesting(false)
                }
                if session.boosting || (session.lockedBoost && !lockBadgeExpired) { boostBadge }
                statusOverlay
            }
        }
        .clipped()
        // 推荐页：菜单栏不画在这一页里（页会跟着手指滑）——交给推荐页，画在滚动视图外面的固定层（DouDuo DYActiveVideoActionsKey 同款）
        .preference(key: HGFeedChromeKey.self,
                    value: feed != nil && i == session.index && !detailShown
                        ? HGFeedChrome(id: ep.vid,
                                       size: size,
                                       paneProgress: paneProgress,
                                       view: AnyView(chromeLayer(ep)))
                        : nil)
    }

    /// 用户自己点了暂停（加载中 / 出错 / 拖进度时不算）
    private var pausedByUser: Bool { session.userPaused && session.status == nil && session.failed == nil && !seeking }

    /// 评论总数：App 统计优先，公开页兜底
    private var commentTotal: Int? { session.episodeStat?.comments ?? session.episodeFallback?.comments }

    /// 播放页右侧剧详情面板：顶部关闭键 + 详情内容，视频在左边继续播
    /// 右侧详情首帧种子：当前会话的剧集，选集网格不用等接口
    private var detailSeedForPlayer: HGDetail {
        HGDetail(series_id: session.series.series_id,
                 series_title: session.series.series_title,
                 cover: session.series.cover,
                 description: session.series.description,
                 episodes: session.episodes)
    }

    private func detailPane(_ layout: HGPlayerPaneMetrics, topPadding: CGFloat? = nil) -> some View {
        let scheme = HGAppearance.resolvedScheme(appearance)
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { closeDetail() } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭详情")
                .accessibilityIdentifier("hg.detail.close")
                Text("剧集详情").font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(scheme == .dark ? HGMediaPalette.video.onVideoPrimary : HGColor.primaryText)
            .padding(.top, topPadding ?? HGWindowMetrics.safeTop)
            .padding(.leading, HGSpace.xs + 2)
            .padding(.trailing, layout.trailingInset + 10)
            Divider().overlay(scheme == .dark ? HGMediaPalette.video.onVideoPrimary.opacity(0.18) : HGColor.separator)
            HGDetailView(series: session.series, onPlay: { playFromDetail($0) }, onClose: { closeDetail() },
                         transparentBackground: true, allowSwipeDismiss: false,
                         detailSeed: detailSeedForPlayer)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if scheme == .dark {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.72), location: 0.22),
                        .init(color: .black.opacity(0.88), location: 1),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            } else {
                HGTheme.background
            }
        }
        .environment(\.colorScheme, scheme)
        .accessibilityElement(children: .contain)
    }

    /// 选集 / 看全集面板：包含多季，选完由 onDismiss 再换集，避免 sheet 还在时换会话
    private var episodePicker: some View {
        HGEpisodeSheet(session: session, close: { showEpisodes = false },
                       onPick: { i in pendingEpisode = i; showEpisodes = false },
                       showsSeasons: true,
                       onPickSeason: { series, detail, i in
                           pendingSeason = SeasonPick(series: series, detail: detail, index: i)
                           showEpisodes = false
                       })
            .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
    }

    /// 竖屏底部评论面板（从底部弹出）
    @ViewBuilder private var commentsBottomPanel: some View {
        HGCommentPanel(series: session.series, episode: session.episode, total: commentTotal,
                       session: session,
                       onClose: closeComments,
                       swipeLeftCloses: true)
    }

    /// iPhone / 窄屏：详情也从底部出现，视频不被右侧抽屉遮住。
    @ViewBuilder private var detailBottomPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { closeDetail() } label: {
                    Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭详情")
                .accessibilityIdentifier("hg.detail.close")
                Text("剧集详情").font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(HGColor.primaryText)
            .padding(.horizontal, HGSpace.sm)
            Divider()
            HGDetailView(series: session.series, onPlay: { playFromDetail($0) }, onClose: { closeDetail() },
                         transparentBackground: true, allowSwipeDismiss: false,
                         detailSeed: detailSeedForPlayer)
        }
        .modifier(DYPanelDismissGesture(isAtTop: false, allowsSwipeLeft: true, onClose: closeDetail))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hg.detail.sheet")
    }

    @ViewBuilder private func chromeLayer(_ ep: HGEpisode) -> some View {
        // 沉浸式：什么都不画；单击暂停会退出沉浸、整套菜单回来
        if clean { EmptyView() } else { chrome(ep) }
    }

    /// 首帧海报：铺满规则与画面层一致（DYVideoFit）
    private func posterView(_ img: UIImage, size: CGSize) -> some View {
        let fill = DYVideoFit.presentation(fillWidth: fillWidth, videoAspect: img.size.width / max(img.size.height, 1),
                                           screenAspect: size.width / max(size.height, 1)) == .aspectFill
        HGTrace.once("poster \(ObjectIdentifier(img).hashValue % 10000) \(fill ? "FILL" : "FIT") img=\(Int(img.size.width))x\(Int(img.size.height)) page=\(Int(size.width))x\(Int(size.height))")
        return Image(uiImage: img).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            .frame(width: size.width, height: size.height).clipped()
            .accessibilityIdentifier("hg.player.poster")
    }

    // MARK: 叠加层

    private var safeTop: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.top ?? 47
    }

    /// DouDuo 默认模式布局：左下信息、右侧玻璃按钮栏底部对齐，左右 12pt，底部给进度条留位；返回键是玻璃圆。
    @ViewBuilder
    private func chrome(_ ep: HGEpisode) -> some View {
        if hSize == .regular && (feed != nil || wideOverlay || onClose != nil) {
            wideFeedChrome(ep)
        } else {
            regularChrome(ep)
        }
    }

    /// iPad / 大屏推荐流：底部信息 + 右侧操作栏；搜索 / 我的保持在操作栏上方。
    private func wideFeedChrome(_ ep: HGEpisode) -> some View {
        let showInfo = !minimal || peek || pausedByUser
        return ZStack(alignment: .bottom) {
            HStack(alignment: .bottom, spacing: HGSpace.lg) {
                Spacer(minLength: 0)
                VStack(spacing: DDMedia.actionGroupSpacing) {
                    if let feed {
                        VStack(spacing: DDMedia.actionItemSpacing) {
                            feedToolButton(icon: "magnifyingglass", label: "搜索", id: "hg.feed.search") { feed.search() }
                            feedToolButton(icon: "person.crop.circle", label: "我的", id: "hg.feed.mine") { feed.mine() }
                        }
                    } else if wideOverlay || onClose != nil {
                        // 从推荐流叠上来的完整播放器 / 搜索、我的、详情打开的完整播放器：返回键放在原来搜索 / 我的的位置
                        backButton
                            .frame(width: DDMedia.actionColumnWidth)
                    }
                    rail
                }
            }
            .padding(.horizontal, DDMedia.chromeSidePadding)
            .padding(.bottom, max(safeBottom, 18) + 36)

            if showInfo {
                wideInfo(ep)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, DDMedia.chromeSidePadding)
                    .padding(.bottom, max(safeBottom, 8) + 20)
                    .transition(.opacity)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("hg.player.info")
            }

            if !minimal { progressBar.padding(.bottom, max(safeBottom, 8)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: showInfo)
    }

    private func wideInfo(_ ep: HGEpisode) -> some View {
        infoContent(ep, titleFont: HGFont.pageTitle, titleColor: HGMediaPalette.video.onVideoPrimary,
                    titleLineLimit: 2, chevronFont: HGFont.caption.weight(.bold),
                    metaFont: HGFont.supporting, metaColor: HGMediaPalette.video.onVideoSecondary)
            .frame(maxWidth: 560, alignment: .leading)
            .ddMediaLabelShadow()
    }

    private func regularChrome(_ ep: HGEpisode) -> some View {
        // 返回键放到右侧菜单栏最上面；推荐流作为根页面时不显示
        let showsBack = feed?.showsBack ?? true
        let backOnRail = showsBack
        // 极简：菜单栏不变；标题平时隐藏（暂停 / 按住返回键时显示），进度条画成返回键外圈
        let paused = pausedByUser
        let showInfo = !minimal || peek || paused
        // 矮屏（外屏横屏只有 ~466pt 高）：菜单栏整列放不下会顶出屏幕上沿 →
        // 先把栏底的 56 让出来（栏往下移），还不够再整列等比缩小，保证返回键到「更多」全在屏内
        let fit = railFit(backOnRail: backOnRail)
        // 往下推躲信号圈：只在 Duo 外屏竖屏（信号圈伸得深）；展开 / 横屏照 DouDuo 不推
        let push = outerPortrait ? max(0, (max(safeTop, 12) + statusClearance) - railTopY) : 0
        return ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    if showsBack && !backOnRail { backButton }
                    Spacer()
                    if let notice = session.danmakuNotice, danmakuOn {
                        Text(notice).font(.caption2).foregroundStyle(DDMedia.onMediaSecondary).ddMediaLabelShadow()
                    }
                }
                .padding(.horizontal, DDMedia.chromeSidePadding).padding(.top, safeTop)
                Spacer()
            }
            // DouDuo 默认模式的数值：栏整体 offset(x: -9)（compact）、栏底 56、整行离底 max(安全区,18)+36；进度条在这 36 里
            HStack(alignment: .bottom, spacing: 12) {
                if showInfo {
                    info(ep)
                        .transition(.opacity)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("hg.player.info")
                }
                Spacer(minLength: 0)
                VStack(spacing: DDMedia.actionGroupSpacing) {
                    if backOnRail {
                        backButton.frame(width: DDMedia.actionColumnWidth)
                    }
                    if let feed {
                        VStack(spacing: DDMedia.actionItemSpacing) {
                            feedToolButton(icon: "magnifyingglass", label: "搜索", id: "hg.feed.search") { feed.search() }
                            feedToolButton(icon: "person.crop.circle", label: "我的", id: "hg.feed.mine") { feed.mine() }
                        }
                    }
                    rail
                }
                // DouDuo 默认模式同款：先按系统右侧栏（横屏状态栏列）让位，再按遮挡区（外屏摄像头）微调
                // DouDuo 默认模式同款（DouyinFeedView actions）：展开时栏中线对齐右侧系统栏列（信号圈）中线，再减 6pt 视觉修正；外屏不动
                .offset(x: HGWindowMetrics.actionRailHorizontalOffset(
                    isRegular: hSize == .regular, trailingInset: systemColumnInset,
                    columnWidth: DDMedia.actionColumnWidth, outerPadding: DDMedia.chromeSidePadding,
                    opticalLeadingInset: 6))
                .scaleEffect(fit.scale, anchor: .bottomTrailing)
                .background(GeometryReader { g in
                    Color.clear.onChange(of: g.frame(in: .global).minY, initial: true) { _, y in
                        // 只记"没被推之前"的位置：减掉当前推量，避免推完再推的抖动
                        let raw = y - railPush
                        if abs(raw - railTopY) > 1 { railTopY = raw }
                        let win = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow
                        if !pagerMoving { HGTrace.once("railpos win=\(Int(win?.bounds.width ?? 0))x\(Int(win?.bounds.height ?? 0)) top=\(Int(y)) bottom=\(Int(g.frame(in: .global).maxY)) h=\(Int(g.size.height)) safeB=\(Int(safeBottom)) winSafeB=\(Int(win?.safeAreaInsets.bottom ?? -1)) layerB=\(Int(layerInsets.bottom)) fit=\(Int(fit.bottom))/\(String(format: "%.2f", fit.scale)) h=\(hSize == .regular ? "R" : "C")") }
                    }
                })
                .offset(x: hSize == .compact ? -9 : 0, y: push)
                .onChange(of: push, initial: true) { _, p in railPush = p }
                .padding(.bottom, fit.bottom)
            }
            .padding(.horizontal, DDMedia.chromeSidePadding)
            .padding(.bottom, max(safeBottom, 18) + 36)
            if !minimal { progressBar.padding(.bottom, max(safeBottom, 18) + 4) }
        }
        .foregroundStyle(HGMediaPalette.video.onVideoPrimary)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: showInfo)
    }

    /// 菜单栏顶部留出状态栏间隙；普通 iPhone / iPad 统一 16pt。
    private var statusClearance: CGFloat { 16 }

    /// 右侧栏上方的搜索 / 我的：胶囊外独立玻璃圆，和「更多」同款
    private func feedToolButton(icon: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: DDMedia.actionGlyphSize, weight: .regular, design: .rounded))
                .foregroundStyle(HGMediaPalette.video.onVideoPrimary)
                .frame(width: railCapsuleWidth, height: railCapsuleWidth)
                .contentShape(Circle())
                .ddMediaGlassCircle()
                .frame(width: max(DDMedia.actionColumnWidth, railCapsuleWidth + 4))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    /// 菜单栏整列的自然高度（DDActionRail 的数值：每格有字 50 / 无字 36，格距 9，胶囊上下 8，胶囊到「更多」12，「更多」50）
    private func railFit(backOnRail: Bool) -> (bottom: CGFloat, scale: CGFloat) {
        let window = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.bounds.size ?? .zero
        let cells: [CGFloat] = [50, 50, 50, 50, 36]   // 点赞 / 评论 / 收藏 / 沉浸式 /（无字格）
        var natural = cells.reduce(0, +) + CGFloat(max(0, cells.count - 1)) * DDMedia.actionItemSpacing + 16
        natural += DDMedia.actionGroupSpacing + 50
        if feed != nil {
            // 搜索 + 我的两个独立圆，外加它们之间和到胶囊的间距
            natural += 2 * railCapsuleWidth + DDMedia.actionItemSpacing + DDMedia.actionGroupSpacing
        }
        if backOnRail { natural += railCapsuleWidth + DDMedia.actionGroupSpacing }
        // 栏下面固定要留的：进度条那 36 + 底部安全区；
        // 栏上面要躲开右上角的信号 / 时间圈：顶部安全区再加 16pt 间隙（外屏的信号圈比安全区还往下伸）
        let below = max(safeBottom, 18) + 36
        let above = max(safeTop, 12) + statusClearance
        let room = window.height - below - above
        // 栏底空白 36（外屏）。内屏：栏底离屏幕下沿的距离直接照抄外屏实际算出来的那个数，
        // 合上 / 展开菜单栏落在同一高度（以前内屏走自己的安全区 + 8，比外屏高一截）
        let gap: CGFloat = 36
        guard window.height > 0 else { return (gap, 1) }
        let result: (bottom: CGFloat, scale: CGFloat)
        if room >= natural + gap {
            result = (gap, 1)
        } else {
            let bottom = max(hSize == .regular ? -24 : 8, min(gap, room - natural))
            result = (bottom, min(1, max(0.6, (room - bottom) / natural)))
        }
        return result
    }

    /// 系统右侧栏宽（横屏时状态栏竖在右边）：全屏播放层读到的安全区为 0，只能读窗口（DouDuo systemColumnInset 同款）
    private var systemColumnInset: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows).first(where: \.isKeyWindow)?.safeAreaInsets.right ?? 0
    }

    /// 胶囊宽度：所有设备统一用外屏尺寸，避免 iPad 上过大
    private var railCapsuleWidth: CGFloat { DDMedia.railWidthCompact }

    private var outerPortrait: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              let w = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.bounds.size else { return false }
        return w.width < w.height
    }

    @ViewBuilder private var backButton: some View {
        if minimal { ringBackButton } else {
            Button { goBack() } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(HGMediaPalette.video.onVideoPrimary)
                    .frame(width: railCapsuleWidth, height: railCapsuleWidth)
                    .contentShape(Circle())
                    .ddMediaGlassCircle()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hg.player.close")
        }
    }

    private func goBack() {
        HGTrace.log("player goBack feed=\(feed != nil) onClose=\(onClose != nil)")
        if let feed { feed.back() }
        else if let onClose { onClose() }
        else { dismiss() }
    }

    /// 极简返回键：DouDuo 极简入口同款——外圈是视频进度（环 50pt、线宽 3.2、底轨 22%，12 点顺时针，拖进度变粗）；
    /// 单击返回，按住显示标题、松手消失
    private var ringBackButton: some View {
        // 外径跟下面胶囊同宽
        let d: CGFloat = railCapsuleWidth, lw: CGFloat = 3
        return ZStack {
            Image(systemName: "chevron.backward")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(HGMediaPalette.video.onVideoPrimary)
                .frame(width: d - lw * 2, height: d - lw * 2)
                .ddMediaGlassCircle()
            Circle().stroke(HGMediaPalette.video.onVideoPrimary.opacity(0.22), lineWidth: lw).padding(lw / 2)
            HGProgressRing(session: session, seeking: seeking, seekPreview: seekPreview, lineWidth: lw)
        }
        .frame(width: d, height: d)
        .contentShape(Circle())
        .modifier(DDPressHold(threshold: 0.35, onPressChanged: { pressing in
            withAnimation(reduceMotion ? nil : .easeOut(duration: pressing ? 0.1 : 0.15)) { peek = pressing }
        }, onTap: { goBack() }))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("返回")
        .accessibilityIdentifier("hg.player.close")
        .accessibilityAction { goBack() }
    }

    /// 底部安全区：用播放层自己量到的（DouDuo 同款，读整个窗口的在展开横屏会偏大、把菜单栏抬高）
    /// 外屏竖屏保持原来的：读窗口
    private var safeBottom: CGFloat {
        outerPortrait ? ((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.bottom ?? 34) : layerInsets.bottom
    }

    /// 左下信息：剧名 + 集数 / 播放量。
    /// 推荐页点剧名 = 观看全集；连续播放页点剧名 = 打开右侧详情。
    /// 窄屏 / 宽屏只差字体和行数，内容结构共用一份。
    private func info(_ ep: HGEpisode) -> some View {
        infoContent(ep, titleFont: HGFont.mediaTitle, titleColor: HGMediaPalette.video.onVideoPrimary,
                    titleLineLimit: 1, chevronFont: .system(size: 9, weight: .bold),
                    metaFont: HGFont.mediaBody, metaColor: DDMedia.onMediaSecondary)
            .frame(maxWidth: 560, alignment: .leading)
            .ddMediaLabelShadow()
    }

    @ViewBuilder
    private func infoContent(_ ep: HGEpisode, titleFont: Font, titleColor: Color,
                             titleLineLimit: Int, chevronFont: Font,
                             metaFont: Font, metaColor: Color) -> some View {
        VStack(alignment: .leading, spacing: HGSpace.sm) {
            Button { openTitle() } label: {
                HStack(spacing: HGSpace.xs) {
                    Text(session.series.series_title)
                        .font(titleFont)
                        .foregroundStyle(titleColor)
                        .lineLimit(titleLineLimit)
                    Image(systemName: "chevron.right")
                        .font(chevronFont)
                        .foregroundStyle(HGMediaPalette.video.onVideoSecondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("hg.player.title")
            .accessibilityHint(feed == nil ? "打开剧集详情" : "观看全集")

            episodeMeta(ep)
                .font(metaFont)
                .foregroundStyle(metaColor)
        }
    }

    /// 推荐页点剧名直接交棒完整播放器；连续播放页保持原逻辑，打开右侧详情。
    private func openTitle() {
        if let feed {
            detailShown = false
            feed.openEpisode(session.index, session.position)
        } else if detailShown {
            closeDetail()
        } else {
            openAllEpisodes()
        }
    }

    /// 集数 / 播放量：正常字号横排；大字号放不下时自动换行，避免两个 Text 重叠。
    private func episodeMeta(_ ep: HGEpisode) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: HGSpace.sm) {
                episodeLabel(ep)
                playsLabel
            }
            VStack(alignment: .leading, spacing: 2) {
                episodeLabel(ep)
                playsLabel
            }
        }
    }

    private func episodeLabel(_ ep: HGEpisode) -> some View {
        Text(feed == nil ? "第 \(ep.number) 集 · 共 \(session.episodes.count) 集" : "漫剧 · 第 \(ep.number) 集")
            .lineLimit(1)
            .accessibilityIdentifier("hg.player.episode")
    }

    @ViewBuilder private var playsLabel: some View {
        if let plays = session.stats?.plays {
            Text("\(DDMedia.count(plays))次播放")
                .lineLimit(1)
        }
    }

    /// DouDuo 同款右侧栏：玻璃胶囊（点赞 / 评论 / 收藏）+ 玻璃圆「更多」（铺满在更多里）
    private var rail: some View {
        let fav = library.isFavorite(session.series.id)
        let liked = library.isLiked(session.episode.vid)
        let stat = session.episodeStat
        let fallback = session.episodeFallback
        // 数字按「剧 + 集」记忆：换一部剧 / 换一集不能显示上一集的数字
        let memo = "\(session.series.series_id)#\(session.episode.vid)"
        var items: [DDActionRail.Item] = []
        items.append(.init(id: "hg.rail.likes", icon: liked ? "heart.fill" : "heart",
                           text: HGRailMemo.text("\(memo)|likes", (stat?.likes ?? fallback?.likes).map { DDMedia.count($0 + (liked ? 1 : 0)) }),
                           tint: liked ? DDMedia.danger : .white, reservesText: true) { toggleLike() })
        items.append(.init(id: "hg.rail.comments", icon: "ellipsis.bubble",
                           text: HGRailMemo.text("\(memo)|comments", (stat?.comments ?? fallback?.comments).map(DDMedia.count)),
                           tint: HGMediaPalette.video.onVideoPrimary, reservesText: true) { toggleComments() })
        items.append(.init(id: "hg.rail.favorite", icon: fav ? "star.fill" : "star",
                           text: HGRailMemo.text("\(session.series.series_id)|favorite", (session.stats?.follows ?? fallback?.favorites).map { DDMedia.count($0 + (fav ? 1 : 0)) }),
                           tint: fav ? DDMedia.warning : .white, reservesText: true) { library.toggleFavorite(session.series) })
        // 收藏下面：沉浸式（开着时图标换成「收拢」，再点一下关掉）
        items.append(.init(id: "hg.rail.immersive",
                           icon: immersiveOn ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                           text: "沉浸式", glyphScale: 0.72) { toggleImmersive() })
        // 铺满按钮从右侧栏挪进「更多」（hg.more.fill）；双指捏合照样能切
        return DDActionRail(items: items, width: railCapsuleWidth) { showMore = true }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("hg.rail")
            .accessibilityValue(fav ? "已收藏" : "未收藏")
    }

    /// 「更多」面板：
    /// 顶部让开拖动条；内容限宽 560 居中；功能格用自适应列（宽屏不再被拉散）；
    /// 下面是倍速、弹幕（密度 / 透明度 / 字号）两组，统一「标签在左、选项在右」；放不下就滚动。
    private var moreSheet: some View {
        GeometryReader { g in
        // 内容宽：面板宽减两侧 20，最宽 600（展开横屏不铺散）；功能格按宽度分列（每格 ≥70）、等分铺满
        // 外屏右侧有系统状态栏列，安全区会把内容往左挤、右边空一截——面板在它下面，横向忽略安全区
        let w = min(g.size.width - 40, 600)
        let cols = max(4, min(7, Int(w / 70)))
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(session.title).font(.headline).lineLimit(1).foregroundStyle(HGTheme.textPrimary)
                // 跟桌面触控板同一套：第一行 点赞 / 评论 / 收藏；第二行功能键；清晰度 / 倍速 / 弹幕是按钮，点开在下面展开选项
                HStack(spacing: 8) { socialItems }.frame(height: 50)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: cols), alignment: .leading, spacing: 14) {
                    moreItem("list.number", feed == nil ? "选集" : "看全集", id: "hg.more.episodes") {
                        showMore = false
                        if let feed { feed.openSeries(session.position) } else { showEpisodes = true }
                    }
                    moreItem("sparkles.tv", quality == .auto ? "清晰度" : quality.title, on: moreSub == .quality, id: "hg.more.quality") { toggleMoreSub(.quality) }
                    moreItem("gauge.with.dots.needle.33percent", session.rate == 1 ? "倍速" : String(format: "%g×", session.rate),
                             on: moreSub == .rate, id: "hg.more.rate") { toggleMoreSub(.rate) }
                    moreItem(danmakuOn ? "captions.bubble.fill" : "captions.bubble", danmakuOn ? "弹幕" : "弹幕关",
                             on: moreSub == .danmaku, id: "hg.more.danmaku") { toggleMoreSub(.danmaku) }
                    moreItem(fillWidth ? "rectangle.arrowtriangle.2.inward" : "rectangle.arrowtriangle.2.outward",
                             fillWidth ? "完整画面" : "铺满全屏", id: "hg.more.fill") {
                        showMore = false
                        fillWidth.toggle(); userScale = 1
                        flash(fillWidth ? "铺满：开" : "完整画面")
                    }
                    moreItem("arrow.up.left.and.arrow.down.right.rectangle", "沉浸式", on: immersiveOn, id: "hg.more.clean") {
                        toggleImmersive()
                    }
                    moreItem("rectangle", minimal ? "退出极简" : "极简模式", on: minimal, id: "hg.more.minimal") {
                        showMore = false
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { minimal.toggle() }
                        flash(minimal ? "极简模式：按住返回键看标题，暂停时显示详情" : "已退出极简")
                    }
                    if session.pip.supported {
                        moreItem("pip.enter", "画中画", id: "hg.more.pip") { showMore = false; session.pip.start() }
                    }
                }
                if let moreSub {
                    VStack(alignment: .leading, spacing: 10) {
                        switch moreSub {
                        case .quality:
                            HStack {
                                sheetGroup("清晰度")
                                Spacer()
                                Text(qualityNote).font(.caption).foregroundStyle(HGTheme.textSecondary)
                                    .accessibilityIdentifier("hg.more.quality.now")
                                    .accessibilityValue(session.availableTiers.map(String.init).joined(separator: ","))
                            }
                            HStack(spacing: 6) {
                                ForEach(HGQuality.allCases) { q in
                                    sheetPill(q.title, on: quality == q, id: "hg.more.quality.\(q.title)") {
                                        session.setQuality(q)   // 先换（它要比较新旧设置），界面的 @AppStorage 跟着同一个键刷新
                                        if q != .auto, let w = HGQuality.pick(tiers: session.availableTiers, pref: q), w != q.rawValue {
                                            flash("本集没有 \(q.title)，用 \(w)P")
                                        }
                                    }
                                }
                            }
                        case .rate:
                            sheetGroup("倍速")
                            HStack(spacing: 6) {
                                ForEach(Self.rates, id: \.self) { r in
                                    sheetPill(String(format: "%g×", r), on: r == session.rate, id: "hg.more.rate.\(r)") { session.setRate(r) }
                                }
                            }
                        case .danmaku:
                            Toggle(isOn: $danmakuOn) { sheetGroup("弹幕") }
                                .tint(.green)
                                .accessibilityIdentifier("hg.more.danmaku.toggle")
                            Group {
                                optionRow("密度") {
                                    ForEach(DYDanmakuPolicy.Density.allCases) { d in
                                        sheetPill(d.title, on: danmakuDensity == d.rawValue, id: "hg.danmaku.density.\(d.rawValue)") { danmakuDensity = d.rawValue }
                                    }
                                }
                                optionRow("透明度") {
                                    ForEach(DYDanmakuStyle.opacities, id: \.value) { o in
                                        sheetPill(o.title, on: abs(danmakuOpacity - o.value) < 0.01, id: "hg.danmaku.opacity.\(Int(o.value * 100))") { danmakuOpacity = o.value }
                                    }
                                }
                                optionRow("字号") {
                                    ForEach(DYDanmakuStyle.fontSizes, id: \.size) { f in
                                        sheetPill(f.title, on: abs(danmakuFont - f.size) < 0.1, id: "hg.danmaku.font.\(Int(f.size))") { danmakuFont = f.size }
                                    }
                                }
                            }
                            .disabled(!danmakuOn).opacity(danmakuOn ? 1 : 0.45)
                        }
                    }
                    .padding(12)
                    .hgGlassTile(on: false, radius: HGTheme.radius, solidWhenOn: false)
                    .transition(.opacity)
                    .accessibilityIdentifier("hg.more.sub")
                }
            }
            .frame(width: w, alignment: .leading)
            .padding(.top, 28)      // 让开系统拖动条
            .padding(.bottom, 20)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
        .ignoresSafeArea(.container, edges: .horizontal)
        // 面板的玻璃底跟窗口外观走（白天是浅色玻璃），文字 / 选项块必须同一套外观，不能沿用播放页的强制深色
        .environment(\.colorScheme, HGAppearance.resolvedScheme(appearance))
        .accessibilityIdentifier("hg.more.sheet")
    }

    private func sheetGroup(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(HGTheme.textSecondary)
    }

    private func optionRow<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.footnote).foregroundStyle(HGTheme.textSecondary).frame(width: 46, alignment: .leading)
            content()
        }
    }

    private func sheetPill(_ title: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.footnote.weight(on ? .semibold : .regular).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 34)
                .hgGlassTile(on: on, radius: HGTheme.radiusSmall, solidWhenOn: true)
                .foregroundStyle(on ? HGTheme.tileOnText : HGTheme.textPrimary)
                // 视觉高度保持 34；可点区域扩到 44，满足无障碍点击目标。
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityValue(on ? "on" : "off")
    }

    /// 「更多」默认高度：标题 + 社交行 + 两排功能 ≈ 360；展开选项时可上拉到全屏
    private var moreSheetHeight: CGFloat {
        let h = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.bounds.height ?? 700
        return min(360, h * 0.8)
    }

    /// 「更多」第一行：点赞 / 评论 / 收藏（横排宽按钮，三个等分）
    @ViewBuilder private var socialItems: some View {
        let fav = library.isFavorite(session.series.id)
        let liked = library.isLiked(session.episode.vid)
        let stat = session.episodeStat
        let fallback = session.episodeFallback
        wideItem(liked ? "heart.fill" : "heart", (stat?.likes ?? fallback?.likes).map { DDMedia.count($0 + (liked ? 1 : 0)) } ?? "点赞",
                 tint: liked ? HGTheme.accent : nil, id: "hg.more.like") { toggleLike() }
        wideItem("ellipsis.bubble", (stat?.comments ?? fallback?.comments).map(DDMedia.count) ?? "评论",
                 id: "hg.more.comments") {
            showMore = false; toggleComments()
        }
        wideItem(fav ? "star.fill" : "star", fav ? "已收藏" : "收藏", tint: fav ? .yellow : nil, id: "hg.more.favorite") {
            library.toggleFavorite(session.series)
        }
    }

    private func wideItem(_ icon: String, _ title: String, tint: Color? = nil, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(tint ?? HGTheme.textPrimary)
                Text(title).font(.subheadline.weight(.medium).monospacedDigit()).foregroundStyle(HGTheme.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .hgGlassTile(on: false, radius: HGTheme.radius, solidWhenOn: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private enum MoreSub { case quality, rate, danmaku }
    private func toggleMoreSub(_ s: MoreSub) { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { moreSub = moreSub == s ? nil : s } }

    private func moreItem(_ icon: String, _ title: String, on: Bool = false, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3).frame(width: 52, height: 52)
                    .hgGlassTile(on: on, radius: HGTheme.radius, solidWhenOn: false)
                    .foregroundStyle(on ? HGTheme.tileOnText : HGTheme.textPrimary)
                Text(title).font(.caption).foregroundStyle(HGTheme.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }


    /// 进度条单独成视图：播放进度每 0.25 秒一变，只刷这根条，不连带整套菜单栏（玻璃栏重算 = 卡）
    private var progressBar: some View {
        HGProgressBar(session: session, seeking: $seeking, seekPreview: $seekPreview)
    }

    /// 长按 2× / 锁定提示：屏幕最上方居中
    private var boostBadge: some View {
        Text(session.lockedBoost ? "2× 已锁定 · 上滑解锁" : "2× 快进中 · 下滑锁定")
            .font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 6)
            .background(.black.opacity(0.5), in: Capsule()).foregroundStyle(HGMediaPalette.video.onVideoPrimary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 12)   // 沉浸式与普通状态同一位置：最上方
            .allowsHitTesting(false)
            .transition(.opacity)
            .accessibilityIdentifier("hg.player.boostBadge")
    }

    @ViewBuilder private var statusOverlay: some View {
        if let status = session.status {
            VStack(spacing: 10) { ProgressView().tint(HGMediaPalette.video.onVideoPrimary); Text(status).font(.footnote).foregroundStyle(HGMediaPalette.video.onVideoSecondary) }
                .allowsHitTesting(false)
        }
        if let failed = session.failed {
            VStack(spacing: 12) {
                Text(failed).font(.footnote).foregroundStyle(HGMediaPalette.video.onVideoSecondary).multilineTextAlignment(.center)
                HStack {
                    Button("重试") { session.retry() }.buttonStyle(.borderedProminent).tint(HGTheme.accent)
                    if session.hasNext { Button("下一集") { session.next() }.buttonStyle(.bordered).tint(HGMediaPalette.video.onVideoPrimary) }
                }
            }
            .padding(32)
        }
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            Text(toast).font(.footnote.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                .background(.black.opacity(0.65), in: Capsule()).foregroundStyle(HGMediaPalette.video.onVideoPrimary)
                .padding(.top, safeTop + 50).transition(.opacity)
        }
    }

    // MARK: 动作

    /// 点赞只记在本机（红果账号登录也是只读，没法替你在官方点赞）；数字显示官方点赞数 + 自己这一下。
    private func toggleLike() { library.toggleLike(session.episode.vid, series: session.series) }

    private func doubleTapLike() {
        if !library.isLiked(session.episode.vid) { library.toggleLike(session.episode.vid, series: session.series) }
        likeBurst()
    }

    /// 画面中间冒一个心
    private func likeBurst() {
        heartTask?.cancel()
        withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) { heartBurst = true }
        heartTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { heartBurst = false }
        }
    }

    private func flash(_ s: String, seconds: Double = 1.4) {
        toastTask?.cancel()
        withAnimation(reduceMotion ? nil : .default) { toast = s }
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .default) { if toast == s { toast = nil } }
        }
    }

    /// 同一系列里排在当前季之后的各季（含还没有分集的）：放到最后一集时提前查好，播完直接用
    @State private var laterSeasons: (sid: String, list: [HGSeason])?
    @State private var laterSeasonsTask: Task<[HGSeason]?, Never>?

    /// 查当前季之后的各季；统一走 HGSeriesCache，避免播放器 / 选集 / 详情各有一套兜底顺序。
    private static func fetchLaterSeasons(_ sid: String, tries: Int) async -> [HGSeason]? {
        await HGSeriesCache.shared.laterSeasons(sid, tries: tries)
    }

    /// 放到本季最后一集：后台先把后面的季查好
    private func prefetchLaterSeasons() {
        let sid = session.series.series_id
        guard feed == nil, !session.hasNext,
              laterSeasons?.sid != sid, laterSeasonsTask == nil else { return }
        laterSeasonsTask = Task {
            let list = await Self.fetchLaterSeasons(sid, tries: 6)
            if let list, session.series.series_id == sid { laterSeasons = (sid, list) }
            laterSeasonsTask = nil
            return list
        }
    }

    /// 本季最后一集放完：同一系列里有已上线的下一季就接着放它的第 1 集；
    /// 下一季已公布但还没有分集，就提示待上线
    private func continueNextSeason() {
        let old = session
        guard feed == nil else { return }
        let sid = old.series.series_id
        HGTrace.log("player 本季播完，查下一季 \(sid)")
        Task {
            var later: [HGSeason]?
            if let c = laterSeasons, c.sid == sid { later = c.list }
            else if let t = laterSeasonsTask { later = await t.value }
            if later == nil { later = await Self.fetchLaterSeasons(sid, tries: 4) }
            guard let later else { HGTrace.log("player 下一季：查不到系列信息"); return }
            guard session === old, !old.stopped, !old.isPlaying else { return }
            if let next = later.first(where: { ($0.episode_count ?? 0) > 0 }) {
                flash("本季已播完 · 正在加载第 \(next.season) 季", seconds: 3)
                var d: HGDetail?
                for n in 0..<3 where d == nil {
                    if n > 0 { try? await Task.sleep(for: .seconds(2)) }
                    if let x = try? await HGAPI.detail(next.series_id), !x.episodes.isEmpty { d = x }
                }
                guard let d else { flash("本季已播完 · 第 \(next.season) 季加载失败", seconds: 4); return }
                guard session === old, !old.stopped, !old.isPlaying else { return }
                HGTrace.log("player 本季播完，接第 \(next.season) 季 \(next.series_id)")
                let s = HGSeries(series_id: d.series_id, series_title: d.series_title, cover: d.cover ?? next.cover,
                                 episode_count: d.episodes.count, description: d.description)
                // 推荐页交过来的 handoff 会话：交给推荐页开一个新的完整播放器，
                // 不能在这里换 session，否则关闭叠层后推荐页的会话已经被 stop。
                if handoffMode, let onSwitchSeries {
                    onSwitchSeries(s, d.episodes, 0)
                    return
                }
                old.stop()
                let fresh = HGPlaybackSession.session(for: HGPlayerRequest(series: s, episodes: d.episodes, index: 0, startAt: 0))
                fresh.onSeriesEnd = { continueNextSeason() }
                pagerPositioned = false
                session = fresh
                page = 0
                fresh.start()
            } else if let soon = later.first {
                HGTrace.log("player 本季播完，第 \(soon.season) 季待上线")
                flash("本季已播完 · 第 \(soon.season) 季待上线", seconds: 4)
            }
        }
    }
}

/// AVPlayerLayer + DouDuo 同款铺满规则（只在视频与屏幕同向时铺满）+ 画中画挂载。
struct HGVideoLayer: UIViewRepresentable {
    let player: AVPlayer
    let fillWidth: Bool
    let pip: DYPictureInPicture
    /// 这一页的尺寸：铺满 / 完整画面按它判断，不按画面层的临时 bounds（换页挪 view 时会有一瞬是错的尺寸）
    var container: CGSize = .zero
    /// 当前集那一页才接画中画（预备页的画面层不接）
    var isCurrent = true
    var onReadyForDisplay: ((Bool) -> Void)? = nil
    /// 同一个 AVPlayer 复用同一块画面层：推荐页预热的下一部转正时，页面从「预热画面」换成完整播放页，
    /// 新建 AVPlayerLayer 会让解码管线重建（真机：起播 1.5 秒、播 1 秒跳回开头）。挪同一个 view 过去就不重建
    private static let views = NSMapTable<AVPlayer, HGPlayerLayerView>.weakToWeakObjects()

    func makeUIView(context: Context) -> HGPlayerLayerView {
        if let v = Self.views.object(forKey: player) {
            v.removeFromSuperview()
            v.container = container
            v.fillWidth = fillWidth
            v.onReadyForDisplay = onReadyForDisplay
            return v
        }
        let v = HGPlayerLayerView()
        Self.views.setObject(v, forKey: player)
        v.playerLayer.player = player
        v.watchItem()
        v.container = container
        v.fillWidth = fillWidth
        v.onReadyForDisplay = onReadyForDisplay
        v.pip = pip
        if isCurrent { pip.prepareManual(layer: v.playerLayer) }   // 不建控制器：退出 App 不会自动画中画
        return v
    }
    func updateUIView(_ v: HGPlayerLayerView, context: Context) {
        if v.playerLayer.player !== player, UIApplication.shared.applicationState != .background { v.playerLayer.player = player; v.watchItem() }
        v.container = container
        v.fillWidth = fillWidth
        v.onReadyForDisplay = onReadyForDisplay
        if isCurrent { v.pip = pip; pip.prepareManual(layer: v.playerLayer) }
        v.applyGravity()
    }
}

final class HGPlayerLayerView: UIView {
    var fillWidth = false
    var container: CGSize = .zero
    weak var pip: DYPictureInPicture?
    var onReadyForDisplay: ((Bool) -> Void)? { didSet { onReadyForDisplay?(playerLayer.isReadyForDisplay && resolved) } }
    private var readyObs: NSKeyValueObservation?
    private var sizeObs: NSKeyValueObservation?
    private var detached: AVPlayer?
    private var bgObs: [NSObjectProtocol] = []
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    override init(frame: CGRect) {
        super.init(frame: frame)
        // 透明：画面没铺满时露出下面的环境光（DouDuo 同款）；环境光关了下面是纯黑
        backgroundColor = .clear
        playerLayer.backgroundColor = UIColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspect
        readyObs = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applyGravity(); self?.reportReady() }
        }
        sizeObs = playerLayer.observe(\.videoRect, options: [.new]) { [weak self] _, _ in DispatchQueue.main.async { self?.applyGravity() } }
        let nc = NotificationCenter.default
        bgObs = [
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard HGBackgroundPlayback.enabled, let self, self.pip?.active != true, let p = self.playerLayer.player else { return }
                    p.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
                    self.detached = p; self.playerLayer.player = nil
                }
            },
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let p = self.detached { self.playerLayer.player = p; self.detached = nil; self.watchItem() }
                    self.rearmSurface()
                }
            },
        ]
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { bgObs.forEach(NotificationCenter.default.removeObserver) }
    override func layoutSubviews() { super.layoutSubviews(); applyGravity(); reportReady() }

    /// 已经按画面尺寸定好铺满方式的 item。没定好之前画面层不露（DouDuo：surface 首帧前隐藏，看不到中间态）：
    /// 真机日志——下一集刚备好就滑过去，画面层先按默认「完整画面」出了一帧，80ms 后尺寸到了才改成铺满 = 闪一下
    private weak var resolvedItem: AVPlayerItem?
    private var itemObs: NSKeyValueObservation?
    private var presObs: NSKeyValueObservation?
    private var reported: Bool?
    /// 回前台重挂画面层后，当前位置那一帧还没解出来：先别撤首帧海报
    private var arming = false

    /// 画面层换了播放器 / 播放器换了 item：重新盯 presentationSize
    func watchItem() {
        itemObs = playerLayer.player?.observe(\.currentItem, options: [.initial, .new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.presObs = p.currentItem?.observe(\.presentationSize, options: [.initial, .new]) { [weak self] _, _ in
                    DispatchQueue.main.async { self?.applyGravity(); self?.reportReady() }
                }
                self.applyGravity(); self.reportReady()
            }
        }
    }

    private var resolved: Bool {
        guard let item = playerLayer.player?.currentItem else { return false }
        return resolvedItem === item
    }

    /// 回前台画面层可能已经不出帧：后台时渲染面被系统摘掉，暂停回来一直停着黑帧（isReadyForDisplay 还是 true），
    /// 或者在放却一直是 false。重新挂一次播放器让渲染面重建，再按当前位置重解一帧；
    /// 那一帧真解出来之前（arming）首帧海报一直盖着，不会露出黑底。
    private func rearmSurface() {
        guard let p = playerLayer.player, pip?.active != true, pip?.starting != true else { return }
        if p.timeControlStatus == .paused { rearmNow(p); return }
        guard !playerLayer.isReadyForDisplay else { return }   // 正在放且画面正常：不动它，免得重建解码管线
        // 在放但画面层没出帧：给它半秒自己恢复（听书模式回前台刚挂回画面层时会有一瞬），还不出来再重挂
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.playerLayer.player === p, !self.playerLayer.isReadyForDisplay else { return }
            self.rearmNow(p)
        }
    }

    /// 画面层重挂一次：渲染面跟着重建，再按当前位置零容差重解一帧
    private func rearmNow(_ p: AVPlayer) {
        let paused = p.timeControlStatus == .paused
        let now = p.currentTime()
        reported = false
        arming = true
        onReadyForDisplay?(false)
        playerLayer.player = nil
        playerLayer.player = p
        watchItem()
        applyGravity()
        HGTrace.log("layer 回前台重挂 paused=\(paused) at=\(String(format: "%.1f", now.isValid ? now.seconds : -1))")
        if now.isValid, now.seconds.isFinite {
            p.seek(to: now, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.arming = false
                    self.applyGravity()
                    self.reportReady()
                }
            }
        } else {
            arming = false
        }
        // 兜底：解帧回调万一来不了，也别把首帧海报永远盖在画面上
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.arming else { return }
            self.arming = false
            self.applyGravity()
            self.reportReady()
        }
    }

    /// 只有「画面层有帧 + 铺满方式已按本集尺寸定好」才算出帧（撤海报）
    func reportReady() {
        let r = playerLayer.isReadyForDisplay && resolved && bounds.width > 1 && bounds.height > 1
        if r, arming { return }   // 重挂后先把海报留住，等当前位置那一帧解出来
        guard reported != r else { return }
        reported = r
        HGTrace.log("layer ready=\(r) gravity=\(playerLayer.videoGravity == .resizeAspectFill ? "FILL" : "FIT") bounds=\(Int(bounds.width))x\(Int(bounds.height))")
        onReadyForDisplay?(r)
    }

    func applyGravity() {
        let box = container.width > 1 && container.height > 1 ? container : bounds.size
        let item = playerLayer.player?.currentItem
        guard let item, case let size = item.presentationSize, size.width > 1, size.height > 1,
              box.width > 1, box.height > 1 else {
            // 尺寸还没到：先藏着，不按默认方式露一帧
            if !resolved, playerLayer.opacity != 0 {
                CATransaction.begin(); CATransaction.setDisableActions(true); playerLayer.opacity = 0; CATransaction.commit()
            }
            return
        }
        let g: AVLayerVideoGravity = DYVideoFit.presentation(fillWidth: fillWidth, videoAspect: size.width / size.height,
                                                             screenAspect: box.width / box.height) == .aspectFill ? .resizeAspectFill : .resizeAspect
        CATransaction.begin(); CATransaction.setDisableActions(true)   // 不要隐式动画（改 gravity 默认会动画过渡）
        if playerLayer.videoGravity != g {
            HGTrace.log("gravity \(g == .resizeAspectFill ? "FILL" : "FIT") video=\(Int(size.width))x\(Int(size.height)) box=\(Int(box.width))x\(Int(box.height))")
            playerLayer.videoGravity = g
        }
        resolvedItem = item
        if playerLayer.opacity != 1 { playerLayer.opacity = 1 }
        CATransaction.commit()
    }
}

/// 普通 iPhone 的横竖屏：
/// - 播放页（推荐页 / 完整播放页）在屏上时跟着手机重力感应转；
/// - 离开播放页回到搜索 / 我的 / 详情：锁回竖屏，并主动把界面转回来。
@MainActor enum HGOrientation {
    nonisolated(unsafe) static var allowLandscape = false
    /// 屏上的播放页个数（推荐流翻页时新旧两页会短暂同时在）
    private(set) static var players = 0
    nonisolated(unsafe) static var followsSensor = false
    static func playerAppeared() {
        players += 1
        followsSensor = true
        refresh()
    }
    static func playerDisappeared() {
        players = max(0, players - 1)
        // 翻页时旧页先 disappear、新页随后 appear：稍等再判断，避免中途锁回竖屏闪一下
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard players == 0 else { return }
            followsSensor = false
            allowLandscape = false
            refresh(forcePortrait: true)
        }
    }
    static func refresh(forcePortrait: Bool = false) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if forcePortrait, scene.effectiveGeometry.interfaceOrientation.isLandscape,
           UIDevice.current.userInterfaceIdiom == .phone {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        }
    }
}

enum HGBackgroundPlayback {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "hg.bgPlay.v2") }
}


// MARK: - 更多面板液态玻璃

extension View {
    /// 面板底：iOS 26 液态玻璃（透出后面的视频），老系统退到 ultraThinMaterial
    @ViewBuilder func hgGlassPanelBackground() -> some View {
        if #available(iOS 26.0, *) {
            self.presentationBackground { Color.clear.glassEffect(.regular, in: .rect) }
        } else {
            self.presentationBackground(.ultraThinMaterial)
        }
    }

    /// 面板里的按钮 / 选项块：未选是白 10% 薄片（玻璃上再垫一层亮）；
    /// 选中 = 白底黑字（跟首页标签栏选中的白一致，玻璃上最清楚、不跟视频抢色）
    func hgGlassTile(on: Bool, radius: CGFloat, solidWhenOn: Bool) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            if on {
                shape.fill(HGTheme.tileOnFill)
            } else {
                shape.fill(HGTheme.tileOffFill)
                    .overlay(shape.strokeBorder(HGTheme.tileOffStroke, lineWidth: 0.5))
            }
        }
    }
}

/// 首次进视频的手势提示：两个指头圆点从右往左划，循环到消失
struct HGTwoFingerHint: View {
    let text: String
    var lines: [String] = []
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                // 拖尾箭头
                Image(systemName: "arrow.left")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(HGMediaPalette.video.onVideoSecondary)
                    .offset(x: -70)
                HStack(spacing: 14) {
                    ForEach(0..<2, id: \.self) { _ in
                        Circle().fill(HGMediaPalette.video.onVideoPrimary.opacity(0.92)).frame(width: 30, height: 30)
                            .overlay(Circle().stroke(HGMediaPalette.video.onVideoPrimary.opacity(0.35), lineWidth: 6).scaleEffect(1.35))
                    }
                }
                .offset(x: go ? -46 : 46)
                .opacity(go ? 0.15 : 1)
            }
            .frame(width: 200, height: 60)
            Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(HGMediaPalette.video.onVideoPrimary)
            if !lines.isEmpty {
                VStack(spacing: 4) {
                    ForEach(lines, id: \.self) { Text($0) }
                }
                .font(.caption).foregroundStyle(HGMediaPalette.video.onVideoSecondary)
                .padding(.top, -8)
            }
        }
        .padding(.horizontal, 26).padding(.vertical, 22)
        .ddMediaGlassCapsule()
        .ddMediaLabelShadow()
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hg.hint.twoFinger")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: false)) { go = true }
        }
    }
}


// MARK: - 跟着播放进度刷的小视图（菜单栏本体不读进度，不跟着每 0.25 秒重算）

struct HGProgressBar: View {
    let session: HGPlaybackSession
    @Binding var seeking: Bool
    @Binding var seekPreview: Double
    var body: some View {
        GeometryReader { g in
            let pos = seeking ? seekPreview : session.position
            let frac = session.duration > 0 ? min(1, max(0, pos / session.duration)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(HGMediaPalette.video.onVideoPrimary.opacity(0.25)).frame(height: seeking ? 6 : 3)
                Capsule().fill(HGMediaPalette.video.onVideoPrimary).frame(width: g.size.width * frac, height: seeking ? 6 : 3)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if !seeking { seeking = true }
                    seekPreview = max(0, min(session.duration, v.location.x / max(g.size.width, 1) * session.duration))
                }
                .onEnded { _ in session.seek(to: seekPreview); seeking = false })
        }
        .frame(height: 24)
        .padding(.horizontal, 16)
        .accessibilityIdentifier("hg.player.progress")
        .accessibilityValue("\(Int(session.position))")
    }
}

struct HGProgressRing: View {
    let session: HGPlaybackSession
    let seeking: Bool
    let seekPreview: Double
    let lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let pos = seeking ? seekPreview : session.position
        let frac = session.duration > 0 ? min(1, max(0, pos / session.duration)) : 0
        Circle()
            .trim(from: 0, to: max(frac, 0.004))
            .stroke(HGMediaPalette.video.onVideoPrimary, style: StrokeStyle(lineWidth: seeking ? lineWidth + 1.5 : lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(lineWidth / 2)
            .animation(reduceMotion ? nil : .linear(duration: 0.25), value: frac)
            .accessibilityValue("\(Int(frac * 100))%")
    }
}

/// 弹幕时钟每 0.25 秒同步一次：只让弹幕层自己读，播放页整页不跟着刷
struct HGDanmakuHost: View {
    let session: HGPlaybackSession
    let topInset: CGFloat
    let fullPane: Bool
    var body: some View {
        DYDanmakuLayer(items: session.danmaku, clock: session.clock, topInset: topInset, fullPane: fullPane)
            .accessibilityElement()
            .accessibilityIdentifier("hg.player.danmaku")
            .accessibilityValue("\(session.danmaku.count)")
    }
}

/// 手势层的无障碍值（UI 测试读「playing-N」「pos=」）：单独 modifier，进度变了只刷它
struct HGSurfaceA11y: ViewModifier {
    let session: HGPlaybackSession
    let current: Bool
    let number: Int
    func body(content: Content) -> some View {
        content
            .accessibilityElement()
            .accessibilityIdentifier("hg.player.surface")
            .accessibilityValue(session.isPlaying && session.position > 0.5 && current ? "playing-\(number)" : "idle")
            .accessibilityHint("pos=\(Int(session.position))")
    }
}
