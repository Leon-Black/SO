import CoreGraphics
import Foundation
import ImageIO

struct ArtworkFeatureColor: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
}

/// 专辑封面 3×3 网格采样生成的九色流动色板。
struct ArtworkFlowingPalette: Equatable, Sendable {
    var c1: ArtworkFeatureColor
    var c2: ArtworkFeatureColor
    var c3: ArtworkFeatureColor
    var c4: ArtworkFeatureColor
    var c5: ArtworkFeatureColor
    var c6: ArtworkFeatureColor
    var c7: ArtworkFeatureColor
    var c8: ArtworkFeatureColor
    var c9: ArtworkFeatureColor

    static let defaultDark = ArtworkFlowingPalette(
        c1: ArtworkFeatureColor(red: 0.16, green: 0.17, blue: 0.20),
        c2: ArtworkFeatureColor(red: 0.19, green: 0.20, blue: 0.24),
        c3: ArtworkFeatureColor(red: 0.15, green: 0.16, blue: 0.19),
        c4: ArtworkFeatureColor(red: 0.13, green: 0.14, blue: 0.17),
        c5: ArtworkFeatureColor(red: 0.21, green: 0.22, blue: 0.26),
        c6: ArtworkFeatureColor(red: 0.14, green: 0.15, blue: 0.18),
        c7: ArtworkFeatureColor(red: 0.11, green: 0.12, blue: 0.15),
        c8: ArtworkFeatureColor(red: 0.15, green: 0.16, blue: 0.19),
        c9: ArtworkFeatureColor(red: 0.10, green: 0.11, blue: 0.14)
    )
}

final class ArtworkCacheStore: Sendable {
    static let shared = ArtworkCacheStore()

    private let memoryCache = MemoryImageCache(countLimit: 150)
    private let featureColorCache = MemoryFeatureColorCache(countLimit: 150)
    private let flowingPaletteCache = MemoryFlowingPaletteCache(countLimit: 150)
    private let urlCache: URLCache
    private let session: URLSession
    private let coordinator = DownloadCoordinator()

    init() {
        let cacheDirectory = FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appending(path: "SonosArtworkCache", directoryHint: .isDirectory)

        let urlCache = URLCache(
            memoryCapacity: 0,
            diskCapacity: 256 * 1024 * 1024,
            directory: cacheDirectory
        )
        self.urlCache = urlCache

        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 20
        self.session = URLSession(configuration: configuration)
    }

    func cachedImage(for url: URL, maxPixelSize: Int) -> CGImage? {
        memoryCache.image(forKey: Self.cacheKey(for: url, maxPixelSize: maxPixelSize))
    }

    /// 返回同一封面地址已缓存在内存中的任意尺寸图片（优先返回已缓存的最高分辨率），用于在高清图解码前瞬时占位。
    func fallbackCachedImage(for url: URL) -> CGImage? {
        memoryCache.fallbackImage(forURLKey: url.absoluteString)
    }

    /// 返回已缓存在内存中的封面底部特征色。
    func cachedFeatureColor(for url: URL) -> ArtworkFeatureColor? {
        featureColorCache.color(forKey: url.absoluteString)
    }

    /// 获取并缓存封面底部区域的特征色，用于卡片底部容器的自然融合。
    @concurrent
    func featureColor(for url: URL, maxPixelSize: Int = 700) async -> ArtworkFeatureColor? {
        guard !Task.isCancelled else { return nil }
        if let cached = featureColorCache.color(forKey: url.absoluteString) {
            return cached
        }

        let sourceImage: CGImage?
        if let existing = cachedImage(for: url, maxPixelSize: maxPixelSize) ?? fallbackCachedImage(for: url) {
            sourceImage = existing
        } else {
            sourceImage = await image(for: url, maxPixelSize: maxPixelSize)
        }

        guard let sourceImage,
              !Task.isCancelled,
              let extracted = Self.extractBottomFeatureColor(from: sourceImage) else {
            return nil
        }

        featureColorCache.insert(extracted, forKey: url.absoluteString)
        return extracted
    }

    /// 返回已缓存在内存中的封面九色流动色板。
    func cachedFlowingPalette(from candidates: [URL]) -> ArtworkFlowingPalette? {
        for url in candidates {
            if let cached = flowingPaletteCache.palette(forKey: url.absoluteString) {
                return cached
            }
        }
        return nil
    }

    /// 获取并缓存封面 3×3 九宫格采样色板，用于正在播放页面的动态流动背景。
    @concurrent
    func flowingPalette(from candidates: [URL], maxPixelSize: Int = 320) async -> ArtworkFlowingPalette? {
        guard !Task.isCancelled else { return nil }
        let uniqueURLs = deduplicatedURLs(candidates)
        guard !uniqueURLs.isEmpty else { return nil }

        for url in uniqueURLs {
            if let cached = flowingPaletteCache.palette(forKey: url.absoluteString) {
                return cached
            }
        }

        var resolvedURL: URL?
        var sourceImage: CGImage?
        for url in uniqueURLs {
            if let existing = cachedImage(for: url, maxPixelSize: maxPixelSize) ?? fallbackCachedImage(for: url) {
                resolvedURL = url
                sourceImage = existing
                break
            }
        }

        if sourceImage == nil {
            if let fetched = await image(from: uniqueURLs, maxPixelSize: maxPixelSize) {
                resolvedURL = fetched.url
                sourceImage = fetched.image
            }
        }

        guard let sourceImage,
              let resolvedURL,
              !Task.isCancelled,
              let extracted = Self.extractFlowingPalette(from: sourceImage) else {
            return nil
        }

        flowingPaletteCache.insert(extracted, forKey: resolvedURL.absoluteString)
        return extracted
    }

    @concurrent
    func image(for url: URL, maxPixelSize: Int) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = Self.cacheKey(for: url, maxPixelSize: maxPixelSize)
        if let memoryImage = memoryCache.image(forKey: key) {
            return memoryImage
        }

        guard let data = await fetchImageData(for: url),
              !Task.isCancelled,
              let decoded = Self.downsampleImage(from: data, maxPixelSize: maxPixelSize) else {
            return nil
        }

        memoryCache.insert(decoded, forKey: key, urlKey: url.absoluteString)
        return decoded
    }

    @concurrent
    func image(from candidates: [URL], maxPixelSize: Int) async -> (url: URL, image: CGImage)? {
        guard !Task.isCancelled else { return nil }
        let uniqueURLs = deduplicatedURLs(candidates)

        for url in uniqueURLs {
            if let memoryImage = cachedImage(for: url, maxPixelSize: maxPixelSize) {
                return (url, memoryImage)
            }
        }

        for url in uniqueURLs {
            guard !Task.isCancelled else { return nil }
            if let cachedData = localCachedImageData(for: url),
               let decoded = Self.downsampleImage(from: cachedData, maxPixelSize: maxPixelSize) {
                memoryCache.insert(
                    decoded,
                    forKey: Self.cacheKey(for: url, maxPixelSize: maxPixelSize),
                    urlKey: url.absoluteString
                )
                return (url, decoded)
            }
        }

        for url in uniqueURLs {
            guard !Task.isCancelled else { return nil }
            if let fetched = await image(for: url, maxPixelSize: maxPixelSize) {
                return (url, fetched)
            }
        }
        return nil
    }

    private func localCachedImageData(for url: URL) -> Data? {
        let cacheRequest = makeRequest(for: url)
        guard let cachedResponse = urlCache.cachedResponse(for: cacheRequest) else {
            return nil
        }
        if Self.isCompleteImageResponse(cachedResponse.response, data: cachedResponse.data) {
            return cachedResponse.data
        }
        urlCache.removeCachedResponse(for: cacheRequest)
        return nil
    }

    private func deduplicatedURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    private func fetchImageData(for url: URL) async -> Data? {
        if url.isFileURL {
            return try? Data(contentsOf: url)
        }

        let cacheRequest = makeRequest(for: url)
        if let cachedResponse = urlCache.cachedResponse(for: cacheRequest) {
            if Self.isCompleteImageResponse(cachedResponse.response, data: cachedResponse.data) {
                return cachedResponse.data
            }
            urlCache.removeCachedResponse(for: cacheRequest)
        }

        let networkRequest = makeRequest(for: url, cachePolicy: .reloadIgnoringLocalCacheData)
        return await coordinator.data(for: url) { [session, urlCache] in
            await Self.downloadAndStore(
                networkRequest: networkRequest,
                cacheRequest: cacheRequest,
                session: session,
                urlCache: urlCache
            )
        }
    }

    private func makeRequest(
        for url: URL,
        cachePolicy: URLRequest.CachePolicy = .returnCacheDataElseLoad
    ) -> URLRequest {
        URLRequest(
            url: url,
            cachePolicy: cachePolicy,
            timeoutInterval: 15
        )
    }

    private static func cacheKey(for url: URL, maxPixelSize: Int) -> String {
        "\(url.absoluteString)#\(maxPixelSize)"
    }

    private static func downloadAndStore(
        networkRequest: URLRequest,
        cacheRequest: URLRequest,
        session: URLSession,
        urlCache: URLCache
    ) async -> Data? {
        let retryDelays: [Duration] = [.milliseconds(600), .milliseconds(1200)]

        for attempt in 0...retryDelays.count {
            guard !Task.isCancelled else { return nil }
            do {
                let (data, response) = try await session.data(for: networkRequest)
                if let httpResponse = response as? HTTPURLResponse,
                   (200...299).contains(httpResponse.statusCode),
                   isCompleteImageResponse(httpResponse, data: data) {
                    let cachedResponse = CachedURLResponse(
                        response: response,
                        data: data,
                        storagePolicy: .allowed
                    )
                    urlCache.storeCachedResponse(cachedResponse, for: cacheRequest)
                    return data
                }
            } catch is CancellationError {
                return nil
            } catch let error as URLError where error.code == .cancelled {
                return nil
            } catch {
                // 偶发超时或断连时继续进入有限次退避重试。
            }

            guard attempt < retryDelays.count, !Task.isCancelled else { break }
            try? await Task.sleep(for: retryDelays[attempt])
        }

        return nil
    }

    private static func isCompleteImageResponse(_ response: URLResponse, data: Data) -> Bool {
        if response.expectedContentLength > 0, Int64(data.count) < response.expectedContentLength {
            return false
        }
        return isCompleteImageData(data)
    }

    private static func isCompleteImageData(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }

        let bytes = [UInt8](data.prefix(12))

        // PNG：必须包含标准的 IEND 结束数据块及其 4 字节校验和。
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            let tail = data.suffix(min(data.count, 64))
            let iendHeader = Data([0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44])
            guard let range = tail.range(of: iendHeader),
                  tail.distance(from: range.upperBound, to: tail.endIndex) >= 4 else {
                return false
            }
            return hasCompleteImageSource(data)
        }

        // JPEG：尾部必须包含 EOI（FF D9）结束标记，缺失则直接判定为截断数据。
        if bytes[0] == 0xFF && bytes[1] == 0xD8 {
            let tail = data.suffix(min(data.count, 64))
            guard tail.range(of: Data([0xFF, 0xD9])) != nil else {
                return false
            }
            return hasCompleteImageSource(data)
        }

        // WebP：RIFF 头部声明的文件长度必须已完整接收。
        if bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            let declaredSize = UInt32(bytes[4])
                | (UInt32(bytes[5]) << 8)
                | (UInt32(bytes[6]) << 16)
                | (UInt32(bytes[7]) << 24)
            guard data.count >= Int(declaredSize) + 8 else {
                return false
            }
            return hasCompleteImageSource(data)
        }

        // GIF：必须以 0x3B 结束标记结尾。
        if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) {
            let tail = data.suffix(min(data.count, 16))
            guard tail.last(where: { $0 != 0x00 }) == 0x3B else {
                return false
            }
            return hasCompleteImageSource(data)
        }

        // 其他图片格式（如 HEIC、TIFF 等）：校验图像源状态完整且能解析出有效图像尺寸。
        return hasCompleteImageSource(data)
    }

    private static func hasCompleteImageSource(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            return false
        }
        return width > 0 && height > 0
    }

    private static func downsampleImage(from data: Data, maxPixelSize: Int) -> CGImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary)
    }

    /// 对封面底部 25% 区域进行平均采样，并限制过高亮度以保证白色标题清晰可读。
    private static func extractBottomFeatureColor(from image: CGImage) -> ArtworkFeatureColor? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

		let stripHeight = max(1, Int(Double(height) * 1))
        let cropRect = CGRect(
            x: 0,
            y: height - stripHeight,
            width: width,
            height: stripHeight
        )
        let targetImage = image.cropping(to: cropRect) ?? image

        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixel,
                  width: 1,
                  height: 1,
                  bitsPerComponent: 8,
                  bytesPerRow: 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(targetImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))

        let alpha = Double(pixel[3]) / 255.0
        guard alpha > 0 else { return nil }

        let rawR = min(1.0, (Double(pixel[0]) / 255.0) / alpha)
        let rawG = min(1.0, (Double(pixel[1]) / 255.0) / alpha)
        let rawB = min(1.0, (Double(pixel[2]) / 255.0) / alpha)

        let (hue, saturation, brightness) = rgbToHSB(r: rawR, g: rawG, b: rawB)
        let adjustedBrightness = min(brightness, 0.4)
        let adjustedSaturation = saturation > 0.08 ? min(1.0, saturation * 1.2) : saturation
        let (finalR, finalG, finalB) = hsbToRGB(h: hue, s: adjustedSaturation, b: adjustedBrightness)

        return ArtworkFeatureColor(red: finalR, green: finalG, blue: finalB)
    }

    /// 将封面缩放到 12×12 网格并划分为 3×3 区域，每个区域优先选取最具鲜明度的代表色，
    /// 避免直接平均采样导致的色彩发灰，使流动背景能清晰呈现封面各区域的色彩层次。
    private static func extractFlowingPalette(from image: CGImage) -> ArtworkFlowingPalette? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }

        let gridSize = 12
        var pixels = [UInt8](repeating: 0, count: gridSize * gridSize * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: &pixels,
                  width: gridSize,
                  height: gridSize,
                  bitsPerComponent: 8,
                  bytesPerRow: gridSize * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: gridSize, height: gridSize))

        let cellSize = gridSize / 3
        var colors: [ArtworkFeatureColor] = []
        colors.reserveCapacity(9)

        for cellRow in 0..<3 {
            for cellCol in 0..<3 {
                var sumR = 0.0
                var sumG = 0.0
                var sumB = 0.0
                var validCount = 0.0

                var bestScore = -1.0
                var bestR = 0.14
                var bestG = 0.15
                var bestB = 0.18

                for dy in 0..<cellSize {
                    for dx in 0..<cellSize {
                        let y = cellRow * cellSize + dy
                        let x = cellCol * cellSize + dx
                        let offset = (y * gridSize + x) * 4
                        let alpha = Double(pixels[offset + 3]) / 255.0
                        guard alpha > 0 else { continue }

                        let r = min(1.0, (Double(pixels[offset]) / 255.0) / alpha)
                        let g = min(1.0, (Double(pixels[offset + 1]) / 255.0) / alpha)
                        let b = min(1.0, (Double(pixels[offset + 2]) / 255.0) / alpha)

                        sumR += r
                        sumG += g
                        sumB += b
                        validCount += 1

                        let (_, saturation, brightness) = rgbToHSB(r: r, g: g, b: b)
                        // 偏好高饱和度且亮度适中的颜色，避开纯黑或过曝纯白
                        let brightnessWeight = 1.0 - abs(brightness - 0.58)
                        let score = saturation * 1.6 + max(0.0, brightnessWeight) * 0.4
                        if score > bestScore {
                            bestScore = score
                            bestR = r
                            bestG = g
                            bestB = b
                        }
                    }
                }

                guard validCount > 0 else {
                    colors.append(ArtworkFeatureColor(red: 0.14, green: 0.15, blue: 0.18))
                    continue
                }

                let avgR = sumR / validCount
                let avgG = sumG / validCount
                let avgB = sumB / validCount

                // 将区域内最鲜明色与区域均值按 75:25 混合，兼顾层次感与整体和谐
                let blendedR = bestR * 0.75 + avgR * 0.25
                let blendedG = bestG * 0.75 + avgG * 0.25
                let blendedB = bestB * 0.75 + avgB * 0.25

                let (hue, saturation, brightness) = rgbToHSB(r: blendedR, g: blendedG, b: blendedB)
                let adjustedSaturation = saturation > 0.06 ? min(1.0, saturation * 1.45) : saturation
                let adjustedBrightness = min(max(brightness, 0.20), 0.92)
                let (finalR, finalG, finalB) = hsbToRGB(h: hue, s: adjustedSaturation, b: adjustedBrightness)
                colors.append(ArtworkFeatureColor(red: finalR, green: finalG, blue: finalB))
            }
        }

        let refinedColors = applyMonochromeVariationIfNeeded(colors)

        return ArtworkFlowingPalette(
            c1: refinedColors[0], c2: refinedColors[1], c3: refinedColors[2],
            c4: refinedColors[3], c5: refinedColors[4], c6: refinedColors[5],
            c7: refinedColors[6], c8: refinedColors[7], c9: refinedColors[8]
        )
    }

    /// 当九个采样色之间差异过小（如纯色、极简或黑白封面）时，按斜对角交错做同色系明暗与邻近色相微调，
    /// 保证流动背景仍有柔和层次；彩色丰富的封面不会触发。
    private static func applyMonochromeVariationIfNeeded(
        _ colors: [ArtworkFeatureColor]
    ) -> [ArtworkFeatureColor] {
        guard colors.count == 9 else { return colors }

        var maxSpread = 0.0
        for i in 0..<colors.count {
            for j in (i + 1)..<colors.count {
                let dr = colors[i].red - colors[j].red
                let dg = colors[i].green - colors[j].green
                let db = colors[i].blue - colors[j].blue
                let distance = (dr * dr + dg * dg + db * db).squareRoot()
                if distance > maxSpread {
                    maxSpread = distance
                }
            }
        }

        let spreadThreshold = 0.22
        guard maxSpread < spreadThreshold else { return colors }

        let strength = (spreadThreshold - maxSpread) / spreadThreshold
        let brightnessOffsets: [Double] = [
            0.14,  0.04, -0.08,
            0.06, -0.14,  0.10,
           -0.06,  0.12, -0.16
        ]
        let hueOffsets: [Double] = [
           -0.045, -0.020,  0.025,
           -0.025,  0.045,  0.015,
            0.020, -0.035,  0.050
        ]

        return colors.enumerated().map { index, color in
            let (hue, saturation, brightness) = rgbToHSB(r: color.red, g: color.green, b: color.blue)
            let isChromatic = saturation > 0.08

            var adjustedHue = hue
            if isChromatic {
                adjustedHue = (hue + hueOffsets[index] * strength).truncatingRemainder(dividingBy: 1.0)
                if adjustedHue < 0 { adjustedHue += 1.0 }
            }

            let brightnessShift = brightnessOffsets[index] * strength
            let adjustedBrightness = min(max(brightness + brightnessShift, 0.14), 0.92)
            let adjustedSaturation: Double
            if isChromatic {
                adjustedSaturation = min(max(saturation - brightnessShift * 0.35, 0.12), 1.0)
            } else {
                adjustedSaturation = saturation
            }

            let (finalR, finalG, finalB) = hsbToRGB(
                h: adjustedHue,
                s: adjustedSaturation,
                b: adjustedBrightness
            )
            return ArtworkFeatureColor(red: finalR, green: finalG, blue: finalB)
        }
    }

    private static func rgbToHSB(r: Double, g: Double, b: Double) -> (h: Double, s: Double, b: Double) {
        let maxVal = max(r, g, b)
        let minVal = min(r, g, b)
        let delta = maxVal - minVal

        let brightness = maxVal
        let saturation = maxVal == 0 ? 0 : delta / maxVal

        var hue: Double = 0
        if delta > 0 {
            if maxVal == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if maxVal == g {
                hue = ((b - r) / delta) + 2
            } else {
                hue = ((r - g) / delta) + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return (hue, saturation, brightness)
    }

    private static func hsbToRGB(h: Double, s: Double, b: Double) -> (r: Double, g: Double, b: Double) {
        guard s > 0 else { return (b, b, b) }
        let sector = (h * 6).truncatingRemainder(dividingBy: 6)
        let index = Int(floor(sector))
        let fraction = sector - Double(index)
        let p = b * (1 - s)
        let q = b * (1 - s * fraction)
        let t = b * (1 - s * (1 - fraction))

        switch index {
        case 0: return (b, t, p)
        case 1: return (q, b, p)
        case 2: return (p, b, t)
        case 3: return (p, q, b)
        case 4: return (t, p, b)
        default: return (b, p, q)
        }
    }
}

private final class FeatureColorBox: NSObject {
    let color: ArtworkFeatureColor

    init(_ color: ArtworkFeatureColor) {
        self.color = color
    }
}

private final class MemoryFeatureColorCache: @unchecked Sendable {
    private let storage = NSCache<NSString, FeatureColorBox>()

    init(countLimit: Int) {
        storage.countLimit = countLimit
    }

    func color(forKey key: String) -> ArtworkFeatureColor? {
        storage.object(forKey: key as NSString)?.color
    }

    func insert(_ color: ArtworkFeatureColor, forKey key: String) {
        storage.setObject(FeatureColorBox(color), forKey: key as NSString)
    }
}

private final class FlowingPaletteBox: NSObject {
    let palette: ArtworkFlowingPalette

    init(_ palette: ArtworkFlowingPalette) {
        self.palette = palette
    }
}

private final class MemoryFlowingPaletteCache: @unchecked Sendable {
    private let storage = NSCache<NSString, FlowingPaletteBox>()

    init(countLimit: Int) {
        storage.countLimit = countLimit
    }

    func palette(forKey key: String) -> ArtworkFlowingPalette? {
        storage.object(forKey: key as NSString)?.palette
    }

    func insert(_ palette: ArtworkFlowingPalette, forKey key: String) {
        storage.setObject(FlowingPaletteBox(palette), forKey: key as NSString)
    }
}

private final class MemoryImageCache: @unchecked Sendable {
    private let storage = NSCache<NSString, CGImage>()
    private let fallbackStorage = NSCache<NSString, CGImage>()

    init(countLimit: Int, totalCostLimit: Int = 80 * 1024 * 1024) {
        storage.countLimit = countLimit
        storage.totalCostLimit = totalCostLimit
        fallbackStorage.countLimit = countLimit
        fallbackStorage.totalCostLimit = totalCostLimit / 2
    }

    func image(forKey key: String) -> CGImage? {
        storage.object(forKey: key as NSString)
    }

    func fallbackImage(forURLKey urlKey: String) -> CGImage? {
        fallbackStorage.object(forKey: urlKey as NSString)
    }

    func insert(_ image: CGImage, forKey key: String, urlKey: String) {
        let cost = max(image.bytesPerRow * image.height, 1)
        storage.setObject(image, forKey: key as NSString, cost: cost)

        let nsURLKey = urlKey as NSString
        if let existing = fallbackStorage.object(forKey: nsURLKey),
           max(existing.width, existing.height) > max(image.width, image.height) {
            return
        }
        fallbackStorage.setObject(image, forKey: nsURLKey, cost: cost)
    }
}

private actor DownloadCoordinator {
    private struct Entry {
        let id: UUID
        let task: Task<Data?, Never>
        var waiters: [UUID: CheckedContinuation<Data?, Never>]
        var graceCancelTask: Task<Void, Never>?
    }

    private var inFlight: [URL: Entry] = [:]

    func data(for url: URL, operation: @escaping @Sendable () async -> Data?) async -> Data? {
        guard !Task.isCancelled else { return nil }

        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: nil)
                    return
                }

                if var existing = inFlight[url] {
                    existing.graceCancelTask?.cancel()
                    existing.graceCancelTask = nil
                    existing.waiters[waiterID] = continuation
                    inFlight[url] = existing
                } else {
                    let entryID = UUID()
                    let task = Task.detached {
                        let result = await operation()
                        await self.finish(url: url, entryID: entryID, result: result)
                        return result
                    }
                    inFlight[url] = Entry(
                        id: entryID,
                        task: task,
                        waiters: [waiterID: continuation],
                        graceCancelTask: nil
                    )
                }
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(id: waiterID, for: url)
            }
        }
    }

    private func finish(url: URL, entryID: UUID, result: Data?) {
        guard let entry = inFlight[url], entry.id == entryID else { return }
        entry.graceCancelTask?.cancel()
        inFlight.removeValue(forKey: url)
        for continuation in entry.waiters.values {
            continuation.resume(returning: result)
        }
    }

    private func cancelWaiter(id: UUID, for url: URL) {
        guard var entry = inFlight[url],
              let continuation = entry.waiters.removeValue(forKey: id) else {
            return
        }
        continuation.resume(returning: nil)

        if entry.waiters.isEmpty {
            let entryID = entry.id
            entry.graceCancelTask?.cancel()
            entry.graceCancelTask = Task {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                self.cancelIfStillIdle(url: url, entryID: entryID)
            }
        }
        inFlight[url] = entry
    }

    private func cancelIfStillIdle(url: URL, entryID: UUID) {
        guard let entry = inFlight[url],
              entry.id == entryID,
              entry.waiters.isEmpty else {
            return
        }
        inFlight.removeValue(forKey: url)
        entry.task.cancel()
    }
}
