import Foundation
import Network
import Synchronization

struct SonosDiscoveryService: Sendable {
    private let controller = SonosSpeakerController()

    func discoverSpeakers(timeout: Duration = .seconds(3)) async -> [SonosSpeaker] {
        let endpoints = await browseEndpoints(timeout: timeout)
        if endpoints.isEmpty {
            return []
        }

        return await withTaskGroup(of: SonosSpeaker?.self) { group in
            for endpoint in endpoints {
                group.addTask { [controller] in
                    guard let host = await Self.resolveHost(for: endpoint) else {
                        return nil
                    }
                    return try? await controller.fetchSpeakerIdentity(host: host)
                }
            }

            var discoveredByID: [String: SonosSpeaker] = [:]
            for await speaker in group {
                if let speaker {
                    discoveredByID[speaker.id] = speaker
                }
            }
            return discoveredByID.values.sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }

    private func browseEndpoints(timeout: Duration) async -> [NWEndpoint] {
        let queue = DispatchQueue(label: "sonos.discovery.browse")
        let descriptor = NWBrowser.Descriptor.bonjour(type: "_sonos._tcp", domain: nil)
        let parameters = NWParameters()
        parameters.includePeerToPeer = false

        let browser = NWBrowser(for: descriptor, using: parameters)
        let state = Mutex<(didResume: Bool, endpoints: [NWEndpoint], continuation: CheckedContinuation<[NWEndpoint], Never>?)>((false, [], nil))

        let finish: @Sendable () -> Void = {
            let pending: (CheckedContinuation<[NWEndpoint], Never>, [NWEndpoint])? = state.withLock { box in
                guard !box.didResume else { return nil }
                box.didResume = true
                guard let continuation = box.continuation else { return nil }
                box.continuation = nil
                return (continuation, box.endpoints)
            }
            browser.cancel()
            if let (continuation, endpoints) = pending {
                continuation.resume(returning: endpoints)
            }
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let shouldResumeImmediately: [NWEndpoint]? = state.withLock { box in
                    if box.didResume {
                        return box.endpoints
                    }
                    box.continuation = continuation
                    return nil
                }
                if let endpoints = shouldResumeImmediately {
                    continuation.resume(returning: endpoints)
                    return
                }

                browser.browseResultsChangedHandler = { results, _ in
                    let endpoints = results.map(\.endpoint)
                    state.withLock { box in
                        box.endpoints = endpoints
                    }
                }

                browser.stateUpdateHandler = { browserState in
                    if case .failed = browserState {
                        finish()
                    }
                }

                browser.start(queue: queue)

                let delayNanoseconds = timeout.components.seconds * 1_000_000_000 +
                    timeout.components.attoseconds / 1_000_000_000
                queue.asyncAfter(deadline: .now() + .nanoseconds(Int(delayNanoseconds))) {
                    finish()
                }
            }
        } onCancel: {
            finish()
        }
    }

    private static func resolveHost(for endpoint: NWEndpoint) async -> String? {
        let queue = DispatchQueue(label: "sonos.discovery.resolve")
        let parameters = NWParameters.tcp
        if let ipOptions = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        let state = Mutex<(didResume: Bool, result: String?, continuation: CheckedContinuation<String?, Never>?)>((false, nil, nil))

        let finish: @Sendable (String?) -> Void = { host in
            let continuation: CheckedContinuation<String?, Never>? = state.withLock { box in
                guard !box.didResume else { return nil }
                box.didResume = true
                box.result = host
                let cont = box.continuation
                box.continuation = nil
                return cont
            }
            connection.cancel()
            continuation?.resume(returning: host)
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let earlyResult: (Bool, String?) = state.withLock { box in
                    if box.didResume {
                        return (true, box.result)
                    }
                    box.continuation = continuation
                    return (false, nil)
                }
                if earlyResult.0 {
                    continuation.resume(returning: earlyResult.1)
                    return
                }

                connection.stateUpdateHandler = { connectionState in
                    switch connectionState {
                    case .ready:
                        if let remoteEndpoint = connection.currentPath?.remoteEndpoint,
                           case .hostPort(let host, _) = remoteEndpoint {
                            finish(extractIPv4OrHost(from: host))
                        } else {
                            finish(nil)
                        }
                    case .failed, .cancelled:
                        finish(nil)
                    default:
                        break
                    }
                }

                connection.start(queue: queue)

                queue.asyncAfter(deadline: .now() + .seconds(2)) {
                    finish(nil)
                }
            }
        } onCancel: {
            finish(nil)
        }
    }

    private static func extractIPv4OrHost(from host: NWEndpoint.Host) -> String? {
        switch host {
        case .ipv4(let address):
            let raw = "\(address)"
            return raw.split(separator: "%").first.map(String.init)
        case .ipv6(let address):
            let raw = "\(address)"
            // 依据 RFC 6874，对 IPv6 本地链路作用域标识中的 '%' 进行百分号转义而非截断
            let escaped = raw.replacingOccurrences(of: "%", with: "%25")
            return "[\(escaped)]"
        case .name(let hostname, _):
            return hostname
        @unknown default:
            return nil
        }
    }
}
