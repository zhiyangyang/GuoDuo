import SwiftUI
import UIKit

/// 动效 Token。页面不要散写 0.2 / 0.25 / 0.35 和不同的 spring 参数。
enum HGMotion {
    static let fast: Animation = .easeOut(duration: 0.15)
    static let standard: Animation = .easeInOut(duration: 0.25)
    static let emphasized: Animation = .spring(response: 0.35, dampingFraction: 0.86)
    static let sheet: Animation = .spring(response: 0.35, dampingFraction: 0.88)

    static let pressScale: CGFloat = 0.97
    static let pressedOpacity: Double = 0.9

    static func respectingReduceMotion(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }
}

/// 统一的触觉反馈入口。只在有意义的操作上使用，避免每次滚动都震动。
@MainActor
enum HGHaptic {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}
