import SwiftUI

/// 流动背景的着色器视觉风格。
enum FlowingGradientStyle: String, CaseIterable, Identifiable {
    /// 原有 3×3 九色网格波浪扭曲（首页私人 FM 卡片默认使用）。
    case mesh = "网格流动"
    /// 九色柔光团自由绕轨叠加（消除横竖条带感，适合专辑封面全屏背景）。
    case orbs = "柔光团"

    var id: String { rawValue }
}

/// 原生九色金属着色器流动背景。
/// 支持默认固定九色（如首页私人 FM 卡片）与外部动态九色色板（如正在播放页封面取色），
/// 通过时间线视图驱动相对时间，并自动适配系统「减弱动态效果」与后台暂停。
struct FlowingGradientArtworkView: View {
    var palette: ArtworkFlowingPalette? = nil
    var style: FlowingGradientStyle = .mesh
    var isPaused: Bool = false
    /// 流动速度倍率，默认 1.0（首页卡片速度）；全屏大面积背景可适当提高以增强流动观感。
    var speed: Double = 1.0
    /// 可选的低分辨率离屏渲染最大边长（如全屏背景设为 256，按原宽高比缩放后拉伸，大幅降低高分辨率屏幕的图形处理器消耗）。
    var renderDimension: CGFloat? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var accumulatedElapsed: Double = 0
    @State private var resumeDate: Date = .now

    private var shouldPause: Bool {
        isPaused || reduceMotion || scenePhase == .background
    }

    private func resolvedElapsed(at date: Date) -> Double {
        if reduceMotion { return 0.0 }
        if shouldPause { return accumulatedElapsed }
        return accumulatedElapsed + max(0, date.timeIntervalSince(resumeDate)) * speed
    }

    var body: some View {
        Group {
            if let palette {
                AnimatedPaletteFlowingView(
                    palette: palette,
                    style: style,
                    shouldPause: shouldPause,
                    reduceMotion: reduceMotion,
                    speed: speed,
                    accumulatedElapsed: accumulatedElapsed,
                    resumeDate: resumeDate,
                    renderDimension: renderDimension
                )
                .animation(.easeInOut(duration: 0.65), value: palette)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: shouldPause)) { context in
                    FixedFlowingGradientLayer(
                        style: style,
                        elapsed: resolvedElapsed(at: context.date),
                        renderDimension: renderDimension
                    )
                }
            }
        }
        .onChange(of: shouldPause) { _, paused in
            let now = Date.now
            if paused {
                accumulatedElapsed += max(0, now.timeIntervalSince(resumeDate)) * speed
            } else {
                resumeDate = now
            }
        }
    }
}

/// 在时间线视图外层负责九色数值逐帧插值，避免切歌过渡动画与 30 帧持续流动互相干扰。
private struct AnimatedPaletteFlowingView: View, Animatable {
    var palette: ArtworkFlowingPalette
    let style: FlowingGradientStyle
    let shouldPause: Bool
    let reduceMotion: Bool
    let speed: Double
    let accumulatedElapsed: Double
    let resumeDate: Date
    let renderDimension: CGFloat?

    var animatableData: ArtworkFlowingPalette {
        get { palette }
        set { palette = newValue }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: shouldPause)) { context in
            let elapsed: Double = if reduceMotion {
                0.0
            } else if shouldPause {
                accumulatedElapsed
            } else {
                accumulatedElapsed + max(0, context.date.timeIntervalSince(resumeDate)) * speed
            }
            FlowingGradientShaderCanvas(
                style: style,
                elapsed: elapsed,
                renderDimension: renderDimension,
                c1: palette.c1.swiftUIColor,
                c2: palette.c2.swiftUIColor,
                c3: palette.c3.swiftUIColor,
                c4: palette.c4.swiftUIColor,
                c5: palette.c5.swiftUIColor,
                c6: palette.c6.swiftUIColor,
                c7: palette.c7.swiftUIColor,
                c8: palette.c8.swiftUIColor,
                c9: palette.c9.swiftUIColor
            )
        }
    }
}

/// 使用资源目录固定九色的着色器层（首页卡片沿用）。
private struct FixedFlowingGradientLayer: View {
    let style: FlowingGradientStyle
    var elapsed: Double
    var renderDimension: CGFloat?

    var body: some View {
        FlowingGradientShaderCanvas(
            style: style,
            elapsed: elapsed,
            renderDimension: renderDimension,
            c1: Color(.flowingGradient1TopLeading),
            c2: Color(.flowingGradient2TopCenter),
            c3: Color(.flowingGradient3TopTrailing),
            c4: Color(.flowingGradient4MiddleLeading),
            c5: Color(.flowingGradient5Center),
            c6: Color(.flowingGradient6MiddleTrailing),
            c7: Color(.flowingGradient7BottomLeading),
            c8: Color(.flowingGradient8BottomCenter),
            c9: Color(.flowingGradient9BottomTrailing)
        )
    }
}

/// 统一封装金属着色器调用与可选的低分辨率等比离屏渲染放大。
private struct FlowingGradientShaderCanvas: View {
    let style: FlowingGradientStyle
    let elapsed: Double
    let renderDimension: CGFloat?
    let c1: Color
    let c2: Color
    let c3: Color
    let c4: Color
    let c5: Color
    let c6: Color
    let c7: Color
    let c8: Color
    let c9: Color

    var body: some View {
        Group {
            if let renderDimension, renderDimension > 0 {
                GeometryReader { proxy in
                    let targetWidth = max(proxy.size.width, 1)
                    let targetHeight = max(proxy.size.height, 1)
                    let aspect = targetWidth / targetHeight
                    let renderWidth = aspect >= 1 ? renderDimension : max(1, renderDimension * aspect)
                    let renderHeight = aspect >= 1 ? max(1, renderDimension / aspect) : renderDimension
                    Rectangle()
                        .fill(.black)
                        .frame(width: renderWidth, height: renderHeight)
                        .colorEffect(
                            makeShader(size: CGSize(width: renderWidth, height: renderHeight))
                        )
                        .drawingGroup(opaque: true)
                        .scaleEffect(
                            x: targetWidth / renderWidth,
                            y: targetHeight / renderHeight,
                            anchor: .center
                        )
                        .frame(width: targetWidth, height: targetHeight)
                }
            } else {
                Rectangle()
                    .fill(.black)
                    .visualEffect { content, proxy in
                        content.colorEffect(makeShader(size: proxy.size))
                    }
            }
        }
        // 阻断外部显式或隐式事务动画，防止着色器时间参数被错误插值或循环重置。
        .transaction { transaction in
            transaction.animation = nil
        }
    }

    nonisolated private func makeShader(size: CGSize) -> Shader {
        switch style {
        case .mesh:
            ShaderLibrary.flowingGradient9(
                .float2(size),
                .float(elapsed),
                .color(c1),
                .color(c2),
                .color(c3),
                .color(c4),
                .color(c5),
                .color(c6),
                .color(c7),
                .color(c8),
                .color(c9)
            )
        case .orbs:
            ShaderLibrary.flowingOrbs9(
                .float2(size),
                .float(elapsed),
                .color(c1),
                .color(c2),
                .color(c3),
                .color(c4),
                .color(c5),
                .color(c6),
                .color(c7),
                .color(c8),
                .color(c9)
            )
        }
    }
}

private extension ArtworkFeatureColor {
    var swiftUIColor: Color {
        Color(
            red: min(max(red, 0), 1),
            green: min(max(green, 0), 1),
            blue: min(max(blue, 0), 1)
        )
    }
}

extension ArtworkFeatureColor: VectorArithmetic {
    static var zero: ArtworkFeatureColor {
        ArtworkFeatureColor(red: 0, green: 0, blue: 0)
    }

    static func + (lhs: ArtworkFeatureColor, rhs: ArtworkFeatureColor) -> ArtworkFeatureColor {
        ArtworkFeatureColor(
            red: lhs.red + rhs.red,
            green: lhs.green + rhs.green,
            blue: lhs.blue + rhs.blue
        )
    }

    static func - (lhs: ArtworkFeatureColor, rhs: ArtworkFeatureColor) -> ArtworkFeatureColor {
        ArtworkFeatureColor(
            red: lhs.red - rhs.red,
            green: lhs.green - rhs.green,
            blue: lhs.blue - rhs.blue
        )
    }

    mutating func scale(by rhs: Double) {
        self = ArtworkFeatureColor(
            red: red * rhs,
            green: green * rhs,
            blue: blue * rhs
        )
    }

    var magnitudeSquared: Double {
        red * red + green * green + blue * blue
    }
}

extension ArtworkFlowingPalette: VectorArithmetic {
    static var zero: ArtworkFlowingPalette {
        ArtworkFlowingPalette(
            c1: .zero, c2: .zero, c3: .zero,
            c4: .zero, c5: .zero, c6: .zero,
            c7: .zero, c8: .zero, c9: .zero
        )
    }

    static func + (lhs: ArtworkFlowingPalette, rhs: ArtworkFlowingPalette) -> ArtworkFlowingPalette {
        ArtworkFlowingPalette(
            c1: lhs.c1 + rhs.c1, c2: lhs.c2 + rhs.c2, c3: lhs.c3 + rhs.c3,
            c4: lhs.c4 + rhs.c4, c5: lhs.c5 + rhs.c5, c6: lhs.c6 + rhs.c6,
            c7: lhs.c7 + rhs.c7, c8: lhs.c8 + rhs.c8, c9: lhs.c9 + rhs.c9
        )
    }

    static func - (lhs: ArtworkFlowingPalette, rhs: ArtworkFlowingPalette) -> ArtworkFlowingPalette {
        ArtworkFlowingPalette(
            c1: lhs.c1 - rhs.c1, c2: lhs.c2 - rhs.c2, c3: lhs.c3 - rhs.c3,
            c4: lhs.c4 - rhs.c4, c5: lhs.c5 - rhs.c5, c6: lhs.c6 - rhs.c6,
            c7: lhs.c7 - rhs.c7, c8: lhs.c8 - rhs.c8, c9: lhs.c9 - rhs.c9
        )
    }

    mutating func scale(by rhs: Double) {
        c1.scale(by: rhs)
        c2.scale(by: rhs)
        c3.scale(by: rhs)
        c4.scale(by: rhs)
        c5.scale(by: rhs)
        c6.scale(by: rhs)
        c7.scale(by: rhs)
        c8.scale(by: rhs)
        c9.scale(by: rhs)
    }

    var magnitudeSquared: Double {
        c1.magnitudeSquared + c2.magnitudeSquared + c3.magnitudeSquared
            + c4.magnitudeSquared + c5.magnitudeSquared + c6.magnitudeSquared
            + c7.magnitudeSquared + c8.magnitudeSquared + c9.magnitudeSquared
    }
}

#if DEBUG
private struct PureArtworkFlowPreview: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case artwork = "封面取色"
        case sunset = "暖色测试"
        case ocean = "冷色测试"
        case dark = "默认暗色"

        var id: String { rawValue }
    }

    @State private var mode: Mode = .artwork
    @State private var style: FlowingGradientStyle = .orbs
    @State private var artworkPalette: ArtworkFlowingPalette = .defaultDark
    @State private var isPaused = false

    private static let sunsetPalette = ArtworkFlowingPalette(
        c1: ArtworkFeatureColor(red: 0.96, green: 0.32, blue: 0.44),
        c2: ArtworkFeatureColor(red: 0.98, green: 0.58, blue: 0.24),
        c3: ArtworkFeatureColor(red: 0.72, green: 0.22, blue: 0.62),
        c4: ArtworkFeatureColor(red: 0.92, green: 0.42, blue: 0.30),
        c5: ArtworkFeatureColor(red: 0.99, green: 0.76, blue: 0.34),
        c6: ArtworkFeatureColor(red: 0.54, green: 0.18, blue: 0.56),
        c7: ArtworkFeatureColor(red: 0.32, green: 0.14, blue: 0.42),
        c8: ArtworkFeatureColor(red: 0.78, green: 0.24, blue: 0.46),
        c9: ArtworkFeatureColor(red: 0.22, green: 0.12, blue: 0.34)
    )

    private static let oceanPalette = ArtworkFlowingPalette(
        c1: ArtworkFeatureColor(red: 0.08, green: 0.56, blue: 0.88),
        c2: ArtworkFeatureColor(red: 0.12, green: 0.82, blue: 0.74),
        c3: ArtworkFeatureColor(red: 0.16, green: 0.32, blue: 0.78),
        c4: ArtworkFeatureColor(red: 0.06, green: 0.42, blue: 0.72),
        c5: ArtworkFeatureColor(red: 0.24, green: 0.74, blue: 0.92),
        c6: ArtworkFeatureColor(red: 0.28, green: 0.24, blue: 0.72),
        c7: ArtworkFeatureColor(red: 0.06, green: 0.22, blue: 0.44),
        c8: ArtworkFeatureColor(red: 0.10, green: 0.46, blue: 0.64),
        c9: ArtworkFeatureColor(red: 0.14, green: 0.16, blue: 0.46)
    )

    private var activePalette: ArtworkFlowingPalette {
        switch mode {
        case .artwork: artworkPalette
        case .sunset: Self.sunsetPalette
        case .ocean: Self.oceanPalette
        case .dark: .defaultDark
        }
    }

    var body: some View {
        FlowingGradientArtworkView(
            palette: activePalette,
            style: style,
            isPaused: isPaused,
            speed: 1.6,
            renderDimension: 256
        )
        .overlay(alignment: .bottom) {
            HStack(spacing: 12) {
                Picker("样式", selection: $style) {
                    ForEach(FlowingGradientStyle.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Divider()
                    .frame(height: 18)

                Picker("色板", selection: $mode) {
                    ForEach(Mode.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()

                Button(isPaused ? "继续" : "暂停") {
                    isPaused.toggle()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(.ultraThinMaterial, in: .capsule)
            .padding(20)
        }
        .task {
            guard let url = Bundle.main.url(forResource: "PreviewArtwork", withExtension: "jpg"),
                  let extracted = await ArtworkCacheStore.shared.flowingPalette(from: [url], maxPixelSize: 320) else {
                return
            }
            artworkPalette = extracted
        }
    }
}

#Preview("封面取色纯流动") {
    PureArtworkFlowPreview()
    #if os(macOS)
        .frame(width: 960, height: 600)
    #endif
}

#Preview("流动色彩封面") {
    ZStack(alignment: .topLeading) {
        FlowingGradientArtworkView()

        Text("私人 FM")
            .font(.system(size: 40).weight(.black).width(.expanded))
            .foregroundStyle(.white)
            .padding(24)
    }
    .frame(width: 280, height: 352)
    .clipShape(.rect(cornerRadius: 36))
    .padding(24)
}
#endif
