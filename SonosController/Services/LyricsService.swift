import CryptoKit
import Foundation

actor LyricsService {
    static let shared = LyricsService()

    private let session: URLSession
    private let parser = LyricsParser()
    private let cacheDirectory: URL?
    private let maxMemoryCacheEntries = 100
    private let maxDiskCacheFiles = 400
    private let maxDiskCacheAge: TimeInterval = 30 * 24 * 3600
    private var memoryCache: [String: LyricsDocument] = [:]
    private var memoryCacheOrder: [String] = []
    private var inFlightTasks: [String: Task<LyricsDocument?, Error>] = [:]
    private var diskWritesSincePrune = 0

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)

        let baseDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let dir = baseDir?.appendingPathComponent("SonosLyricsCache", isDirectory: true)
        if let dir {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        self.cacheDirectory = dir
    }

    func fetchLyrics(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        let title = track.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != NowPlayingTrack.emptyTitle, title != "暂无播放内容" else {
            return nil
        }

        let cacheKey = makeCacheKey(for: track)
        if let cached = memoryCachedDocument(forKey: cacheKey) {
            return cached
        }
        if let diskCached = loadFromDisk(key: cacheKey) {
            storeInMemory(diskCached, forKey: cacheKey)
            return diskCached
        }

        if let existingTask = inFlightTasks[cacheKey] {
            return try await existingTask.value
        }

        let task = Task<LyricsDocument?, Error> {
            try await self.performRemoteLyricsFetch(for: track, cacheKey: cacheKey)
        }
        inFlightTasks[cacheKey] = task
        defer {
            inFlightTasks.removeValue(forKey: cacheKey)
        }
        return try await task.value
    }

    private func performRemoteLyricsFetch(
        for track: NowPlayingTrack,
        cacheKey: String
    ) async throws -> LyricsDocument? {
        var lastError: Error?

        // 1. 优先尝试网易云音乐（支持原文 + 中文翻译）
        do {
            if let netEaseLyrics = try await fetchFromNetEase(for: track) {
                saveToCache(netEaseLyrics, key: cacheKey)
                return netEaseLyrics
            }
        } catch {
            if Task.isCancelled { throw error }
            lastError = error
        }

        // 2. 未命中时回退到开放歌词库 LRCLIB
        do {
            if let lrcLibLyrics = try await fetchFromLRCLIB(for: track) {
                saveToCache(lrcLibLyrics, key: cacheKey)
                return lrcLibLyrics
            }
        } catch {
            if Task.isCancelled { throw error }
            lastError = error
        }

        if let lastError {
            throw lastError
        }
        return nil
    }

    // MARK: - NetEase Cloud Music

    private func fetchFromNetEase(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        if let directSongID = extractNetEaseSongID(from: track.resourceURI),
           let doc = try await fetchNetEaseLyrics(songID: directSongID) {
            return doc
        }

        let searchQuery = [track.title, track.artist]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard !searchQuery.isEmpty else { return nil }

        var components = URLComponents(string: "https://music.163.com/api/search/get/web")
        components?.queryItems = [
            URLQueryItem(name: "csrf_token", value: ""),
            URLQueryItem(name: "s", value: searchQuery),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "offset", value: "0"),
            URLQueryItem(name: "total", value: "true"),
            URLQueryItem(name: "limit", value: "8")
        ]

        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }

        let decoded = try JSONDecoder().decode(NetEaseSearchResponse.self, from: data)
        let songs = decoded.result?.songs ?? []
        guard let bestMatch = selectBestNetEaseMatch(from: songs, target: track) else {
            return nil
        }

        return try await fetchNetEaseLyrics(songID: bestMatch.id)
    }

    private func fetchNetEaseLyrics(songID: Int) async throws -> LyricsDocument? {
        if let decoded = try await fetchNetEaseLyricV1(songID: songID),
           let doc = buildNetEaseDocument(from: decoded) {
            return doc
        }

        if let decoded = try await fetchNetEaseLyricLegacy(songID: songID),
           let doc = buildNetEaseDocument(from: decoded) {
            return doc
        }

        return nil
    }

    /// 优先请求网易云新版歌词接口，同时拉取逐字歌词（yrc）、普通逐行（lrc）与翻译。
    private func fetchNetEaseLyricV1(songID: Int) async throws -> NetEaseLyricResponse? {
        guard let url = URL(string: "https://interface3.music.163.com/api/song/lyric/v1") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        let body = "id=\(songID)&cp=false&tv=0&lv=0&rv=0&kv=0&yv=0&ytv=0&yrv=0"
        request.httpBody = Data(body.utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }

        return try? JSONDecoder().decode(NetEaseLyricResponse.self, from: data)
    }

    private func fetchNetEaseLyricLegacy(songID: Int) async throws -> NetEaseLyricResponse? {
        var components = URLComponents(string: "https://music.163.com/api/song/lyric")
        components?.queryItems = [
            URLQueryItem(name: "id", value: String(songID)),
            URLQueryItem(name: "lv", value: "1"),
            URLQueryItem(name: "tv", value: "1")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }

        return try? JSONDecoder().decode(NetEaseLyricResponse.self, from: data)
    }

    private func buildNetEaseDocument(from decoded: NetEaseLyricResponse) -> LyricsDocument? {
        let source = String(localized: "网易云音乐")
        let translation = decoded.ytlrc?.lyric ?? decoded.tlyric?.lyric

        if let yrc = decoded.yrc?.lyric,
           !yrc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let wordTimedDoc = parser.parseWordTimed(
               yrcText: yrc,
               translationText: translation,
               source: source
           ) {
            return wordTimedDoc
        }

        guard let primary = decoded.lrc?.lyric,
              !primary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return parser.parse(
            primaryText: primary,
            translationText: decoded.tlyric?.lyric,
            source: source
        )
    }

    private func extractNetEaseSongID(from resourceURI: String) -> Int? {
        let queryItems = URLComponents(string: resourceURI)?.queryItems
        let sidMatches = queryItems?.contains(where: { $0.name == "sid" && $0.value == "165" }) ?? false
        guard sidMatches else { return nil }
        let withoutQuery = resourceURI.split(separator: "?", maxSplits: 1).first.map(String.init) ?? resourceURI
        let decoded = withoutQuery.removingPercentEncoding ?? withoutQuery
        let stripped = decoded.replacingOccurrences(of: ".mp3", with: "", options: .caseInsensitive)

        let digits = stripped.reversed().prefix { $0.isNumber }.reversed()
        let numberString = String(digits)
        guard numberString.count >= 5, let songID = Int(numberString) else {
            return nil
        }
        return songID
    }

    private func selectBestNetEaseMatch(
        from songs: [NetEaseSong],
        target: NowPlayingTrack
    ) -> NetEaseSong? {
        let targetTitle = normalizeText(target.title)
        let targetArtist = normalizeText(target.artist)
        let targetDuration = target.durationSeconds

        var bestSong: NetEaseSong?
        var bestScore = -1000.0

        for song in songs {
            var score = 0.0
            let songTitle = normalizeText(song.name)
            let artistNames = song.artists.map { normalizeText($0.name) }

            if songTitle == targetTitle {
                score += 50
            } else if songTitle.contains(targetTitle) || targetTitle.contains(songTitle) {
                score += 25
            }

            if !targetArtist.isEmpty {
                if artistNames.contains(where: { $0 == targetArtist }) {
                    score += 40
                } else if artistNames.contains(where: { $0.contains(targetArtist) || targetArtist.contains($0) }) {
                    score += 20
                }
            }

            if targetDuration > 0, let durationMs = song.duration, durationMs > 0 {
                let delta = abs(Double(durationMs) / 1000.0 - targetDuration)
                if delta <= 2.5 {
                    score += 35
                } else if delta <= 6.0 {
                    score += 15
                } else if delta > 15.0 {
                    score -= 30
                }
            }

            if score > bestScore {
                bestScore = score
                bestSong = song
            }
        }

        return bestScore >= 20 ? bestSong : nil
    }

    // MARK: - LRCLIB Fallback

    private func fetchFromLRCLIB(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        if let exact = try await fetchExactFromLRCLIB(for: track) {
            return exact
        }
        return try await searchFromLRCLIB(for: track)
    }

    private func fetchExactFromLRCLIB(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        guard !track.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        var components = URLComponents(string: "https://lrclib.net/api/get")
        var items = [
            URLQueryItem(name: "track_name", value: track.title),
            URLQueryItem(name: "artist_name", value: track.artist)
        ]
        let album = track.album.trimmingCharacters(in: .whitespacesAndNewlines)
        if !album.isEmpty {
            items.append(URLQueryItem(name: "album_name", value: album))
        }
        if track.durationSeconds.isFinite, track.durationSeconds > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(track.durationSeconds.rounded()))))
        }
        components?.queryItems = items

        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("SonosController/1.0 (https://github.com/local/sonos-controller)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }

        let record = try JSONDecoder().decode(LRCLIBRecord.self, from: data)
        return document(from: record)
    }

    private func searchFromLRCLIB(for track: NowPlayingTrack) async throws -> LyricsDocument? {
        var components = URLComponents(string: "https://lrclib.net/api/search")
        var items = [URLQueryItem(name: "track_name", value: track.title)]
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !artist.isEmpty {
            items.append(URLQueryItem(name: "artist_name", value: artist))
        }
        components?.queryItems = items

        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("SonosController/1.0 (https://github.com/local/sonos-controller)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            return nil
        }

        let records = try JSONDecoder().decode([LRCLIBRecord].self, from: data)
        guard !records.isEmpty else { return nil }

        let sorted = records.sorted { lhs, rhs in
            scoreLRCLIB(lhs, target: track) > scoreLRCLIB(rhs, target: track)
        }

        for record in sorted {
            if let doc = document(from: record) {
                return doc
            }
        }
        return nil
    }

    private func scoreLRCLIB(_ record: LRCLIBRecord, target: NowPlayingTrack) -> Double {
        var score = 0.0
        if let synced = record.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            score += 40
        }
        if target.durationSeconds > 0, let duration = record.duration, duration > 0 {
            let delta = abs(duration - target.durationSeconds)
            if delta <= 2.5 {
                score += 35
            } else if delta <= 6.0 {
                score += 15
            } else if delta > 15.0 {
                score -= 25
            }
        }
        return score
    }

    private func document(from record: LRCLIBRecord) -> LyricsDocument? {
        if let synced = record.syncedLyrics,
           !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let doc = parser.parse(primaryText: synced, source: "LRCLIB") {
            return doc
        }
        if let plain = record.plainLyrics,
           !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let doc = parser.parse(primaryText: plain, source: "LRCLIB") {
            return doc
        }
        return nil
    }

    // MARK: - Cache & Normalization

    private func makeCacheKey(for track: NowPlayingTrack) -> String {
        let raw = "v3|\(normalizeText(track.title))|\(normalizeText(track.artist))|\(Int(track.durationSeconds.rounded()))"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func normalizeText(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    private func cacheFileURL(for key: String) -> URL? {
        cacheDirectory?.appendingPathComponent("\(key).json")
    }

    private func loadFromDisk(key: String) -> LyricsDocument? {
        guard let url = cacheFileURL(for: key),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(LyricsDocument.self, from: data)
    }

    private func memoryCachedDocument(forKey key: String) -> LyricsDocument? {
        guard let doc = memoryCache[key] else { return nil }
        touchMemoryKey(key)
        return doc
    }

    private func storeInMemory(_ document: LyricsDocument, forKey key: String) {
        memoryCache[key] = document
        touchMemoryKey(key)
        while memoryCacheOrder.count > maxMemoryCacheEntries {
            let evictedKey = memoryCacheOrder.removeFirst()
            memoryCache.removeValue(forKey: evictedKey)
        }
    }

    private func touchMemoryKey(_ key: String) {
        if let existingIndex = memoryCacheOrder.firstIndex(of: key) {
            memoryCacheOrder.remove(at: existingIndex)
        }
        memoryCacheOrder.append(key)
    }

    private func saveToCache(_ document: LyricsDocument, key: String) {
        storeInMemory(document, forKey: key)
        guard let url = cacheFileURL(for: key),
              let data = try? JSONEncoder().encode(document) else {
            return
        }
        try? data.write(to: url, options: .atomic)
        diskWritesSincePrune += 1
        if diskWritesSincePrune == 1 || diskWritesSincePrune >= 20 {
            diskWritesSincePrune = 0
            pruneDiskCacheIfNeeded()
        }
    }

    private func pruneDiskCacheIfNeeded() {
        guard let cacheDirectory else { return }
        let fileManager = FileManager.default
        let resourceKeys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        guard let fileURLs = try? fileManager.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: Array(resourceKeys),
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let now = Date()
        var validEntries: [(url: URL, modifiedAt: Date)] = []

        for fileURL in fileURLs {
            guard let values = try? fileURL.resourceValues(forKeys: resourceKeys),
                  values.isRegularFile == true else {
                continue
            }
            let modifiedAt = values.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(modifiedAt) > maxDiskCacheAge {
                try? fileManager.removeItem(at: fileURL)
            } else {
                validEntries.append((fileURL, modifiedAt))
            }
        }

        guard validEntries.count > maxDiskCacheFiles else { return }
        let sortedOldestFirst = validEntries.sorted { $0.modifiedAt < $1.modifiedAt }
        let excessCount = sortedOldestFirst.count - maxDiskCacheFiles
        for entry in sortedOldestFirst.prefix(excessCount) {
            try? fileManager.removeItem(at: entry.url)
        }
    }
}

private struct NetEaseSearchResponse: Decodable {
    let result: NetEaseSearchResult?
}

private struct NetEaseSearchResult: Decodable {
    let songs: [NetEaseSong]?
}

private struct NetEaseSong: Decodable {
    let id: Int
    let name: String
    let artists: [NetEaseArtist]
    let duration: Int?
}

private struct NetEaseArtist: Decodable {
    let name: String
}

private struct NetEaseLyricResponse: Decodable {
    let lrc: NetEaseLyricBlock?
    let tlyric: NetEaseLyricBlock?
    let yrc: NetEaseLyricBlock?
    let ytlrc: NetEaseLyricBlock?
}

private struct NetEaseLyricBlock: Decodable {
    let lyric: String?
}

private struct LRCLIBRecord: Decodable {
    let syncedLyrics: String?
    let plainLyrics: String?
    let duration: Double?
}
