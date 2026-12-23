import SwiftUI

/// 悬浮液态玻璃面板（顶部提示条、macOS 底部播放控制条等）共用的统一投影修饰符。
struct FloatingPanelShadowModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.shadow(color: .black.opacity(0.12), radius: 12, x: 0, y: 8)
    }
}

extension View {
    /// 应用悬浮液态玻璃面板的统一外投影样式。
    func floatingPanelShadow() -> some View {
        modifier(FloatingPanelShadowModifier())
    }
}
