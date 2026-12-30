import Foundation
import OSLog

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
    let relatedActions: [MusicServiceRelatedAction]
    let refreshedCredentials: MusicServiceCredentials?

    init(
        items: [MusicServiceItem],
        relatedActions: [MusicServiceRelatedAction] = [],
        refreshedCredentials: MusicServiceCredentials?
    ) {
        self.items = items
        self.relatedActions = relatedActions
        self.refreshedCredentials = refreshedCredentials
    }
}

struct MusicServiceRateResult: Sendable {
    let shouldSkip: Bool
    let messageStringID: String?
    let refreshedCredentials: MusicServiceCredentials?
}

struct SonosMusicServiceClient: Sendable {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.leon.sonoscontroller",
        category: "SonosMusicService"
    )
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
        Self.logger.debug("网易云服务描述: id=\(service.id, privacy: .public), presentationMapURI=\(service.presentationMapURI ?? "nil", privacy: .public), stringsURI=\(service.stringsURI ?? "nil", privacy: .public), manifestURI=\(service.manifestURI ?? "nil", privacy: .public)")
        #endif

        var resolvedMapURI = service.presentationMapURI
        var resolvedStringsURI = service.stringsURI

        // 遵循 Sonos SMAPI 规范：部分音乐服务通过 JSON Manifest 提供 presentationMap 与 strings 地址
        if resolvedMapURI == nil, let manifestURI = service.manifestURI {
            do {
                let manifestText = try await fetchTextWithHTTPSFallback(from: manifestURI)
                #if DEBUG
                Self.logger.debug("网易云 Manifest 原始返回:\n\(manifestText, privacy: .private)")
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
                Self.logger.warning("下载网易云 Manifest 失败: \(error.localizedDescription, privacy: .public)")
            }
        }

        // 从服务声明的 PresentationMap 解析全部搜索分类及真实 mappedId
        if let mapURI = resolvedMapURI {
            do {
                let mapXML = try await fetchTextWithHTTPSFallback(from: mapURI)
                #if DEBUG
                Self.logger.debug("网易云 PresentationMap 原始返回:\n\(mapXML, privacy: .private)")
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
                let summary = parsedCategories.map { "\($0.title)(\($0.id))" }.joined(separator: ", ")
                Self.logger.debug("解析出的网易云搜索分类: [\(summary, privacy: .public)]")
                #endif
                if !parsedCategories.isEmpty {
                    return (parsedCategories, nil)
                }
            } catch {
                Self.logger.warning("下载网易云 PresentationMap 失败: \(error.localizedDescription, privacy: .public)")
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

    /// 执行扩展信息返回的 `simpleHttpRequestAction` 关联动作（如网易云音质切换）。
    func executeRelatedAction(
        _ action: MusicServiceRelatedAction,
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials
    ) async throws -> MusicServiceCredentials? {
        guard let rawURL = action.httpURL?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawURL.isEmpty,
              let url = normalizeAuthorizationURL(rawURL) ?? URL(string: rawURL) else {
            throw MusicServiceClientError.invalidEndpoint
        }

        let resolved = await credentialCoordinator.effectiveCredentials(for: credentials)
        let effectiveCredentials = resolved.credentials

        var request = URLRequest(url: url)
        let method = action.httpMethod.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        request.httpMethod = method.isEmpty ? "GET" : method
        request.setValue("zh-CN", forHTTPHeaderField: "Accept-Language")
        request.setValue(
            "Linux UPnP/1.0 Sonos/80.0 (ICRU_iPhone15,2)",
            forHTTPHeaderField: "User-Agent"
        )
        for header in action.httpHeaders where !header.name.isEmpty {
            if header.name.caseInsensitiveCompare("Authorization") != .orderedSame {
                request.setValue(header.value, forHTTPHeaderField: header.name)
            }
        }
        if !effectiveCredentials.authToken.isEmpty {
            request.setValue("Bearer \(effectiveCredentials.authToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MusicServiceClientError.invalidResponse
        }
        let body = String(data: data, encoding: .utf8) ?? ""
        #if DEBUG
        Self.logger.debug("执行关联动作 [\(action.title, privacy: .public)] -> HTTP \(http.statusCode, privacy: .public): \(body, privacy: .private)")
        #endif

        guard (200...299).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw MusicServiceClientError.authenticationRequired
            }
            let message = body.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MusicServiceClientError.serverFault(message.isEmpty ? "HTTP \(http.statusCode)" : message)
        }

        return effectiveCredentials != credentials ? effectiveCredentials : nil
    }

    private func isSOAPFaultResponse(_ response: (statusCode: Int, body: String)) -> Bool {
        if !(200...299).contains(response.statusCode) {
            return true
        }
        return xmlParser.extractTagValue("faultcode", from: response.body) != nil
            || xmlParser.extractTagValue("faultstring", from: response.body) != nil
    }

    private func faultDiagnosticText(from body: String) -> String {
        let fields = [
            xmlParser.extractTagValue("faultcode", from: body),
            xmlParser.extractTagValue("faultstring", from: body),
            xmlParser.extractTagValue("ExceptionInfo", from: body)
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        return fields.joined(separator: " ")
    }

    private func isTokenRefreshFault(_ body: String) -> Bool {
        let diagnostic = faultDiagnosticText(from: body)
        if diagnostic.contains("TokenRefreshRequired") {
            return true
        }
        let hasAuthToken = xmlParser.extractTagValue("authToken", from: body)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false
        return hasAuthToken && (
            diagnostic.contains("Token")
                || xmlParser.extractTagValue("refreshAuthTokenResult", from: body) != nil
        )
    }

    private func isAuthenticationErrorFault(_ body: String) -> Bool {
        let diagnostic = faultDiagnosticText(from: body)
        return diagnostic.contains("AuthTokenExpired")
            || diagnostic.contains("LoginUnauthorized")
            || diagnostic.contains("LoginInvalid")
    }

    private func executeAuthenticatedRateRequest(
        service: MusicServiceDescriptor,
        credentials: MusicServiceCredentials,
        bodyXML: String,
        logContext: String,
        allowTokenRefresh: Bool
    ) async throws -> MusicServiceRateResult {
        let resolved = await credentialCoordinator.effectiveCredentials(for: credentials)
        let effectiveCredentials = resolved.credentials
        let loginGeneration = resolved.generation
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
        if isFault, isTokenRefreshFault(response.body), allowTokenRefresh {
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
            // 先串行协调并核对登录代数，防止退出登录后旧在途请求把新令牌重新写回钥匙串
            guard let persistedCredentials = await credentialCoordinator.commitRefreshedCredentials(
                candidateCredentials,
                replacing: effectiveCredentials,
                expectedGeneration: loginGeneration
            ) else {
                throw MusicServiceClientError.authenticationRequired
            }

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
            Self.logger.debug("网易云原始返回(Fault) \(logContext, privacy: .public):\n\(response.body, privacy: .private)")
            #endif
            throw MusicServiceClientError.serverFault(fault)
        }

        guard (200...299).contains(response.statusCode) else {
            let fault = xmlParser.extractTagValue("faultstring", from: response.body) ?? "HTTP \(response.statusCode)"
            throw MusicServiceClientError.serverFault(fault)
        }

        #if DEBUG
        Self.logger.debug("网易云原始返回 \(logContext, privacy: .public):\n\(response.body, privacy: .private)")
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
        let resolved = await credentialCoordinator.effectiveCredentials(for: credentials)
        let effectiveCredentials = resolved.credentials
        let loginGeneration = resolved.generation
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
        if isFault, isTokenRefreshFault(response.body), allowTokenRefresh {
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
            // 先串行协调并核对登录代数，防止退出登录后旧在途请求把新令牌重新写回钥匙串
            guard let persistedCredentials = await credentialCoordinator.commitRefreshedCredentials(
                candidateCredentials,
                replacing: effectiveCredentials,
                expectedGeneration: loginGeneration
            ) else {
                throw MusicServiceClientError.authenticationRequired
            }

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
                relatedActions: retried.relatedActions,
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
            Self.logger.debug("网易云原始返回(Fault) \(logContext, privacy: .public):\n\(response.body, privacy: .private)")
            #endif
            throw MusicServiceClientError.serverFault(fault)
        }

        guard (200...299).contains(response.statusCode) else {
            let fault = xmlParser.extractTagValue("faultstring", from: response.body) ?? "HTTP \(response.statusCode)"
            throw MusicServiceClientError.serverFault(fault)
        }

        #if DEBUG
        Self.logger.debug("网易云原始返回 \(logContext, privacy: .public):\n\(response.body, privacy: .private)")
        #endif

        let collector = SMAPIMetadataCollector()
        let parsed = collector.parseFull(xml: response.body)
        #if DEBUG
        if !parsed.relatedActions.isEmpty {
            let actionSummary = parsed.relatedActions.map { "\($0.title) [\($0.actionType)] \($0.httpMethod) \($0.httpURL ?? "")" }.joined(separator: "; ")
            Self.logger.debug("解析出关联动作 \(logContext, privacy: .public): \(actionSummary, privacy: .public)")
        }
        #endif
        return MusicServiceBrowseResult(
            items: parsed.items,
            relatedActions: parsed.relatedActions,
            refreshedCredentials: effectiveCredentials != credentials ? effectiveCredentials : nil
        )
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

    private var relatedActions: [MusicServiceRelatedAction] = []
    private var seenActionKeys: Set<String> = []
    private var insideRelatedActions = false
    private var insideAction = false
    private var insideHTTPHeader = false
    private var actionID = ""
    private var actionTitle = ""
    private var actionType = ""
    private var actionHTTPURL = ""
    private var actionHTTPMethod = ""
    private var actionRefreshOnSuccessText = ""
    private var actionHeaders: [MusicServiceHTTPHeader] = []
    private var currentHeaderName = ""
    private var currentHeaderValue = ""

    func parse(xml: String) -> [MusicServiceItem] {
        parseFull(xml: xml).items
    }

    func parseFull(xml: String) -> (items: [MusicServiceItem], relatedActions: [MusicServiceRelatedAction]) {
        guard let data = xml.data(using: .utf8) else { return ([], []) }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return (items, relatedActions)
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let localName = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if localName == "relatedActions" {
            insideRelatedActions = true
            return
        }
        if localName == "action" && insideRelatedActions {
            resetCurrentAction()
            insideAction = true
            return
        }
        if localName == "httpHeader" && insideAction {
            insideHTTPHeader = true
            currentHeaderName = ""
            currentHeaderValue = ""
            return
        }
        if insideAction {
            currentElement = localName
            return
        }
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
        if insideAction {
            if insideHTTPHeader {
                switch currentElement {
                case "header", "name":
                    currentHeaderName += string
                case "value":
                    currentHeaderValue += string
                default:
                    break
                }
                return
            }
            switch currentElement {
            case "id":
                actionID += string
            case "title":
                actionTitle += string
            case "actionType":
                actionType += string
            case "url":
                actionHTTPURL += string
            case "method":
                actionHTTPMethod += string
            case "refreshOnSuccess":
                actionRefreshOnSuccessText += string
            default:
                break
            }
            return
        }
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
        if localName == "httpHeader" && insideHTTPHeader {
            let name = currentHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = currentHeaderValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                actionHeaders.append(MusicServiceHTTPHeader(name: name, value: value))
            }
            insideHTTPHeader = false
            currentElement = ""
            return
        }
        if localName == "action" && insideAction {
            insideAction = false
            appendCurrentAction()
            currentElement = ""
            return
        }
        if localName == "relatedActions" && insideRelatedActions {
            insideRelatedActions = false
            return
        }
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

    private func resetCurrentAction() {
        actionID = ""
        actionTitle = ""
        actionType = ""
        actionHTTPURL = ""
        actionHTTPMethod = ""
        actionRefreshOnSuccessText = ""
        actionHeaders = []
        currentHeaderName = ""
        currentHeaderValue = ""
        insideHTTPHeader = false
        currentElement = ""
    }

    private func appendCurrentAction() {
        let cleanedTitle = actionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedID = actionID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedType = actionType.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedURL = actionHTTPURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedMethod = actionHTTPMethod.trimmingCharacters(in: .whitespacesAndNewlines)
        let refreshFlag = actionRefreshOnSuccessText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let resolvedID = cleanedID.isEmpty ? (cleanedTitle.isEmpty ? cleanedURL : cleanedTitle) : cleanedID
        guard !resolvedID.isEmpty else { return }
        let dedupKey = "\(resolvedID)|\(cleanedURL)"
        guard seenActionKeys.insert(dedupKey).inserted else { return }

        relatedActions.append(
            MusicServiceRelatedAction(
                id: resolvedID,
                title: cleanedTitle,
                actionType: cleanedType,
                httpURL: cleanedURL.isEmpty ? nil : cleanedURL,
                httpMethod: cleanedMethod.isEmpty ? "GET" : cleanedMethod.uppercased(),
                httpHeaders: actionHeaders,
                refreshOnSuccess: refreshFlag == "true" || refreshFlag == "1"
            )
        )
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
/// - 通过按服务递增的登录代数防止退出登录后旧在途请求将新令牌重新写回钥匙串；
/// - 收到新令牌后第一时间落盘持久化，避免自动重试因网络抖动失败而丢失新令牌。
private actor CredentialRefreshCoordinator {
    private let keychainStore: KeychainCredentialStore
    private var latestByServiceID: [String: MusicServiceCredentials] = [:]
    private var generationByServiceID: [String: UInt64] = [:]

    init(keychainStore: KeychainCredentialStore) {
        self.keychainStore = keychainStore
    }

    func seed(_ credentials: MusicServiceCredentials) {
        generationByServiceID[credentials.serviceID, default: 0] &+= 1
        latestByServiceID[credentials.serviceID] = credentials
    }

    func clear(serviceID: String) {
        generationByServiceID[serviceID, default: 0] &+= 1
        latestByServiceID.removeValue(forKey: serviceID)
    }

    func effectiveCredentials(
        for incoming: MusicServiceCredentials
    ) -> (credentials: MusicServiceCredentials, generation: UInt64) {
        let generation = generationByServiceID[incoming.serviceID, default: 0]
        if let existing = latestByServiceID[incoming.serviceID] {
            return (existing, generation)
        }
        latestByServiceID[incoming.serviceID] = incoming
        return (incoming, generation)
    }

    func commitRefreshedCredentials(
        _ candidate: MusicServiceCredentials,
        replacing used: MusicServiceCredentials,
        expectedGeneration: UInt64
    ) -> MusicServiceCredentials? {
        guard generationByServiceID[used.serviceID, default: 0] == expectedGeneration else {
            return nil
        }
        if let existing = latestByServiceID[used.serviceID], existing != used {
            return existing
        }
        latestByServiceID[candidate.serviceID] = candidate
        try? keychainStore.saveCredentials(candidate)
        return candidate
    }
}
