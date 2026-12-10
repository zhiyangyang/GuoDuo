import Foundation

/// 观看进度写回官方账号：同一集 30 秒内只报一次，换集立刻报；
/// 用 actor 串行发送，避免“上一集晚到的请求覆盖下一集”的乱序。
actor HGProgressReporter {
    static let shared = HGProgressReporter()

    private struct Item {
        let sid: String
        let vid: String
        let index: Int
        let ms: Int
    }

    private var pending: Item?
    private var worker: Task<Void, Never>?
    private var last: (vid: String, index: Int, ms: Int, at: Date)?

    func report(sid: String, vid: String, index: Int, ms: Int, force: Bool) {
        guard !sid.isEmpty, !vid.isEmpty else { return }
        let now = Date()
        if let l = last {
            // 同一集同一位置（切集 / stop 的 force 上报）不重复打接口。
            if l.vid == vid, l.index == index, abs(l.ms - ms) < 1_000, now.timeIntervalSince(l.at) < 3 { return }
            if !force, l.vid == vid, now.timeIntervalSince(l.at) < 30 { return }
        }
        pending = Item(sid: sid, vid: vid, index: index, ms: ms)
        guard worker == nil else { return }
        worker = Task { [weak self] in await self?.drain() }
    }

    private func drain() async {
        while let p = pending {
            pending = nil
            last = (p.vid, p.index, p.ms, Date())
            await HGAPI.syncProgress(p.sid, vid: p.vid, index: p.index, positionMs: p.ms)
        }
        worker = nil
    }
}
