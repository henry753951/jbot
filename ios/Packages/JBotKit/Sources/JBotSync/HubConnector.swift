import Foundation
import Observation
import os

/// Which hub the phone connects to.
public enum HubChoice: Hashable, Sendable {
    /// The hub found on the local network; with several, the one used last.
    case automatic
    /// The discovered hub with this Bonjour name.
    case named(String)
    /// A fixed address, for networks where discovery does not work.
    case manual(HubEndpoint)
}

/// Where the phone stands with its hub, for status lines.
public enum HubLinkStatus: Equatable, Sendable {
    /// Disconnected on purpose.
    case off
    /// Looking for a hub to connect to.
    case searching
    /// Local Network access is off, so no hub can be found or reached.
    case localNetworkDenied
    case connecting
    case connected
    case retrying(after: Duration)
}

/// Keeps `SyncClient` connected to the chosen hub. Browses the local network
/// while `run()` runs; for a discovered hub it resolves the current address,
/// and resolves again when the connection keeps failing, so it follows a hub
/// that moved to another address. The choice is saved across launches.
@MainActor
@Observable
public final class HubConnector {
    /// What discovery has found so far.
    public private(set) var browse = HubBrowse()
    public private(set) var choice: HubChoice
    /// The discovered hub the client is connected or connecting to; nil for a manual address.
    public private(set) var currentHub: DiscoveredHub?
    /// Set by `disconnect()` until a hub is chosen or `connect()` is called.
    public private(set) var isPaused = false
    /// Advertised hubs whose last resolve failed: Bonjour keeps stale
    /// entries for a while, and automatic should not wait on one of them.
    private var unresolvable: Set<String> = []

    @ObservationIgnored private let sync: SyncClient
    @ObservationIgnored private let discovery: any HubDiscovery
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var reconciling: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "JBotSync", category: "HubConnector")
    @ObservationIgnored private let resolveRetryDelay: Duration

    private static let choiceKey = "hub.choice"
    private static let lastHubKey = "hub.lastName"

    public init(
        sync: SyncClient,
        discovery: any HubDiscovery,
        defaults: UserDefaults = .standard,
        resolveRetryDelay: Duration = .seconds(2),
    ) {
        self.sync = sync
        self.discovery = discovery
        self.defaults = defaults
        self.resolveRetryDelay = resolveRetryDelay
        choice = Self.savedChoice(in: defaults)
    }

    /// The discovered hub the choice points at, if it is on the network now.
    public var chosenHub: DiscoveredHub? {
        switch choice {
        case .automatic:
            let last = defaults.string(forKey: Self.lastHubKey)
            let resolvable = browse.hubs.filter { !unresolvable.contains($0.name) }
            let candidates = resolvable.isEmpty ? browse.hubs : resolvable
            return candidates.first { $0.name == last } ?? candidates.first
        case let .named(name):
            return browse.hubs.first { $0.name == name }
        case .manual:
            return nil
        }
    }

    public var status: HubLinkStatus {
        switch sync.state {
        case .connected:
            return .connected
        case .connecting:
            return .connecting
        case let .waitingToRetry(_, delay):
            return browse.status == .localNetworkDenied ? .localNetworkDenied : .retrying(after: delay)
        case .disconnected:
            if isPaused { return .off }
            if case .manual = choice { return .connecting }
            return browse.status == .localNetworkDenied ? .localNetworkDenied : .searching
        }
    }

    /// What to call the hub: its Bonjour name, else its address.
    public var hubName: String? {
        currentHub?.name ?? sync.endpoint?.description
    }

    public func choose(_ choice: HubChoice) {
        self.choice = choice
        isPaused = false
        save(choice)
        reconcile(reresolve: true)
    }

    /// Reconnects after `disconnect()`.
    public func connect() {
        isPaused = false
        reconcile(reresolve: true)
    }

    /// Disconnects and stays disconnected until `connect()` or `choose(_:)`.
    public func disconnect() {
        isPaused = true
        reconciling?.cancel()
        sync.disconnect()
    }

    /// Browses and follows the chosen hub until cancelled. Run it for as long
    /// as the app should stay connected.
    public func run() async {
        reconcile(reresolve: false)
        async let browsing: Void = followDiscovery()
        async let failures: Void = followFailures()
        _ = await (browsing, failures)
        reconciling?.cancel()
    }

    private func followDiscovery() async {
        for await browse in discovery.browse() {
            self.browse = browse
            reconcile(reresolve: false)
        }
    }

    /// A failing connection may mean the hub moved; ask where it is now.
    private func followFailures() async {
        let sync = sync
        for await state in Observations({ sync.state }) {
            if case .waitingToRetry = state {
                reconcile(reresolve: true)
            }
        }
    }

    /// Points the client at the chosen hub. A discovered hub that is already
    /// the current one is resolved again only when `reresolve` is set.
    private func reconcile(reresolve: Bool) {
        guard !isPaused else { return }
        switch choice {
        case let .manual(endpoint):
            currentHub = nil
            if sync.endpoint != endpoint || sync.state == .disconnected {
                sync.connect(to: endpoint)
            }
        case .automatic, .named:
            // Keep whatever connection there is while the hub is not advertised;
            // Bonjour results come and go.
            guard let hub = chosenHub else { return }
            let isCurrent = hub == currentHub && sync.state != .disconnected
            guard reresolve || !isCurrent else { return }
            reconciling?.cancel()
            reconciling = Task { await connect(to: hub) }
        }
    }

    private func connect(to hub: DiscoveredHub) async {
        let endpoint: HubEndpoint
        do {
            endpoint = try await discovery.resolve(hub)
        } catch {
            guard !(error is CancellationError), !Task.isCancelled else { return }
            logger.notice("Resolving \(hub.name, privacy: .public) failed: \(error.localizedDescription)")
            // Nothing else would try again while the browse stays the same.
            unresolvable.insert(hub.name)
            if browse.hubs.allSatisfy({ unresolvable.contains($0.name) }) {
                unresolvable.removeAll()
            }
            try? await Task.sleep(for: resolveRetryDelay)
            guard !Task.isCancelled else { return }
            reconcile(reresolve: true)
            return
        }
        guard !Task.isCancelled, !isPaused else { return }
        unresolvable.remove(hub.name)
        currentHub = hub
        defaults.set(hub.name, forKey: Self.lastHubKey)
        if sync.endpoint != endpoint || sync.state == .disconnected {
            logger.info("Connecting to \(hub.name, privacy: .public) at \(endpoint, privacy: .public)")
            sync.connect(to: endpoint)
        }
    }

    private func save(_ choice: HubChoice) {
        switch choice {
        case .automatic:
            defaults.set("automatic", forKey: Self.choiceKey)
        case let .named(name):
            defaults.set("named:" + name, forKey: Self.choiceKey)
        case let .manual(endpoint):
            defaults.set("manual", forKey: Self.choiceKey)
            endpoint.save(to: defaults)
        }
    }

    private static func savedChoice(in defaults: UserDefaults) -> HubChoice {
        switch defaults.string(forKey: choiceKey) {
        case let value? where value.hasPrefix("named:"):
            .named(String(value.dropFirst("named:".count)))
        case "manual":
            HubEndpoint.saved(in: defaults).map(HubChoice.manual) ?? .automatic
        default:
            .automatic
        }
    }
}
