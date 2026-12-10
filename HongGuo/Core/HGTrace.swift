import Foundation

/// 操作 / 播放日志：写到 Documents/hg-trace.log（devicectl 拉回来看）
/// 每行带日期，超过 2MB 时只留后 1MB。
/// Release 默认关闭；需要时用启动参数 / UserDefaults `hg.trace.enabled=YES` 打开。
enum HGTrace {
    private static let q = DispatchQueue(label: "hg.trace")
    static let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("hg-trace.log")
    private static let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss.SSS"; return f }()
    private static let maxBytes: UInt64 = 2 * 1024 * 1024
    nonisolated(unsafe) private static var seen = Set<String>()

    /// Debug 默认开；Release 默认关，避免长期运行时日志写盘。`@autoclosure` 让关闭时连字符串都不拼。
    static let enabled: Bool = {
        let d = UserDefaults.standard
        if d.object(forKey: "hg.trace.enabled") != nil { return d.bool(forKey: "hg.trace.enabled") }
        #if DEBUG
        return true
        #else
        return false
        #endif
    }()

    /// 同一行只记一次（视图 body 里调用，避免刷屏）
    static func once(_ s: @autoclosure () -> String) {
        guard enabled else { return }
        let line = s()
        q.async {
            guard seen.insert(line).inserted else { return }
            if seen.count > 5_000 { seen.removeAll(keepingCapacity: true) }
            write(line)
        }
    }

    static func log(_ s: @autoclosure () -> String) {
        guard enabled else { return }
        let line = s()
        q.async { write(line) }
    }

    private static func write(_ s: String) {
        let line = "\(fmt.string(from: Date())) \(s)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            let end = h.seekToEndOfFile()
            h.write(Data(line.utf8)); try? h.close()
            if end > maxBytes { trim() }
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }

    private static func trim() {
        guard let d = try? Data(contentsOf: url) else { return }
        var tail = d.suffix(1024 * 1024)
        if let nl = tail.firstIndex(of: 0x0A) { tail = tail[(nl + 1)...] }
        try? Data(tail).write(to: url, options: .atomic)
    }
}
