import SwiftUI
import UIKit
import CryptoKit
import ImageIO

/// 封面 / 头像缓存。
/// AsyncImage 每次出现都先显示占位、再走网络/URLCache 解码一遍，翻回来就是一闪一闪重新加载。
/// 这里两级：内存（解码好的 UIImage，命中时同步出图，不闪）+ 磁盘（Caches/hg-covers，按 URL 的 SHA256 存原始字节，
/// 重启 App 也不用重下）。磁盘超过上限时启动后按最久没用的先删。「缓存管理」清理会一起清掉。
final class HGImageCache: @unchecked Sendable {
    static let shared = HGImageCache()
    static let directoryName = "hg-covers"
    /// 磁盘上限 300MB；一张封面 30~80KB，够存几千张
    static let diskLimit: Int64 = 300 << 20

    let directory: URL
    private let memory = NSCache<NSString, UIImage>()
    private let lock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    /// NSCache 不暴露 key；记录已写入内存的 key，用于按 URL 精确释放窗口外封面。
    private var memoryKeys = Set<String>()
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = nil                       // 自己管磁盘，不再让 URLCache 存第二份
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpMaximumConnectionsPerHost = 6
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    private init() {
        directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Self.directoryName, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.totalCostLimit = 32 << 20      // 解码后的位图，约 32MB；当前窗口/搜索首屏足够，窗口外封面会主动释放
    }

    private func baseKey(_ url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// 同一 URL 的原图 / 缩略图分开缓存；缩略图只进内存，原始字节仍复用磁盘那份。
    private func memoryKey(_ url: URL, maxPixel: Int?) -> String {
        guard let maxPixel else { return baseKey(url) }
        return "\(baseKey(url))@\(maxPixel)"
    }

    /// 内存命中（同步，给视图第一帧用，命中就不显示占位）
    func cached(_ url: URL, maxPixel: Int? = nil) -> UIImage? {
        memory.object(forKey: memoryKey(url, maxPixel: maxPixel) as NSString)
    }

    /// 内存 → 磁盘 → 网络；同一个地址（同一尺寸）同时只下一次。
    /// maxPixel：按最长边生成缩略图，避免网格 / 列表 / 模糊背景都把整张封面解码进内存。
    func image(_ url: URL, maxPixel: Int? = nil) async -> UIImage? {
        let mKey = memoryKey(url, maxPixel: maxPixel)
        if let hit = memory.object(forKey: mKey as NSString) { return hit }
        if let existing = lock.withLock({ inflight[mKey] }) { return await existing.value }
        let diskKey = baseKey(url)
        let task = Task.detached(priority: .userInitiated) { [self] () -> UIImage? in
            let file = directory.appendingPathComponent(diskKey)
            var bytes = try? Data(contentsOf: file)
            if bytes != nil {
                // 摸一下修改时间，超限清理时按「最久没用」删
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
            } else {
                var req = URLRequest(url: url)
                req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
                if let (d, resp) = try? await session.data(for: req),
                   (resp as? HTTPURLResponse)?.statusCode == 200, !d.isEmpty {
                    bytes = d
                    try? d.write(to: file, options: .atomic)
                }
            }
            guard let bytes else { return nil }
            let img: UIImage?
            if let maxPixel, maxPixel > 0,
               let src = CGImageSourceCreateWithData(bytes as CFData, nil),
               let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                   kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceShouldCacheImmediately: true,
                   kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                   kCGImageSourceCreateThumbnailWithTransform: true,
               ] as CFDictionary) {
                img = UIImage(cgImage: cg)
            } else {
                img = UIImage(data: bytes)
            }
            guard let img else { return nil }
            // 提前解码，滚动时不卡主线程
            let ready = img.preparingForDisplay() ?? img
            let cost = Int(ready.size.width * ready.size.height * ready.scale * ready.scale * 4)
            lock.withLock {
                memory.setObject(ready, forKey: mKey as NSString, cost: cost)
                memoryKeys.insert(mKey)
            }
            return ready
        }
        lock.withLock { inflight[mKey] = task }
        let img = await task.value
        lock.withLock { inflight[mKey] = nil }
        return img
    }

    /// 清理：内存 + 磁盘全部
    @discardableResult
    func removeAll() -> Bool {
        lock.withLock {
            memory.removeAllObjects()
            memoryKeys.removeAll()
        }
        let fm = FileManager.default
        let ok = (try? fm.removeItem(at: directory)) != nil || !fm.fileExists(atPath: directory.path)
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        return ok
    }

    /// 只按 URL 释放指定封面（推荐窗口裁掉旧条目时用），原图和缩略图一起释放；磁盘缓存保留。
    func removeMemory(urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        let baseKeys = Set(urls.map { baseKey($0) })
        lock.withLock {
            let keys = memoryKeys.filter { baseKeys.contains(String($0.split(separator: "@").first ?? "")) }
            for k in keys {
                memory.removeObject(forKey: k as NSString)
                memoryKeys.remove(k)
            }
        }
    }

    /// 收到内存警告时只清解码后的位图，保留磁盘封面；下次出现会从磁盘/网络补。
    func handleMemoryWarning() {
        lock.withLock {
            memory.removeAllObjects()
            memoryKeys.removeAll()
        }
    }

    /// 启动后台：磁盘超过上限就按最久没用的先删，删到上限的 80%
    func trimIfNeeded() {
        Task.detached(priority: .background) { [directory] in
            let fm = FileManager.default
            let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
            guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return }
            var rows: [(URL, Int64, Date)] = files.compactMap {
                guard let v = try? $0.resourceValues(forKeys: Set(keys)) else { return nil }
                return ($0, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
            }
            var total = rows.reduce(0) { $0 + $1.1 }
            guard total > Self.diskLimit else { return }
            rows.sort { $0.2 < $1.2 }
            for (url, size, _) in rows where total > Self.diskLimit * 8 / 10 {
                if (try? fm.removeItem(at: url)) != nil { total -= size }
            }
        }
    }
}

/// AsyncImage 的替身：内存命中第一帧就出图（不闪占位），否则磁盘 / 网络加载后淡入
struct HGCachedImage<Placeholder: View>: View {
    let url: URL?
    /// 最长边像素；nil = 原图。网格 / 列表 / 头像传目标尺寸，减少解码后的常驻内存。
    var maxPixel: Int? = nil
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var loaded: UIImage?
    @State private var loadedURL: URL?
    @State private var loadedPixel: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let now = (loadedURL == url && loadedPixel == maxPixel ? loaded : nil)
            ?? url.flatMap { HGImageCache.shared.cached($0, maxPixel: maxPixel) }
        ZStack {
            if let now {
                Image(uiImage: now).resizable().scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: "\(url?.absoluteString ?? "")#\(maxPixel ?? 0)") {
            guard let url else { loaded = nil; loadedURL = nil; loadedPixel = nil; return }
            if HGImageCache.shared.cached(url, maxPixel: maxPixel) != nil { return }
            let img = await HGImageCache.shared.image(url, maxPixel: maxPixel)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { loaded = img; loadedURL = url; loadedPixel = maxPixel }
        }
        // 页面/卡片离开层级后释放 UIImage；继续留在 Lazy 栈里的旧页面不应无限持有解码位图。
        // 内存缓存仍有命中，翻回来是同步出图，不会闪。
        .onDisappear {
            loaded = nil
            loadedURL = nil
            loadedPixel = nil
        }
    }
}
