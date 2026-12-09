import SwiftUI

enum HGButtonKind {
    case primary
    case secondary
    case ghost
    case icon
}

/// 统一按钮样式。主按钮高度 50，次按钮 44，图标按钮 44×44。
struct HGButtonStyle: ButtonStyle {
    var kind: HGButtonKind = .primary
    var fullWidth = false

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(kind == .primary ? HGFont.sectionTitle : HGFont.body)
            .foregroundStyle(foreground)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(minHeight: height)
            .background(background, in: shape)
            .overlay {
                if kind == .secondary {
                    shape.strokeBorder(HGColor.separator, lineWidth: 1)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? HGMotion.pressedOpacity : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? HGMotion.pressScale : 1)
            .animation(HGMotion.respectingReduceMotion(HGMotion.fast, reduceMotion: reduceMotion), value: configuration.isPressed)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: kind == .icon ? HGRadius.pill : HGRadius.button, style: .continuous)
    }

    private var height: CGFloat {
        switch kind {
        case .primary: HGLayout.buttonHeight
        case .secondary, .ghost: HGLayout.secondaryButtonHeight
        case .icon: HGLayout.iconButtonSize
        }
    }

    private var horizontalPadding: CGFloat {
        switch kind {
        case .primary, .secondary: HGSpace.xl
        case .ghost: HGSpace.sm
        case .icon: 0
        }
    }

    private var background: Color {
        switch kind {
        case .primary: HGColor.brand
        case .secondary: HGColor.surfaceHigh
        case .ghost, .icon: .clear
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: HGColor.onBrand
        case .secondary, .ghost, .icon: HGColor.primaryText
        }
    }
}

extension ButtonStyle where Self == HGButtonStyle {
    static var hgPrimary: HGButtonStyle { HGButtonStyle(kind: .primary) }
    static var hgSecondary: HGButtonStyle { HGButtonStyle(kind: .secondary) }
    static var hgGhost: HGButtonStyle { HGButtonStyle(kind: .ghost) }
    static var hgIcon: HGButtonStyle { HGButtonStyle(kind: .icon) }
}
