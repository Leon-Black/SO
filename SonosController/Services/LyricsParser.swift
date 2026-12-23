import Foundation

struct LyricsParser: Sendable {
    private struct TimedFragment: Sendable {
        let time: Double
        let duration: Double?
        let text: String
        let words: [LyricWord]?
    }

    private struct YrcMetadataLine: Decodable {
        struct Component: Decodable {
            let tx: String?
        }

        let t: Int?
        let c: [Component]?
    }

    func parse(
        primaryText: String,
        translationText: String? = nil,
        source: String
    ) -> LyricsDocument? {
        let primaryFragments = parseTimedFragments(from: primaryText)

        if !primaryFragments.isEmpty {
            let translationFragments = translationText.map(parseTimedFragments(from:)) ?? []
            let merged = merge(primary: primaryFragments, translations: translationFragments)
            guard !merged.isEmpty else { return nil }
            return LyricsDocument(lines: merged, isSynced: true, source: source)
        }

        let plainLines = parsePlainLines(from: primaryText)
        guard !plainLines.isEmpty else { return nil }
        return LyricsDocument(lines: plainLines, isSynced: false, source: source)
    }

    /// 解析网易云逐字歌词（YRC 格式）：
    /// - 逐字行：`[行起始毫秒,行时长毫秒](字起始毫秒,字时长毫秒,0)字...`
    /// - 元数据行：`{"t":0,"c":[{"tx":"作词: "},{"tx":"..."}]}`
    /// 若未能解析出任何有效逐字行，则返回 `nil`，由上层回退到普通逐行歌词。
    func parseWordTimed(
        yrcText: String,
        translationText: String? = nil,
        source: String
    ) -> LyricsDocument? {
        let primaryFragments = parseYrcFragments(from: yrcText)
        guard primaryFragments.contains(where: { !($0.words?.isEmpty ?? true) }) else {
            return nil
        }

        let translationFragments = translationText.map(parseTimedFragments(from:)) ?? []
        let merged = merge(primary: primaryFragments, translations: translationFragments)
        guard !merged.isEmpty else { return nil }
        return LyricsDocument(lines: merged, isSynced: true, source: source)
    }

    // MARK: - NetEase YRC Parsing

    private func parseYrcFragments(from rawText: String) -> [TimedFragment] {
        var fragments: [TimedFragment] = []
        let lines = rawText.components(separatedBy: .newlines)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("{") {
                if let metadataFragment = parseYrcMetadataLine(trimmed) {
                    fragments.append(metadataFragment)
                }
                continue
            }

            if trimmed.hasPrefix("["),
               let timedFragment = parseYrcTimedLine(trimmed) {
                fragments.append(timedFragment)
            }
        }

        return fragments.sorted { $0.time < $1.time }
    }

    private func parseYrcMetadataLine(_ line: String) -> TimedFragment? {
        guard let metadata = decodeMetadataLine(line) else {
            return nil
        }

        return TimedFragment(time: metadata.timeSeconds, duration: nil, text: metadata.text, words: nil)
    }

    private func decodeMetadataLine(_ line: String) -> (timeSeconds: Double, text: String)? {
        guard line.hasPrefix("{"),
              let data = line.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(YrcMetadataLine.self, from: data),
              let components = decoded.c else {
            return nil
        }

        let text = components
            .compactMap(\.tx)
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let timeSeconds = Double(max(decoded.t ?? 0, 0)) / 1000.0
        return (timeSeconds, text)
    }

    private func parseYrcTimedLine(_ line: String) -> TimedFragment? {
        guard line.first == "[",
              let closeBracket = line.firstIndex(of: "]") else {
            return nil
        }

        let header = line[line.index(after: line.startIndex)..<closeBracket]
        let headerParts = header.split(separator: ",")
        guard headerParts.count >= 2,
              let lineStartMs = Double(headerParts[0]),
              let lineDurationMs = Double(headerParts[1]),
              lineStartMs >= 0,
              lineDurationMs >= 0 else {
            return nil
        }

        let body = String(line[line.index(after: closeBracket)...])
        let words = parseYrcWords(from: body)
        guard !words.isEmpty else { return nil }

        let joinedText = words.map(\.text).joined()
        let cleanedText = joinedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedText.isEmpty else { return nil }

        return TimedFragment(
            time: lineStartMs / 1000.0,
            duration: lineDurationMs / 1000.0,
            text: joinedText,
            words: words
        )
    }

    private func parseYrcWords(from body: String) -> [LyricWord] {
        var words: [LyricWord] = []
        var cursor = body.startIndex

        while cursor < body.endIndex {
            let openParen = findNextWordTagStart(in: body, from: cursor)
            guard openParen < body.endIndex else {
                break
            }
            guard let closeParen = body[openParen...].firstIndex(of: ")") else {
                break
            }

            let tag = body[body.index(after: openParen)..<closeParen]
            let parts = tag.split(separator: ",")
            guard parts.count >= 2,
                  let startMs = Double(parts[0]),
                  let durationMs = Double(parts[1]),
                  startMs >= 0,
                  durationMs >= 0 else {
                cursor = body.index(after: closeParen)
                continue
            }

            let contentStart = body.index(after: closeParen)
            let nextTagStart = findNextWordTagStart(in: body, from: contentStart)
            let content = String(body[contentStart..<nextTagStart])

            if !content.isEmpty {
                words.append(
                    LyricWord(
                        text: content,
                        startTime: startMs / 1000.0,
                        duration: durationMs / 1000.0
                    )
                )
            }

            cursor = nextTagStart
        }

        return words
    }

    /// 定位下一个合法 `(数字,数字,...)` 逐字标记的位置，避免歌词正文里出现普通括号（如 `(yeah)`）时误截断。
    private func findNextWordTagStart(in text: String, from start: String.Index) -> String.Index {
        var searchIndex = start
        while searchIndex < text.endIndex,
              let candidate = text[searchIndex...].firstIndex(of: "(") {
            if let close = text[candidate...].firstIndex(of: ")") {
                let inside = text[text.index(after: candidate)..<close]
                let parts = inside.split(separator: ",")
                if parts.count >= 2,
                   parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
                    return candidate
                }
            }
            searchIndex = text.index(after: candidate)
        }
        return text.endIndex
    }

    // MARK: - Standard LRC Parsing

    private func parseTimedFragments(from rawText: String) -> [TimedFragment] {
        var metadataFragments: [TimedFragment] = []
        var lyricFragments: [TimedFragment] = []
        let lines = rawText.components(separatedBy: .newlines)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("{") {
                if let metadataFragment = parseYrcMetadataLine(trimmed) {
                    metadataFragments.append(metadataFragment)
                }
                continue
            }

            let (timestamps, lyricContent) = extractTimestamps(from: trimmed)
            guard !timestamps.isEmpty else { continue }

            let cleanedContent = lyricContent.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedContent.isEmpty else { continue }

            for timestamp in timestamps {
                lyricFragments.append(
                    TimedFragment(
                        time: timestamp,
                        duration: nil,
                        text: cleanedContent,
                        words: nil
                    )
                )
            }
        }

        guard !lyricFragments.isEmpty else { return [] }
        return (metadataFragments + lyricFragments).sorted { $0.time < $1.time }
    }

    private func extractTimestamps(from line: String) -> ([Double], String) {
        var timestamps: [Double] = []
        var cursor = line.startIndex

        while cursor < line.endIndex, line[cursor] == "[" {
            guard let closeIndex = line[cursor...].firstIndex(of: "]") else {
                break
            }
            let tag = String(line[line.index(after: cursor)..<closeIndex])
            if let seconds = parseTimestampTag(tag) {
                timestamps.append(seconds)
                cursor = line.index(after: closeIndex)
            } else if timestamps.isEmpty {
                // Skip non-time metadata tags like [ar:...], [ti:...], [by:...]
                return ([], "")
            } else {
                break
            }
        }

        let remaining = String(line[cursor...])
        return (timestamps, remaining)
    }

    private func parseTimestampTag(_ tag: String) -> Double? {
        let parts = tag.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let minutes = Double(parts[0]) else {
            return nil
        }

        let secondPart = parts[1].replacingOccurrences(of: ":", with: ".")
        guard let seconds = Double(secondPart),
              minutes.isFinite, seconds.isFinite,
              minutes >= 0, seconds >= 0 else {
            return nil
        }
        return minutes * 60 + seconds
    }

    private func merge(
        primary: [TimedFragment],
        translations: [TimedFragment]
    ) -> [LyricLine] {
        var result: [LyricLine] = []
        var usedTranslationIndices = Set<Int>()

        for (index, item) in primary.enumerated() {
            var matchedTranslation: String?
            var bestDelta = Double.greatestFiniteMagnitude
            var bestTranslationIndex: Int?

            for (tIndex, tItem) in translations.enumerated() where !usedTranslationIndices.contains(tIndex) {
                let delta = abs(tItem.time - item.time)
                if delta <= 0.6, delta < bestDelta {
                    bestDelta = delta
                    bestTranslationIndex = tIndex
                }
            }

            if let bestTranslationIndex {
                let candidate = translations[bestTranslationIndex].text
                if candidate != item.text.trimmingCharacters(in: .whitespacesAndNewlines) {
                    matchedTranslation = candidate
                    usedTranslationIndices.insert(bestTranslationIndex)
                }
            }

            result.append(
                LyricLine(
                    id: index,
                    time: item.time,
                    duration: item.duration,
                    text: item.text,
                    translation: matchedTranslation,
                    words: item.words
                )
            )
        }

        return result
    }

    private func parsePlainLines(from rawText: String) -> [LyricLine] {
        var resolvedLines: [String] = []
        var hasLyricBody = false

        for rawLine in rawText.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("{") {
                if let metadata = decodeMetadataLine(trimmed) {
                    resolvedLines.append(metadata.text)
                }
                continue
            }

            hasLyricBody = true
            resolvedLines.append(trimmed)
        }

        guard hasLyricBody else { return [] }

        return resolvedLines.enumerated().map { index, text in
            LyricLine(id: index, time: nil, text: text, translation: nil)
        }
    }
}
