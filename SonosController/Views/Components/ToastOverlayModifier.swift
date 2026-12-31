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

    private var presenceAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.22)
    }

    private var contentAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .snappy(duration: 0.3)
    }

    var body: some View {
        let overlay = ZStack(alignment: .top) {
            if let toast = activeToast {
                ToastView(toast: toast)
                    .padding(.top, topPadding)
                    .padding(.horizontal, 20)
                    .transition(transition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
        .animation(presenceAnimation, value: activeToast != nil)
        .animation(contentAnimation, value: activeToast)

        #if os(macOS)
        overlay.ignoresSafeArea(edges: .top)
        #else
        overlay
        #endif
    }
}

/// 在视图顶部安全区下方叠加悬浮提示条的统一修饰符。
struct ToastOverlayModifier: ViewModifier {
    #if os(macOS)
    static let defaultTopPadding: CGFloat = 48
    #else
    static let defaultTopPadding: CGFloat = 0
    #endif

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
        topPadding: CGFloat = ToastOverlayModifier.defaultTopPadding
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
            Button("模拟快速添加") {
                let id = toastStore.showLoading("正在将「晴天」添加到「最爱」…")
                Task {
                    try? await Task.sleep(for: .milliseconds(120))
                    toastStore.finishLoadingSuccess(id: id, "已将「晴天」添加到「最爱」")
                }
            }
            Button("模拟慢速过渡") {
                let id = toastStore.showLoading("正在将「晴天」添加到「最爱」…")
                Task {
                    try? await Task.sleep(for: .milliseconds(900))
                    toastStore.finishLoadingSuccess(id: id, "已将「晴天」添加到「最爱」")
                }
            }
            Button("加载中") {
                toastStore.showLoading("正在查找专辑「范特西」…", delay: .zero)
            }
        }

        HStack(spacing: 10) {
            Button("歌曲已存在") {
                toastStore.showInfo("这首歌已经在这个歌单里了")
            }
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
