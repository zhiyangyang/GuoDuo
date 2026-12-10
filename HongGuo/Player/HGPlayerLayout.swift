import SwiftUI
import UIKit

/// 右侧评论 / 详情面板开关：视频缩窄、面板滑入、推荐页按钮栏左移共用同一条动画
enum HGPlayerPaneMotion {
    /// 侧栏 / 底部面板统一用这条；不用 snappy，避免视频缩放时出现回弹和二次抖动。
    static let open = Animation.easeInOut(duration: 0.30)
}

/// 通用窗口尺寸读取。只读当前 key window，不再依赖折叠屏 / Duo 硬件判断。
@MainActor
enum HGWindowMetrics {
    static var safeTop: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets.top ?? 0
    }

    static var bottomInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.safeAreaInsets.bottom ?? 0
    }

    static func actionRailHorizontalOffset(isRegular: Bool, trailingInset: CGFloat,
                                          columnWidth: CGFloat, outerPadding: CGFloat,
                                          opticalLeadingInset: CGFloat = 0) -> CGFloat {
        guard isRegular, trailingInset > 0 else { return 0 }
        return outerPadding + columnWidth / 2 - trailingInset / 2 - opticalLeadingInset
    }
}

/// iPad / 大屏的播放器详情、评论侧栏几何。iPhone 仍走底部 Sheet。
struct HGPlayerPaneMetrics {
    let sideBySide: Bool
    let showsPane: Bool
    let videoSize: CGSize
    let paneSize: CGSize
    let paneOrigin: CGPoint
    let trailingInset: CGFloat

    init(_ geo: GeometryProxy, isPresented: Bool, paneProgress: CGFloat = 1) {
        let w = geo.size.width, h = geo.size.height
        // iPhone 全部走底部面板（横屏也不再弹右侧栏）；iPad 宽屏才并排。
        sideBySide = UIDevice.current.userInterfaceIdiom == .pad && w >= 700
        showsPane = sideBySide && isPresented
        let paneW = showsPane ? min(420, w * 0.42) : 0
        let progress = showsPane ? min(1, max(0, paneProgress)) : 0
        trailingInset = geo.safeAreaInsets.trailing
        // 详情和评论统一：面板占右侧时视频同步缩窄，不再盖住完整画面。
        // progress 让视频宽度和面板滑入共用同一条动画，避免先盖住再突然缩视频。
        videoSize = CGSize(width: w - paneW * progress, height: h)
        paneSize = CGSize(width: sideBySide ? paneW + trailingInset : w,
                          height: h + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
        paneOrigin = CGPoint(x: sideBySide ? w - paneW : 0, y: -geo.safeAreaInsets.top)
    }
}

enum HGBottomSheetKind {
    case comments, detail, share, options
}

struct DYSheetDragActions {
    let update: (CGFloat) -> Void
    let finish: (Bool) -> Void
}

extension EnvironmentValues {
    @Entry var dySheetDrag: DYSheetDragActions? = nil
}

/// Shared dismissal arbitration. A vertical scroll that began below the top
/// never becomes a dismissal; a horizontal gesture can close from any row.
struct DYPanelDismissGesture: ViewModifier {
    @Environment(\.dySheetDrag) private var sheetDrag
    var isAtTop = true
    var allowsSwipeRight = false
    /// iPhone 底部面板：左滑退出（不抢播放器的横向快进手势，只在面板内部生效）
    var allowsSwipeLeft = false
    var onClose: (() -> Void)?
    @State private var direction: Axis?
    @State private var startedAtTop = false

    func body(content: Content) -> some View {
        content.simultaneousGesture(DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                guard onClose != nil else { return }
                if direction == nil {
                    startedAtTop = isAtTop
                    direction = abs(value.translation.width) > abs(value.translation.height) ? .horizontal : .vertical
                }
                if direction == .vertical, startedAtTop,
                   value.translation.height > abs(value.translation.width) {
                    sheetDrag?.update(value.translation.height)
                }
            }
            .onEnded { value in
                defer { direction = nil }
                guard let onClose else { return }
                let dx = value.translation.width, dy = value.translation.height
                let right = allowsSwipeRight && direction == .horizontal && dx > abs(dy) * 1.2 &&
                    (dx > 70 || (dx > 25 && value.predictedEndTranslation.width > 160))
                let left = allowsSwipeLeft && direction == .horizontal && dx < -abs(dy) * 1.2 &&
                    (dx < -70 || (dx < -25 && value.predictedEndTranslation.width < -160))
                let down = direction == .vertical && startedAtTop && dy > abs(dx) * 1.2 &&
                    (dy > 70 || (dy > 20 && value.predictedEndTranslation.height > 150))
                if right || left || down { onClose() }
                else { sheetDrag?.finish(false) }
            })
    }
}

/// iPad 侧栏 / 详情面板的统一液态玻璃底材。
/// 只给面板加一层玻璃，内容行不再各自加 glass；Reduce Transparency 时退回不透明背景。
struct HGGlassPaneBackground: View {
    var tint: Color = HGColor.popupGlassTint
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Rectangle().fill(HGTheme.background)
        } else {
            // 参考「更多」面板的观感：先铺一层动态 surface，再叠玻璃。
            // 只靠透明玻璃时，深色视频会把评论区压成灰蓝色；加 surface 后更接近白色磨砂。
            ZStack {
                Rectangle().fill(HGColor.surface.opacity(0.72))
                Rectangle().fill(.clear).hgPanelGlass(in: Rectangle(), tint: tint)
            }
        }
    }
}

extension View {
    func hgBottomSheet<Panel: View>(isPresented: Binding<Bool>, kind: HGBottomSheetKind,
                                   hidesStatusBar: Bool = false,
                                   @ViewBuilder content: @escaping () -> Panel) -> some View {
        modifier(HGBottomSheetPresenter(isPresented: isPresented, kind: kind,
                                       hidesStatusBar: hidesStatusBar, panel: content))
    }

    @ViewBuilder
    func hgCommentStatusVisibility(hidden: Bool) -> some View {
        if #available(iOS 27.0, *) {
            toolbarVisibility(hidden ? .hidden : .automatic, for: .statusBar)
        } else {
            self
        }
    }

    @ViewBuilder
    func hgBottomSheetStatusVisibility(hidden: Bool) -> some View {
        hgCommentStatusVisibility(hidden: hidden)
    }

    @ViewBuilder
    func hgPanelGlass<S: Shape>(in shape: S, tint: Color = HGColor.popupGlassTint) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(tint), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .background(tint, in: shape)
        }
    }
}

private struct HGBottomSheetPresenter<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let kind: HGBottomSheetKind
    let hidesStatusBar: Bool
    @ViewBuilder var panel: () -> Panel

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $isPresented) {
            HGEdgeBottomPanel(kind: kind, panel: panel)
                .presentationBackground(.clear)
                .hgCommentStatusVisibility(hidden: hidesStatusBar)
        }
    }
}

struct HGEdgePanelContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct HGEdgeBottomPanel<Panel: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var contentHeight: CGFloat?
    let kind: HGBottomSheetKind
    @ViewBuilder var panel: () -> Panel

    var body: some View {
        GeometryReader { geo in
            let panelHeight: CGFloat = switch kind {
            case .comments: min(geo.size.height, (geo.size.height + geo.safeAreaInsets.bottom) * 0.62)
            case .detail: min(geo.size.height, (geo.size.height + geo.safeAreaInsets.bottom) * 0.78)
            case .options: min(geo.size.height * 0.78, contentHeight ?? 320)
            case .share: min(geo.size.height, contentHeight ?? 300)
            }
            let trailingHalf = kind != .comments && kind != .detail && geo.size.width >= 700
            let panelWidth = trailingHalf ? geo.size.width / 2 : geo.size.width
            ZStack(alignment: .bottomTrailing) {
                Color.clear.ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }
                    .accessibilityHidden(true)
                HGEdgePanelSurface(width: panelWidth, height: panelHeight, onClose: { dismiss() }) {
                    panel()
                        .onPreferenceChange(HGEdgePanelContentHeightKey.self) { height in
                            if height > 0 { contentHeight = height }
                        }
                }
            }
        }
        .ignoresSafeArea(.container)
        .toolbarVerticalBehaviorDisabled()
    }
}

private struct HGEdgePanelSurface<Panel: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGFloat = 0
    let width: CGFloat
    let height: CGFloat
    let onClose: () -> Void
    @ViewBuilder var panel: () -> Panel

    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 28,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 28)
        VStack(spacing: 0) {
            panel()
                .environment(\.dySheetDrag, DYSheetDragActions(update: { offset in
                    dragOffset = min(height, max(0, offset))
                }, finish: { shouldClose in
                    if shouldClose { onClose() }
                    else { withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { dragOffset = 0 } }
                }))
        }
        .frame(width: width, height: height, alignment: .top)
        .hgPanelGlass(in: shape)
        .clipShape(shape)
        .offset(y: dragOffset)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hg.bottomSheet.edgeSurface")
    }
}

private extension View {
    @ViewBuilder
    func toolbarVerticalBehaviorDisabled() -> some View {
        if #available(iOS 27.1, *) { self.toolbarVerticalBehavior(.disabled) }
        else { self }
    }
}
