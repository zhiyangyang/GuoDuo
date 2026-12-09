import SwiftUI

final class HGAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        // 普通 iPhone：播放页在屏上时跟重力感应横竖转，其他页面竖屏；iPad 不限制。
        if UIDevice.current.userInterfaceIdiom == .pad { return .all }
        // iPhone：播放页在屏上时可横屏，其余页面竖屏；iPad 不限制
        if HGOrientation.allowLandscape || HGOrientation.followsSensor { return [.portrait, .landscapeLeft, .landscapeRight] }
        return .portrait
    }
}

@main
struct HongGuoApp: App {
    @UIApplicationDelegateAdaptor(HGAppDelegate.self) private var appDelegate
    @AppStorage(HGAppearance.key) private var appearance = HGAppearance.system.rawValue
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

/// 根级播放路由：播放页挂在根上，避免转屏 / 页面重建时把播放器跟着拆掉
@MainActor @Observable final class HGRootRouter {
    static let shared = HGRootRouter()
    var player: HGPlayerRequest?
}

extension EnvironmentValues {
    /// 推荐是不是当前选中的 tab（TabView 会把没选中的页也挂着，不能靠 onAppear 判断）
    @Entry var hgFeedFront = false
    /// 当前页面承载的播放器：由 HGPlayerHost 提供，播放画面从右侧滑入
    @Entry var hgPresentPlayer: (HGPlayerRequest) -> Void = { _ in }
}

struct HGRootView: View {
    @State private var demo: HGPlayerRequest?
    @State private var router = HGRootRouter.shared
    @State private var storageDemo = false

    var body: some View {
        // 单页 App：启动直接进推荐视频流，搜索 / 我的入口在推荐页顶部
        HGPlayerHost {
            NavigationStack {
                HGFeedView()
                    .environment(\.hgFeedFront, true)
                    .background(HGTheme.background)
                    .navigationDestination(for: HGSeries.self) { HGDetailView(series: $0) }
            }
        }
        .fullScreenCover(item: $router.player) { HGPlayerScreen(request: $0) }
        .task { _ = try? await HGAPI.accountStatus() }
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
        #if DEBUG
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


/// 当前页面（根 / 搜索 / 我的）的播放器承载：播放画面从右侧滑入，盖住导航栏和页面，
/// 页面本身不移动；关闭滑回右侧。
struct HGPlayerHost<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var request: HGPlayerRequest?

    var body: some View {
        ZStack {
            content.environment(\.hgPresentPlayer, present)
            if let r = request {
                HGPlayerScreen(request: r, onClose: close)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
                    .zIndex(20)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(HGPlayerPaneMotion.open, value: request?.id)
    }

    private func present(_ r: HGPlayerRequest) {
        withAnimation(HGPlayerPaneMotion.open) { request = r }
    }

    private func close() {
        withAnimation(HGPlayerPaneMotion.open) { request = nil }
    }
}

extension View {
    /// 各页的「播放」交给当前页面的 HGPlayerHost：从右侧滑入，关闭滑回右侧。
    func hgPresentsPlayer(_ request: Binding<HGPlayerRequest?>) -> some View {
        modifier(HGPlayerRequestPresenter(request: request))
    }
}

private struct HGPlayerRequestPresenter: ViewModifier {
    @Binding var request: HGPlayerRequest?
    @Environment(\.hgPresentPlayer) private var present

    func body(content: Content) -> some View {
        content.onChange(of: request?.id) { _, id in
            guard id != nil, let r = request else { return }
            request = nil
            present(r)
        }
    }
}
