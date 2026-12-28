import Foundation

enum MusicServiceClientError: LocalizedError, Sendable {
    case invalidEndpoint
    case invalidResponse
    case authenticationRequired
    case authorizationExpired
    case serverFault(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            String(localized: "音乐服务地址无效")
        case .invalidResponse:
            String(localized: "无法解析音乐服务返回的数据")
        case .authenticationRequired:
            String(localized: "音乐服务登录状态已失效，请重新授权")
        case .authorizationExpired:
            String(localized: "本次授权链接已过期，请重新获取授权")
        case .serverFault(let message):
            String(localized: "音乐服务返回异常：\(message)")
        }
    }
}

enum MusicServiceAuthPollResult: Sendable {
    case pending
    case expired
    case authorized(MusicServiceCredentials)
}

struct MusicServiceBrowseResult: Sendable {
    let items: [MusicServiceItem]
    let refreshedCredentials: MusicServiceCredentials?
}

struct MusicServiceRateResult: Sendable {
    let shouldSkip: Bool
    let messageStringID: String?
    let refreshedCredentials: MusicServiceCredentials?
}

struct SonosMusicServiceClient: Sendable {
    private let namespace = "http://www.sonos.com/Services/1.1"
    private let defaultDeviceID = "00-0E-58-00-00-01:1"
    private let xmlParser = SonosXMLParser()
    private let session: URLSession
    private let credentialCoordinator: CredentialRefreshCoordinator

    private static var platformSonosAppName: String {
        #if os(iOS)
        "ICRU"
        #else
        "MDCR"
        #endif
    }

    private static var platformHardware: String {
        #if os(iOS)
        "iPhone"
        #else
        "Mac"
        #endif
    }

    private static var platformOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion)"
    }

    init(timeout: TimeInterval = 12, keychainStore: KeychainCredentialStore = KeychainCredentialStore()) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)
        self.credentialCoordinator = CredentialRefreshCoordinator(keychainStore: keychainStore)
    }

    func seedCredentials(_ credentials: MusicServiceCredentials) async {
        await credentialCoordinator.seed(credentials)
    }

    func clearCachedCredentials(forServiceID serviceID: String) async {
        await credentialCoordinator.clear(serviceID: serviceID)
    }

    func beginAuthorization(
        service: MusicServiceDescriptor,
        householdID: String
    ) async throws -> MusicServiceAuthSession {
        let action: String
        let bodyXML: String

        if service.authType == "AppLink" {
            action = "getAppLink"
            bodyXML = """
            <ns:getAppLink>
                <ns:householdId>\(escapeXML(householdID))</ns:householdId>
                <ns:hardware>\(escapeXML(Self.platformHardware))</ns:hardware>
                <ns:osVersion>\(escapeXML(Self.platformOSVersion))</ns:osVersion>
                <ns:sonosAppName>\(escapeXML(Self.platformSonosAppName))</ns:sonosAppName>
                <ns:callbackPath></ns:callbackPath>
            </ns:getAppLink>
            """
        } else {
            action = "getDeviceLinkCode"
            bodyXML = """
            <ns:getDeviceLinkCode>
                <ns:householdId>\(escapeXML(householdID))</ns:householdId>
            </ns:getDeviceLinkCode>
            """
        }

        let headerXML = """
        <ns:credentials>
            <ns:deviceId>\(escapeXML(defaultDeviceID))</ns:deviceId>
            <ns:deviceProvider>Sonos</ns:deviceProvider>
        </ns:credentials>
        """

        let response = try await sendSMAPIRequest(
            endpoint: service.secureURI,
            action: action,
            headerXML: headerXML,
            bodyXML: bodyXML
        )

        guard (200...299).contains(response.statusCode) else {
            let fault = xmlParser.extractTagValue("faultstring", from: response.body) ?? "HTTP \(response.statusCode)"
            throw MusicServiceClientError.serverFault(fault)
        }

        guard let rawRegURL = xmlParser.extractTagValue("regUrl", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawRegURL.isEmpty,
              let resolvedURL = normalizeAuthorizationURL(rawRegURL) else {
            throw MusicServiceClientError.invalidResponse
        }

        let linkCode = xmlParser.extractTagValue("linkCode", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let linkDeviceID = xmlParser.extractTagValue("linkDeviceId", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return MusicServiceAuthSession(
            service: service,
            householdID: householdID,
            registrationURL: resolvedURL,
            linkCode: linkCode,
            linkDeviceID: (linkDeviceID?.isEmpty == false ? linkDeviceID! : defaultDeviceID)
        )
    }

    func pollAuthorizationToken(session authSession: MusicServiceAuthSession) async throws -> MusicServiceAuthPollResult {
        let headerXML = """
        <ns:credentials>
            <ns:deviceId>\(escapeXML(authSession.linkDeviceID))</ns:deviceId>
            <ns:deviceProvider>Sonos</ns:deviceProvider>
        </ns:credentials>
        """

        let bodyXML = """
        <ns:getDeviceAuthToken>
            <ns:householdId>\(escapeXML(authSession.householdID))</ns:householdId>
            <ns:linkCode>\(escapeXML(authSession.linkCode))</ns:linkCode>
            <ns:linkDeviceId>\(escapeXML(authSession.linkDeviceID))</ns:linkDeviceId>
        </ns:getDeviceAuthToken>
        """

        let response = try await sendSMAPIRequest(
            endpoint: authSession.service.secureURI,
            action: "getDeviceAuthToken",
            headerXML: headerXML,
            bodyXML: bodyXML
        )

        if response.body.contains("NOT_LINKED_RETRY") {
            return .pending
        }
        if response.body.contains("NOT_LINKED_FAILURE") {
            return .expired
        }

        guard (200...299).contains(response.statusCode) else {
            let fault = xmlParser.extractTagValue("faultstring", from: response.body) ?? "HTTP \(response.statusCode)"
            throw MusicServiceClientError.serverFault(fault)
        }

        let authToken = xmlParser.extractTagValue("authToken", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let privateKey = xmlParser.extractTagValue("privateKey", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        guard !authToken.isEmpty else {
            return .pending
        }

        let credentials = MusicServiceCredentials(
            serviceID: authSession.service.id,
            householdID: authSession.householdID,
            deviceID: authSession.linkDeviceID,
            authToken: authToken,
            privateKey: privateKey
        )
        return .authorized(credentials)
    }

    func browseMetadata(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials,
        containerID: String = "root",
        index: Int = 0,
        count: Int = 100
    ) async throws -> MusicServiceBrowseResult {
        let bodyXML = """
        <ns:getMetadata>
            <ns:id>\(escapeXML(containerID))</ns:id>
            <ns:index>\(index)</ns:index>
            <ns:count>\(count)</ns:count>
        </ns:getMetadata>
        """
        return try await executeAuthenticatedMetadataRequest(
            service: service,
            credentials: credentials,
            action: "getMetadata",
            bodyXML: bodyXML,
            logContext: "目录 [\(containerID)]",
            allowTokenRefresh: true
        )
    }

    func fetchExtendedMetadata(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials,
        itemID: String
    ) async throws -> MusicServiceBrowseResult {
        let bodyXML = """
        <ns:getExtendedMetadata>
            <ns:id>\(escapeXML(itemID))</ns:id>
        </ns:getExtendedMetadata>
        """
        return try await executeAuthenticatedMetadataRequest(
            service: service,
            credentials: credentials,
            action: "getExtendedMetadata",
            bodyXML: bodyXML,
            logContext: "扩展信息 [\(itemID)]",
            allowTokenRefresh: true
        )
    }

    func fetchSearchCategories(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials
    ) async throws -> (categories: [MusicServiceSearchCategory], refreshedCredentials: MusicServiceCredentials?) {
        #if DEBUG
        print("===== 网易云服务描述: id=\(service.id), presentationMapURI=\(service.presentationMapURI ?? "nil"), stringsURI=\(service.stringsURI ?? "nil"), manifestURI=\(service.manifestURI ?? "nil") =====")
        #endif

        var resolvedMapURI = service.presentationMapURI
        var resolvedStringsURI = service.stringsURI

        // 遵循 Sonos SMAPI 规范：部分音乐服务通过 JSON Manifest 提供 presentationMap 与 strings 地址
        if resolvedMapURI == nil, let manifestURI = service.manifestURI {
            do {
                let manifestText = try await fetchTextWithHTTPSFallback(from: manifestURI)
                #if DEBUG
                print("===== 网易云 Manifest 原始返回 =====")
                print(manifestText)
                print("===== 网易云 Manifest 原始返回结束 =====")
                #endif

                if let manifestData = manifestText.data(using: .utf8),
                   let manifest = try? JSONDecoder().decode(SMAPIManifest.self, from: manifestData) {
                    if let uri = manifest.presentationMap?.uri, !uri.isEmpty {
                        resolvedMapURI = uri
                    }
                    if resolvedStringsURI == nil, let uri = manifest.strings?.uri, !uri.isEmpty {
                        resolvedStringsURI = uri
                    }
                }
            } catch {
                #if DEBUG
                print("===== 下载网易云 Manifest 失败: \(error.localizedDescription) =====")
                #endif
            }
        }

        // 从服务声明的 PresentationMap 解析全部搜索分类及真实 mappedId
        if let mapURI = resolvedMapURI {
            do {
                let mapXML = try await fetchTextWithHTTPSFallback(from: mapURI)
                #if DEBUG
                print("===== 网易云 PresentationMap 原始返回 =====")
                print(mapXML)
                print("===== 网易云 PresentationMap 原始返回结束 =====")
                #endif

                var stringsXML: String?
                if let stringsURI = resolvedStringsURI {
                    stringsXML = try? await fetchTextWithHTTPSFallback(from: stringsURI)
                }

                let parsedCategories = xmlParser.parseSearchCategoriesFromPresentationMap(
                    xml: mapXML,
                    stringsXML: stringsXML
                )
                #if DEBUG
                print("===== 解析出的网易云搜索分类: \(parsedCategories.map { "\($0.title)(\($0.id))" }) =====")
                #endif
                if !parsedCategories.isEmpty {
                    return (parsedCategories, nil)
                }
            } catch {
                #if DEBUG
                print("===== 下载网易云 PresentationMap 失败: \(error.localizedDescription) =====")
                #endif
            }
        }

        // 回退尝试浏览 search 目录
        let result = try await browseMetadata(
            service: service,
            credentials: credentials,
            containerID: "search",
            index: 0,
            count: 50
        )
        let categories = result.items.map {
            MusicServiceSearchCategory(id: $0.id, title: $0.title)
        }
        return (categories, result.refreshedCredentials)
    }

    private struct SMAPIManifest: Decodable {
        struct ResourceRef: Decodable {
            let uri: String?
        }
        let presentationMap: ResourceRef?
        let strings: ResourceRef?
    }

    private func fetchTextWithHTTPSFallback(from rawURI: String) async throws -> String {
        let trimmed = rawURI.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidates: [URL] = []

        if trimmed.lowercased().hasPrefix("http://") {
            let upgraded = "https://" + trimmed.dropFirst("http://".count)
            if let httpsURL = URL(string: upgraded) {
                candidates.append(httpsURL)
            }
        }
        if let originalURL = URL(string: trimmed) {
            candidates.append(originalURL)
        }

        var lastError: Error = MusicServiceClientError.invalidEndpoint
        for url in candidates {
            do {
                let (data, response) = try await session.data(from: url)
                guard let httpResponse = response as? HTTPURLResponse,
                      (200...299).contains(httpResponse.statusCode),
                      let text = String(data: data, encoding: .utf8) else {
                    lastError = MusicServiceClientError.invalidResponse
                    continue
                }
                return text
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    func search(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials,
        categoryID: String,
        term: String,
        index: Int = 0,
        count: Int = 50
    ) async throws -> MusicServiceBrowseResult {
        let bodyXML = """
        <ns:search>
            <ns:id>\(escapeXML(categoryID))</ns:id>
            <ns:term>\(escapeXML(term))</ns:term>
            <ns:index>\(index)</ns:index>
            <ns:count>\(count)</ns:count>
        </ns:search>
        """
        return try await executeAuthenticatedMetadataRequest(
            service: service,
            credentials: credentials,
            action: "search",
            bodyXML: bodyXML,
            logContext: "搜索 [\(categoryID): \(term)]",
            allowTokenRefresh: true
        )
    }

    /// 调用 Sonos SMAPI `rateItem` 提交歌曲红心状态（网易云官方配置：2 = 喜欢，3 = 取消喜欢）。
    func rateItem(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials,
        itemID: String,
        rating: Int
    ) async throws -> MusicServiceRateResult {
        let bodyXML = """
        <ns:rateItem>
            <ns:id>\(escapeXML(itemID))</ns:id>
            <ns:rating>\(rating)</ns:rating>
        </ns:rateItem>
        """
        return try await executeAuthenticatedRateRequest(
            service: service,
            credentials: credentials,
            bodyXML: bodyXML,
            logContext: "红心操作 [\(itemID) rating=\(rating)]",
            allowTokenRefresh: true
        )
    }

    private func isSOAPFaultResponse(_ response: (statusCode: Int, body: String)) -> Bool {
        if !(200...299).contains(response.statusCode) {
            return true
        }
        return xmlParser.extractTagValue("faultcode", from: response.body) != nil
            || xmlParser.extractTagValue("faultstring", from: response.body) != nil
    }

    private func isAuthenticationErrorFault(_ body: String) -> Bool {
        body.contains("AuthTokenExpired")
            || body.contains("LoginUnauthorized")
            || body.contains("LoginInvalid")
    }

    private func executeAuthenticatedRateRequest(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials,
        bodyXML: String,
        logContext: String,
        allowTokenRefresh: Bool
    ) async throws -> MusicServiceRateResult {
        let effectiveCredentials = await credentialCoordinator.effectiveCredentials(for: credentials)
        let headerXML = """
        <ns:credentials>
            <ns:deviceId>\(escapeXML(effectiveCredentials.deviceID))</ns:deviceId>
            <ns:deviceProvider>Sonos</ns:deviceProvider>
            <ns:loginToken>
                <ns:token>\(escapeXML(effectiveCredentials.authToken))</ns:token>
                <ns:key>\(escapeXML(effectiveCredentials.privateKey))</ns:key>
                <ns:householdId>\(escapeXML(effectiveCredentials.householdID))</ns:householdId>
            </ns:loginToken>
        </ns:credentials>
        """

        let response = try await sendSMAPIRequest(
            endpoint: service.secureURI,
            action: "rateItem",
            headerXML: headerXML,
            bodyXML: bodyXML
        )

        let isFault = isSOAPFaultResponse(response)
        if isFault, response.body.contains("TokenRefreshRequired"), allowTokenRefresh {
            let newToken = xmlParser.extractTagValue("authToken", from: response.body)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let newKey = xmlParser.extractTagValue("privateKey", from: response.body)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !newToken.isEmpty else {
                throw MusicServiceClientError.authenticationRequired
            }

            let candidateCredentials = MusicServiceCredentials(
                serviceID: effectiveCredentials.serviceID,
                householdID: effectiveCredentials.householdID,
                deviceID: effectiveCredentials.deviceID,
                authToken: newToken,
                privateKey: newKey.isEmpty ? effectiveCredentials.privateKey : newKey
            )
            // 先串行协调并第一时间落盘持久化，防止并发覆盖或重试网络抖动导致新令牌丢失
            let persistedCredentials = await credentialCoordinator.commitRefreshedCredentials(
                candidateCredentials,
                replacing: effectiveCredentials
            )

            let retried = try await executeAuthenticatedRateRequest(
                service: service,
                credentials: persistedCredentials,
                bodyXML: bodyXML,
                logContext: logContext,
                allowTokenRefresh: false
            )
            return MusicServiceRateResult(
                shouldSkip: retried.shouldSkip,
                messageStringID: retried.messageStringID,
                refreshedCredentials: persistedCredentials
            )
        }

        if isFault, isAuthenticationErrorFault(response.body) {
            throw MusicServiceClientError.authenticationRequired
        }

        if let fault = xmlParser.extractTagValue("faultstring", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !fault.isEmpty {
            #if DEBUG
            print("===== 网易云原始返回(Fault) \(logContext) =====")
            print(response.body)
            print("===== 网易云原始返回结束 \(logContext) =====")
            #endif
            throw MusicServiceClientError.serverFault(fault)
        }

        guard (200...299).contains(response.statusCode) else {
            let fault = xmlParser.extractTagValue("faultstring", from: response.body) ?? "HTTP \(response.statusCode)"
            throw MusicServiceClientError.serverFault(fault)
        }

        #if DEBUG
        print("===== 网易云原始返回 \(logContext) =====")
        print(response.body)
        print("===== 网易云原始返回结束 \(logContext) =====")
        #endif

        let shouldSkipRaw = xmlParser.extractTagValue("shouldSkip", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let messageStringID = xmlParser.extractTagValue("messageStringId", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return MusicServiceRateResult(
            shouldSkip: shouldSkipRaw == "true" || shouldSkipRaw == "1",
            messageStringID: messageStringID?.isEmpty == false ? messageStringID : nil,
            refreshedCredentials: effectiveCredentials != credentials ? effectiveCredentials : nil
        )
    }

    private func executeAuthenticatedMetadataRequest(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials,
        action: String,
        bodyXML: String,
        logContext: String,
        allowTokenRefresh: Bool
    ) async throws -> MusicServiceBrowseResult {
        let effectiveCredentials = await credentialCoordinator.effectiveCredentials(for: credentials)
        let headerXML = """
        <ns:credentials>
            <ns:deviceId>\(escapeXML(effectiveCredentials.deviceID))</ns:deviceId>
            <ns:deviceProvider>Sonos</ns:deviceProvider>
            <ns:loginToken>
                <ns:token>\(escapeXML(effectiveCredentials.authToken))</ns:token>
                <ns:key>\(escapeXML(effectiveCredentials.privateKey))</ns:key>
                <ns:householdId>\(escapeXML(effectiveCredentials.householdID))</ns:householdId>
            </ns:loginToken>
        </ns:credentials>
        """

        let response = try await sendSMAPIRequest(
            endpoint: service.secureURI,
            action: action,
            headerXML: headerXML,
            bodyXML: bodyXML
        )

        let isFault = isSOAPFaultResponse(response)
        if isFault, response.body.contains("TokenRefreshRequired"), allowTokenRefresh {
            let newToken = xmlParser.extractTagValue("authToken", from: response.body)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let newKey = xmlParser.extractTagValue("privateKey", from: response.body)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !newToken.isEmpty else {
                throw MusicServiceClientError.authenticationRequired
            }

            let candidateCredentials = MusicServiceCredentials(
                serviceID: effectiveCredentials.serviceID,
                householdID: effectiveCredentials.householdID,
                deviceID: effectiveCredentials.deviceID,
                authToken: newToken,
                privateKey: newKey.isEmpty ? effectiveCredentials.privateKey : newKey
            )
            // 先串行协调并第一时间落盘持久化，防止并发覆盖或重试网络抖动导致新令牌丢失
            let persistedCredentials = await credentialCoordinator.commitRefreshedCredentials(
                candidateCredentials,
                replacing: effectiveCredentials
            )

            let retried = try await executeAuthenticatedMetadataRequest(
                service: service,
                credentials: persistedCredentials,
                action: action,
                bodyXML: bodyXML,
                logContext: logContext,
                allowTokenRefresh: false
            )
            return MusicServiceBrowseResult(
                items: retried.items,
                refreshedCredentials: persistedCredentials
            )
        }

        if isFault, isAuthenticationErrorFault(response.body) {
            throw MusicServiceClientError.authenticationRequired
        }

        if let fault = xmlParser.extractTagValue("faultstring", from: response.body)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !fault.isEmpty {
            #if DEBUG
            print("===== 网易云原始返回(Fault) \(logContext) =====")
            print(response.body)
            print("===== 网易云原始返回结束 \(logContext) =====")
            #endif
            throw MusicServiceClientError.serverFault(fault)
        }

        guard (200...299).contains(response.statusCode) else {
            let fault = xmlParser.extractTagValue("faultstring", from: response.body) ?? "HTTP \(response.statusCode)"
            throw MusicServiceClientError.serverFault(fault)
        }

        #if DEBUG
        print("===== 网易云原始返回 \(logContext) =====")
        print(response.body)
        print("===== 网易云原始返回结束 \(logContext) =====")
        #endif

        let collector = SMAPIMetadataCollector()
        let items = collector.parse(xml: response.body)
        return MusicServiceBrowseResult(items: items, refreshedCredentials: effectiveCredentials != credentials ? effectiveCredentials : nil)
    }

    private func sendSMAPIRequest(
        endpoint: String,
        action: String,
        headerXML: String,
        bodyXML: String
    ) async throws -> (statusCode: Int, body: String) {
        guard let url = URL(string: endpoint) else {
            throw MusicServiceClientError.invalidEndpoint
        }

        let envelope = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" xmlns:ns="\(namespace)">
            <s:Header>
                \(headerXML)
            </s:Header>
            <s:Body>
                \(bodyXML)
            </s:Body>
        </s:Envelope>
        """

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(envelope.utf8)
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(namespace)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        request.setValue(
            "Linux UPnP/1.0 Sonos/80.0 (\(Self.platformSonosAppName)_\(Self.platformHardware))",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("zh-CN", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              let body = String(data: data, encoding: .utf8) else {
            throw MusicServiceClientError.invalidResponse
        }
        return (httpResponse.statusCode, body)
    }

    /// 网易云 Sonos 服务返回的授权网址有时会对查询分隔符做二次百分号编码，打开前自动还原。
    private func normalizeAuthorizationURL(_ rawURL: String) -> URL? {
        if let questionIndex = rawURL.firstIndex(of: "?") {
            let prefix = String(rawURL[..<questionIndex])
            let query = String(rawURL[rawURL.index(after: questionIndex)...])
            if !query.contains("="), query.contains("%3D"),
               let decodedQuery = query.removingPercentEncoding {
                return URL(string: "\(prefix)?\(decodedQuery)")
            }
        }
        return URL(string: rawURL)
    }

    private func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

private final class SMAPIMetadataCollector: NSObject, XMLParserDelegate {
    private var items: [MusicServiceItem] = []
    private var seenIDs: Set<String> = []

    private var insideCollection = false
    private var insideMediaMetadata = false
    private var insideTrackMetadata = false
    private var insideDynamicProperty = false
    private var currentElement = ""

    private var itemID = ""
    private var itemType = ""
    private var title = ""
    private var summary = ""
    private var artist = ""
    private var album = ""
    private var artistID = ""
    private var albumArtistID = ""
    private var albumID = ""
    private var artworkPath = ""
    private var mimeType = ""
    private var durationText = ""
    private var canPlayText = ""
    private var canEnumerateText = ""
    private var canPlayValue: Bool?
    private var canEnumerateValue: Bool?
    private var dynamicPropertyName = ""
    private var dynamicPropertyValue = ""
    private var isFavoriteValue: Bool?

    func parse(xml: String) -> [MusicServiceItem] {
        guard let data = xml.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return items
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "mediaCollection" {
            resetCurrent()
            insideCollection = true
            return
        }
        if localName == "mediaMetadata" {
            resetCurrent()
            insideMediaMetadata = true
            return
        }
        if localName == "trackMetadata" && insideMediaMetadata {
            insideTrackMetadata = true
            return
        }
        if localName == "property" && insideMediaMetadata {
            insideDynamicProperty = true
            dynamicPropertyName = ""
            dynamicPropertyValue = ""
            return
        }
        if insideCollection || insideMediaMetadata {
            currentElement = localName
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard insideCollection || insideMediaMetadata else { return }
        if insideDynamicProperty {
            switch currentElement {
            case "name":
                dynamicPropertyName += string
            case "value":
                dynamicPropertyValue += string
            default:
                break
            }
            return
        }
        switch currentElement {
        case "id":
            if !insideTrackMetadata {
                itemID += string
            }
        case "itemType":
            itemType += string
        case "title":
            if !insideTrackMetadata {
                title += string
            }
        case "summary":
            summary += string
        case "artist":
            artist += string
        case "album":
            album += string
        case "artistId":
            artistID += string
        case "albumArtistId":
            albumArtistID += string
        case "albumId":
            albumID += string
        case "albumArtURI":
            artworkPath += string
        case "mimeType":
            mimeType += string
        case "duration":
            durationText += string
        case "canPlay":
            canPlayText += string
        case "canEnumerate":
            canEnumerateText += string
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        guard let text = String(data: CDATABlock, encoding: .utf8) else { return }
        self.parser(parser, foundCharacters: text)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "canPlay" {
            let cleaned = canPlayText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if cleaned == "true" || cleaned == "1" {
                canPlayValue = true
            } else if cleaned == "false" || cleaned == "0" {
                canPlayValue = false
            }
            canPlayText = ""
        } else if localName == "canEnumerate" {
            let cleaned = canEnumerateText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if cleaned == "true" || cleaned == "1" {
                canEnumerateValue = true
            } else if cleaned == "false" || cleaned == "0" {
                canEnumerateValue = false
            }
            canEnumerateText = ""
        }
        if localName == "property" && insideDynamicProperty {
            let propName = dynamicPropertyName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let propValue = dynamicPropertyValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if propName == "ISFAVORITE" {
                if propValue == "2" {
                    isFavoriteValue = true
                } else if propValue == "1" {
                    isFavoriteValue = false
                }
            }
            insideDynamicProperty = false
        } else if localName == "trackMetadata" {
            insideTrackMetadata = false
        } else if localName == "mediaCollection" && insideCollection {
            insideCollection = false
            appendItem(isContainer: true)
        } else if localName == "mediaMetadata" && insideMediaMetadata {
            insideMediaMetadata = false
            appendItem(isContainer: false)
        }
        if localName == currentElement {
            currentElement = ""
        }
    }

    private func resetCurrent() {
        itemID = ""
        itemType = ""
        title = ""
        summary = ""
        artist = ""
        album = ""
        artistID = ""
        albumArtistID = ""
        albumID = ""
        artworkPath = ""
        mimeType = ""
        durationText = ""
        canPlayText = ""
        canEnumerateText = ""
        canPlayValue = nil
        canEnumerateValue = nil
        dynamicPropertyName = ""
        dynamicPropertyValue = ""
        isFavoriteValue = nil
        insideTrackMetadata = false
        insideDynamicProperty = false
        currentElement = ""
    }

    private func appendItem(isContainer: Bool) {
        let cleanedID = itemID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty, seenIDs.insert(cleanedID).inserted else { return }

        let cleanedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedArtistID = artistID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedAlbumArtistID = albumArtistID.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedArtistID = cleanedArtistID.isEmpty ? cleanedAlbumArtistID : cleanedArtistID
        let cleanedAlbumID = albumID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedArt = artworkPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedType = itemType.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedMime = mimeType.trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = Double(durationText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0

        let subtitle: String
        if isContainer {
            subtitle = cleanedSummary
        } else {
            subtitle = [cleanedArtist, cleanedAlbum]
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
        }

        let resolvedCanPlay: Bool
        if isContainer {
            if MusicServiceItem.nonPlayableContainerItemTypes.contains(cleanedType.lowercased()) {
                resolvedCanPlay = false
            } else {
                resolvedCanPlay = canPlayValue ?? false
            }
        } else {
            resolvedCanPlay = canPlayValue ?? true
        }

        items.append(
            MusicServiceItem(
                id: cleanedID,
                title: cleanedTitle.isEmpty ? String(localized: "未命名项目") : cleanedTitle,
                subtitle: subtitle,
                artist: cleanedArtist,
                album: cleanedAlbum,
                artistID: resolvedArtistID.isEmpty ? nil : resolvedArtistID,
                albumID: cleanedAlbumID.isEmpty ? nil : cleanedAlbumID,
                artworkURL: cleanedArt.isEmpty ? nil : URL(string: cleanedArt),
                itemType: cleanedType,
                isContainer: isContainer,
                canPlay: resolvedCanPlay,
                canEnumerate: canEnumerateValue ?? isContainer,
                durationSeconds: duration,
                mimeType: cleanedMime,
                isFavorite: isFavoriteValue
            )
        )
    }
}

/// 串行协调多并发请求的音乐服务令牌刷新：
/// - 防止并发请求各自刷新后按随机完成顺序互相覆盖钥匙串；
/// - 收到新令牌后第一时间落盘持久化，避免自动重试因网络抖动失败而丢失新令牌。
private actor CredentialRefreshCoordinator {
    private let keychainStore: KeychainCredentialStore
    private var latestByServiceID: [String: MusicServiceCredentials] = [:]

    init(keychainStore: KeychainCredentialStore) {
        self.keychainStore = keychainStore
    }

    func seed(_ credentials: MusicServiceCredentials) {
        latestByServiceID[credentials.serviceID] = credentials
    }

    func clear(serviceID: String) {
        latestByServiceID.removeValue(forKey: serviceID)
    }

    func effectiveCredentials(for incoming: MusicServiceCredentials) -> MusicServiceCredentials {
        if let existing = latestByServiceID[incoming.serviceID] {
            return existing
        }
        latestByServiceID[incoming.serviceID] = incoming
        return incoming
    }

    func commitRefreshedCredentials(
        _ candidate: MusicServiceCredentials,
        replacing used: MusicServiceCredentials
    ) -> MusicServiceCredentials {
        if let existing = latestByServiceID[used.serviceID], existing != used {
            return existing
        }
        latestByServiceID[candidate.serviceID] = candidate
        try? keychainStore.saveCredentials(candidate)
        return candidate
    }
}
