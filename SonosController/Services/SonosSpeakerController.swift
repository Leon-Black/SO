import Foundation

struct SonosQueuePage: Sendable {
    let tracks: [QueueTrack]
    let startingIndex: Int
    let returnedCount: Int
    let totalCount: Int

    var nextStartingIndex: Int {
        startingIndex + returnedCount
    }

    var hasMore: Bool {
        returnedCount > 0 && !tracks.isEmpty && nextStartingIndex < totalCount
    }

    static let empty = SonosQueuePage(tracks: [], startingIndex: 0, returnedCount: 0, totalCount: 0)
}

struct SonosSpeakerSnapshot: Sendable {
    let playbackState: PlaybackState
    let playMode: PlayMode
    let nowPlaying: NowPlayingTrack
    let elapsedSeconds: Double
    let volume: Int
    let availableTransportActions: Set<String>?
    let queuePage: SonosQueuePage?

    var queue: [QueueTrack] {
        queuePage?.tracks ?? []
    }
}

struct SonosSpeakerController: Sendable {
    private let soapClient = SonosSOAPClient()
    private let xmlParser = SonosXMLParser()

    private let avTransportPath = "/MediaRenderer/AVTransport/Control"
    private let avTransportService = "urn:schemas-upnp-org:service:AVTransport:1"

    private let renderingControlPath = "/MediaRenderer/RenderingControl/Control"
    private let renderingControlService = "urn:schemas-upnp-org:service:RenderingControl:1"

    private let contentDirectoryPath = "/MediaServer/ContentDirectory/Control"
    private let contentDirectoryService = "urn:schemas-upnp-org:service:ContentDirectory:1"

    private let devicePropertiesPath = "/DeviceProperties/Control"
    private let devicePropertiesService = "urn:schemas-upnp-org:service:DeviceProperties:1"

    private let musicServicesPath = "/MusicServices/Control"
    private let musicServicesService = "urn:schemas-upnp-org:service:MusicServices:1"

    func fetchSpeakerIdentity(host: String, port: Int = 1400) async throws -> SonosSpeaker {
        guard let url = URL(string: "http://\(host):\(port)/xml/device_description.xml") else {
            throw SonosClientError.invalidAddress
        }
        let xml = try await soapClient.fetchString(from: url)
        guard let description = xmlParser.parseDeviceDescription(xml: xml) else {
            throw SonosClientError.unreadablePayload
        }
        return SonosSpeaker(id: description.udn, name: description.roomName, host: host, port: port)
    }

    func fetchSnapshot(for speaker: SonosSpeaker, includeQueue: Bool) async throws -> SonosSpeakerSnapshot {
        async let stateTask = fetchPlaybackState(for: speaker)
        async let playModeTask = fetchPlayMode(for: speaker)
        async let trackTask = fetchNowPlaying(for: speaker)
        async let volumeTask = fetchVolume(for: speaker)
        async let transportActionsTask = fetchCurrentTransportActionsSafely(for: speaker)
        async let queueTask: SonosQueuePage? = includeQueue ? (try await fetchQueuePage(for: speaker)) : nil

        let (nowPlaying, elapsedSeconds) = try await trackTask
        return try await SonosSpeakerSnapshot(
            playbackState: stateTask,
            playMode: playModeTask,
            nowPlaying: nowPlaying,
            elapsedSeconds: elapsedSeconds,
            volume: volumeTask,
            availableTransportActions: transportActionsTask,
            queuePage: queueTask
        )
    }

    func fetchCurrentTransportActions(for speaker: SonosSpeaker) async throws -> Set<String> {
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "GetCurrentTransportActions",
            arguments: [("InstanceID", "0")]
        )
        let rawActions = xmlParser.extractTagValue("Actions", from: xml) ?? ""
        let parsedActions = rawActions
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }
        return Set(parsedActions)
    }

    private func fetchCurrentTransportActionsSafely(for speaker: SonosSpeaker) async -> Set<String>? {
        try? await fetchCurrentTransportActions(for: speaker)
    }

    func fetchPlayMode(for speaker: SonosSpeaker) async throws -> PlayMode {
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "GetTransportSettings",
            arguments: [("InstanceID", "0")]
        )
        let rawMode = xmlParser.extractTagValue("PlayMode", from: xml) ?? ""
        return PlayMode(sonosRawValue: rawMode)
    }

    func fetchPlaybackState(for speaker: SonosSpeaker) async throws -> PlaybackState {
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "GetTransportInfo",
            arguments: [("InstanceID", "0")]
        )
        let rawState = xmlParser.extractTagValue("CurrentTransportState", from: xml) ?? ""
        return PlaybackState(rawValue: rawState) ?? .unknown
    }

    func fetchNowPlaying(for speaker: SonosSpeaker) async throws -> (track: NowPlayingTrack, elapsedSeconds: Double) {
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "GetPositionInfo",
            arguments: [("InstanceID", "0")]
        )

        let fields = xmlParser.extractTagValues(
            ["Track", "TrackDuration", "RelTime", "TrackURI", "TrackMetaData"],
            from: xml
        )
        let trackNumber = Int(fields["Track"] ?? "0") ?? 0
        let duration = xmlParser.parseDurationSeconds(fields["TrackDuration"])
        let elapsed = xmlParser.parseDurationSeconds(fields["RelTime"])
        let trackURI = fields["TrackURI"] ?? ""
        let metadataXML = fields["TrackMetaData"] ?? ""
        let parsedTrack = xmlParser.parseDIDLTracks(xml: metadataXML).first

        guard let parsedTrack else {
            return (
                NowPlayingTrack(
                    trackNumber: trackNumber,
                    title: NowPlayingTrack.emptyTitle,
                    artist: "",
                    album: "",
                    artworkURL: nil,
                    durationSeconds: duration,
                    resourceURI: trackURI
                ),
                elapsed
            )
        }

        let artworkURL = xmlParser.resolveArtworkURL(
            path: parsedTrack.artworkPath,
            speakerHost: speaker.host,
            speakerPort: speaker.port
        )

        return (
            NowPlayingTrack(
                trackNumber: trackNumber,
                title: parsedTrack.title,
                artist: parsedTrack.artist,
                album: parsedTrack.album,
                artworkURL: artworkURL,
                durationSeconds: duration,
                resourceURI: trackURI.isEmpty ? parsedTrack.resourceURI : trackURI
            ),
            elapsed
        )
    }

    /// 轻量查询当前播放整秒位置，并附带请求往返中点时刻，供整秒跳变边沿校准使用。
    func fetchElapsedSeconds(for speaker: SonosSpeaker) async throws -> (elapsed: Double, midpointDate: Date) {
        let requestStart = Date()
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "GetPositionInfo",
            arguments: [("InstanceID", "0")]
        )
        let requestEnd = Date()
        let midpoint = requestStart.addingTimeInterval(requestEnd.timeIntervalSince(requestStart) * 0.5)
        let elapsed = xmlParser.parseDurationSeconds(xmlParser.extractTagValue("RelTime", from: xml))
        return (elapsed, midpoint)
    }

    func fetchVolume(for speaker: SonosSpeaker) async throws -> Int {
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: renderingControlPath,
            serviceType: renderingControlService,
            action: "GetVolume",
            arguments: [
                ("InstanceID", "0"),
                ("Channel", "Master")
            ]
        )
        let value = Int(xmlParser.extractTagValue("CurrentVolume", from: xml) ?? "0") ?? 0
        return min(max(value, 0), 100)
    }

    func fetchQueue(for speaker: SonosSpeaker, limit: Int = 100) async throws -> [QueueTrack] {
        try await fetchQueuePage(for: speaker, startingIndex: 0, limit: limit).tracks
    }

    func fetchQueuePage(
        for speaker: SonosSpeaker,
        startingIndex: Int = 0,
        limit: Int = 100
    ) async throws -> SonosQueuePage {
        let safeStart = max(startingIndex, 0)
        let safeLimit = max(limit, 1)
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: contentDirectoryPath,
            serviceType: contentDirectoryService,
            action: "Browse",
            arguments: [
                ("ObjectID", "Q:0"),
                ("BrowseFlag", "BrowseDirectChildren"),
                ("Filter", "*"),
                ("StartingIndex", String(safeStart)),
                ("RequestedCount", String(safeLimit)),
                ("SortCriteria", "")
            ]
        )

        let resultXML = xmlParser.extractTagValue("Result", from: xml) ?? ""
        let didlTracks = xmlParser.parseDIDLTracks(xml: resultXML)

        let tracks = didlTracks.enumerated().map { index, item in
            let position = safeStart + index + 1
            return QueueTrack(
                id: "\(position)-\(item.title)",
                position: position,
                title: item.title,
                artist: item.artist,
                album: item.album,
                artworkURL: xmlParser.resolveArtworkURL(
                    path: item.artworkPath,
                    speakerHost: speaker.host,
                    speakerPort: speaker.port
                ),
                durationSeconds: item.durationSeconds
            )
        }

        let parsedReturned = Int(xmlParser.extractTagValue("NumberReturned", from: xml)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        let parsedTotal = Int(xmlParser.extractTagValue("TotalMatches", from: xml)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        let returnedCount = parsedReturned > 0 ? parsedReturned : tracks.count
        let totalCount = max(parsedTotal, safeStart + tracks.count)

        return SonosQueuePage(
            tracks: tracks,
            startingIndex: safeStart,
            returnedCount: returnedCount,
            totalCount: totalCount
        )
    }

    func fetchFavorites(for speaker: SonosSpeaker, limit: Int = 100) async throws -> [SonosFavorite] {
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: contentDirectoryPath,
            serviceType: contentDirectoryService,
            action: "Browse",
            arguments: [
                ("ObjectID", "FV:2"),
                ("BrowseFlag", "BrowseDirectChildren"),
                ("Filter", "*"),
                ("StartingIndex", "0"),
                ("RequestedCount", String(limit)),
                ("SortCriteria", "")
            ]
        )

        let resultXML = xmlParser.extractTagValue("Result", from: xml) ?? ""
        let didlFavorites = xmlParser.parseDIDLFavorites(xml: resultXML)

        return didlFavorites.map { item in
            let browseObjectID = xmlParser.extractLocalBrowseObjectID(
                resourceURI: item.resourceURI,
                resourceMetadata: item.resourceMetadata
            )
            return SonosFavorite(
                id: item.id,
                title: item.title,
                subtitle: item.description,
                artworkURL: xmlParser.resolveArtworkURL(
                    path: item.artworkPath,
                    speakerHost: speaker.host,
                    speakerPort: speaker.port
                ),
                resourceURI: item.resourceURI,
                resourceMetadata: item.resourceMetadata,
                favoriteType: item.favoriteType,
                browseObjectID: browseObjectID
            )
        }
    }

    func play(on speaker: SonosSpeaker) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "Play",
            arguments: [
                ("InstanceID", "0"),
                ("Speed", "1")
            ],
            timeout: 20
        )
    }

    func pause(on speaker: SonosSpeaker) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "Pause",
            arguments: [("InstanceID", "0")]
        )
    }

    func nextTrack(on speaker: SonosSpeaker) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "Next",
            arguments: [("InstanceID", "0")]
        )
    }

    func previousTrack(on speaker: SonosSpeaker) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "Previous",
            arguments: [("InstanceID", "0")]
        )
    }

    func setPlayMode(_ mode: PlayMode, on speaker: SonosSpeaker) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "SetPlayMode",
            arguments: [
                ("InstanceID", "0"),
                ("NewPlayMode", mode.sonosValue)
            ]
        )
    }

    func setVolume(_ volume: Int, on speaker: SonosSpeaker) async throws {
        let clamped = min(max(volume, 0), 100)
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: renderingControlPath,
            serviceType: renderingControlService,
            action: "SetVolume",
            arguments: [
                ("InstanceID", "0"),
                ("Channel", "Master"),
                ("DesiredVolume", String(clamped))
            ]
        )
    }

    func selectQueueTrack(at position: Int, on speaker: SonosSpeaker) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "Seek",
            arguments: [
                ("InstanceID", "0"),
                ("Unit", "TRACK_NR"),
                ("Target", String(position))
            ]
        )
        try await play(on: speaker)
    }

    func seek(to seconds: Double, on speaker: SonosSpeaker) async throws {
        let safeSeconds = seconds.isFinite ? max(seconds, 0) : 0
        let total = Int(safeSeconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        let formatted = String(format: "%02d:%02d:%02d", hours, minutes, secs)

        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "Seek",
            arguments: [
                ("InstanceID", "0"),
                ("Unit", "REL_TIME"),
                ("Target", formatted)
            ]
        )
    }

    func fetchHouseholdID(for speaker: SonosSpeaker) async throws -> String {
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: devicePropertiesPath,
            serviceType: devicePropertiesService,
            action: "GetHouseholdID",
            arguments: []
        )
        guard let householdID = xmlParser.extractTagValue("CurrentHouseholdID", from: xml)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !householdID.isEmpty else {
            throw SonosClientError.unreadablePayload
        }
        return householdID
    }

    func fetchNetEaseServiceDescriptor(for speaker: SonosSpeaker) async throws -> MusicServiceDescriptor {
        let xml = try await soapClient.sendAction(
            to: speaker,
            controlPath: musicServicesPath,
            serviceType: musicServicesService,
            action: "ListAvailableServices",
            arguments: [],
            timeout: 10
        )
        let listXML = xmlParser.extractTagValue("AvailableServiceDescriptorList", from: xml) ?? ""
        let services = xmlParser.parseAvailableMusicServices(xml: listXML)
        if let matched = services.first(where: {
            $0.id == "165" || $0.name.contains("网易") || $0.name.localizedCaseInsensitiveContains("NetEase")
        }) {
            return matched
        }
        throw SonosClientError.unreadablePayload
    }

    func resolvePlaybackAccount(
        for service: MusicServiceDescriptor,
        favorites: [SonosFavorite]
    ) -> MusicServicePlaybackAccount {
        for favorite in favorites {
            guard extractQueryValue(named: "sid", from: favorite.resourceURI) == service.id else { continue }
            let serialNumber = extractQueryValue(named: "sn", from: favorite.resourceURI) ?? "0"
            if let desc = xmlParser.extractTagValue("desc", from: favorite.resourceMetadata)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !desc.isEmpty {
                return MusicServicePlaybackAccount(
                    serialNumber: serialNumber,
                    accountDescriptor: desc
                )
            }
        }
        let code = service.sonosServiceTypeCode
        return MusicServicePlaybackAccount(
            serialNumber: "0",
            accountDescriptor: "SA_RINCON\(code)_X_#Svc\(code)-0-Token"
        )
    }

    func playMusicServiceItem(
        _ item: MusicServiceItem,
        service: MusicServiceDescriptor,
        account: MusicServicePlaybackAccount,
        on speaker: SonosSpeaker
    ) async throws {
        let payload = buildPlaybackPayload(for: item, service: service, account: account)

        if item.isProgrammedRadio {
            try await setAVTransportURI(uri: payload.uri, metadata: payload.metadata, on: speaker)
            try await play(on: speaker)
            return
        }

        do {
            try await clearQueue(on: speaker)
            try await addURIToQueue(uri: payload.uri, metadata: payload.metadata, on: speaker)
            try await setAVTransportURI(
                uri: "x-rincon-queue:\(speaker.rinconID)#0",
                metadata: "",
                on: speaker
            )
            try await play(on: speaker)
        } catch {
            // 歌单、专辑等容器不支持直接设置播放地址，避免二次报错覆盖真实失败原因。
            guard !item.isContainer else { throw error }
            try await setAVTransportURI(uri: payload.uri, metadata: payload.metadata, on: speaker)
            try await play(on: speaker)
        }
    }

    func playMusicServiceItems(
        _ items: [MusicServiceItem],
        service: MusicServiceDescriptor,
        account: MusicServicePlaybackAccount,
        on speaker: SonosSpeaker
    ) async throws {
        guard let firstItem = items.first else { return }
        try Task.checkCancellation()
        try await clearQueue(on: speaker)
        try Task.checkCancellation()

        // 先将首曲入队并立即开播，大幅缩短长歌单的等待起播耗时
        let firstPayload = buildPlaybackPayload(for: firstItem, service: service, account: account)
        try await addURIToQueue(uri: firstPayload.uri, metadata: firstPayload.metadata, on: speaker)
        try await setAVTransportURI(
            uri: "x-rincon-queue:\(speaker.rinconID)#0",
            metadata: "",
            on: speaker
        )
        try await play(on: speaker)

        // 其余曲目在保证兼容性的前提下继续逐首追加，支持任务取消且单首失败不中断已开播音乐
        for item in items.dropFirst() {
            try Task.checkCancellation()
            let payload = buildPlaybackPayload(for: item, service: service, account: account)
            try? await addURIToQueue(uri: payload.uri, metadata: payload.metadata, on: speaker)
        }
    }

    func enqueueMusicServiceItem(
        _ item: MusicServiceItem,
        service: MusicServiceDescriptor,
        account: MusicServicePlaybackAccount,
        asNext: Bool = false,
        fallbackTrackNumber: Int = 0,
        fallbackQueueCount: Int = 0,
        fallbackIsShuffleEnabled: Bool = false,
        on speaker: SonosSpeaker
    ) async throws {
        let payload = buildPlaybackPayload(for: item, service: service, account: account)
        let insertion: (desiredPosition: Int, enqueueAsNext: Bool)
        if asNext {
            insertion = await resolveNextInsertionParameters(
                for: speaker,
                fallbackTrackNumber: fallbackTrackNumber,
                fallbackQueueCount: fallbackQueueCount,
                fallbackIsShuffleEnabled: fallbackIsShuffleEnabled
            )
            try Task.checkCancellation()
        } else {
            insertion = (0, false)
        }
        try await addURIToQueue(
            uri: payload.uri,
            metadata: payload.metadata,
            desiredPosition: insertion.desiredPosition,
            asNext: insertion.enqueueAsNext,
            on: speaker
        )
    }

    func enqueueMusicServiceItems(
        _ items: [MusicServiceItem],
        service: MusicServiceDescriptor,
        account: MusicServicePlaybackAccount,
        on speaker: SonosSpeaker
    ) async throws {
        for item in items {
            try Task.checkCancellation()
            let payload = buildPlaybackPayload(for: item, service: service, account: account)
            try await addURIToQueue(uri: payload.uri, metadata: payload.metadata, on: speaker)
        }
    }

    private func buildPlaybackPayload(
        for item: MusicServiceItem,
        service: MusicServiceDescriptor,
        account: MusicServicePlaybackAccount
    ) -> (uri: String, metadata: String) {
        let encodedID = encodeSonosItemID(item.id)

        if item.isProgrammedRadio {
            let uri = "x-sonosapi-radio:\(encodedID)?sid=\(service.id)&flags=8300&sn=\(account.serialNumber)"
            let metadata = buildDIDLMetadata(
                itemID: "100c206c\(encodedID)",
                parentID: "00080004RecommendList",
                title: item.title,
                upnpClass: "object.item.audioItem.audioBroadcast",
                accountDescriptor: account.accountDescriptor,
                artworkURL: item.artworkURL
            )
            return (uri, metadata)
        }

        if item.isContainer {
            let isAlbum = item.itemType.lowercased() == "album"
            let prefix = isAlbum ? "1004206c" : "1006206c"
            let upnpClass = isAlbum
                ? "object.container.album.musicAlbum"
                : "object.container.playlistContainer.#PlaylistView"

            let uri = "x-rincon-cpcontainer:\(prefix)\(encodedID)?sid=\(service.id)&flags=8300&sn=\(account.serialNumber)"
            let metadata = buildDIDLMetadata(
                itemID: "\(prefix)\(encodedID)",
                parentID: "00080004RecommendList",
                title: item.title,
                upnpClass: upnpClass,
                accountDescriptor: account.accountDescriptor,
                artworkURL: item.artworkURL
            )
            return (uri, metadata)
        } else {
            let trackID = encodedID.lowercased().hasSuffix(".mp3") ? encodedID : "\(encodedID).mp3"
            let uri = "x-sonos-http:\(trackID)?sid=\(service.id)&flags=8232&sn=\(account.serialNumber)"
            let metadata = buildDIDLMetadata(
                itemID: "00032020\(encodedID)",
                parentID: "-1",
                title: item.title,
                upnpClass: "object.item.audioItem.musicTrack",
                accountDescriptor: account.accountDescriptor,
                artworkURL: item.artworkURL
            )
            return (uri, metadata)
        }
    }

    private func encodeSonosItemID(_ rawID: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return rawID.addingPercentEncoding(withAllowedCharacters: allowed) ?? rawID
    }

    private func extractQueryValue(named key: String, from uri: String) -> String? {
        guard let queryStart = uri.firstIndex(of: "?") else { return nil }
        let query = uri[uri.index(after: queryStart)...]
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            if parts.count == 2, parts[0] == key {
                return String(parts[1])
            }
        }
        return nil
    }

    private func buildDIDLMetadata(
        itemID: String,
        parentID: String,
        title: String,
        upnpClass: String,
        accountDescriptor: String,
        artworkURL: URL?
    ) -> String {
        let escapedTitle = escapeDIDL(title)
        let escapedDesc = escapeDIDL(accountDescriptor)
        let artworkTag: String
        if let artworkURL {
            artworkTag = "<upnp:albumArtURI>\(escapeDIDL(artworkURL.absoluteString))</upnp:albumArtURI>"
        } else {
            artworkTag = ""
        }
        return """
        <DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/"><item id="\(itemID)" parentID="\(parentID)" restricted="true"><dc:title>\(escapedTitle)</dc:title><upnp:class>\(upnpClass)</upnp:class>\(artworkTag)<desc id="cdudn" nameSpace="urn:schemas-rinconnetworks-com:metadata-1-0/">\(escapedDesc)</desc></item></DIDL-Lite>
        """
    }

    private func escapeDIDL(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    func clearQueue(on speaker: SonosSpeaker) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "RemoveAllTracksFromQueue",
            arguments: [("InstanceID", "0")],
            timeout: 10
        )
    }

    func removeTrackFromQueue(at position: Int, on speaker: SonosSpeaker) async throws {
        guard position > 0 else { return }
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "RemoveTrackFromQueue",
            arguments: [
                ("InstanceID", "0"),
                ("ObjectID", "Q:0/\(position)"),
                ("UpdateID", "0")
            ],
            timeout: 10
        )
    }

    func reorderTracksInQueue(
        startingIndex: Int,
        numberOfTracks: Int = 1,
        insertBefore: Int,
        on speaker: SonosSpeaker
    ) async throws {
        guard startingIndex > 0, numberOfTracks > 0, insertBefore > 0 else { return }
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "ReorderTracksInQueue",
            arguments: [
                ("InstanceID", "0"),
                ("StartingIndex", String(startingIndex)),
                ("NumberOfTracks", String(numberOfTracks)),
                ("InsertBefore", String(insertBefore)),
                ("UpdateID", "0")
            ],
            timeout: 10
        )
    }

    private func resolveNextInsertionParameters(
        for speaker: SonosSpeaker,
        fallbackTrackNumber: Int,
        fallbackQueueCount: Int,
        fallbackIsShuffleEnabled: Bool
    ) async -> (desiredPosition: Int, enqueueAsNext: Bool) {
        async let trackNumberTask = fetchCurrentTrackNumberSafely(for: speaker)
        async let mediaInfoTask = fetchQueueMediaInfoSafely(for: speaker)
        async let playModeTask = fetchPlayModeSafely(for: speaker)

        let liveTrackNumber = await trackNumberTask
        let liveMediaInfo = await mediaInfoTask
        let livePlayMode = await playModeTask

        let isShuffleEnabled = livePlayMode?.isShuffleEnabled ?? fallbackIsShuffleEnabled
        let currentTrackNumber = liveTrackNumber ?? fallbackTrackNumber

        if let liveMediaInfo {
            guard liveMediaInfo.isQueueTransport,
                  liveMediaInfo.trackCount > 0,
                  currentTrackNumber > 0 else {
                return (0, isShuffleEnabled)
            }
            // 当前正在播放最后一首时传 0 追加到队列末尾，既紧接在当前曲目后又避免越界错误。
            let desiredPosition = currentTrackNumber < liveMediaInfo.trackCount
                ? currentTrackNumber + 1
                : 0
            return (desiredPosition, isShuffleEnabled)
        }

        guard currentTrackNumber > 0, fallbackQueueCount > 0 else {
            return (0, isShuffleEnabled)
        }
        if currentTrackNumber >= fallbackQueueCount {
            return (0, isShuffleEnabled)
        }
        return (currentTrackNumber + 1, isShuffleEnabled)
    }

    private func fetchCurrentTrackNumberSafely(for speaker: SonosSpeaker) async -> Int? {
        guard let xml = try? await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "GetPositionInfo",
            arguments: [("InstanceID", "0")]
        ),
              let rawTrack = xmlParser.extractTagValue("Track", from: xml)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              let trackNumber = Int(rawTrack) else {
            return nil
        }
        return trackNumber
    }

    private func fetchQueueMediaInfoSafely(for speaker: SonosSpeaker) async -> (isQueueTransport: Bool, trackCount: Int)? {
        guard let xml = try? await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "GetMediaInfo",
            arguments: [("InstanceID", "0")]
        ) else {
            return nil
        }
        let fields = xmlParser.extractTagValues(["CurrentURI", "NrTracks"], from: xml)
        let currentURI = (fields["CurrentURI"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let trackCount = Int((fields["NrTracks"] ?? "0").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let isQueueTransport = currentURI.lowercased().hasPrefix("x-rincon-queue:")
        return (isQueueTransport, trackCount)
    }

    private func fetchPlayModeSafely(for speaker: SonosSpeaker) async -> PlayMode? {
        try? await fetchPlayMode(for: speaker)
    }

    private func addURIToQueue(
        uri: String,
        metadata: String,
        desiredPosition: Int = 0,
        asNext: Bool = false,
        on speaker: SonosSpeaker
    ) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "AddURIToQueue",
            arguments: [
                ("InstanceID", "0"),
                ("EnqueuedURI", uri),
                ("EnqueuedURIMetaData", metadata),
                ("DesiredFirstTrackNumberEnqueued", String(max(desiredPosition, 0))),
                ("EnqueueAsNext", asNext ? "1" : "0")
            ],
            timeout: 20
        )
    }

    private func setAVTransportURI(uri: String, metadata: String, on speaker: SonosSpeaker) async throws {
        _ = try await soapClient.sendAction(
            to: speaker,
            controlPath: avTransportPath,
            serviceType: avTransportService,
            action: "SetAVTransportURI",
            arguments: [
                ("InstanceID", "0"),
                ("CurrentURI", uri),
                ("CurrentURIMetaData", metadata)
            ],
            timeout: 20
        )
    }
}
