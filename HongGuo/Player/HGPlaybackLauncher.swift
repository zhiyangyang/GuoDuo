import Foundation

/// 统一的「剧 + 详情 → 播放请求」入口。
/// 搜索 / 我的 / 详情 / 推荐流都走这里，避免每处各补一遍 cover / description / episode_count，
/// 也避免某处漏 clamp 旧进度导致越界。
enum HGPlaybackLauncher {
    /// 详情补全剧字段：详情有集数时以详情为准；封面 / 简介只在原值为空时补。
    static func merge(_ series: HGSeries, merging detail: HGDetail) -> HGSeries {
        var s = series
        s.episode_count = detail.episodes.count
        if (s.cover ?? "").isEmpty { s.cover = detail.cover }
        if (s.description ?? "").isEmpty { s.description = detail.description }
        return s
    }

    static func request(series: HGSeries, detail: HGDetail, index: Int, startAt: Double = 0) -> HGPlayerRequest {
        HGPlayerRequest(series: merge(series, merging: detail), episodes: detail.episodes,
                        index: index, startAt: startAt)
    }

    static func request(series: HGSeries, detail: HGDetail, progress: HGLibrary.Progress?) -> HGPlayerRequest {
        request(series: series, detail: detail, index: progress?.episodeIndex ?? 0, startAt: progress?.position ?? 0)
    }

    /// 云端记录用分集 vid 精确定位；找不到时按记录里的集序号回退，绝不把进度套到第 1 集。
    static func request(series: HGSeries, detail: HGDetail, episodeID: String?, fallbackIndex: Int, startAt: Double) -> HGPlayerRequest {
        let byVid = episodeID.flatMap { id in detail.episodes.firstIndex { $0.vid == id } }
        let exact = byVid != nil || episodeID?.isEmpty == true
        let index = byVid ?? (fallbackIndex > 0 ? fallbackIndex - 1 : 0)
        return request(series: series, detail: detail, index: index, startAt: exact ? startAt : 0)
    }
}
