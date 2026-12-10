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

    /// 详情含整部剧集列表，不能无限缓存：超过上限按最近使用时间淘汰。
    private func trim<T>(_ dict: inout [String: Entry<T>], limit: Int = 100) {
        guard dict.count > limit else { return }
        let keep = dict.sorted { $0.value.at > $1.value.at }.prefix(limit).map(\.key)
        dict = dict.filter { keep.contains($0.key) }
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
            trim(&infos)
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
            if !value.isEmpty { seasonLists[sid] = Entry(value: value, at: Date()); trim(&seasonLists) }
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
            trim(&details, limit: 60)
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

/// 只允许 continuation 完成一次（LVCore 不响应取消，超时和结果可能同时回来）。
private final class HGSeriesOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func take() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
}

extension HGSeriesCache {
    /// 当前季之后的各季（含还没有分集的）：自动接季用。
    /// 可播的下一季先走原生核心；原生核心不含待上线季时，再用 JS 详情 + 季接口重试。
    func laterSeasons(_ sid: String, tries: Int = 6) async -> [HGSeason]? {
        var native: [HGSeason]?
        do {
            // LVCore 不响应取消：两个独立任务谁先到用谁，最多等 8 秒。
            let list: [HGSeason] = try await withCheckedThrowingContinuation { cont in
                let once = HGSeriesOnce()
                Task { do { let l = try await LVCore.shared.seasons(sid); if once.take() { cont.resume(returning: l) } }
                       catch { if once.take() { cont.resume(throwing: error) } } }
                Task { try? await Task.sleep(for: .seconds(8)); if once.take() { cont.resume(throwing: HGError.message("超时")) } }
            }
            if let now = list.first(where: { $0.series_id == sid })?.season {
                native = list.filter { $0.season > now && $0.series_id != sid }.sorted { $0.season < $1.season }
            } else if list.isEmpty {
                native = []
            }
        } catch {
            HGTrace.log("player 下一季：原生核心失败 \(error.localizedDescription)")
        }
        if let native, native.contains(where: { ($0.episode_count ?? 0) > 0 }) { return native }
        for n in 0..<tries {
            if Task.isCancelled { break }
            if n > 0 { try? await Task.sleep(for: .seconds(3)) }
            guard let info = try? await HGAPI.seriesInfo(sid) else { continue }
            guard let album = info.album else { return native ?? [] }
            guard let list = try? await HGAPI.seasons(sid, album: album).results else { continue }
            let now = list.first { $0.series_id == sid }?.season ?? info.season ?? 0
            guard list.count > 1, now > 0 else { return native ?? [] }
            return list.filter { $0.season > now && $0.series_id != sid }.sorted { $0.season < $1.season }
        }
        HGTrace.log("player 下一季：JS 查季失败")
        return native
    }
}
