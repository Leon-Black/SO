import SwiftUI

/// 统一的按钮按压反馈修饰符，复用缩放、禁用态不透明度与按压动画参数，并自动适配“减弱动态效果”无障碍设置。
struct ButtonPressFeedbackModifier: ViewModifier {
    let isPressed: Bool
    var pressedScale: CGFloat = RoundedSquareIconButtonStyle.Metrics.pressedScale
    var disabledOpacity: Double = RoundedSquareIconButtonStyle.Metrics.disabledOpacity
    var pressAnimation: Animation = RoundedSquareIconButtonStyle.Metrics.pressAnimation

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(isEnabled ? 1 : disabledOpacity)
            .animation(pressAnimation, value: isPressed)
    }
}

extension View {
    func buttonPressFeedback(
        isPressed: Bool,
        pressedScale: CGFloat = RoundedSquareIconButtonStyle.Metrics.pressedScale,
        disabledOpacity: Double = RoundedSquareIconButtonStyle.Metrics.disabledOpacity,
        pressAnimation: Animation = RoundedSquareIconButtonStyle.Metrics.pressAnimation
    ) -> some View {
        modifier(
            ButtonPressFeedbackModifier(
                isPressed: isPressed,
                pressedScale: pressedScale,
                disabledOpacity: disabledOpacity,
                pressAnimation: pressAnimation
            )
        )
    }
}
