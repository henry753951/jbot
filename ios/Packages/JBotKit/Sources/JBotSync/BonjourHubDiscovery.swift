import dnssd
import Foundation
import Network
import Synchronization

/// `HubDiscovery` over Bonjour: browses `_jbot._tcp` with `NWBrowser` and
/// resolves a hub to its IPv4 address and WebSocket port. The hub advertises
/// IPv4 addresses only. Needs `NSBonjourServices` and Local Network access.
public struct BonjourHubDiscovery: HubDiscovery {
    static let serviceType = "_jbot._tcp"
    static let domain = "local."
    private let resolveTimeout: Duration

    public init(resolveTimeout: Duration = .seconds(5)) {
        self.resolveTimeout = resolveTimeout
    }

    public func browse() -> AsyncStream<HubBrowse> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let browser = NWBrowser(
                for: .bonjourWithTXTRecord(type: Self.serviceType, domain: Self.domain),
                using: NWParameters(),
            )
            let latest = Mutex(HubBrowse())
            let emit: @Sendable (_ change: (inout HubBrowse) -> Void) -> Void = { change in
                continuation.yield(latest.withLock { browse in
                    change(&browse)
                    return browse
                })
            }
            browser.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    emit { $0.status = .searching }
                case let .waiting(error), let .failed(error):
                    emit { $0.status = Self.status(for: error) }
                case .setup, .cancelled:
                    break
                @unknown default:
                    break
                }
            }
            browser.browseResultsChangedHandler = { results, _ in
                let services = results.compactMap(Self.service)
                emit { $0.hubs = HubBrowse.hubs(from: services) }
            }
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: DispatchQueue(label: "JBotSync.HubDiscovery"))
        }
    }

    /// Opens a TCP connection to the advertised service and reads which
    /// address it reached, then closes it.
    public func resolve(_ hub: DiscoveredHub) async throws -> HubEndpoint {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(
            to: .service(name: hub.name, type: Self.serviceType, domain: Self.domain, interface: nil),
            using: parameters,
        )
        let outcome = Mutex<CheckedContinuation<HubEndpoint, any Error>?>(nil)
        let finish: @Sendable (Result<HubEndpoint, any Error>) -> Void = { result in
            outcome.withLock { continuation in
                continuation?.resume(with: result)
                continuation = nil
            }
            connection.cancel()
        }
        let timeout = resolveTimeout
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                outcome.withLock { $0 = continuation }
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if let endpoint = Self.endpoint(connection.currentPath?.remoteEndpoint, path: hub.path) {
                            finish(.success(endpoint))
                        } else {
                            finish(.failure(HubDiscoveryError.notFound))
                        }
                    case let .waiting(error) where Self.status(for: error) == .localNetworkDenied:
                        finish(.failure(error))
                    case let .failed(error):
                        finish(.failure(error))
                    case .cancelled:
                        finish(.failure(CancellationError()))
                    default:
                        break
                    }
                }
                let queue = DispatchQueue(label: "JBotSync.HubResolve")
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + Double(timeout / .milliseconds(1)) / 1000) {
                    finish(.failure(HubDiscoveryError.timedOut))
                }
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }

    private static func service(_ result: NWBrowser.Result) -> BrowsedService? {
        guard case let .service(name, _, _, _) = result.endpoint else { return nil }
        var txt: [String: String] = [:]
        if case let .bonjour(record) = result.metadata {
            txt = record.dictionary
        }
        return BrowsedService(name: name, txt: txt)
    }

    private static func endpoint(_ remote: NWEndpoint?, path: String) -> HubEndpoint? {
        guard case let .hostPort(host, port) = remote else { return nil }
        let address = switch host {
        case let .ipv4(address): "\(address)"
        case let .ipv6(address): "\(address)"
        case let .name(name, _): name
        @unknown default: "\(host)"
        }
        // The interface scope ("%en0") means nothing to URLSession.
        let bare = address.split(separator: "%").first.map(String.init) ?? address
        return HubEndpoint(host: bare, port: Int(port.rawValue), path: path)
    }

    static func status(for error: NWError) -> HubDiscoveryStatus {
        if case let .dns(code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) {
            return .localNetworkDenied
        }
        return .failed(error.localizedDescription)
    }
}
