import Foundation

struct LyricWord: Equatable, Codable, Sendable {
    let text: String
    let startTime: Double
    let duration: Double

    var endTime: Double {
        startTime + max(duration, 0)
    }
}

struct LyricLine: Identifiable, Equatable, Codable, Sendable {
    let id: Int
    let time: Double?
    let duration: Double?
    let text: String
    let translation: String?
    let words: [LyricWord]?

    init(
        id: Int,
        time: Double?,
        duration: Double? = nil,
        text: String,
        translation: String?,
        words: [LyricWord]? = nil
    ) {
        self.id = id
        self.time = time
        self.duration = duration
        self.text = text
        self.translation = translation
        self.words = words
    }

    var hasWordTiming: Bool {
        guard let words else { return false }
        return !words.isEmpty
    }
}

struct LyricsDocument: Equatable, Codable, Sendable {
    let lines: [LyricLine]
    let isSynced: Bool
    let source: String

    var hasWordTiming: Bool {
        lines.contains(where: \.hasWordTiming)
    }

    var hasTranslations: Bool {
        lines.contains {
            guard let translation = $0.translation else { return false }
            return !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

enum LyricsLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded(LyricsDocument)
    case empty
    case failed(String)

    var hasTranslations: Bool {
        if case .loaded(let document) = self {
            return document.hasTranslations
        }
        return false
    }
}
