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

    /// 整个 App 的视频缓存上限：1GB + 80 集防呆；`.part` 也算在预算里
    private let maxBytes: Int64 = 1024 * 1024 * 1024
    private let maxCount = 80
    /// 同时进行的整集下载上限（播放中的流除外，不会被这里取消）
    private let maxInflight = 5
    /// 推荐窗口：当前 + 后 8 部
    private let feedPinLimit = 9
    /// 播放窗口：当前 + 后 2 + 上一集
    private let playbackPinLimit = 4

    private var feedPins: [String] = []
    private var playbackPins: [String] = []
    private var playbackOwner: UUID?
    /// 后台整集预下的任务：暂停 / 降并发时只取消这些，不影响播放中的流
    private var backgroundJobs: Set<String> = []
    /// 当前有多少个播放会话在消费这集（当前集 / standby / prev / ahead）。归零且无 pin 时才允许取消下载。
    private var playbackConsumers: [String: Int] = [:]

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 30
        c.allowsExpensiveNetworkAccess = true
        c.timeoutIntervalForResource = 300
        c.httpCookieAcceptPolicy = .never
        return URLSession(configuration: c)
    }()

    private var bootstrapped = false

    init() {
        dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("episodes", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    /// 首次真正使用缓存时在 actor 上做目录扫描/清理；不要把 1GB 目录枚举放在创建单例的线程里。
    private func bootstrapIfNeeded() {
        guard !bootstrapped else { return }
        bootstrapped = true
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
    func setFeedPins(_ vids: [String]) async {
        bootstrapIfNeeded()
        var seen = Set<String>()
        feedPins = vids.filter { seen.insert($0).inserted }.prefix(feedPinLimit).map { $0 }
        enforceBudget()
    }

    /// 播放窗口：当前 + 后 2 + 上一集。owner 防止旧会话 stop 时把新会话的 pin 清掉。
    func setPlaybackPins(_ vids: [String], owner: UUID) async {
        bootstrapIfNeeded()
        playbackOwner = owner
        var seen = Set<String>()
        playbackPins = vids.filter { seen.insert($0).inserted }.prefix(playbackPinLimit).map { $0 }
        enforceBudget()
    }

    func clearPlaybackPins(owner: UUID) async {
        bootstrapIfNeeded()
        guard playbackOwner == owner else { return }
        playbackPins = []
        playbackOwner = nil
        enforceBudget()
    }

    private func isProtected(_ vid: String) -> Bool {
        feedPins.contains(vid) || playbackPins.contains(vid)
    }

    // MARK: - 清理

    private func remove(_ vid: String) {
        let t = dir.appendingPathComponent("\(vid).mp4")
        for u in [t, t.appendingPathExtension("part"), Self.tierURL(t)] { try? FileManager.default.removeItem(at: u) }
        if let n = sizes.removeValue(forKey: vid) { totalBytes -= n }
        order.removeAll { $0 == vid }
        feedPins.removeAll { $0 == vid }
        playbackPins.removeAll { $0 == vid }
    }

    /// 超过 1GB / 80 集就淘汰：先普通历史，再推荐窗口尾部，最后播放窗口的上一集。
    /// 当前 / 下一集不主动删；实在超了允许临时超一点。
    private func enforceBudget() {
        while order.count > maxCount || totalBytes > maxBytes {
            if let i = order.firstIndex(where: { !isProtected($0) }) {
                let vid = order[i]
                HGTrace.log("cache 淘汰 \(vid)（1GB / 80 集上限）")
                remove(vid)
                continue
            }
            if let v = feedPins.last(where: { !playbackPins.contains($0) }) {
                feedPins.removeAll { $0 == v }
                remove(v)
                continue
            }
            if playbackPins.count > 1, let v = playbackPins.last {
                playbackPins.removeLast()
                remove(v)
                continue
            }
            break
        }
    }

    /// 换清晰度：停掉这集在下的、删掉缓存，下次播放按新档位重取。
    func invalidate(_ vid: String) async -> Bool {
        bootstrapIfNeeded()
        inflight.removeValue(forKey: vid)?.cancel()
        backgroundJobs.remove(vid)
        playbackConsumers.removeValue(forKey: vid)
        remove(vid)
        return true
    }

    // MARK: - 下载

    private func partBytes() -> Int64 {
        var total: Int64 = 0
        for vid in inflight.keys {
            let part = dir.appendingPathComponent("\(vid).mp4.part")
            if let n = (try? part.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                total += Int64(n)
            }
        }
        return total
    }

    /// 在启动新下载前腾空间：`.part` 也计入 1GB 预算；优先取消后台预下，不动播放中的流。
    private func enforcePartBudget() {
        var parts = partBytes()
        while inflight.count > maxInflight || totalBytes + parts > maxBytes {
            guard let vid = backgroundJobs.first(where: { playbackConsumers[$0] == nil && !isProtected($0) }) else { break }
            HGTrace.log("cache 取消后台下载 \(vid)（.part 预算 \(maxBytes / 1024 / 1024)MB / \(maxInflight) 路）")
            cancelBackground(vid)
            parts = partBytes()
        }
    }

    private func job(_ vid: String, source: HGSource?, progress: (@Sendable (Phase) -> Void)?) -> HGProgressive {
        enforcePartBudget()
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
        // 新任务本身也会占一路；后台任务太多时立刻收掉最旧的后台预下。
        if inflight.count > maxInflight { enforcePartBudget() }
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
        bootstrapIfNeeded()
        backgroundJobs.remove(vid)   // 播放 / 预热的这集不再算后台预下，暂停时不能取消
        let target = dir.appendingPathComponent("\(vid).mp4")
        if FileManager.default.fileExists(atPath: target.path) {
            if isStale(vid) { HGTrace.log("cache \(vid) 缓存清晰度不符，按 \(HGQuality.current.title) 重下"); remove(vid) }
            else { touch(vid); return .file(target) }
        }
        guard !Task.isCancelled else { throw CancellationError() }
        let p = job(vid, source: source, progress: progress)
        playbackConsumers[vid, default: 0] += 1
        // 取消发生在 job 创建前/创建的瞬间：不要留下没人消费的下载。
        if Task.isCancelled { releasePlayback(vid); throw CancellationError() }
        do {
            switch try await p.ready() {
            case .stream: return .stream(p)
            case .file(let u): return .file(u)
            }
        } catch {
            releasePlayback(vid)
            throw error
        }
    }

    /// 播放会话 stop 时调用：最后一个消费者离开且没有 pin/后台预下，才取消正在下的整集并删掉 .part。
    /// 有新的播放/预热消费者时计数会先增加，不会误伤。
    func releasePlayback(_ vid: String) {
        bootstrapIfNeeded()
        guard let n = playbackConsumers[vid] else { return }
        if n > 1 {
            playbackConsumers[vid] = n - 1
            return
        }
        playbackConsumers[vid] = nil
        cancelPlaybackIfUnused(vid)
    }

    /// 只在没有任何播放消费者、pin 或后台预下时取消；给「推荐 pin 更新有延迟」的二次检查用。
    func cancelPlaybackIfUnused(_ vid: String) {
        bootstrapIfNeeded()
        guard playbackConsumers[vid] == nil,
              !isProtected(vid),
              !backgroundJobs.contains(vid) else { return }
        inflight.removeValue(forKey: vid)?.cancel()
        backgroundJobs.remove(vid)
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(vid).mp4.part"))
        enforceBudget()
        enforcePartBudget()
    }

    /// 等整集落地（离线、海报等前台用途）
    func file(for vid: String, source: HGSource? = nil, progress: (@Sendable (Phase) -> Void)? = nil) async throws -> URL {
        bootstrapIfNeeded()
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
        bootstrapIfNeeded()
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
        if url != nil { touch(vid) }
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
        playbackConsumers.removeAll()
        order.removeAll()
        sizes.removeAll()
        totalBytes = 0
        feedPins.removeAll()
        playbackPins.removeAll()
        playbackOwner = nil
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

}
