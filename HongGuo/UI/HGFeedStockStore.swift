import Foundation

/// 推荐存货的磁盘读写：只做 JSON 编解码 / 文件存在性过滤，不碰 UI 状态。
/// 独立 actor，避免把几百部完整详情的编码 / stat 放在主线程或 HGFeedModel 里。
actor HGFeedStockStore {
    static let shared = HGFeedStockStore()
    nonisolated static let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("hg-feed-stock.json")

    func load() -> [HGFeedModel.Item]? {
        guard let data = try? Data(contentsOf: Self.url) else { return nil }
        return try? JSONDecoder().decode([HGFeedModel.Item].self, from: data)
    }

    func save(_ items: [HGFeedModel.Item], watched: Set<String>) {
        let stock = items.filter {
            !watched.contains("\($0.id)#\($0.index)") && HGMediaCache.hasFile($0.episode.vid)
        }
        guard let data = try? JSONEncoder().encode(stock) else { return }
        try? data.write(to: Self.url, options: .atomic)
    }
}
