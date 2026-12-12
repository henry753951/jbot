import Foundation
import Synchronization

/// A hub advertising itself on the local network (Bonjour `_jbot._tcp`).
public struct DiscoveredHub: Identifiable, Hashable, Sendable {
    /// The Bonjour instance name, e.g. "JBot hub on studio"; unique on the network.
    public let name: String
    /// The WebSocket path from the TXT record.
    public let path: String
    /// Whether Hello must carry an access token (TXT `auth=token`). Hubs that
    /// predate access tokens advertise nothing and are open.
    public let requiresToken: Bool

    public var id: String {
        name
    }

    public init(name: String, path: String = HubEndpoint.defaultPath, requiresToken: Bool = false) {
        self.name = name
        self.path = path
        self.requiresToken = requiresToken
    }
}

/// One raw browse result: a hub's advertisement as seen on one interface.
public struct BrowsedService: Hashable, Sendable {
    public var name: String
    public var txt: [String: String]

    public init(name: String, txt: [String: String]) {
        self.name = name
        self.txt = txt
    }
}

public enum HubDiscoveryStatus: Equatable, Sendable {
    case searching
    /// The user turned off Local Network access for the app; nothing on the
    /// LAN, the hub included, is reachable until they turn it back on.
    case localNetworkDenied
    case failed(String)
}

/// What a browse has found so far.
public struct HubBrowse: Equatable, Sendable {
    public var status: HubDiscoveryStatus
    /// Sorted by name, one entry per hub however many interfaces it is seen on.
    public var hubs: [DiscoveredHub]

    public init(status: HubDiscoveryStatus = .searching, hubs: [DiscoveredHub] = []) {
        self.status = status
        self.hubs = hubs
    }

    /// Collapses results seen on several interfaces into one hub each, and
    /// ignores advertisements without a usable WebSocket path.
    public static func hubs(from services: some Sequence<BrowsedService>) -> [DiscoveredHub] {
        var byName: [String: DiscoveredHub] = [:]
        for service in services where byName[service.name] == nil {
            let path = service.txt["path"] ?? HubEndpoint.defaultPath
            guard path.hasPrefix("/") else { continue }
            byName[service.name] = DiscoveredHub(
                name: service.name,
                path: path,
                requiresToken: service.txt["auth"] == "token",
            )
        }
        return byName.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Finds hubs on the local network. `BonjourHubDiscovery` is the production
/// implementation; `SimulatedHubDiscovery` stands in for tests and previews.
public protocol HubDiscovery: Sendable {
    /// Browses until the consumer stops iterating, yielding every change.
    func browse() -> AsyncStream<HubBrowse>

    /// The address `hub` currently answers on. Resolve again after a
    /// connection fails: the hub may have moved to another address.
    func resolve(_ hub: DiscoveredHub) async throws -> HubEndpoint
}

public enum HubDiscoveryError: Error, Equatable, LocalizedError {
    case notFound
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .notFound: String(localized: "The hub is no longer on the network.")
        case .timedOut: String(localized: "The hub did not answer in time.")
        }
    }
}

/// A fixed set of hubs, for tests, previews and running without a network.
public final class SimulatedHubDiscovery: HubDiscovery {
    private let state: AsyncStream<HubBrowse>
    private let continuation: AsyncStream<HubBrowse>.Continuation
    private let addresses: Mutex<[String: HubEndpoint]>

    /// `addresses` maps hub names to where they resolve.
    public init(_ browse: HubBrowse = HubBrowse(), addresses: [String: HubEndpoint] = [:]) {
        (state, continuation) = AsyncStream.makeStream(of: HubBrowse.self, bufferingPolicy: .bufferingNewest(1))
        self.addresses = Mutex(addresses)
        continuation.yield(browse)
    }

    /// Replaces what the browse reports.
    public func update(_ browse: HubBrowse) {
        continuation.yield(browse)
    }

    /// Moves `name` to `endpoint`, or takes it off the network with nil.
    public func move(_ name: String, to endpoint: HubEndpoint?) {
        addresses.withLock { $0[name] = endpoint }
    }

    /// One consumer at a time, like a real browse.
    public func browse() -> AsyncStream<HubBrowse> {
        state
    }

    public func resolve(_ hub: DiscoveredHub) async throws -> HubEndpoint {
        guard let endpoint = addresses.withLock({ $0[hub.name] }) else { throw HubDiscoveryError.notFound }
        return endpoint
    }
}
