import SwiftUI

final class HGAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = HGSceneDelegate.self
        return c
    }
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        // 普通 iPhone：播放页在屏上时跟重力感应横竖转，其他页面竖屏；iPad 不限制。
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        // Duo 展开 / 半折时是大屏，横竖都跟系统转（DouDuo 一样）；普通 iPhone 竖屏为主
        if DYDuoMetrics.isDuoHardware || HGOrientation.allowLandscape || HGOrientation.followsSensor { return [.portrait, .landscapeLeft, .landscapeRight] }
        return .portrait
    }
}

@main
struct HongGuoApp: App {
    @UIApplicationDelegateAdaptor(HGAppDelegate.self) private var appDelegate
    @AppStorage(HGAppearance.key) private var appearance = HGAppearance.dark.rawValue
    init() {
        #if DEBUG
        if let a = ProcessInfo.processInfo.environment["HG_APPEARANCE"] { UserDefaults.standard.set(a, forKey: HGAppearance.key) }
        #endif
        _ = HGCore.shared // 提前加载 JS 核心，首屏请求不再等启动
        HGCore.startHotUpdate() // 取源核心热更新：dl.oneduo.app 有验签通过的新 hgcore.js 就换上，不用发新版
        // DouDuo 同款：启动后台清掉系统留下的半截下载（滑走时被取消的 CFNetworkDownload_*.tmp）
        DYStorageFiles.cleanLeftoversAtLaunch()
        // 离线下载功能已下线：清掉老版本留下的离线视频和下载记录
        DYStorageFiles.removeRetiredOfflineDownloads()
        // 封面 / 头像的图片缓存上限：内存 32MB、磁盘 200MB（系统默认磁盘只有 ~20MB，翻多了会反复重下）
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 200 << 20)
        // 封面 / 头像自己的磁盘缓存（HGImageCache）：超上限按最久没用的先删
        HGImageCache.shared.trimIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            HGRootView()
                .tint(HGTheme.accent)
                .onAppear { HGAppearance.applyToWindows(appearance) }
                .onChange(of: appearance) { _, v in HGAppearance.applyToWindows(v) }
        }
    }
}

/// 横屏右侧标签竖栏：液态玻璃胶囊，宽度、中线跟右上角信号栏（时间 + Wi-Fi 圈）对齐；
/// 图标下面带文字，选中项用主题色。
struct HGSideTabRail: View {
    @Binding var selection: HGRootTab
    /// 右上「粘贴链接」是系统导航栏玻璃圆键，代码里没写尺寸（系统默认）；
    /// Duo 真机截图实测直径 144px ÷ 3 = 48pt，中线离屏幕右缘 48.2pt → 胶囊同宽同中线
    static let centerFromEdge: CGFloat = 48.2
    static let width: CGFloat = 48
    /// 内容右侧要让出的宽度（栏 + 8pt 间隙），扣掉系统已有的右侧安全区
    static func reserve(trailingSafeArea: CGFloat) -> CGFloat {
        max(0, centerFromEdge + width / 2 + 8 - trailingSafeArea)
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(HGRootTab.allCases, id: \.self) { t in
                let on = t == selection
                let locked = false
                Button { if !locked { selection = t } } label: {
                    VStack(spacing: 3) {
                        Image(systemName: on ? t.icon + ".fill" : t.icon)
                            .font(.system(size: 21, weight: .medium))
                            .frame(height: 24)
                        Text(t.rawValue).font(.system(size: 11, weight: on ? .semibold : .medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(on ? HGTheme.accent : Color.white.opacity(locked ? 0.3 : 0.85))
                    .frame(width: Self.width, height: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(locked)
                .accessibilityIdentifier("hg.tab.\(t.rawValue)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
        .frame(width: Self.width)
        .ddMediaGlassCapsule()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hg.tab.rail")
    }
}

/// 根级小路由：右侧胶囊里的「链接」键 → 发现页弹粘贴链接面板
@MainActor @Observable final class HGRootRouter {
    static let shared = HGRootRouter()
    /// 播放页挂在根上，避免转屏 / 页面重建时把播放器跟着拆掉
    var player: HGPlayerRequest?

    /// 扫一扫（「我的」右上 / 长按 App 图标）：全屏扫码，扫完按内容分流
    var scanning = false
    /// 连接遥控器页（带扫到的内容 = 登录码 / 遥控地址）
    var remote: HGRemoteSheet?
    /// 扫到红果分享链接：打开这部剧
    var detail: HGSeries?
    var scanNote: String?
    func scan() { scanning = true }
    func openRemote(_ scanned: String? = nil) { remote = HGRemoteSheet(scanned: scanned) }

    /// 扫到的内容：红果登录码 / 果多 TV 遥控地址 → 连接遥控器页；红果分享链接 → 打开剧；其它提示
    func handle(_ text: String) async {
        if await HGAPI.isLoginQR(text) || hgParseRemoteAddress(text) != nil { openRemote(text); return }
        if text.contains("http") || text.contains("hongguo") || text.contains("红果") {
            if let id = try? await HGAPI.resolveShare(text), let d = try? await HGAPI.detail(id) {
                detail = HGSeries(series_id: d.series_id, series_title: d.series_title, cover: d.cover, episode_count: d.episodes.count, description: d.description)
                return
            }
        }
        scanNote = "认不出这个二维码。能扫：电视上的遥控码 / 登录码、红果分享链接"
    }
}

struct HGRemoteSheet: Identifiable { let id = UUID(); let scanned: String? }

/// 长按 App 图标的快捷菜单：扫一扫 / 连接遥控器（Info.plist UIApplicationShortcutItems）
enum HGShortcut {
    static let scan = "me.rrmm.hongguo.scan"
    static let remote = "me.rrmm.hongguo.remote"
    @MainActor static func perform(_ type: String) {
        if type == scan { HGRootRouter.shared.scan() }
        else if type == remote { HGRootRouter.shared.openRemote() }
    }
}

final class HGSceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        // 冷启动从快捷菜单进来：等首页挂好再弹
        if let item = options.shortcutItem {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { HGShortcut.perform(item.type) } }
        }
    }
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        MainActor.assumeIsolated { HGShortcut.perform(shortcutItem.type) }
        completionHandler(true)
    }
}

extension EnvironmentValues {
    /// 横屏右侧胶囊在：导航栏上的链接圆键收起（已并进胶囊）
    @Entry var hgSideRail = false
    /// 推荐页右侧栏进出动画：0 = 缩在首页标签栏胶囊的位置，1 = 在自己位置（完整播放页恒为 1）
    @Entry var hgRailMorph: CGFloat = 1
    /// 刚进推荐的时刻：这之后 1.5 秒内才出现的右侧栏（会话晚建好）自己播一遍长出来的动画
    @Entry var hgRailEnterAt: Date? = nil
    /// 推荐是不是当前选中的 tab（TabView 会把没选中的页也挂着，不能靠 onAppear 判断）
    @Entry var hgFeedFront = false
}

enum HGRootTab: String, CaseIterable, Hashable {
    // 搜索并进发现页顶部的搜索框
    // 顺序同奈飞：首页 / 推荐（片段）/ 我的
    // 搜索收进标签栏胶囊（奈飞同款：首页 / 推荐 / 搜索 / 我的）
    case discover = "发现", feed = "推荐", search = "搜索", mine = "我的"
    var icon: String {
        switch self {
        case .feed: "play.rectangle"
        case .discover: "square.grid.2x2"
        case .search: "magnifyingglass"
        case .mine: "person"
        }
    }
}

struct HGRootView: View {
    @State private var demo: HGPlayerRequest?
    @State private var router = HGRootRouter.shared
    @State private var storageDemo = false
    /// 启动检查到的新版本（关掉 / 去更新后这个版本不再自动弹）
    @State private var launchUpdate: HGUpdate?

    var body: some View {
        // 单页 App：启动直接进推荐视频流，搜索 / 我的入口在推荐页顶部
        NavigationStack {
            HGFeedView()
                .environment(\.hgFeedFront, true)
                .background(HGTheme.background)
                .navigationDestination(for: HGSeries.self) { HGDetailView(series: $0) }
                .navigationDestination(for: HGReviewsRoute.self) { HGReviewsScreen(seriesID: $0.seriesID, title: $0.title) }
        }
        .fullScreenCover(item: $router.player) { HGPlayerScreen(request: $0) }
        .fullScreenCover(isPresented: $router.scanning) {
            // 扫一扫（全局）：扫完分流到 连接遥控器 / 剧详情
            ZStack(alignment: .topTrailing) {
                HGQRScanner { text in
                    router.scanning = false
                    Task { try? await Task.sleep(for: .milliseconds(400)); await router.handle(text) }
                }
                .ignoresSafeArea()
                Button { router.scanning = false } label: {
                    Image(systemName: "xmark").font(.headline).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
                }
                .padding(20)
                .accessibilityIdentifier("hg.scan.close")
            }
        }
        .sheet(item: $router.remote) { r in
            NavigationStack { HGTVRemoteView(initialScan: r.scanned) }.presentationDetents([.large])
        }
        .sheet(item: $router.detail) { s in
            NavigationStack { HGDetailView(series: s) }.presentationDetents([.large])
        }
        .alert(router.scanNote ?? "", isPresented: Binding(get: { router.scanNote != nil }, set: { if !$0 { router.scanNote = nil } })) { Button("好") {} }
        .task { _ = try? await HGAPI.accountStatus() }
        // 我的反馈：打开 App 拉一次处理进度（有进行中的反馈才请求）
        .task { try? await Task.sleep(for: .seconds(8)); await FCFeedbackStore.shared.refresh() }
        .task {
            // 登录保活：一天碰一次官网账号接口，续期的 cookie 写回钥匙串（会话过期才登出）
            try? await Task.sleep(for: .seconds(5))
            let last = UserDefaults.standard.double(forKey: "hg.account.beat")
            if Date().timeIntervalSince1970 - last > 20 * 3600 {
                await HGAPI.keepAlive()
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "hg.account.beat")
                _ = try? await HGAPI.accountStatus()   // 会话过期被登出：库切回游客
            }
        }
        .task {
            // 等首屏稳定再查，不跟推荐流抢网络
            try? await Task.sleep(for: .seconds(3))
            launchUpdate = await HGUpdateChecker.checkAtLaunch()
        }
        .sheet(item: $launchUpdate, onDismiss: nil) { u in
            HGUpdateSheet(update: u)
                .onDisappear { HGUpdateChecker.dismiss(u) }
        }
        #if DEBUG
        .task {
            // 测试：模拟长按图标快捷菜单
            if let sc = ProcessInfo.processInfo.environment["HG_SHORTCUT"] {
                try? await Task.sleep(for: .seconds(1)); HGShortcut.perform(sc)
            }
            // 测试：模拟扫到一段内容
            if let t = ProcessInfo.processInfo.environment["HG_FAKE_SCAN"] {
                try? await Task.sleep(for: .seconds(1)); await router.handle(t)
            }
        }
        .onAppear {
            if ProcessInfo.processInfo.environment["HG_DEMO_STORAGE"] == "1" {
                Task { try? await Task.sleep(for: .seconds(25)); storageDemo = true }
            }
            // 测试：往观看记录 / 收藏里塞 N 部热播剧
            if let n = Int(ProcessInfo.processInfo.environment["HG_DEMO_LIBRARY"] ?? "") {
                Task {
                    guard let page = try? await HGAPI.browse(.hot, page: 1) else { return }
                    for s in page.results.prefix(n) {
                        HGLibrary.shared.record(s, episode: 2, position: 30)
                        if !HGLibrary.shared.isFavorite(s.id) { HGLibrary.shared.toggleFavorite(s) }
                    }
                }
            }
            if let m = ProcessInfo.processInfo.environment["HG_DEMO_MINIMAL"] { UserDefaults.standard.set(m == "1", forKey: "hg.minimal") }
            // 真机验收：写回官方账号（收藏 / 点赞 / 进度）各走一遍
            if let sid = ProcessInfo.processInfo.environment["HG_DEMO_SYNC"] {
                Task {
                    guard (try? await HGAPI.accountStatus())?.signedIn == true else { HGTrace.log("synctest 未登录"); return }
                    guard let d = try? await HGAPI.detail(sid), let ep = d.episodes.first else { HGTrace.log("synctest 详情失败"); return }
                    let before = ((try? await HGAPI.cloudFavorites()) ?? []).contains { $0.series_id == sid }
                    HGTrace.log("synctest 收藏前=\(before)")
                    await HGAPI.syncFavorite(sid, add: !before)
                    let mid = ((try? await HGAPI.cloudFavorites()) ?? []).contains { $0.series_id == sid }
                    HGTrace.log("synctest 收藏切换后=\(mid)")
                    await HGAPI.syncFavorite(sid, add: before)
                    await HGAPI.syncLike(sid, vid: ep.vid, like: true)
                    await HGAPI.syncLike(sid, vid: ep.vid, like: false)
                    await HGAPI.syncProgress(sid, vid: ep.vid, index: 0, positionMs: 12_000)
                    let h = ((try? await HGAPI.cloudHistoryAll()) ?? []).first { $0.series_id == sid }
                    HGTrace.log("synctest 历史=\(h.map { "第\($0.vid_index)集 \(Int($0.currentTime))s" } ?? "无")")
                }
            }
        }
        // 真机验收用：devicectl 带 HG_DEMO_SERIES 启动直接进播放页
        .task {
            guard let sid = ProcessInfo.processInfo.environment["HG_DEMO_SERIES"],
                  let d = try? await HGAPI.detail(sid) else { return }
            let ep = Int(ProcessInfo.processInfo.environment["HG_DEMO_EP"] ?? "1") ?? 1
            let s = HGSeries(series_id: d.series_id, series_title: d.series_title, cover: d.cover,
                             episode_count: d.episodes.count, description: d.description)
            let at = Double(ProcessInfo.processInfo.environment["HG_DEMO_AT"] ?? "0") ?? 0
            demo = HGPlayerRequest(series: s, episodes: d.episodes, index: max(0, ep - 1), startAt: at)
        }
        .fullScreenCover(item: $demo) { HGPlayerScreen(request: $0) }
        .sheet(isPresented: $storageDemo) { NavigationStack { DYStorageScreen() } }
        #endif
    }
}


extension View {
    /// 各页的「播放」交给根上的播放页弹出（见 HGRootRouter.player）
    func hgPresentsPlayer(_ request: Binding<HGPlayerRequest?>) -> some View {
        onChange(of: request.wrappedValue?.id) { _, id in
            guard id != nil, let r = request.wrappedValue else { return }
            HGRootRouter.shared.player = r
            request.wrappedValue = nil
        }
    }
}
