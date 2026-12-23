import SwiftUI

struct ArtworkView: View {
    let url: URL?
    var fallbackURL: URL? = nil
    let cornerRadius: CGFloat
    let maxPixelSize: Int
    var aspectRatio: CGFloat? = 1
    var isCircular: Bool = false
    var usesConcentricCorners: Bool = false
    var showsBorder: Bool = true
    var placeholderSymbol: String = "music.note"

    @Environment(\.redactionReasons) private var redactionReasons
    @State private var loaded: (url: URL, maxPixelSize: Int, image: CGImage)?

    private struct LoadKey: Equatable {
        let url: URL?
        let fallbackURL: URL?
        let maxPixelSize: Int
    }

    private var displayedImage: CGImage? {
        let candidates = [url, fallbackURL].compactMap { $0 }

        for candidate in candidates {
            if let loaded, loaded.url == candidate, loaded.maxPixelSize == maxPixelSize {
                return loaded.image
            }
            if let exact = ArtworkCacheStore.shared.cachedImage(for: candidate, maxPixelSize: maxPixelSize) {
                return exact
            }
        }

        for candidate in candidates {
            if let thumbnail = ArtworkCacheStore.shared.fallbackCachedImage(for: candidate) {
                return thumbnail
            }
        }

        return nil
    }

    var body: some View {
        Color.clear
            .modifier(OptionalAspectRatioModifier(aspectRatio: aspectRatio))
            .overlay {
                if let displayedImage {
                    Image(decorative: displayedImage, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholder
                }
            }
            .modifier(
                ArtworkClipShapeModifier(
                    cornerRadius: cornerRadius,
                    isCircular: isCircular,
                    usesConcentricCorners: usesConcentricCorners,
                    showsBorder: showsBorder
                )
            )
            .task(id: LoadKey(url: url, fallbackURL: fallbackURL, maxPixelSize: maxPixelSize)) {
            let candidates = [url, fallbackURL].compactMap { $0 }
            guard !candidates.isEmpty else {
                loaded = nil
                return
            }

            if let result = await ArtworkCacheStore.shared.image(from: candidates, maxPixelSize: maxPixelSize) {
                if !Task.isCancelled {
                    loaded = (result.url, maxPixelSize, result.image)
                }
            } else if !Task.isCancelled {
                loaded = nil
            }
        }
    }

    private var placeholder: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                if !redactionReasons.contains(.placeholder) {
                    GeometryReader { proxy in
                        let side = min(proxy.size.width, proxy.size.height)
                        let symbolSize = min(max(side * 0.42, 10), 80)

                        Image(systemName: placeholderSymbol)
                            .font(.system(size: symbolSize))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
    }
}

private struct OptionalAspectRatioModifier: ViewModifier {
    let aspectRatio: CGFloat?

    func body(content: Content) -> some View {
        if let aspectRatio {
            content.aspectRatio(aspectRatio, contentMode: .fit)
        } else {
            content
        }
    }
}

private struct ArtworkClipShapeModifier: ViewModifier {
    let cornerRadius: CGFloat
    let isCircular: Bool
    let usesConcentricCorners: Bool
    let showsBorder: Bool

    func body(content: Content) -> some View {
        if isCircular {
            content
                .clipShape(.circle)
                .overlay {
                    if showsBorder {
                        Circle()
                            .strokeBorder(.quaternary, lineWidth: 1)
                    }
                }
        } else if usesConcentricCorners {
            let shape = ConcentricRectangle(
                corners: .concentric(minimum: .fixed(cornerRadius)),
                isUniform: true
            )
            content
                .overlay {
                    if showsBorder {
                        shape
                            .stroke(.quaternary, lineWidth: 2)
                    }
                }
                .clipShape(shape)
        } else {
            content
                .clipShape(.rect(cornerRadius: cornerRadius))
                .overlay {
                    if showsBorder {
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .strokeBorder(.quaternary, lineWidth: 1)
                    }
                }
        }
    }
}

#if DEBUG
#Preview("封面占位样式") {
    HStack(spacing: 20) {
        ArtworkView(url: nil, cornerRadius: 12, maxPixelSize: 240)
            .frame(width: 96, height: 96)

        ArtworkView(
            url: nil,
            cornerRadius: 12,
            maxPixelSize: 240,
            isCircular: true,
            placeholderSymbol: "person.fill"
        )
        .frame(width: 96, height: 96)

        ArtworkView(
            url: nil,
            cornerRadius: 8,
            maxPixelSize: 160,
            showsBorder: false,
            placeholderSymbol: "music.note.list"
        )
        .frame(width: 64, height: 64)
    }
    .padding(24)
}
#endif
