import SwiftUI

/// 液态玻璃胶囊样式的悬浮提示条视图。
struct ToastView: View {
    let toast: ToastItem

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var iconTransition: AnyTransition {
        if reduceMotion {
            .opacity
        } else {
            .scale(scale: 0.7).combined(with: .opacity)
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                leadingIcon
                    .id(toast.style)
                    .transition(iconTransition)
            }
            .frame(width: 18, height: 18)

            Text(toast.message)
                .font(.body.weight(.regular))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .contentTransition(.interpolate)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .glassEffect(.regular, in: .capsule)
        .floatingPanelShadow()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var leadingIcon: some View {
        switch toast.style {
        case .loading:
            ProgressView()
                .controlSize(.small)
        case .success(let systemImage),
             .info(let systemImage),
             .error(let systemImage):
            Image(systemName: systemImage)
                .font(.body.weight(.bold))
                .foregroundStyle(.secondary)
        }
    }
}

#if DEBUG
#Preview("全部样式") {
    VStack(alignment: .center, spacing: 14) {
        ToastView(
            toast: ToastItem(
                message: "正在查找专辑「Guardians of the Galaxy (Deluxe)」…",
                style: .loading
            )
        )
        ToastView(
            toast: ToastItem(
                message: "已将「晴天」添加到「最爱」",
                style: .success()
            )
        )
        ToastView(
            toast: ToastItem(
                message: "已将「晴天」加入“我喜爱的歌曲”",
                style: .favorite
            )
        )
        ToastView(
            toast: ToastItem(
                message: "已将「晴天」设为下一首播放",
                style: .playNext
            )
        )
        ToastView(
            toast: ToastItem(
                message: "已将「晴天」加入播放队列",
                style: .enqueue
            )
        )
        ToastView(
            toast: ToastItem(
                message: "这首歌已经在这个歌单里了",
                style: .info()
            )
        )
        ToastView(
            toast: ToastItem(
                message: "切换播放模式失败：音箱未响应，请稍后重试",
                style: .error()
            )
        )
    }
    .padding(28)
    .frame(maxWidth: 460)
}

#Preview("沉浸背景对比") {
    ZStack {
        LinearGradient(
            colors: [
                Color(red: 0.45, green: 0.08, blue: 0.04),
                Color(red: 0.62, green: 0.14, blue: 0.08),
                Color(red: 0.28, green: 0.04, blue: 0.03)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()

        VStack(spacing: 14) {
            ToastView(
                toast: ToastItem(
                    message: "Finding Albums “Guardians of the Galaxy (Deluxe)”…",
                    style: .loading
                )
            )
            ToastView(
                toast: ToastItem(
                    message: "Added “Hooked on a Feeling” to Queue",
                    style: .enqueue
                )
            )
            ToastView(
                toast: ToastItem(
                    message: "未找到对应的专辑页面。",
                    style: .info()
                )
            )
            ToastView(
                toast: ToastItem(
                    message: "切换播放模式失败：音箱未响应",
                    style: .error()
                )
            )
        }
        .padding(28)
    }
    .frame(width: 520, height: 340)
}
#endif
