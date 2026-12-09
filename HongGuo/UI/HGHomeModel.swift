import SwiftUI
import Observation

/// 搜索页的榜单数据源：热门搜索 / 为你推荐 / 榜单缓存。
/// 原先是奈飞式首页的 Model，首页下线后保留给搜索使用。
/// 启动时先读磁盘缓存，再按 TTL 后台刷新。
@MainActor @Observable final class HGHomeModel {
    static let shared = HGHomeModel()
    var zones: [HGRankZone] = []
    var rows: [String: [HGSeries]] = [:]
    var failed: Set<String> = []
    @ObservationIgnored private var inflight: Set<String> = []
    @ObservationIgnored private var loadedAt: [String: Date] = [:]
    @ObservationIgnored private var persistTask: Task<Void, Never>?

    /// 超过这个时间：先用旧内容显示，同时后台刷新
    private static let ttl: TimeInterval = 5 * 60
    private static let cacheVersion = 1
    private static let cacheURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("hg-home-cache.json")

    private struct CacheFile: Codable {
        let version: Int
        let savedAt: Date
        let rows: [String: [HGSeries]]
        let zones: [HGRankZone]
    }

    private init() {
        loadCache()
    }

    func load(_ zone: String, _ board: String, force: Bool = false) async {
        let k = "\(zone)|\(board)"
        let fresh = rows[k] != nil && Date().timeIntervalSince(loadedAt[k] ?? .distantPast) < Self.ttl
        guard force || !fresh, !inflight.contains(k) else { return }
        inflight.insert(k); defer { inflight.remove(k) }
        do {
            let r = try await HGAPI.rank(zone: zone, board: board, offset: 0, session: "")
            if let z = r.zones, !z.isEmpty { zones = z }
            rows[k] = r.results
            failed.remove(k)
            loadedAt[k] = Date()
            schedulePersist()
        } catch is CancellationError {
            // 切分区 / 下拉刷新取消旧请求：不算失败
        } catch {
            failed.insert(k)
        }
    }

    /// 这个榜是否已经有内容（内存或磁盘缓存都算）
    func hasHero(_ zone: String, _ board: String) -> Bool {
        rows["\(zone)|\(board)"] != nil
    }

    /// 热播榜前 10：海报左上角挂 TOP 10
    var top10: Set<String> { Set((rows["all|ranklist_hot_play_sc"] ?? []).prefix(10).map(\.id)) }

    // MARK: - 磁盘缓存

    private func loadCache() {
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let cache = try? JSONDecoder().decode(CacheFile.self, from: data),
              cache.version == Self.cacheVersion else { return }
        rows = cache.rows
            .mapValues { $0.filter { !$0.id.hasPrefix("xifan:") && !$0.id.hasPrefix("hema:") } }
            .filter { !$0.key.hasPrefix("xifan|") && !$0.key.hasPrefix("hema|") }
        zones = cache.zones
        for key in rows.keys { loadedAt[key] = cache.savedAt }
    }

    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.persistNow()
        }
    }

    private func persistNow() {
        // 控制缓存体积：只留最近更新的 80 个榜
        let keep = loadedAt.sorted { $0.value > $1.value }.prefix(80).map(\.key)
        let keepSet = Set(keep)
        rows = rows.filter { keepSet.contains($0.key) }
        loadedAt = loadedAt.filter { keepSet.contains($0.key) }
        let cache = CacheFile(version: Self.cacheVersion, savedAt: Date(), rows: rows, zones: zones)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: Self.cacheURL, options: .atomic)
    }
}
