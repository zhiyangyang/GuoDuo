import Foundation

/// 小容量 TTL 缓存：统一过期检查 + 最近最少使用淘汰，替代各业务里手写的 lock + 字典。
/// 只缓存可丢弃的接口结果，不用于账号态 / 播放进度等必须一致的数据。
final class HGTTLCache<Key: Hashable, Value>: @unchecked Sendable {
    private struct Entry {
        let value: Value
        let at: Date
    }

    private let lock = NSLock()
    private var storage: [Key: Entry] = [:]
    private let ttl: TimeInterval
    private let maxCount: Int

    init(ttl: TimeInterval, maxCount: Int) {
        self.ttl = ttl
        self.maxCount = maxCount
    }

    func value(for key: Key) -> Value? {
        lock.withLock {
            guard let e = storage[key] else { return nil }
            if Date().timeIntervalSince(e.at) >= ttl {
                storage.removeValue(forKey: key)
                return nil
            }
            return e.value
        }
    }

    func insert(_ value: Value, for key: Key) {
        lock.withLock {
            storage[key] = Entry(value: value, at: Date())
            trimLocked()
        }
    }

    func removeAll() {
        lock.withLock { storage.removeAll() }
    }

    /// 测试 / 诊断用
    var count: Int { lock.withLock { storage.count } }

    private func trimLocked() {
        guard storage.count > maxCount else { return }
        // 先清过期，再按时间留最近 maxCount 条。
        let now = Date()
        storage = storage.filter { now.timeIntervalSince($0.value.at) < ttl }
        if storage.count > maxCount {
            let keep = storage.sorted { $0.value.at > $1.value.at }.prefix(maxCount).map(\.key)
            storage = storage.filter { keep.contains($0.key) }
        }
    }
}
