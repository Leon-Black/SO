import Foundation
import Observation

enum NetEaseWebSessionValidity: Equatable, Sendable {
    case unknown
    case checking
    case valid
    case invalid(String)
}

/// 管理网易云音乐直连通道的二维码扫码登录、账号资料校验与钥匙串凭证。
/// 与 Sonos 官方播放授权相互独立，退出或失效均不影响原有听歌功能。
@MainActor
@Observable
final class NetEaseWebAccountStore {
    private(set) var account: NetEaseWebCredentials?
    private(set) var qrURL: URL?
    private(set) var qrStatus: NetEaseQRLoginStatus = .idle
    private(set) var sessionValidity: NetEaseWebSessionValidity = .unknown
    private(set) var createdPlaylists: [NetEaseWebPlaylist] = []
    private(set) var isLoadingPlaylists = false
    private(set) var collectedAlbums: [NetEaseWebAlbum] = []
    private(set) var isLoadingCollectedAlbums = false
    var isShowingLoginSheet = false

    var isSignedIn: Bool {
        account != nil
    }

    private let client = NetEaseWebClient()
    private let keychainStore = KeychainCredentialStore()
    private let isPreviewInstance: Bool

    private var activeQRKey: String?
    private var pollingTask: Task<Void, Never>?
    private var validationTask: Task<Void, Never>?
    private var playlistsLoadTask: Task<Void, Never>?
    private var collectedAlbumsLoadTask: Task<Void, Never>?
    private var resolvedTrackIDCache: [String: String] = [:]
    private var isCheckingQRNow = false

    private static let maxTransientPollingFailures = 12

    init() {
        let isXcodePreview = ProcessInfo.processInfo.isRunningForXcodePreviews
        self.isPreviewInstance = isXcodePreview
        self.account = isXcodePreview ? nil : keychainStore.loadNetEaseWebCredentials()
    }

    #if DEBUG
    /// 仅供 Xcode 预览使用：注入模拟账号、自建歌单或二维码状态，不读取系统钥匙串，也不发起真实网络请求。
    static func preview(
        account: NetEaseWebCredentials? = nil,
        createdPlaylists: [NetEaseWebPlaylist] = [],
        qrURL: URL? = nil,
        qrStatus: NetEaseQRLoginStatus = .idle,
        sessionValidity: NetEaseWebSessionValidity = .valid
    ) -> NetEaseWebAccountStore {
        NetEaseWebAccountStore(
            previewAccount: account,
            previewCreatedPlaylists: createdPlaylists,
            previewQRURL: qrURL,
            previewQRStatus: qrStatus,
            previewSessionValidity: sessionValidity
        )
    }

    private init(
        previewAccount: NetEaseWebCredentials?,
        previewCreatedPlaylists: [NetEaseWebPlaylist],
        previewQRURL: URL?,
        previewQRStatus: NetEaseQRLoginStatus,
        previewSessionValidity: NetEaseWebSessionValidity
    ) {
        self.isPreviewInstance = true
        self.account = previewAccount
        self.createdPlaylists = previewCreatedPlaylists
        self.qrURL = previewQRURL
        self.qrStatus = previewQRStatus
        self.sessionValidity = previewSessionValidity
    }
    #endif

    /// 申请新的登录二维码并启动状态轮询。
    func startQRLogin() {
        cancelQRLogin()
        if isPreviewInstance {
            qrURL = URL(string: "https://music.163.com/login?codekey=preview-mock-key")
            qrStatus = .waiting
            return
        }
        qrStatus = .loading
        qrURL = nil

        pollingTask = Task {
            do {
                let session = try await client.createQRKey()
                guard !Task.isCancelled else { return }
                activeQRKey = session.key
                qrURL = session.qrURL
                qrStatus = .waiting
                await runQRPollingLoop(key: session.key)
            } catch {
                guard !Task.isCancelled else { return }
                qrStatus = .failed(error.localizedDescription)
            }
        }
    }

    /// 应用从后台切回前台时立即检查一次当前二维码状态（适配单设备切屏扫码）。
    func pollQRImmediatelyIfNeeded() async {
        guard let key = activeQRKey, !isCheckingQRNow else { return }
        switch qrStatus {
        case .waiting, .scanned:
            break
        default:
            return
        }
        _ = await checkQRStatusOnce(key: key)
    }

    func cancelQRLogin() {
        pollingTask?.cancel()
        pollingTask = nil
        activeQRKey = nil
        isCheckingQRNow = false
        qrURL = nil
        qrStatus = .idle
    }

    /// 主动核验当前已保存的直连登录会话是否依然有效，并同步最新昵称与头像。
    func validateSession() {
        guard !isPreviewInstance else { return }
        guard let currentAccount = account else {
            sessionValidity = .unknown
            return
        }
        validationTask?.cancel()
        sessionValidity = .checking

        validationTask = Task {
            do {
                let profile = try await client.fetchAccountProfile(cookie: currentAccount.cookie)
                guard !Task.isCancelled else { return }
                let refreshed = NetEaseWebCredentials(
                    userID: profile.userID,
                    nickname: profile.nickname,
                    avatarURL: profile.avatarURL,
                    cookie: currentAccount.cookie,
                    musicU: currentAccount.musicU,
                    updatedAt: Date()
                )
                try? keychainStore.saveNetEaseWebCredentials(refreshed)
                account = refreshed
                sessionValidity = .valid
                await loadCreatedPlaylistsIfNeeded(forceRefresh: true)
                await loadCollectedAlbumsIfNeeded(forceRefresh: true)
            } catch NetEaseWebClientError.sessionExpired {
                guard !Task.isCancelled else { return }
                sessionValidity = .invalid(NetEaseWebClientError.sessionExpired.localizedDescription)
            } catch {
                guard !Task.isCancelled else { return }
                sessionValidity = .unknown
            }
        }
    }

    /// 退出网易云直连账号（仅清除直连凭证，不影响 Sonos 官方通道）。
    func signOut() {
        cancelQRLogin()
        validationTask?.cancel()
        validationTask = nil
        playlistsLoadTask?.cancel()
        playlistsLoadTask = nil
        collectedAlbumsLoadTask?.cancel()
        collectedAlbumsLoadTask = nil
        var deleteFailureMessage: String?
        if !isPreviewInstance {
            do {
                try keychainStore.deleteNetEaseWebCredentials()
            } catch {
                deleteFailureMessage = error.localizedDescription
            }
        }
        account = nil
        createdPlaylists = []
        collectedAlbums = []
        resolvedTrackIDCache = [:]
        isLoadingPlaylists = false
        isLoadingCollectedAlbums = false
        sessionValidity = deleteFailureMessage.map { .invalid($0) } ?? .unknown
    }

    /// 拉取当前直连账号的自建歌单列表，供曲目菜单中的“添加到歌单”使用。
    func loadCreatedPlaylistsIfNeeded(forceRefresh: Bool = false) async {
        guard !isPreviewInstance else { return }
        guard let currentAccount = account else {
            createdPlaylists = []
            return
        }
        if !forceRefresh && !createdPlaylists.isEmpty {
            return
        }
        if let existingTask = playlistsLoadTask {
            if !forceRefresh {
                await existingTask.value
                return
            }
            existingTask.cancel()
        }

        isLoadingPlaylists = true
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.isLoadingPlaylists = false
                    self.playlistsLoadTask = nil
                }
            }
            do {
                let playlists = try await self.client.fetchCreatedPlaylists(
                    userID: currentAccount.userID,
                    cookie: currentAccount.cookie
                )
                guard !Task.isCancelled else { return }
                self.createdPlaylists = playlists
                if self.sessionValidity == .unknown {
                    self.sessionValidity = .valid
                }
            } catch NetEaseWebClientError.sessionExpired {
                guard !Task.isCancelled else { return }
                self.createdPlaylists = []
                self.sessionValidity = .invalid(NetEaseWebClientError.sessionExpired.localizedDescription)
            } catch {
                // 静默容错，不阻断正常浏览；用户再次触发时可重试。
            }
        }
        playlistsLoadTask = task
        await task.value
    }

    /// 拉取当前直连账号收藏的专辑列表，供音乐库「我收藏的专辑」分组展示。
    func loadCollectedAlbumsIfNeeded(forceRefresh: Bool = false) async {
        guard !isPreviewInstance else { return }
        guard let currentAccount = account else {
            collectedAlbums = []
            return
        }
        if !forceRefresh && !collectedAlbums.isEmpty {
            return
        }
        if let existingTask = collectedAlbumsLoadTask {
            if !forceRefresh {
                await existingTask.value
                return
            }
            existingTask.cancel()
        }

        isLoadingCollectedAlbums = true
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.isLoadingCollectedAlbums = false
                    self.collectedAlbumsLoadTask = nil
                }
            }
            do {
                let albums = try await self.client.fetchCollectedAlbums(cookie: currentAccount.cookie)
                guard !Task.isCancelled else { return }
                self.collectedAlbums = albums
                if self.sessionValidity == .unknown {
                    self.sessionValidity = .valid
                }
            } catch NetEaseWebClientError.sessionExpired {
                guard !Task.isCancelled else { return }
                self.collectedAlbums = []
                self.sessionValidity = .invalid(NetEaseWebClientError.sessionExpired.localizedDescription)
            } catch {
                // 静默容错，不阻断原有音乐库浏览；用户刷新时可重试。
            }
        }
        collectedAlbumsLoadTask = task
        await task.value
    }

    /// 通过网易云官方直连通道将歌曲添加到指定自建歌单。
    /// 若未提供纯数字官方歌曲编号，则自动结合歌名、艺人、专辑与时长检索并缓存对应编号。
    func addTrack(
        sonosTrackID: String,
        directNumericTrackID: String?,
        title: String,
        artist: String,
        album: String,
        durationSeconds: Double,
        toPlaylist playlist: NetEaseWebPlaylist
    ) async throws {
        guard let currentAccount = account else {
            throw NetEaseWebClientError.sessionExpired
        }
        do {
            let resolvedTrackID = try await resolveNumericTrackID(
                sonosTrackID: sonosTrackID,
                directNumericTrackID: directNumericTrackID,
                title: title,
                artist: artist,
                album: album,
                durationSeconds: durationSeconds,
                cookie: currentAccount.cookie
            )

            try await client.addTrackToPlaylist(
                trackID: resolvedTrackID,
                playlistID: playlist.id,
                cookie: currentAccount.cookie
            )
            if sessionValidity != .valid {
                sessionValidity = .valid
            }
        } catch NetEaseWebClientError.sessionExpired {
            sessionValidity = .invalid(NetEaseWebClientError.sessionExpired.localizedDescription)
            throw NetEaseWebClientError.sessionExpired
        }
    }

    /// 通过网易云官方直连通道将歌曲从指定自建歌单中移除。
    func removeTrack(
        sonosTrackID: String,
        directNumericTrackID: String?,
        title: String,
        artist: String,
        album: String,
        durationSeconds: Double,
        fromPlaylist playlist: NetEaseWebPlaylist
    ) async throws {
        guard let currentAccount = account else {
            throw NetEaseWebClientError.sessionExpired
        }
        do {
            let resolvedTrackID = try await resolveNumericTrackID(
                sonosTrackID: sonosTrackID,
                directNumericTrackID: directNumericTrackID,
                title: title,
                artist: artist,
                album: album,
                durationSeconds: durationSeconds,
                cookie: currentAccount.cookie
            )

            try await client.removeTrackFromPlaylist(
                trackID: resolvedTrackID,
                playlistID: playlist.id,
                cookie: currentAccount.cookie
            )
            if sessionValidity != .valid {
                sessionValidity = .valid
            }
        } catch NetEaseWebClientError.sessionExpired {
            sessionValidity = .invalid(NetEaseWebClientError.sessionExpired.localizedDescription)
            throw NetEaseWebClientError.sessionExpired
        }
    }

    /// 通过网易云官方直连通道取消喜爱（取消收藏）歌单、专辑、艺人或播客。
    func unsubscribe(
        kind: NetEaseWebCollectionKind,
        id: String
    ) async throws {
        guard let currentAccount = account else {
            throw NetEaseWebClientError.sessionExpired
        }
        do {
            try await client.unsubscribe(
                kind: kind,
                id: id,
                cookie: currentAccount.cookie
            )
            if kind == .album {
                collectedAlbums.removeAll { $0.id == id }
            }
            if sessionValidity != .valid {
                sessionValidity = .valid
            }
        } catch NetEaseWebClientError.sessionExpired {
            sessionValidity = .invalid(NetEaseWebClientError.sessionExpired.localizedDescription)
            throw NetEaseWebClientError.sessionExpired
        }
    }

    /// 通过网易云官方直连通道删除用户自建歌单，并同步从本地自建歌单列表中移除。
    func deletePlaylist(id: String) async throws {
        guard let currentAccount = account else {
            throw NetEaseWebClientError.sessionExpired
        }
        do {
            try await client.deletePlaylist(
                playlistID: id,
                cookie: currentAccount.cookie
            )
            createdPlaylists.removeAll { $0.id == id }
            if sessionValidity != .valid {
                sessionValidity = .valid
            }
        } catch NetEaseWebClientError.sessionExpired {
            sessionValidity = .invalid(NetEaseWebClientError.sessionExpired.localizedDescription)
            throw NetEaseWebClientError.sessionExpired
        }
    }

    private func resolveNumericTrackID(
        sonosTrackID: String,
        directNumericTrackID: String?,
        title: String,
        artist: String,
        album: String,
        durationSeconds: Double,
        cookie: String
    ) async throws -> String {
        if let directNumericTrackID, !directNumericTrackID.isEmpty {
            return directNumericTrackID
        }
        let cacheKey = sonosTrackID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cacheKey.isEmpty, let cached = resolvedTrackIDCache[cacheKey] {
            return cached
        }
        if let matched = try await client.resolveTrackID(
            title: title,
            artist: artist,
            album: album,
            durationSeconds: durationSeconds,
            cookie: cookie
        ) {
            if !cacheKey.isEmpty {
                resolvedTrackIDCache[cacheKey] = matched
            }
            return matched
        }
        throw NetEaseWebClientError.unsupportedTrackIdentifier
    }

    // MARK: - 轮询内部实现

    private func runQRPollingLoop(key: String) async {
        var consecutiveFailures = 0

        while !Task.isCancelled, activeQRKey == key {
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled, activeQRKey == key else { return }

            let outcome = await checkQRStatusOnce(key: key)
            switch outcome {
            case .continuePolling:
                consecutiveFailures = 0
            case .transientFailure(let message):
                consecutiveFailures += 1
                if consecutiveFailures >= Self.maxTransientPollingFailures {
                    activeQRKey = nil
                    qrStatus = .failed(message)
                    return
                }
            case .finished:
                return
            }
        }
    }

    private enum StepDirective {
        case continuePolling
        case transientFailure(String)
        case finished
    }

    private func checkQRStatusOnce(key: String) async -> StepDirective {
        guard !isCheckingQRNow else { return .continuePolling }
        isCheckingQRNow = true
        defer { isCheckingQRNow = false }

        do {
            let result = try await client.checkQRStatus(key: key)
            guard !Task.isCancelled, activeQRKey == key else { return .finished }

            switch result {
            case .waiting:
                if case .scanned = qrStatus {
                    return .continuePolling
                }
                qrStatus = .waiting
                return .continuePolling

            case .scanned(let nickname, let avatarURL):
                qrStatus = .scanned(nickname: nickname, avatarURL: avatarURL)
                return .continuePolling

            case .expired:
                activeQRKey = nil
                qrStatus = .expired
                return .finished

            case .confirmed(let cookie, let musicU):
                activeQRKey = nil
                qrStatus = .verifying
                do {
                    let profile = try await client.fetchAccountProfile(cookie: cookie)
                    guard !Task.isCancelled else { return .finished }
                    let credentials = NetEaseWebCredentials(
                        userID: profile.userID,
                        nickname: profile.nickname,
                        avatarURL: profile.avatarURL,
                        cookie: cookie,
                        musicU: musicU,
                        updatedAt: Date()
                    )
                    try keychainStore.saveNetEaseWebCredentials(credentials)
                    account = credentials
                    sessionValidity = .valid
                    qrURL = nil
                    qrStatus = .idle
                    Task { [weak self] in
                        await self?.loadCreatedPlaylistsIfNeeded(forceRefresh: true)
                        await self?.loadCollectedAlbumsIfNeeded(forceRefresh: true)
                    }
                    return .finished
                } catch {
                    guard !Task.isCancelled else { return .finished }
                    qrStatus = .failed(error.localizedDescription)
                    return .finished
                }

            case .failed(let message):
                activeQRKey = nil
                qrStatus = .failed(message)
                return .finished
            }
        } catch {
            guard !Task.isCancelled else { return .finished }
            return .transientFailure(error.localizedDescription)
        }
    }
}
