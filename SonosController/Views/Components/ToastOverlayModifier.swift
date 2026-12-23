import SwiftUI

/// 隔离对全局提示状态的观察，避免提示出现或消失时触发整个根视图重建。
private struct ToastOverlayHost: View {
    let toastStore: ToastStore
    let isActive: Bool
    let topPadding: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeToast: ToastItem? {
        isActive ? toastStore.currentToast : nil
    }

    private var transition: AnyTransition {
        if reduceMotion {
            .opacity
        } else {
            .move(edge: .top).combined(with: .opacity)
        }
    }

    private var animation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.2)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let toast = activeToast {
                ToastView(toast: toast)
                    .padding(.top, topPadding)
                    .padding(.horizontal, 20)
                    .transition(transition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .animation(animation, value: activeToast)
    }
}

/// 在视图顶部安全区下方叠加悬浮提示条的统一修饰符。
struct ToastOverlayModifier: ViewModifier {
    let toastStore: ToastStore
    let isActive: Bool
    let topPadding: CGFloat

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            ToastOverlayHost(
                toastStore: toastStore,
                isActive: isActive,
                topPadding: topPadding
            )
        }
    }
}

extension View {
    /// 在视图顶部边缘下方叠加可复用的悬浮提示条。
    func toastOverlay(
        toastStore: ToastStore,
        isActive: Bool = true,
        topPadding: CGFloat = 48
    ) -> some View {
        modifier(
            ToastOverlayModifier(
                toastStore: toastStore,
                isActive: isActive,
                topPadding: topPadding
            )
        )
    }
}

#if DEBUG
#Preview("顶部弹出交互预览") {
    @Previewable @State var toastStore = ToastStore()

    VStack(spacing: 12) {
        Text("点击下方按钮预览顶部弹出动效")
            .font(.headline)

        HStack(spacing: 10) {
            Button("加载中") {
                toastStore.showLoading("正在查找专辑「范特西」…")
            }
            Button("已添加到歌单") {
                toastStore.showSuccess("已将「晴天」添加到「最爱」")
            }
            Button("歌曲已存在") {
                toastStore.showInfo("这首歌已经在这个歌单里了")
            }
        }

        HStack(spacing: 10) {
            Button("下一首播放") {
                toastStore.show(
                    "已将「晴天」设为下一首播放",
                    style: .playNext
                )
            }
            Button("播控报错") {
                toastStore.showError("切换播放模式失败：音箱未响应")
            }
            Button("关闭") {
                toastStore.dismiss()
            }
        }
    }
    .buttonStyle(.bordered)
    .frame(width: 520, height: 300)
    .toastOverlay(toastStore: toastStore)
}
#endif
