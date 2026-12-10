import CoreGraphics

/// 铺满判断。默认完整画面（aspectFit）；用户主动开启「铺满」且视频与屏幕同向时才裁切。
/// 捏合只提交模式切换，不保留持久缩放（避免画面放大后无法回到完整画面）。
enum DYVideoFit {
    static let pinchFitBelow: CGFloat = 0.94
    static let pinchFillAbove: CGFloat = 1.06

    enum Presentation: Equatable {
        case aspectFill
        case aspectFit
    }

    /// 捏合收拢提交完整画面，捏开展开提交铺满。死区内返回 nil，不改偏好。
    static func pinchCommit(magnitude: CGFloat) -> Bool? {
        if magnitude < pinchFitBelow { return false }
        if magnitude > pinchFillAbove { return true }
        return nil
    }

    static func sameOrientation(videoAspect: Double, screenAspect: Double) -> Bool {
        (videoAspect < 1) == (screenAspect < 1)
    }

    static func presentation(fillWidth: Bool, videoAspect: Double, screenAspect: Double) -> Presentation {
        (fillWidth && sameOrientation(videoAspect: videoAspect, screenAspect: screenAspect)) ? .aspectFill : .aspectFit
    }
}
