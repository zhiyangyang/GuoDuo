import SwiftUI

/// 统一 Chip。选中态使用品牌色，未选中使用 SurfaceHigh。
struct HGChip: View {
    let title: String
    var isSelected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(HGFont.label)
                .lineLimit(1)
                .padding(.horizontal, HGSpace.md)
                .frame(minHeight: 32)
                .foregroundStyle(isSelected ? HGColor.onBrand : HGColor.primaryText)
                .background(
                    isSelected ? HGColor.brand : HGColor.surfaceHigh,
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
