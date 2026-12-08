import Foundation
import Openhongguo

/// 用 openhongguo 的匿名 SDK 读官方 App 的统计。
/// 它使用较新的设备档案 / 签名，能拿到旧 JS 统计接口返回 110001 的剧集数据。
/// 只用于统计，不替换现有的详情 / 取源 / 弹幕链路。
actor OHGStats {
    static let shared = OHGStats()

    private var client: OpenhongguoClient?
    private var cache: [String: (stats: HGSeriesStats, at: Date)] = [:]
    private let ttl: TimeInterval = 300
    private var lastRequest = Date.distantPast
    private let minGap: TimeInterval = 0.8

    private func getClient() throws -> OpenhongguoClient {
        if let client { return client }
        let c = try OpenhongguoClient.create()
        client = c
        return c
    }

    private func throttle() async throws {
        let gap = minGap - Date().timeIntervalSince(lastRequest)
        if gap > 0 { try await Task.sleep(for: .milliseconds(Int(gap * 1000))) }
        try Task.checkCancellation()
        lastRequest = Date()
    }

    func stats(series: String) async throws -> HGSeriesStats {
        if let hit = cache[series], Date().timeIntervalSince(hit.at) < ttl {
            return hit.stats
        }
        try await throttle()
        let c = try getClient()
        let details = try await c.getSeriesBatch([series])
        guard let detail = details.first, let s = detail.series else {
            throw HGError.message("openhongguo 没有返回统计")
        }
        let episodes = detail.episodes.map {
            HGEpisodeStat(vid: $0.id, comments: $0.commentCount, likes: $0.diggCount)
        }
        let stats = HGSeriesStats(follows: s.followCount, plays: s.playCount, episodes: episodes)
        cache[series] = (stats, Date())
        return stats
    }

    /// 多季信息：openhongguo 的 album 接口对各季都能返回（含未上线季）
    func seasons(series: String) async throws -> [HGSeason] {
        try await throttle()
        let c = try getClient()
        let album = try await c.seasons(series)
        return album.seasons.map {
            HGSeason(season: $0.index, series_id: $0.seriesId, series_title: $0.title,
                     cover: $0.coverUrl, episode_count: $0.episodeCount)
        }.sorted { $0.season < $1.season }
    }
}
