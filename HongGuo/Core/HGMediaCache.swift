import Foundation

/// 每集一个 HGProgressive（见 HGStream.swift）：边下边解密写进 episodes/<vid>.mp4.part，下完改名 <vid>.mp4。
/// 播放器拿 stream(for:) 边下边播；预下 / 推荐存货 / 海报等用 file(for:) 等整集落地。同一集只下一遍。
/// 总缓存 1GB + 80 集防呆；推荐和播放各自 pin 自己的窗口，淘汰时优先删历史缓存。
actor HGMediaCache {
    static let shared = HGMediaCache()

    enum Phase: Equatable { case resolving, downloading(Double), decrypting }

    /// 能开播了：stream = 交给 HGStreamLoader 边下边播；file = 本地已经有整集
    enum Playable { case stream(HGProgressive), file(URL) }

    private let dir: URL
    private var inflight: [String: HGProgressive] = [:]
    /// 已完成的整集，按最近使用时间从旧到新
    private var order: [String] = []
    private var sizes: [String: Int64] = [:]
    private var totalBytes: Int64 = 0

    /// 整个 App 的视频缓存上限：1GB + 80 集防呆
    private let maxBytes: Int64 = 1024 * 1024 * 1024
    private let maxCount = 80
    /// 推荐窗口：当前 + 后 8 部
    private let feedPinLimit = 9
    /// 播放窗口：当前 + 后 2 + 上一集
    private let playbackPinLimit = 4

    private var feedPins: [String] = []
    private var playbackPins: [String] = []
    private var playbackOwner: UUID?
    /// 正在投到电视的那集：手机接着刷别的时不能被淘汰（电视还在从手机上拉）
    private var castPin: String?
    /// 后台整集预下的任务：暂停 / 降并发时只取消这些，不影响播放中的流
    private var backgroundJobs: Set<String> = []

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.allowsExpensiveNetworkAccess = true
        c.timeoutIntervalForResource = 300
        c.httpCookieAcceptPolicy = .never
        return URLSession(configuration: c)
    }()

    init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("episodes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fm = FileManager.default

        // 缓存格式代号：换了出片方式（如绿果核心改过 HEVC 等级标注）时整目录清一次，避免旧的坏文件只出声音
        let gen = "lvcore-2", genKey = "hg.episodeCacheGen"
        if UserDefaults.standard.string(forKey: genKey) != gen {
            for f in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: f) }
            UserDefaults.standard.set(gen, forKey: genKey)
        }

        var files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
        // 半截文件留不到下次启动；对应的清晰度记录一起清掉
        for f in files where f.pathExtension == "part" {
            try? fm.removeItem(at: f)
            try? fm.removeItem(at: Self.tierURL(f))
        }
        files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
        let mp4s = files.filter { $0.pathExtension == "mp4" }
        let mp4IDs = Set(mp4s.map { $0.deletingPathExtension().lastPathComponent })
        // .part 被清掉后可能留下孤儿 .q
        for f in files where f.pathExtension == "q" && !mp4IDs.contains(f.deletingPathExtension().lastPathComponent) {
            try? fm.removeItem(at: f)
        }

        order = mp4s.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a < b
        }.map { $0.deletingPathExtension().lastPathComponent }
        for f in mp4s {
            let vid = f.deletingPathExtension().lastPathComponent
            let n = Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            sizes[vid] = n
            totalBytes += n
        }
        // 启动时按 1GB / 80 集清一次（这时还没有 pin，直接删最旧的）
        while order.count > maxCount || totalBytes > maxBytes, let vid = order.first {
            order.removeFirst()
            let t = dir.appendingPathComponent("\(vid).mp4")
            if let n = sizes.removeValue(forKey: vid) { totalBytes -= n }
            try? fm.removeItem(at: t)
            try? fm.removeItem(at: Self.tierURL(t))
        }
    }

    /// 同步判断（不进 actor）：推荐存货恢复时用
    nonisolated static func hasFile(_ vid: String) -> Bool {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("episodes", isDirectory: true)
        return FileManager.default.fileExists(atPath: d.appendingPathComponent("\(vid).mp4").path)
    }

    /// 每集旁边的清晰度记录：<vid>.q（这集下的是哪一档、一共有哪些档）
    nonisolated static func tierURL(_ mp4: URL) -> URL { mp4.deletingPathExtension().appendingPathExtension("q") }
    nonisolated static func tierInfo(_ vid: String) -> HGTierInfo? {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("episodes", isDirectory: true)
        guard let data = try? Data(contentsOf: tierURL(d.appendingPathComponent("\(vid).mp4"))) else { return nil }
        return try? JSONDecoder().decode(HGTierInfo.self, from: data)
    }

    /// 缓存的这集不是现在要的清晰度：选了固定档位、而缓存的档位跟它该放的不一样（没记录的老缓存也算）。
    /// 自动档不因网速变化重下，缓存的就用
    private func isStale(_ vid: String) -> Bool {
        let pref = HGQuality.current
        guard pref != .auto else { return false }
        guard let info = Self.tierInfo(vid) else { return true }
        return info.wanted(pref).map { $0 != info.chosen } ?? false
    }

    // MARK: - pin

    /// 推荐窗口：当前 + 后 8 部。没下完的也先占 pin，整集落地后自然受保护。
    func setFeedPins(_ vids: [String]) {
        var seen = Set<String>()
        feedPins = vids.filter { seen.insert($0).inserted }.prefix(feedPinLimit).map { $0 }
        enforceBudget()
    }

    /// 播放窗口：当前 + 后 2 + 上一集。owner 防止旧会话 stop 时把新会话的 pin 清掉。
    func setPlaybackPins(_ vids: [String], owner: UUID) {
        playbackOwner = owner
        var seen = Set<String>()
        playbackPins = vids.filter { seen.insert($0).inserted }.prefix(playbackPinLimit).map { $0 }
        enforceBudget()
    }

    func clearPlaybackPins(owner: UUID) {
        guard playbackOwner == owner else { return }
        playbackPins = []
        playbackOwner = nil
        enforceBudget()
    }

    /// 正在投到电视的那集：淘汰时跳过
    func setCastPin(_ vid: String?) {
        castPin = vid
        enforceBudget()
    }

    private func isProtected(_ vid: String) -> Bool {
        feedPins.contains(vid) || playbackPins.contains(vid) || castPin == vid
    }

    // MARK: - 清理

    private func remove(_ vid: String) {
        let t = dir.appendingPathComponent("\(vid).mp4")
        for u in [t, t.appendingPathExtension("part"), Self.tierURL(t)] { try? FileManager.default.removeItem(at: u) }
        if let n = sizes.removeValue(forKey: vid) { totalBytes -= n }
        order.removeAll { $0 == vid }
        feedPins.removeAll { $0 == vid }
        playbackPins.removeAll { $0 == vid }
        if castPin == vid { castPin = nil }
    }

    /// 超过 1GB / 80 集就淘汰：先普通历史，再推荐窗口尾部，最后播放窗口的上一集。
    /// 当前 / 下一集 / 投屏中的集不主动删；实在超了允许临时超一点。
    private func enforceBudget() {
        while order.count > maxCount || totalBytes > maxBytes {
            if let i = order.firstIndex(where: { !isProtected($0) }) {
                let vid = order[i]
                HGTrace.log("cache 淘汰 \(vid)（1GB / 80 集上限）")
                remove(vid)
                continue
            }
            if let v = feedPins.last(where: { !playbackPins.contains($0) && $0 != castPin }) {
                feedPins.removeAll { $0 == v }
                remove(v)
                continue
            }
            if playbackPins.count > 1, let v = playbackPins.last, v != castPin {
                playbackPins.removeLast()
                remove(v)
                continue
            }
            break
        }
    }

    /// 换清晰度：停掉这集在下的、删掉缓存，下次播放按新档位重取。正在投屏的那集不动（电视还在拉）
    func invalidate(_ vid: String) -> Bool {
        guard vid != castPin else { return false }
        inflight.removeValue(forKey: vid)?.cancel()
        backgroundJobs.remove(vid)
        remove(vid)
        return true
    }

    // MARK: - 下载

    private func job(_ vid: String, source: HGSource?, progress: (@Sendable (Phase) -> Void)?) -> HGProgressive {
        if let p = inflight[vid] {
            // 清晰度设置改过：按旧设置在下的不要了（自动档照用）
            if p.pref == HGQuality.current || HGQuality.current == .auto { p.addProgress(progress); return p }
            HGTrace.log("cache \(vid) 清晰度改了（\(p.pref.title) → \(HGQuality.current.title)），重下")
            inflight[vid] = nil; p.cancel()
        }
        let p = HGProgressive(vid: vid, target: dir.appendingPathComponent("\(vid).mp4"), session: session) { [weak self] ok in
            Task { await self?.done(vid, ok: ok) }
        }
        p.addProgress(progress)
        inflight[vid] = p
        p.start(source: source)
        return p
    }

    private func done(_ vid: String, ok: Bool) {
        // 只清已结束的那个任务：换清晰度时旧任务被取消、新任务已经顶上，别把新的清掉
        if inflight[vid]?.settled == true { inflight[vid] = nil }
        backgroundJobs.remove(vid)
        if ok {
            touch(vid)
        } else if inflight[vid] == nil {
            // 没有新任务顶上：失败 / 取消留下的 .part 不再等下次启动
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(vid).mp4.part"))
            enforceBudget()
        }
    }

    /// 播放用：文件头一到就能开播，不等整集
    func stream(for vid: String, source: HGSource? = nil, progress: (@Sendable (Phase) -> Void)? = nil) async throws -> Playable {
        backgroundJobs.remove(vid)   // 播放 / 预热的这集不再算后台预下，暂停时不能取消
        let target = dir.appendingPathComponent("\(vid).mp4")
        if FileManager.default.fileExists(atPath: target.path) {
            if isStale(vid) { HGTrace.log("cache \(vid) 缓存清晰度不符，按 \(HGQuality.current.title) 重下"); remove(vid) }
            else { touch(vid); return .file(target) }
        }
        let p = job(vid, source: source, progress: progress)
        switch try await p.ready() {
        case .stream: return .stream(p)
        case .file(let u): return .file(u)
        }
    }

    /// 等整集落地（离线、投屏、海报等前台用途）
    func file(for vid: String, source: HGSource? = nil, progress: (@Sendable (Phase) -> Void)? = nil) async throws -> URL {
        backgroundJobs.remove(vid)
        let target = dir.appendingPathComponent("\(vid).mp4")
        if FileManager.default.fileExists(atPath: target.path) {
            if isStale(vid) { remove(vid) } else { touch(vid); return target }
        }
        let p = job(vid, source: source, progress: progress)
        let url = try await p.finishedFile()
        touch(vid)
        return url
    }

    /// 推荐流后台整集预下：可取消、不占播放的前台优先级
    @discardableResult
    func prefetch(_ vid: String, source: HGSource? = nil) async -> URL? {
        let target = dir.appendingPathComponent("\(vid).mp4")
        if FileManager.default.fileExists(atPath: target.path) {
            if isStale(vid) { remove(vid) } else { touch(vid); return target }
        }
        if let p = inflight[vid] {
            return try? await p.finishedFile()
        }
        let p = job(vid, source: source, progress: nil)
        backgroundJobs.insert(vid)
        defer { backgroundJobs.remove(vid) }
        let url = await withTaskCancellationHandler(operation: {
            try? await p.finishedFile()
        }, onCancel: {
            Task { await self.cancelBackground(vid) }
        })
        if let url { touch(vid) }
        return url
    }

    private func cancelBackground(_ vid: String) {
        guard backgroundJobs.contains(vid) else { return }
        inflight[vid]?.cancel()
        backgroundJobs.remove(vid)
    }

    /// 暂停 / 降低推荐预下并发：取消不在 keep 里的后台任务。播放中的流已经提前移出 backgroundJobs，不会被误伤。
    func cancelBackgroundPrefetches(except keep: Set<String> = []) {
        let jobs = backgroundJobs
        for vid in jobs where !keep.contains(vid) {
            inflight[vid]?.cancel()
            backgroundJobs.remove(vid)
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(vid).mp4.part"))
        }
        enforceBudget()
    }

    /// 储存空间页「清理缓存」：停掉在下的、删掉整集缓存目录重建（正在播放的那集 AVPlayer 已打开文件句柄，照常播完）
    func clearForStorage() -> Bool {
        inflight.values.forEach { $0.cancel() }
        inflight.removeAll()
        backgroundJobs.removeAll()
        order.removeAll()
        sizes.removeAll()
        totalBytes = 0
        feedPins.removeAll()
        playbackPins.removeAll()
        playbackOwner = nil
        castPin = nil
        let ok = DYStorageFiles.resetCacheDirectory(dir)
        return ok && DYStorageFiles.removeVideoWork()
    }

    private func touch(_ vid: String) {
        let target = dir.appendingPathComponent("\(vid).mp4")
        guard FileManager.default.fileExists(atPath: target.path) else { return }
        if sizes[vid] == nil {
            let n = Int64((try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            sizes[vid] = n
            totalBytes += n
        }
        order.removeAll { $0 == vid }
        order.append(vid)
        // 把访问时间写回文件：重启后按真实最近使用恢复 LRU，而不是按下载完成时间
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
        enforceBudget()
    }

    /// 已经下好解密的本地文件（不触发下载）
    func cachedFile(_ vid: String) -> URL? {
        let u = dir.appendingPathComponent("\(vid).mp4")
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    /// 调试 / 缓存管理页：当前整集数和占用字节
    func usage() -> (count: Int, bytes: Int64) { (order.count, totalBytes) }
}
