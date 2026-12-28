import CryptoKit
import Foundation
import FoundationModels
import OSLog

enum PlaylistClassificationStatus: Equatable, Sendable {
    case idle
    case classified
    case unavailable(SystemLanguageModel.Availability.UnavailableReason)
    case failed
}

@Generable(description: "一个专属歌单分组")
private struct GeneratedPlaylistGroup: Sendable {
    @Guide(description: "2到6个字的简短中文分类名，如：深夜氛围、专注纯音、港乐怀旧、欧美节奏")
    let name: String

    @Guide(description: "属于该分组的歌单数字序号数组")
    let indices: [Int]
}

@Generable(description: "将推荐歌单整理为官方专属定制歌单与3到5个精选分组")
private struct DynamicPlaylistGroupingResult: Sendable {
    @Guide(description: "属于音乐平台官方通过算法为用户个人生成的专属定制歌单数字序号数组（如私人雷达、时光雷达、新歌雷达、会员或黑胶专属、私人漫游等）；普通用户整理的歌单、搬运或已停更合集、通用风格情绪歌单必须排除；如果没有则返回空数组", .maximumCount(6))
    let officialPersonalIndices: [Int]

    @Guide(description: "其余歌单组成的3到5个互不重叠的精选分组", .count(3...5))
    let groups: [GeneratedPlaylistGroup]
}

@Generable(description: "从搜索结果中筛选出的官方雷达歌单序号")
private struct OfficialRadarFilterResult: Sendable {
    @Guide(description: "确认属于网易云音乐官方算法生成的个性化雷达歌单数字序号数组；普通用户自建、情感合集、铃声闹钟等非官方歌单必须排除；如果没有则返回空数组", .maximumCount(12))
    let officialRadarIndices: [Int]
}

struct FeaturedPlaylistSection: Identifiable, Equatable, Codable, Sendable {
    let title: String
    let itemIDs: [String]

    var id: String { title }
}

struct PlaylistClassificationResult: Equatable, Codable, Sendable {
    let promotedPersonalItemIDs: [String]
    let sections: [FeaturedPlaylistSection]
}

/// 使用 Apple 原生端侧基础模型，通过单次流式引导生成将首页推荐歌单拆分为多个独立专属区块。
/// 提速策略：
/// 1. 在网络请求阶段提前 prewarm 预热端侧模型与指令；
/// 2. 合并两阶段为单次分组输出（只输出 3~5 个组名 + 纯整数序号数组），大幅减少输出 token；
/// 3. 使用流式输出（streamResponse）边生成边展示区块，配合 greedy 采样提速；
/// 4. 按歌单列表签名缓存 3 天，二次打开零等待。
actor PlaylistClassifierService {
    private struct CachedClassification: Codable {
        let signature: String
        let result: PlaylistClassificationResult
        let cachedAt: Date
    }

    private struct CachedRadarIDs: Codable {
        let signature: String
        let itemIDs: [String]
        let cachedAt: Date
    }

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.leon.sonoscontroller",
        category: "PlaylistClassifier"
    )
    private var classificationGeneration: UInt64 = 0
    private let cacheDirectory: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = base.appendingPathComponent("SonosPlaylistClassifierCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    private let legacyCacheStorageKey = "com.leon.sonoscontroller.dynamicPlaylistSections.v4"
    private let legacyRadarCacheStorageKey = "com.leon.sonoscontroller.officialRadarPlaylistIDs.v1"
    private let cacheFileName = "dynamicPlaylistSections.v5.json"
    private let radarCacheFileName = "officialRadarPlaylistIDs.v2.json"
    private let cacheTTL: TimeInterval = 3 * 24 * 60 * 60
    private let maxItemsForSingleShot = 48
    private let maxRadarCandidates = 24
    private var fallbackSectionTitle: String { String(localized: "更多精选") }

    private static let radarFilterInstructions = """
    你是音乐编辑。请根据标题和简介，从歌单列表中严格挑出“网易云音乐官方通过算法为用户个人生成的个性化雷达歌单”。
    官方雷达特征示例：
    - 私人雷达、会员雷达/黑胶专属雷达、时光雷达、乐迷雷达、新歌雷达、宝藏雷达、神秘雷达、华语/欧美/日系/韩系私人雷达等；
    - 简介通常为平台官方口吻，例如“会员专属雷达歌单”“反复聆听你最爱的歌”“你最爱的歌手 都在这里”“搜索 XX 进入专区”“为你精心挑选”“雷达星球上的神秘歌友”等。
    必须排除：
    - 普通用户自建歌单、铃声/闹钟歌单（如“苹果闹钟 -雷达”）、情绪或风格合集（如“甜歌小雷达|心动上头”）、个人收藏或搬运歌单。
    如果不确定是否是官方雷达，宁可不选。
    """

    private static let groupingInstructions = """
    你是音乐编辑。请结合每个歌单的标题和简介完成两件事：
    1. 挑出官方专属定制歌单（officialPersonalIndices）：仅挑选音乐平台官方通过算法为用户个人生成的定制歌单（例如私人雷达、时光雷达、宝藏雷达、会员或黑胶专属、私人漫游等）。用户自建合集、第三方搬运或已停更歌单、通用风格/语种/情绪合集（如“治愈向小众英文歌”“火柴盒（已停更）”）必须排除；拿不准时不要选。
    2. 其余歌单分组（groups）：将未选入 officialPersonalIndices 的其余歌单按风格或听歌场景分成 3 到 5 个专属中文分组，分组名 2~6 字，自然有品味，不要用“全部/其他/推荐歌单”等空泛词，每个歌单序号只放进最合适的一个分组。
    """

    private var prewarmedSession: LanguageModelSession?

    /// 在拉取网络歌单的同时提前预热端侧模型，掩盖冷启动耗时。
    func prewarmIfAvailable() {
        switch SystemLanguageModel.default.availability {
        case .available:
            if prewarmedSession == nil {
                let session = LanguageModelSession(instructions: Self.groupingInstructions)
                session.prewarm()
                prewarmedSession = session
            }
        case .unavailable(let reason):
            logger.info("Skip prewarm: Foundation Model unavailable (\(self.availabilityReasonDescription(reason), privacy: .public))")
        }
    }

    @discardableResult
    func classify(
        items: [MusicServiceItem],
        onUpdate: @Sendable (PlaylistClassificationResult) async -> Void
    ) async -> PlaylistClassificationStatus {
        guard items.count >= 4 else { return .idle }

        classificationGeneration &+= 1
        let generation = classificationGeneration

        let signature = buildSignature(for: items)
        if let cached = loadValidCache(matching: signature) {
            guard !Task.isCancelled, classificationGeneration == generation else { return .idle }
            await onUpdate(cached.result)
            return .classified
        }

        switch SystemLanguageModel.default.availability {
        case .available:
            break
        case .unavailable(let reason):
            logger.notice("Skip featured playlist classification: Foundation Model unavailable (\(self.availabilityReasonDescription(reason), privacy: .public))")
            return .unavailable(reason)
        }

        let targetItems = Array(items.prefix(maxItemsForSingleShot))
        let promptLines = targetItems.enumerated().map { idx, item in
            let title = String(item.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(28))
            let subtitle = item.subtitle
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if subtitle.isEmpty {
                return "\(idx): \(title)"
            }
            return "\(idx): \(title)｜\(String(subtitle.prefix(32)))"
        }
        let prompt = promptLines.joined(separator: "\n")

        let session = takeSession()
        let options = GenerationOptions(samplingMode: .greedy)

        var latestResult = PlaylistClassificationResult(promotedPersonalItemIDs: [], sections: [])
        do {
            let stream = session.streamResponse(
                to: prompt,
                generating: DynamicPlaylistGroupingResult.self,
                options: options
            )

            for try await snapshot in stream {
                if Task.isCancelled || classificationGeneration != generation { return .idle }
                let partialResult = buildResult(
                    from: snapshot.content,
                    items: targetItems,
                    allItems: items,
                    includeUnassignedFallback: false
                )
                if (!partialResult.promotedPersonalItemIDs.isEmpty || !partialResult.sections.isEmpty),
                   partialResult != latestResult {
                    latestResult = partialResult
                    await onUpdate(partialResult)
                }
            }

            if Task.isCancelled || classificationGeneration != generation { return .idle }

            // 流式结束后，把未分配到的剩余歌单收口到「更多精选」，确保不遗漏任何歌单
            let finalSections = appendUnassignedItems(
                to: latestResult.sections,
                excludingIDs: Set(latestResult.promotedPersonalItemIDs),
                allItems: items
            )
            let finalResult = PlaylistClassificationResult(
                promotedPersonalItemIDs: latestResult.promotedPersonalItemIDs,
                sections: finalSections
            )
            if !finalResult.sections.isEmpty {
                if finalResult != latestResult {
                    await onUpdate(finalResult)
                }
                guard !Task.isCancelled, classificationGeneration == generation else { return .idle }
                saveCache(
                    CachedClassification(
                        signature: signature,
                        result: finalResult,
                        cachedAt: Date()
                    )
                )
                return .classified
            }

            logger.warning("Featured playlist classification finished with no valid sections")
            return .failed
        } catch is CancellationError {
            return .idle
        } catch {
            if Task.isCancelled { return .idle }
            logger.error("Featured playlist classification failed: \(error.localizedDescription, privacy: .public)")
            return .failed
        }
    }

    private func availabilityReasonDescription(
        _ reason: SystemLanguageModel.Availability.UnavailableReason
    ) -> String {
        switch reason {
        case .deviceNotEligible:
            return "deviceNotEligible"
        case .appleIntelligenceNotEnabled:
            return "appleIntelligenceNotEnabled"
        case .modelNotReady:
            return "modelNotReady"
        @unknown default:
            return "unknown(\(String(describing: reason)))"
        }
    }

    private func takeSession() -> LanguageModelSession {
        if let existing = prewarmedSession {
            prewarmedSession = nil
            return existing
        }
        return LanguageModelSession(instructions: Self.groupingInstructions)
    }

    private func buildResult(
        from partial: DynamicPlaylistGroupingResult.PartiallyGenerated,
        items: [MusicServiceItem],
        allItems: [MusicServiceItem],
        includeUnassignedFallback: Bool
    ) -> PlaylistClassificationResult {
        var assignedIDs = Set<String>()
        var promotedIDs: [String] = []

        if let rawPersonalIndices = partial.officialPersonalIndices {
            for idx in rawPersonalIndices {
                guard items.indices.contains(idx) else { continue }
                let itemID = items[idx].id
                if assignedIDs.insert(itemID).inserted {
                    promotedIDs.append(itemID)
                }
            }
        }

        var usedTitles = Set<String>()
        var sections: [FeaturedPlaylistSection] = []

        if let groups = partial.groups {
            for group in groups {
                guard let rawName = group.name else { continue }
                let name = rawName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: .punctuationCharacters)
                guard !name.isEmpty,
                      name != "全部",
                      name != fallbackSectionTitle,
                      !usedTitles.contains(name),
                      let rawIndices = group.indices,
                      !rawIndices.isEmpty else {
                    continue
                }

                var sectionItemIDs: [String] = []
                for idx in rawIndices {
                    guard items.indices.contains(idx) else { continue }
                    let itemID = items[idx].id
                    if assignedIDs.insert(itemID).inserted {
                        sectionItemIDs.append(itemID)
                    }
                }

                if !sectionItemIDs.isEmpty {
                    usedTitles.insert(name)
                    sections.append(FeaturedPlaylistSection(title: name, itemIDs: sectionItemIDs))
                }
            }
        }

        let resolvedSections = includeUnassignedFallback
            ? appendUnassignedItems(to: sections, excludingIDs: Set(promotedIDs), allItems: allItems)
            : sections

        return PlaylistClassificationResult(
            promotedPersonalItemIDs: promotedIDs,
            sections: resolvedSections
        )
    }

    private func appendUnassignedItems(
        to sections: [FeaturedPlaylistSection],
        excludingIDs: Set<String>,
        allItems: [MusicServiceItem]
    ) -> [FeaturedPlaylistSection] {
        var assignedIDs = Set(sections.flatMap(\.itemIDs))
        assignedIDs.formUnion(excludingIDs)
        let remainingIDs = allItems.map(\.id).filter { !assignedIDs.contains($0) }
        guard !remainingIDs.isEmpty else { return sections }
        return sections + [FeaturedPlaylistSection(title: fallbackSectionTitle, itemIDs: remainingIDs)]
    }

    private func buildSignature(for items: [MusicServiceItem]) -> String {
        let raw = items
            .map { "\($0.id):\($0.title):\(String($0.subtitle.prefix(32)))" }
            .joined(separator: "|")
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func filterOfficialRadarPlaylists(items: [MusicServiceItem]) async -> [String] {
        guard !items.isEmpty else { return [] }

        let targetItems = Array(items.prefix(maxRadarCandidates))
        let signature = buildSignature(for: targetItems)
        if let cached = loadValidRadarCache(matching: signature) {
            return cached.itemIDs
        }

        guard case .available = SystemLanguageModel.default.availability else {
            return []
        }

        let promptLines = targetItems.enumerated().map { idx, item in
            let title = String(item.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
            let subtitle = item.subtitle
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if subtitle.isEmpty {
                return "\(idx): \(title)"
            }
            return "\(idx): \(title)｜\(String(subtitle.prefix(40)))"
        }
        let prompt = promptLines.joined(separator: "\n")

        let session = LanguageModelSession(instructions: Self.radarFilterInstructions)
        let options = GenerationOptions(samplingMode: .greedy)

        do {
            let response = try await session.respond(
                to: prompt,
                generating: OfficialRadarFilterResult.self,
                options: options
            )
            if Task.isCancelled { return [] }

            var seen = Set<String>()
            var matchedIDs: [String] = []
            for idx in response.content.officialRadarIndices {
                guard targetItems.indices.contains(idx) else { continue }
                let id = targetItems[idx].id
                if seen.insert(id).inserted {
                    matchedIDs.append(id)
                }
            }

            saveRadarCache(
                CachedRadarIDs(
                    signature: signature,
                    itemIDs: matchedIDs,
                    cachedAt: Date()
                )
            )
            return matchedIDs
        } catch is CancellationError {
            return []
        } catch {
            logger.error("Official radar filtering failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func loadValidRadarCache(matching signature: String) -> CachedRadarIDs? {
        guard let url = cacheDirectory?.appendingPathComponent(radarCacheFileName),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CachedRadarIDs.self, from: data),
              decoded.signature == signature,
              Date().timeIntervalSince(decoded.cachedAt) < cacheTTL else {
            return nil
        }
        return decoded
    }

    private func saveRadarCache(_ cached: CachedRadarIDs) {
        UserDefaults.standard.removeObject(forKey: legacyRadarCacheStorageKey)
        guard let url = cacheDirectory?.appendingPathComponent(radarCacheFileName),
              let encoded = try? JSONEncoder().encode(cached) else {
            return
        }
        try? encoded.write(to: url, options: .atomic)
    }

    private func loadValidCache(matching signature: String) -> CachedClassification? {
        guard let url = cacheDirectory?.appendingPathComponent(cacheFileName),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CachedClassification.self, from: data),
              decoded.signature == signature,
              Date().timeIntervalSince(decoded.cachedAt) < cacheTTL else {
            return nil
        }
        return decoded
    }

    private func saveCache(_ cached: CachedClassification) {
        UserDefaults.standard.removeObject(forKey: legacyCacheStorageKey)
        guard let url = cacheDirectory?.appendingPathComponent(cacheFileName),
              let encoded = try? JSONEncoder().encode(cached) else {
            return
        }
        try? encoded.write(to: url, options: .atomic)
    }
}
