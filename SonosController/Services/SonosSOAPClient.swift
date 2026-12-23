import Foundation

enum SonosClientError: LocalizedError, Sendable {
    case invalidAddress
    case unexpectedResponse(Int)
    case soapFault(statusCode: Int, action: String, errorCode: Int?, detail: String?)
    case unreadablePayload

    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return String(localized: "音箱局域网地址无效")
        case .unexpectedResponse(let statusCode):
            return String(localized: "音箱返回异常状态码（\(statusCode)）")
        case .soapFault(let statusCode, let action, let errorCode, let detail):
            if let errorCode {
                if let hint = Self.localizedHint(forUPnPErrorCode: errorCode) {
                    return String(localized: "\(hint)（\(action)，错误码 \(errorCode)）")
                }
                return String(localized: "音箱拒绝了操作（\(action)，错误码 \(errorCode)）")
            }
            if let detail, !detail.isEmpty {
                return String(localized: "音箱拒绝了操作（\(action)，HTTP \(statusCode)：\(detail)）")
            }
            return String(localized: "音箱返回异常状态码（\(statusCode)）")
        case .unreadablePayload:
            return String(localized: "无法解析音箱返回的数据")
        }
    }

    private static func localizedHint(forUPnPErrorCode code: Int) -> String? {
        switch code {
        case 701:
            return String(localized: "音箱当前状态不支持此操作")
        case 714:
            return String(localized: "音箱不支持该资源的播放格式或地址")
        case 800:
            return String(localized: "音箱无法执行该操作，请检查音乐服务授权或音箱编组状态")
        case 802, 804:
            return String(localized: "音箱无法将该内容加入播放队列")
        case 1028:
            return String(localized: "当前音箱处于编组从属状态，请切换到主控音箱操作")
        default:
            return nil
        }
    }
}

struct SonosSOAPClient: Sendable {
    private let session: URLSession
    private let defaultTimeout: TimeInterval
    private let xmlParser = SonosXMLParser()

    init(timeout: TimeInterval = 4, maxResourceTimeout: TimeInterval = 30) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = max(timeout, maxResourceTimeout)
        configuration.waitsForConnectivity = false
        self.defaultTimeout = timeout
        self.session = URLSession(configuration: configuration)
    }

    func fetchString(from url: URL, timeout: TimeInterval? = nil) async throws -> String {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout ?? defaultTimeout
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SonosClientError.unreadablePayload
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw SonosClientError.unexpectedResponse(httpResponse.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SonosClientError.unreadablePayload
        }
        return text
    }

    func sendAction(
        to speaker: SonosSpeaker,
        controlPath: String,
        serviceType: String,
        action: String,
        arguments: [(String, String)],
        timeout: TimeInterval? = nil
    ) async throws -> String {
        guard let url = URL(string: "http://\(speaker.host):\(speaker.port)\(controlPath)") else {
            throw SonosClientError.invalidAddress
        }

        let argumentsXML = arguments
            .map { "<\($0.0)>\(escapeXML($0.1))</\($0.0)>" }
            .joined()

        let envelope = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
            <s:Body>
                <u:\(action) xmlns:u="\(serviceType)">\(argumentsXML)</u:\(action)>
            </s:Body>
        </s:Envelope>
        """

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout ?? defaultTimeout
        request.httpBody = Data(envelope.utf8)
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(serviceType)#\(action)\"", forHTTPHeaderField: "SOAPACTION")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SonosClientError.unreadablePayload
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            if let body = String(data: data, encoding: .utf8) {
                let rawErrorCode = xmlParser.extractTagValue("errorCode", from: body)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let errorCode = rawErrorCode.flatMap(Int.init)
                let errorDescription = xmlParser.extractTagValue("errorDescription", from: body)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let faultString = xmlParser.extractTagValue("faultstring", from: body)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let detail = [errorDescription, faultString]
                    .compactMap { $0 }
                    .first(where: { !$0.isEmpty })

                if errorCode != nil || detail != nil {
                    throw SonosClientError.soapFault(
                        statusCode: httpResponse.statusCode,
                        action: action,
                        errorCode: errorCode,
                        detail: detail
                    )
                }
            }
            throw SonosClientError.unexpectedResponse(httpResponse.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SonosClientError.unreadablePayload
        }
        return text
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
