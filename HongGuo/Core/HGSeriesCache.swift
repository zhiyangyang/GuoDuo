import Foundation

/// 剧信息 / 季列表 / 详情的内存缓存。
/// 详情面板每次打开都会重建，命中缓存时季信息和集数立即出现；同一部剧的并发请求会合并。
/// 播放页在开播后调用 `prefetch` 预热，第一次点剧名也不用等网络。
@MainActor
final class HGSeriesCache {
    static let shared = HGSeriesCache()

    private struct Entry<T> {
        let value: T
        let at: Date
    }

    /// 详情一般不会在十分钟内变；季列表 / 剧信息同理
    private let ttl: TimeInterval = 600
    /// 同一部剧预热过的冷却时间，避免推荐流来回滑时重复请求
    private let prefetchCooldown: TimeInterval = 120

    private var infos: [String: Entry<HGSeriesInfo>] = [:]
    private var seasonLists: [String: Entry<[HGSeason]>] = [:]
    private var details: [String: Entry<HGDetail>] = [:]
    private var infoTasks: [String: Task<HGSeriesInfo, Error>] = [:]
    private var seasonTasks: [String: Task<[HGSeason], Error>] = [:]
    private var detailTasks: [String: Task<HGDetail, Error>] = [:]
    private var lastPrefetch: [String: Date] = [:]

    private init() {}

    private func fresh<T>(_ entry: Entry<T>?) -> T? {
        guard let entry, Date().timeIntervalSince(entry.at) < ttl else { return nil }
        return entry.value
    }

    // MARK: - 同步读（首帧直接用）

    func cachedInfo(_ sid: String) -> HGSeriesInfo? { fresh(infos[sid]) }

    func cachedSeasons(_ sid: String) -> [HGSeason]? {
        guard let list = fresh(seasonLists[sid]), !list.isEmpty else { return nil }
        return list
    }

    func cachedDetail(_ sid: String) -> HGDetail? { fresh(details[sid]) }

    // MARK: - 异步取（并发合并）

    func info(_ sid: String) async throws -> HGSeriesInfo {
        if let hit = cachedInfo(sid) { return hit }
        if let task = infoTasks[sid] { return try await task.value }

        let task = Task { try await HGAPI.seriesInfo(sid) }
        infoTasks[sid] = task
        do {
            let value = try await task.value
            infos[sid] = Entry(value: value, at: Date())
            infoTasks[sid] = nil
            return value
        } catch {
            infoTasks[sid] = nil
            throw error
        }
    }

    func seasons(_ sid: String) async throws -> [HGSeason] {
        if let hit = cachedSeasons(sid) { return hit }
        if let task = seasonTasks[sid] { return try await task.value }

        let task = Task { () throws -> [HGSeason] in
            // 不带 album 的季接口和 seriesInfo 并发：谁先回可用数据先用
            async let fastRequest: HGSeasons? = try? HGAPI.seasons(sid, album: nil)
            let info = try? await self.info(sid)
            var list = (await fastRequest)?.results ?? []

            // 带 album 的接口更全（含未上线季）
            if list.count <= 1, let album = info?.album, !album.isEmpty,
               let s = try? await HGAPI.seasons(sid, album: album), !s.results.isEmpty {
                list = s.results
            }
            if list.count <= 1, let s = try? await LVCore.shared.seasons(sid), !s.isEmpty {
                list = s
            }
            if list.count <= 1, let s = try? await OHGStats.shared.seasons(series: sid), !s.isEmpty {
                list = s
            }
            list.sort { $0.season < $1.season }
            return list
        }
        seasonTasks[sid] = task
        do {
            let value = try await task.value
            if !value.isEmpty { seasonLists[sid] = Entry(value: value, at: Date()) }
            seasonTasks[sid] = nil
            return value
        } catch {
            seasonTasks[sid] = nil
            throw error
        }
    }

    func detail(_ sid: String) async throws -> HGDetail {
        if let hit = cachedDetail(sid) { return hit }
        if let task = detailTasks[sid] { return try await task.value }

        let task = Task { try await HGAPI.detail(sid) }
        detailTasks[sid] = task
        do {
            let value = try await task.value
            details[sid] = Entry(value: value, at: Date())
            detailTasks[sid] = nil
            return value
        } catch {
            detailTasks[sid] = nil
            throw error
        }
    }

    // MARK: - 播放页预热

    /// 当前剧的 seriesInfo + 季列表。已经有新鲜数据 / 最近预热过就直接跳过。
    func prefetch(_ sid: String) async {
        guard !sid.isEmpty else { return }
        if cachedInfo(sid) != nil, cachedSeasons(sid) != nil { return }
        if let last = lastPrefetch[sid], Date().timeIntervalSince(last) < prefetchCooldown { return }

        lastPrefetch[sid] = Date()
        _ = try? await info(sid)
        _ = try? await seasons(sid)
    }
}
