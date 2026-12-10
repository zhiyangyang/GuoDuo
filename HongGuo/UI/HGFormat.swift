import Foundation

/// 全局数字格式化。推荐 / 搜索 / 详情 / 播放器 / 我的统一使用，避免各处出现 `万`、`w`、`亿` 多套口径。
enum HGFormat {
    static func count(_ n: Int) -> String {
        if n >= 100_000_000 { return String(format: "%.1f亿", Double(n) / 1e8) }
        if n >= 10_000 { return "\(n / 10_000)万" }
        return "\(n)"
    }

    static func plays(_ n: Int) -> String {
        n >= 10_000 ? "\(count(n))播放" : "\(n)播放"
    }
}
