import SwiftUI
import UIKit

/// 首次手势提示的「用过一次」记忆：用户真的用双指手势触发过一次之后就不再提示。
@MainActor enum HGGestureHint {
    static let usedKey = "hg.hint.twoFingerUsed"
    static var consoleShown = false
    static var playerShown = false
    static var used: Bool { UserDefaults.standard.bool(forKey: usedKey) }
    static func markUsed() {
        guard !used else { return }
        UserDefaults.standard.set(true, forKey: usedKey)
    }
}

/// 双指左滑收起（评论 / 详情这种自带滚动的区域用）
/// 识别器挂在窗口上、不吞触摸（cancelsTouchesInView = false），只认落在本视图范围里的双指横滑（左右都算）；单指滚动照常。
struct HGTwoFingerSwipeCatcher: UIViewRepresentable {
    var onLeft: () -> Void

    func makeUIView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onLeft = onLeft
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        return v
    }

    func updateUIView(_ v: CatcherView, context: Context) { v.onLeft = onLeft }

    final class CatcherView: UIView, UIGestureRecognizerDelegate {
        var onLeft: () -> Void = {}
        private var rec: UIPanGestureRecognizer?
        private var fired = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let rec { rec.view?.removeGestureRecognizer(rec); self.rec = nil }
            guard let w = window else { return }
            let r = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            r.minimumNumberOfTouches = 2
            r.maximumNumberOfTouches = 2
            r.cancelsTouchesInView = false
            r.delegate = self
            w.addGestureRecognizer(r)
            rec = r
        }

        @objc private func pan(_ g: UIPanGestureRecognizer) {
            switch g.state {
            case .began:
                fired = false
            case .changed, .ended:
                guard !fired else { return }
                let t = g.translation(in: self), v = g.velocity(in: self)
                if abs(t.x) >= 56 || (abs(t.x) > 26 && abs(v.x) > 600), abs(t.x) > abs(t.y) * 1.3 {
                    fired = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onLeft()
                }
            default:
                break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            window != nil && !isHidden && bounds.contains(touch.location(in: self))
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
