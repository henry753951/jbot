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
    /// The hub requires an access token and the phone holds none for it.
    case tokenRequired
    /// The hub rejected the access token the phone holds for it.
    case tokenRejected
}

/// Keeps `SyncClient` connected to the chosen hub. Browses the local network
/// while `run()` runs; for a discovered hub it resolves the current address,
/// and resolves again when the connection keeps failing, so it follows a hub
/// that moved to another address. The choice is saved across launches.
///
/// Connects with the access token stored for the hub. Automatic never joins
/// an open hub once the phone holds any token, so a hub advertised by someone
/// else on the network cannot take the phone over; it prefers hubs it holds an
/// unrejected token for, and falls back to a hub that requires a token it
/// lacks so the user is asked for one; it does not connect to that hub until
/// the user enters the token.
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
    /// Hubs a token is stored for, mirrored from the token store.
    private var tokenHubs: Set<String>
    /// Hubs that rejected the token stored for them, until it changes.
    private var rejected: Set<String> = []

    @ObservationIgnored private let sync: SyncClient
    @ObservationIgnored private let discovery: any HubDiscovery
    @ObservationIgnored private let tokens: any HubTokenStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var reconciling: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: "JBotSync", category: "HubConnector")
    @ObservationIgnored private let resolveRetryDelay: Duration

    private static let choiceKey = "hub.choice"
    private static let lastHubKey = "hub.lastName"

    public init(
        sync: SyncClient,
        discovery: any HubDiscovery,
        tokens: any HubTokenStore,
        defaults: UserDefaults = .standard,
        resolveRetryDelay: Duration = .seconds(2),
    ) {
        self.sync = sync
        self.discovery = discovery
        self.tokens = tokens
        tokenHubs = tokens.hubs()
        self.defaults = defaults
        self.resolveRetryDelay = resolveRetryDelay
        choice = Self.savedChoice(in: defaults)
    }

    /// The discovered hub the choice points at, if it is on the network now.
    public var chosenHub: DiscoveredHub? {
        switch choice {
        case .automatic:
            let last = defaults.string(forKey: Self.lastHubKey)
            let eligible = browse.hubs.filter { automaticRank($0) != nil }
            let resolvable = eligible.filter { !unresolvable.contains($0.name) }
            let ranked = resolvable.isEmpty ? eligible : resolvable
            guard let best = ranked.compactMap(automaticRank).min() else { return nil }
            let candidates = ranked.filter { automaticRank($0) == best }
            return candidates.first { $0.name == last } ?? candidates.first
        case let .named(name):
            return browse.hubs.first { $0.name == name }
        case .manual:
            return nil
        }
    }

    /// How Automatic ranks a hub, lower first; nil when it must not join it.
    private func automaticRank(_ hub: DiscoveredHub) -> Int? {
        guard hub.requiresToken else { return tokenHubs.isEmpty ? 1 : nil }
        return tokenHubs.contains(hub.name) && !rejected.contains(hub.name) ? 0 : 2
    }

    /// The key the current hub's access token is stored under: its Bonjour
    /// name, or the typed address. Nil while no hub is chosen.
    public var hubKey: String? {
        if case let .manual(endpoint) = choice { return endpoint.description }
        return (currentHub ?? chosenHub)?.name
    }

    /// Whether a token is stored for the current hub.
    public var hasToken: Bool {
        hubKey.map(tokenHubs.contains) ?? false
    }

    /// Stores the access token for the current hub (removes it when empty)
    /// and reconnects with it.
    public func setToken(_ token: String) {
        guard let key = hubKey else { return }
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        tokens.setToken(token, for: key)
        tokenHubs = tokens.hubs()
        rejected.remove(key)
        isPaused = false
        if case .tokenRejected = sync.state {
            // The hub may accept the same token now, e.g. after it restarted with it.
            sync.disconnect()
        }
        reconcile(reresolve: true)
    }

    public var status: HubLinkStatus {
        switch sync.state {
        case .tokenRejected:
            return sync.token.isEmpty ? .tokenRequired : .tokenRejected
        case .connected:
            return .connected
        case .connecting:
            return .connecting
        case let .waitingToRetry(_, delay):
            return browse.status == .localNetworkDenied ? .localNetworkDenied : .retrying(after: delay)
        case .disconnected:
            if isPaused { return .off }
            if case .manual = choice { return .connecting }
            if let currentHub, currentHub.requiresToken, !tokenHubs.contains(currentHub.name) {
                return .tokenRequired
            }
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

    /// A failing connection may mean the hub moved; ask where it is now. A
    /// rejected token may leave Automatic a better hub to try.
    private func followFailures() async {
        let sync = sync
        for await state in Observations({ sync.state }) {
            switch state {
            case .waitingToRetry:
                reconcile(reresolve: true)
            case .tokenRejected:
                if let hub = currentHub, !sync.token.isEmpty {
                    rejected.insert(hub.name)
                }
                reconcile(reresolve: false)
            default:
                break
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
            connectIfNeeded(to: endpoint, token: tokens.token(for: endpoint.description) ?? "")
        case .automatic, .named:
            // Keep whatever connection there is while the hub is not advertised;
            // Bonjour results come and go.
            guard let hub = chosenHub else { return }
            if hub.requiresToken, !tokenHubs.contains(hub.name) {
                // Nothing to offer the hub until the user enters its token.
                reconciling?.cancel()
                currentHub = hub
                sync.disconnect()
                return
            }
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
        connectIfNeeded(to: endpoint, token: tokens.token(for: hub.name) ?? "")
    }

    /// Leaves a connection to the same address with the same token alone,
    /// including one whose token the hub rejected.
    private func connectIfNeeded(to endpoint: HubEndpoint, token: String) {
        guard sync.endpoint != endpoint || sync.token != token || sync.state == .disconnected else { return }
        logger.info("Connecting to \(endpoint, privacy: .public)")
        sync.connect(to: endpoint, token: token)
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
