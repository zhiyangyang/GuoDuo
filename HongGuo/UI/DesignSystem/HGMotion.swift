import SwiftUI

/// 动效 Token。页面不要散写 0.2 / 0.25 / 0.35 和不同的 spring 参数。
enum HGMotion {
    static let fast: Animation = .easeOut(duration: 0.15)
    static let standard: Animation = .easeInOut(duration: 0.25)
    static let sheet: Animation = .spring(response: 0.35, dampingFraction: 0.88)

    static func respectingReduceMotion(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
}
