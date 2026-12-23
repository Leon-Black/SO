import SwiftUI

/// 为滚动视图等容器叠加垂直方向的上下边缘渐隐遮罩。
/// 按固定点数计算渐变区间，确保在不同窗口高度下边缘过渡带保持一致。
private struct VerticalEdgeFadeModifier: ViewModifier {
    let topHeight: CGFloat
    let bottomHeight: CGFloat

    func body(content: Content) -> some View {
        if topHeight <= 0, bottomHeight <= 0 {
            content
        } else {
            content.mask {
                GeometryReader { geometry in
                    let totalHeight = max(geometry.size.height, 1)
                    let topStop = min(max(topHeight, 0) / totalHeight, 0.45)
                    let bottomStop = max(1 - min(max(bottomHeight, 0) / totalHeight, 0.45), topStop)

                    LinearGradient(
                        stops: [
                            .init(color: topHeight > 0 ? .clear : .black, location: 0),
                            .init(color: .black, location: topStop),
                            .init(color: .black, location: bottomStop),
                            .init(color: bottomHeight > 0 ? .clear : .black, location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
            }
        }
    }
}

extension View {
    /// 在视图顶部与底部叠加线性渐隐遮罩（传入 0 表示该侧不渐隐）。
    func verticalEdgeFade(top: CGFloat = 0, bottom: CGFloat = 0) -> some View {
        modifier(VerticalEdgeFadeModifier(topHeight: top, bottomHeight: bottom))
    }
}
