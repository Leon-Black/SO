import Foundation

struct LyricsParser: Sendable {
    private struct TimedFragment: Sendable {
        let time: Double
        let duration: Double?
        let text: String
        let words: [LyricWord]?
    }

    /// 匹配歌词开头常见的中英文演职员/制作信息行（如「作词：xxx」「Composed by xxx」）。
    /// 仅用于歌词开头连续行清洗，遇到第一句正式歌词即停止，避免误伤正文。
    private static let leadingCreditRegex: NSRegularExpression? = {
        let zhRoles = [
            "作\\s*词", "填\\s*词", "中\\s*文\\s*词", "英\\s*文\\s*词", "词\\s*曲", "词",
            "作\\s*曲", "原\\s*曲", "曲",
            "编\\s*曲", "和\\s*声\\s*编\\s*写", "弦\\s*乐\\s*编\\s*写",
            "制\\s*作\\s*人?", "联\\s*合\\s*制\\s*作\\s*人?", "执\\s*行\\s*制\\s*作\\s*人?", "配\\s*唱\\s*制\\s*作\\s*人?",
            "监\\s*制", "弦\\s*乐\\s*监\\s*制", "音\\s*乐\\s*总\\s*监",
            "出\\s*品\\s*人?", "联\\s*合\\s*出\\s*品", "发\\s*行", "统\\s*筹", "企\\s*划", "策\\s*划", "宣\\s*传", "推\\s*广", "营\\s*销", "版\\s*权",
            "录\\s*音\\s*(?:师|室|棚)?", "人\\s*声\\s*录\\s*音", "乐\\s*器\\s*录\\s*音",
            "混\\s*音\\s*(?:师|室)?", "缩\\s*混", "后\\s*期", "音\\s*频\\s*编\\s*辑", "人\\s*声\\s*编\\s*辑",
            "母\\s*带\\s*(?:处\\s*理|工\\s*程\\s*师|后\\s*期)?",
            "和\\s*声", "伴\\s*唱", "声\\s*乐\\s*指\\s*导",
            "吉\\s*他", "木\\s*吉\\s*他", "电\\s*吉\\s*他", "贝\\s*斯", "鼓", "键\\s*盘", "钢\\s*琴",
            "弦\\s*乐", "大\\s*提\\s*琴", "小\\s*提\\s*琴", "萨\\s*克\\s*斯", "合\\s*成\\s*器", "打\\s*击\\s*乐",
            "笛\\s*子", "古\\s*筝", "二\\s*胡", "琵\\s*琶", "唢\\s*呐",
            "原\\s*唱", "翻\\s*唱", "演\\s*唱", "歌\\s*手", "歌\\s*名", "专\\s*辑",
            "调\\s*校", "调\\s*教", "曲\\s*绘", "文\\s*案", "封\\s*面", "视\\s*觉", "鸣\\s*谢", "特\\s*别\\s*鸣\\s*谢"
        ].joined(separator: "|")

        let enColonRoles = [
            "lyrics?", "lyricist", "music", "composer", "arranger", "arrangement",
            "producer", "executive\\s+producer", "co-?producer",
            "mixing", "mastering", "recording", "vocals?", "backing\\s+vocals?",
            "guitar", "bass", "drums", "piano", "keyboard", "strings", "synthesizer",
            "artist", "title", "album", "op", "sp", "pv"
        ].joined(separator: "|")

        let enByRoles = [
            "(?:lyrics?|words?|music|composed|written|arranged|produced|mixed|mastered|recorded|performed)\\s+by"
        ].joined(separator: "|")

        let pattern = #"^(?:(?:\#(zhRoles)|\#(enColonRoles))\s*[:：]|(?:\#(enByRoles))(?:\s*[:：]|\s+\S))"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    func parse(
        primaryText: String,
        translationText: String? = nil,
        source: String
    ) -> LyricsDocument? {
        let primaryFragments = stripLeadingCreditFragments(parseTimedFragments(from: primaryText))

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
    /// - 元数据行：`{"t":0,"c":[{"tx":"作词: "},{"tx":"..."}]}`（自动跳过，不混入歌词正文）
    /// 若未能解析出任何有效逐字行，则返回 `nil`，由上层回退到普通逐行歌词。
    func parseWordTimed(
        yrcText: String,
        translationText: String? = nil,
        source: String
    ) -> LyricsDocument? {
        let primaryFragments = stripLeadingCreditFragments(parseYrcFragments(from: yrcText))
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

            // 跳过网易云结构化元数据行（作词、作曲、编曲等）
            if trimmed.hasPrefix("{") {
                continue
            }

            if trimmed.hasPrefix("["),
               let timedFragment = parseYrcTimedLine(trimmed) {
                fragments.append(timedFragment)
            }
        }

        return fragments.sorted { $0.time < $1.time }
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
        var lyricFragments: [TimedFragment] = []
        let lines = rawText.components(separatedBy: .newlines)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // 跳过网易云结构化元数据行（作词、作曲、编曲等）
            if trimmed.hasPrefix("{") {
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
        return lyricFragments.sorted { $0.time < $1.time }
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

        for rawLine in rawText.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            // 跳过网易云结构化元数据行
            if trimmed.hasPrefix("{") {
                continue
            }

            resolvedLines.append(trimmed)
        }

        let cleanedLines = stripLeadingCreditStrings(resolvedLines)
        guard !cleanedLines.isEmpty else { return [] }

        return cleanedLines.enumerated().map { index, text in
            LyricLine(id: index, time: nil, text: text, translation: nil)
        }
    }

    // MARK: - Credit Metadata Filtering

    private func stripLeadingCreditFragments(_ fragments: [TimedFragment]) -> [TimedFragment] {
        guard !fragments.isEmpty else { return fragments }
        var firstLyricIndex = 0
        while firstLyricIndex < fragments.count,
              isLeadingCreditLine(fragments[firstLyricIndex].text) {
            firstLyricIndex += 1
        }
        guard firstLyricIndex > 0, firstLyricIndex < fragments.count else {
            return fragments
        }
        return Array(fragments[firstLyricIndex...])
    }

    private func stripLeadingCreditStrings(_ lines: [String]) -> [String] {
        guard !lines.isEmpty else { return lines }
        var firstLyricIndex = 0
        while firstLyricIndex < lines.count,
              isLeadingCreditLine(lines[firstLyricIndex]) {
            firstLyricIndex += 1
        }
        guard firstLyricIndex > 0, firstLyricIndex < lines.count else {
            return lines
        }
        return Array(lines[firstLyricIndex...])
    }

    private func isLeadingCreditLine(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let regex = Self.leadingCreditRegex else {
            return false
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return regex.firstMatch(in: trimmed, options: [], range: range) != nil
    }
}
