import CommonCrypto
import CryptoKit
import Foundation
import OSLog

enum NetEaseWebClientError: LocalizedError, Sendable {
    case invalidEndpoint
    case encryptionFailed
    case invalidResponse
    case missingSessionCookie
    case sessionExpired
    case trackAlreadyInPlaylist
    case unsupportedTrackIdentifier
    case serverError(code: Int, message: String?)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            String(localized: "网易云直连服务地址无效")
        case .encryptionFailed:
            String(localized: "请求加密失败")
        case .invalidResponse:
            String(localized: "无法解析网易云返回的数据")
        case .missingSessionCookie:
            String(localized: "登录确认成功，但未获取到有效登录会话")
        case .sessionExpired:
            String(localized: "网易云账号登录状态已失效，请重新扫码登录")
        case .trackAlreadyInPlaylist:
            String(localized: "这首歌已经在这个歌单里了")
        case .unsupportedTrackIdentifier:
            String(localized: "未能在网易云曲库中精准匹配到这首歌，暂不支持修改歌单")
        case .serverError(let code, let message):
            if let message, !message.isEmpty {
                String(localized: "网易云返回异常（\(code)）：\(message)")
            } else {
                String(localized: "网易云返回异常（状态码：\(code)）")
            }
        }
    }
}

/// 网易云音乐直连通道客户端，使用系统原生 CryptoKit 与 CommonCrypto 实现加密请求。
struct NetEaseWebClient: Sendable {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.leon.sonoscontroller",
        category: "NetEaseWebClient"
    )
    private static let eapiKey = Data("e82ckenh8dichen8".utf8)
    private static let separator = "-36cd479b6b5-"
    private static let qrLoginClientType = 3
    private static let defaultCookiePrefix = "os=pc; appver=3.0.18.203152"
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    private let session: URLSession

    init(timeout: TimeInterval = 12) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)
    }

    /// 申请新的二维码登录临时标识与二维码链接。
    func createQRKey() async throws -> NetEaseQRKeySession {
        let response = try await sendEAPIRequest(
            apiPath: "/api/login/qrcode/unikey",
            payload: ["type": Self.qrLoginClientType, "e_r": false],
            cookie: nil
        )
        let decoded = try decodeJSON(QRKeyResponse.self, from: response.data)
        guard decoded.code == 200,
              let key = decoded.unikey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty,
              let qrURL = URL(string: "https://music.163.com/login?codekey=\(key)") else {
            throw NetEaseWebClientError.serverError(code: decoded.code, message: decoded.message)
        }
        return NetEaseQRKeySession(key: key, qrURL: qrURL)
    }

    /// 轮询二维码扫码与确认状态，确认后从响应头提取登录会话 Cookie。
    func checkQRStatus(key: String) async throws -> NetEaseQRCheckOutcome {
        let response = try await sendEAPIRequest(
            apiPath: "/api/login/qrcode/client/login",
            payload: ["key": key, "type": Self.qrLoginClientType, "e_r": false],
            cookie: nil
        )
        let decoded = try decodeJSON(QRCheckResponse.self, from: response.data)
        switch decoded.code {
        case 800:
            return .expired
        case 801:
            return .waiting
        case 802:
            let avatar = decoded.avatarUrl.flatMap(URL.init(string:))
            return .scanned(nickname: decoded.nickname, avatarURL: avatar)
        case 803:
            let cookies = extractSessionCookies(from: response.httpResponse)
            guard let musicU = cookies["MUSIC_U"], !musicU.isEmpty else {
                throw NetEaseWebClientError.missingSessionCookie
            }
            let cookieHeader = cookies
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: "; ")
            return .confirmed(cookie: cookieHeader, musicU: musicU)
        default:
            return .failed(decoded.message ?? String(localized: "扫码状态异常（\(decoded.code)）"))
        }
    }

    /// 校验已获取的登录会话是否真实有效，并返回账号用户编号、昵称与头像。
    func fetchAccountProfile(cookie: String) async throws -> NetEaseWebAccountProfile {
        let response = try await sendEAPIRequest(
            apiPath: "/api/w/nuser/account/get",
            payload: ["e_r": false],
            cookie: cookie
        )
        let decoded = try decodeJSON(AccountStatusResponse.self, from: response.data)
        if Self.isSessionExpiredCode(decoded.code) {
            throw NetEaseWebClientError.sessionExpired
        }
        guard decoded.code == 200 else {
            throw NetEaseWebClientError.serverError(code: decoded.code, message: decoded.message)
        }
        guard let profile = decoded.profile else {
            throw NetEaseWebClientError.sessionExpired
        }
        let userID = String(profile.userId)
        let nickname = profile.nickname?.trimmingCharacters(in: .whitespacesAndNewlines)
        let avatarURL = profile.avatarUrl.flatMap(URL.init(string:))
        return NetEaseWebAccountProfile(
            userID: userID,
            nickname: (nickname?.isEmpty == false ? nickname! : String(localized: "网易云用户")),
            avatarURL: avatarURL
        )
    }

    /// 拉取当前账号自己创建的歌单列表（仅保留当前用户创建的歌单，供添加到歌单使用）。
    func fetchCreatedPlaylists(userID: String, cookie: String) async throws -> [NetEaseWebPlaylist] {
        let response = try await sendEAPIRequest(
            apiPath: "/api/user/playlist",
            payload: [
                "uid": userID,
                "limit": 200,
                "offset": 0,
                "includeVideo": true,
                "e_r": false
            ],
            cookie: cookie
        )
        let decoded = try decodeJSON(UserPlaylistResponse.self, from: response.data)
        if Self.isSessionExpiredCode(decoded.code) {
            throw NetEaseWebClientError.sessionExpired
        }
        guard decoded.code == 200 else {
            throw NetEaseWebClientError.serverError(code: decoded.code, message: decoded.message)
        }
        let entries = decoded.playlist ?? []
        return entries
            .filter { String($0.userId) == userID }
            .map { entry in
                NetEaseWebPlaylist(
                    id: String(entry.id),
                    name: entry.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    trackCount: entry.trackCount ?? 0,
                    isLikedSongs: entry.specialType == 5
                )
            }
            .filter { !$0.name.isEmpty }
    }

    /// 拉取当前账号已收藏的专辑列表（分页获取，单次最多拉取 500 张）。
    func fetchCollectedAlbums(cookie: String) async throws -> [NetEaseWebAlbum] {
        let pageSize = 100
        let maxPages = 5
        var offset = 0
        var collected: [NetEaseWebAlbum] = []
        var seenIDs: Set<String> = []

        for _ in 0..<maxPages {
            let response = try await sendEAPIRequest(
                apiPath: "/api/album/sublist",
                payload: [
                    "limit": pageSize,
                    "offset": offset,
                    "total": true,
                    "e_r": false
                ],
                cookie: cookie
            )
            let decoded = try decodeJSON(CollectedAlbumListResponse.self, from: response.data)
            if Self.isSessionExpiredCode(decoded.code) {
                throw NetEaseWebClientError.sessionExpired
            }
            guard decoded.code == 200 else {
                throw NetEaseWebClientError.serverError(code: decoded.code, message: decoded.message)
            }

            let entries = decoded.data ?? []
            for entry in entries {
                let id = String(entry.id)
                let name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, seenIDs.insert(id).inserted else { continue }
                let artistNames = (entry.artists ?? [])
                    .map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let artistText = artistNames.joined(separator: " / ")
                let artworkURL = entry.picUrl.flatMap(Self.normalizedHTTPSURL(from:))
                collected.append(
                    NetEaseWebAlbum(
                        id: id,
                        name: name,
                        artist: artistText,
                        trackCount: entry.size ?? 0,
                        artworkURL: artworkURL
                    )
                )
            }

            guard decoded.hasMore == true, entries.count >= pageSize else {
                break
            }
            offset += entries.count
        }

        return collected
    }

    private static func normalizedHTTPSURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("http://") {
            return URL(string: "https://" + trimmed.dropFirst("http://".count))
        }
        return URL(string: trimmed)
    }

    /// 通过网易云官方直连搜索接口，结合歌名、艺人、专辑与时长精准解析歌曲的纯数字官方编号。
    /// Sonos 网易云通道返回的曲目编号经过密文封装（如 `SONG:<32位十六进制>:mp3:`），无法直接用于歌单写入。
    func resolveTrackID(
        title: String,
        artist: String,
        album: String,
        durationSeconds: Double,
        cookie: String?
    ) async throws -> String? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return nil }

        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let primaryQuery = trimmedArtist.isEmpty ? trimmedTitle : "\(trimmedTitle) \(trimmedArtist)"

        if let matched = try await searchBestTrackID(
            query: primaryQuery,
            title: trimmedTitle,
            artist: trimmedArtist,
            album: album,
            durationSeconds: durationSeconds,
            cookie: cookie
        ) {
            return matched
        }

        if !trimmedArtist.isEmpty {
            return try await searchBestTrackID(
                query: trimmedTitle,
                title: trimmedTitle,
                artist: trimmedArtist,
                album: album,
                durationSeconds: durationSeconds,
                cookie: cookie
            )
        }
        return nil
    }

    private func searchBestTrackID(
        query: String,
        title: String,
        artist: String,
        album: String,
        durationSeconds: Double,
        cookie: String?
    ) async throws -> String? {
        let response = try await sendEAPIRequest(
            apiPath: "/api/cloudsearch/pc",
            payload: [
                "s": query,
                "type": 1,
                "limit": 12,
                "offset": 0,
                "total": true,
                "e_r": false
            ],
            cookie: cookie
        )
        let decoded = try decodeJSON(CloudSearchResponse.self, from: response.data)
        if Self.isSessionExpiredCode(decoded.code) {
            throw NetEaseWebClientError.sessionExpired
        }
        guard decoded.code == 200 else {
            throw NetEaseWebClientError.serverError(code: decoded.code, message: decoded.message)
        }
        let songs = decoded.result?.songs ?? []
        guard let best = selectBestTrackMatch(
            from: songs,
            targetTitle: title,
            targetArtist: artist,
            targetAlbum: album,
            targetDurationSeconds: durationSeconds
        ) else {
            return nil
        }
        return String(best.id)
    }

    private func selectBestTrackMatch(
        from songs: [CloudSearchSongPayload],
        targetTitle: String,
        targetArtist: String,
        targetAlbum: String,
        targetDurationSeconds: Double
    ) -> CloudSearchSongPayload? {
        let normalizedTargetTitle = Self.normalizeMatchText(targetTitle)
        let normalizedTargetArtist = Self.normalizeMatchText(targetArtist)
        let targetArtistTokens = Self.splitNormalizedArtists(targetArtist)
        let normalizedTargetAlbum = Self.normalizeMatchText(targetAlbum)

        var bestSong: CloudSearchSongPayload?
        var bestScore = -Double.infinity

        for song in songs {
            let songTitle = Self.normalizeMatchText(song.name)
            let songArtistNames = (song.ar ?? []).map { Self.normalizeMatchText($0.name) }.filter { !$0.isEmpty }
            let joinedSongArtists = songArtistNames.joined()
            let songAlbum = Self.normalizeMatchText(song.al?.name ?? "")

            var score = 0.0
            var titleMatched = false

            if songTitle == normalizedTargetTitle {
                score += 60
                titleMatched = true
            } else if !normalizedTargetTitle.isEmpty,
                      songTitle.contains(normalizedTargetTitle) || normalizedTargetTitle.contains(songTitle) {
                score += 28
                titleMatched = true
            } else {
                score -= 40
            }

            if !normalizedTargetArtist.isEmpty {
                if joinedSongArtists == normalizedTargetArtist
                    || songArtistNames.contains(normalizedTargetArtist) {
                    score += 45
                } else if !targetArtistTokens.isEmpty {
                    let matchedCount = targetArtistTokens.filter { token in
                        songArtistNames.contains { $0 == token || $0.contains(token) || token.contains($0) }
                    }.count
                    if matchedCount == targetArtistTokens.count {
                        score += 40
                    } else if matchedCount > 0 {
                        score += 22
                    } else {
                        score -= 20
                    }
                } else if joinedSongArtists.contains(normalizedTargetArtist)
                            || normalizedTargetArtist.contains(joinedSongArtists) {
                    score += 20
                }
            }

            if !normalizedTargetAlbum.isEmpty, !songAlbum.isEmpty {
                if songAlbum == normalizedTargetAlbum {
                    score += 35
                } else if songAlbum.contains(normalizedTargetAlbum) || normalizedTargetAlbum.contains(songAlbum) {
                    score += 15
                }
            }

            if targetDurationSeconds > 0, let durationMs = song.dt, durationMs > 0 {
                let delta = abs(Double(durationMs) / 1000.0 - targetDurationSeconds)
                if delta <= 2.5 {
                    score += 35
                } else if delta <= 6.0 {
                    score += 15
                } else if delta > 15.0 {
                    score -= 30
                }
            }

            if titleMatched, score > bestScore {
                bestScore = score
                bestSong = song
            }
        }

        guard let bestSong, bestScore >= 40 else {
            return nil
        }
        return bestSong
    }

    private static func normalizeMatchText(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
    }

    private static func splitNormalizedArtists(_ raw: String) -> [String] {
        let separators = CharacterSet(charactersIn: "/、,&，")
        return raw
            .components(separatedBy: separators)
            .map { normalizeMatchText($0) }
            .filter { !$0.isEmpty }
    }

    private enum PlaylistTrackOperation: String {
        case add
        case del
    }

    /// 通过网易云官方直连通道将单曲添加到指定自建歌单。
    /// 参考成熟开源实践：当服务端返回状态码 512 时，将歌曲编号数组重复一次重试。
    func addTrackToPlaylist(
        trackID: String,
        playlistID: String,
        cookie: String
    ) async throws {
        try await manipulatePlaylistTrack(
            operation: .add,
            trackID: trackID,
            playlistID: playlistID,
            cookie: cookie
        )
    }

    /// 通过网易云官方直连通道将单曲从指定自建歌单中移除。
    func removeTrackFromPlaylist(
        trackID: String,
        playlistID: String,
        cookie: String
    ) async throws {
        try await manipulatePlaylistTrack(
            operation: .del,
            trackID: trackID,
            playlistID: playlistID,
            cookie: cookie
        )
    }

    private func manipulatePlaylistTrack(
        operation: PlaylistTrackOperation,
        trackID: String,
        playlistID: String,
        cookie: String
    ) async throws {
        let firstOutcome = try await submitPlaylistTrackManipulation(
            operation: operation,
            trackIDsLiteral: "[\(trackID)]",
            playlistID: playlistID,
            cookie: cookie
        )
        if firstOutcome.code == 200 {
            return
        }
        if firstOutcome.code == 512 {
            let retryOutcome = try await submitPlaylistTrackManipulation(
                operation: operation,
                trackIDsLiteral: "[\(trackID),\(trackID)]",
                playlistID: playlistID,
                cookie: cookie
            )
            if retryOutcome.code == 200 {
                return
            }
            throw mapPlaylistMutationError(
                operation: operation,
                code: retryOutcome.code,
                message: retryOutcome.resolvedMessage
            )
        }
        throw mapPlaylistMutationError(
            operation: operation,
            code: firstOutcome.code,
            message: firstOutcome.resolvedMessage
        )
    }

    /// 取消收藏歌单、专辑、艺人或播客。
    func unsubscribe(
        kind: NetEaseWebCollectionKind,
        id: String,
        cookie: String
    ) async throws {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            throw NetEaseWebClientError.invalidResponse
        }

        let apiPath: String
        let payload: [String: Any]
        switch kind {
        case .playlist:
            apiPath = "/api/playlist/unsubscribe"
            payload = [
                "id": trimmedID,
                "e_r": false
            ]
        case .album:
            apiPath = "/api/album/unsub"
            payload = [
                "id": trimmedID,
                "e_r": false
            ]
        case .artist:
            apiPath = "/api/artist/unsub"
            payload = [
                "artistId": trimmedID,
                "artistIds": "[\(trimmedID)]",
                "e_r": false
            ]
        case .podcast:
            apiPath = "/api/djradio/unsub"
            payload = [
                "id": trimmedID,
                "e_r": false
            ]
        }

        let response = try await sendEAPIRequest(
            apiPath: apiPath,
            payload: payload,
            cookie: cookie
        )
        let decoded = try decodeJSON(PlaylistManipulateResponse.self, from: response.data)
        if Self.isSessionExpiredCode(decoded.code) {
            throw NetEaseWebClientError.sessionExpired
        }
        guard decoded.code == 200 else {
            throw NetEaseWebClientError.serverError(code: decoded.code, message: decoded.resolvedMessage)
        }
    }

    /// 通过网易云官方直连通道删除用户自建歌单（服务端不支持删除「我喜欢的音乐」）。
    func deletePlaylist(
        playlistID: String,
        cookie: String
    ) async throws {
        let trimmedID = playlistID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            throw NetEaseWebClientError.invalidResponse
        }

        let response = try await sendEAPIRequest(
            apiPath: "/api/playlist/remove",
            payload: [
                "ids": "[\(trimmedID)]",
                "e_r": false
            ],
            cookie: cookie
        )
        let decoded = try decodeJSON(PlaylistManipulateResponse.self, from: response.data)
        if Self.isSessionExpiredCode(decoded.code) {
            throw NetEaseWebClientError.sessionExpired
        }
        guard decoded.code == 200 else {
            throw NetEaseWebClientError.serverError(code: decoded.code, message: decoded.resolvedMessage)
        }
    }

    private func submitPlaylistTrackManipulation(
        operation: PlaylistTrackOperation,
        trackIDsLiteral: String,
        playlistID: String,
        cookie: String
    ) async throws -> PlaylistManipulateResponse {
        let response = try await sendEAPIRequest(
            apiPath: "/api/playlist/manipulate/tracks",
            payload: [
                "op": operation.rawValue,
                "pid": playlistID,
                "trackIds": trackIDsLiteral,
                "imme": "true",
                "e_r": false
            ],
            cookie: cookie
        )
        #if DEBUG
        if let rawText = String(data: response.data, encoding: .utf8) {
            Self.logger.debug("网易云直连歌单操作返回 [op=\(operation.rawValue, privacy: .public) pid=\(playlistID, privacy: .public) tracks=\(trackIDsLiteral, privacy: .public)]:\n\(rawText, privacy: .private)")
        }
        #endif
        return try decodeJSON(PlaylistManipulateResponse.self, from: response.data)
    }

    private func mapPlaylistMutationError(
        operation: PlaylistTrackOperation,
        code: Int,
        message: String?
    ) -> NetEaseWebClientError {
        if Self.isSessionExpiredCode(code) {
            return .sessionExpired
        }
        if operation == .add && code == 502 {
            return .trackAlreadyInPlaylist
        }
        return .serverError(code: code, message: message)
    }

    private static func isSessionExpiredCode(_ code: Int) -> Bool {
        code == 301 || code == 302 || code == 401
    }

    // MARK: - 网络与原生加密

    private func sendEAPIRequest(
        apiPath: String,
        payload: [String: Any],
        cookie: String?
    ) async throws -> (data: Data, httpResponse: HTTPURLResponse) {
        let eapiPath: String
        if apiPath.hasPrefix("/api/") {
            eapiPath = "/eapi/" + apiPath.dropFirst(5)
        } else {
            eapiPath = apiPath
        }
        guard let url = URL(string: "https://interface.music.163.com\(eapiPath)") else {
            throw NetEaseWebClientError.invalidEndpoint
        }

        let encryptedParams = try encryptEAPIParams(apiPath: apiPath, payload: payload)
        let bodyString = "params=\(encryptedParams)"

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(bodyString.utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://music.163.com", forHTTPHeaderField: "Referer")

        if let cookie, !cookie.isEmpty {
            request.setValue("\(Self.defaultCookiePrefix); \(cookie)", forHTTPHeaderField: "Cookie")
        } else {
            request.setValue(Self.defaultCookiePrefix, forHTTPHeaderField: "Cookie")
        }

        let (rawData, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw NetEaseWebClientError.invalidResponse
        }
        if httpResponse.statusCode == 401 {
            throw NetEaseWebClientError.sessionExpired
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw NetEaseWebClientError.serverError(code: httpResponse.statusCode, message: nil)
        }

        // 若服务端返回明文 JSON 直接使用；若返回加密字节则自动使用同密钥解密。
        let resolvedData: Data
        if rawData.first == UInt8(ascii: "{") || rawData.first == UInt8(ascii: "[") {
            resolvedData = rawData
        } else if let decrypted = try? aesECBCrypt(data: rawData, encrypt: false),
                  decrypted.first == UInt8(ascii: "{") || decrypted.first == UInt8(ascii: "[") {
            resolvedData = decrypted
        } else {
            resolvedData = rawData
        }

        return (resolvedData, httpResponse)
    }

    private func encryptEAPIParams(apiPath: String, payload: [String: Any]) throws -> String {
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [])
        guard let jsonText = String(data: jsonData, encoding: .utf8) else {
            throw NetEaseWebClientError.encryptionFailed
        }

        let digestInput = "nobody\(apiPath)use\(jsonText)md5forencrypt"
        let md5Hex = Insecure.MD5.hash(data: Data(digestInput.utf8))
            .map { String(format: "%02x", $0) }
            .joined()

        let plainText = "\(apiPath)\(Self.separator)\(jsonText)\(Self.separator)\(md5Hex)"
        let cipherData = try aesECBCrypt(data: Data(plainText.utf8), encrypt: true)
        return cipherData.map { String(format: "%02X", $0) }.joined()
    }

    private func aesECBCrypt(data: Data, encrypt: Bool) throws -> Data {
        let operation = CCOperation(encrypt ? kCCEncrypt : kCCDecrypt)
        let options = CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding)
        let bufferSize = data.count + kCCBlockSizeAES128
        var output = Data(count: bufferSize)
        var bytesMoved = 0

        let status = output.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                Self.eapiKey.withUnsafeBytes { keyPtr in
                    CCCrypt(
                        operation,
                        CCAlgorithm(kCCAlgorithmAES),
                        options,
                        keyPtr.baseAddress,
                        Self.eapiKey.count,
                        nil,
                        inPtr.baseAddress,
                        data.count,
                        outPtr.baseAddress,
                        bufferSize,
                        &bytesMoved
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw NetEaseWebClientError.encryptionFailed
        }
        output.count = bytesMoved
        return output
    }

    private func extractSessionCookies(from response: HTTPURLResponse) -> [String: String] {
        guard let url = response.url else { return [:] }
        var headerFields: [String: String] = [:]
        for (rawKey, rawValue) in response.allHeaderFields {
            guard let key = rawKey as? String, let value = rawValue as? String else { continue }
            headerFields[key] = value
        }

        let parsedCookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        var result: [String: String] = [:]
        for cookie in parsedCookies where !cookie.value.isEmpty {
            result[cookie.name] = cookie.value
        }

        // 兜底解析原始 Set-Cookie 响应头，避免跨子域属性导致个别会话字段被系统过滤。
        if result["MUSIC_U"] == nil,
           let rawSetCookie = headerFields.first(where: { $0.key.caseInsensitiveCompare("Set-Cookie") == .orderedSame })?.value {
            for key in ["MUSIC_U", "__csrf", "NMTID"] {
                if result[key] == nil, let value = extractRawCookieValue(named: key, from: rawSetCookie) {
                    result[key] = value
                }
            }
        }
        return result
    }

    private func extractRawCookieValue(named name: String, from rawHeader: String) -> String? {
        let token = "\(name)="
        var searchStart = rawHeader.startIndex
        var latestValue: String?

        while let startRange = rawHeader.range(of: token, range: searchStart..<rawHeader.endIndex) {
            let suffix = rawHeader[startRange.upperBound...]
            let endIndex = suffix.firstIndex(where: { $0 == ";" || $0 == "," }) ?? suffix.endIndex
            let value = String(suffix[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                latestValue = value
            }
            searchStart = endIndex
        }
        return latestValue
    }

    private func decodeJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw NetEaseWebClientError.invalidResponse
        }
    }
}

private struct QRKeyResponse: Decodable {
    let code: Int
    let unikey: String?
    let message: String?
}

private struct QRCheckResponse: Decodable {
    let code: Int
    let message: String?
    let nickname: String?
    let avatarUrl: String?
}

private struct AccountStatusResponse: Decodable {
    let code: Int
    let message: String?
    let profile: AccountProfilePayload?
}

private struct AccountProfilePayload: Decodable {
    let userId: Int
    let nickname: String?
    let avatarUrl: String?
}

private struct UserPlaylistResponse: Decodable {
    let code: Int
    let message: String?
    let playlist: [UserPlaylistPayload]?
}

private struct UserPlaylistPayload: Decodable {
    let id: Int64
    let name: String
    let userId: Int64
    let specialType: Int?
    let trackCount: Int?
}

private struct CollectedAlbumListResponse: Decodable {
    let code: Int
    let message: String?
    let hasMore: Bool?
    let data: [CollectedAlbumPayload]?
}

private struct CollectedAlbumPayload: Decodable {
    let id: Int64
    let name: String
    let size: Int?
    let picUrl: String?
    let artists: [CloudSearchArtistPayload]?
}

private struct PlaylistManipulateResponse: Decodable {
    let code: Int
    let message: String?
    let msg: String?

    var resolvedMessage: String? {
        if let message, !message.isEmpty {
            return message
        }
        if let msg, !msg.isEmpty {
            return msg
        }
        return nil
    }
}

private struct CloudSearchResponse: Decodable {
    let code: Int
    let message: String?
    let result: CloudSearchResultPayload?
}

private struct CloudSearchResultPayload: Decodable {
    let songs: [CloudSearchSongPayload]?
}

private struct CloudSearchSongPayload: Decodable {
    let id: Int64
    let name: String
    let ar: [CloudSearchArtistPayload]?
    let al: CloudSearchAlbumPayload?
    let dt: Int?
}

private struct CloudSearchArtistPayload: Decodable {
    let name: String
}

private struct CloudSearchAlbumPayload: Decodable {
    let name: String?
}

enum NetEaseWebCollectionKind: Sendable {
    case playlist
    case album
    case artist
    case podcast
}
