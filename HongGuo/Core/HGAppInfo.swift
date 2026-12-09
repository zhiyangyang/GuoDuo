import Foundation

/// App 元信息：只提供版本号、仓库地址、致谢用的上游地址。
/// 更新检查已下线，这里不再包含任何网络请求。
enum HGAppInfo {
    static let repo = "81199000/GuoDuo"
    static let upstreamRepo = "jackotom/hongguo-drama"

    static var repoURL: URL { URL(string: "https://github.com/\(repo)")! }
    static var upstreamURL: URL { URL(string: "https://github.com/\(upstreamRepo)")! }

    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    static var currentBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "0"
    }
}
