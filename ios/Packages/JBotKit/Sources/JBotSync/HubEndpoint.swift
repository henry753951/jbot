import Foundation

/// Address of the sync hub's WebSocket, `ws://<host>:<port><path>`.
public struct HubEndpoint: Hashable, Sendable, CustomStringConvertible {
    public static let defaultHost = "jetbot.local"
    public static let defaultPort = 8765
    public static let defaultPath = "/sync"

    public let host: String
    public let port: Int
    public let url: URL

    /// Returns nil when the host is empty, the port is outside 1...65535 or
    /// the path does not start with "/".
    public init?(host: String, port: Int, path: String = defaultPath) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, (1 ... 65535).contains(port), path.hasPrefix("/") else { return nil }
        let authorityHost = host.contains(":") ? "[\(host)]" : host
        guard let url = URL(string: "ws://\(authorityHost):\(port)\(path)"), url.host() != nil else { return nil }
        self.host = host
        self.port = port
        self.url = url
    }

    public var description: String {
        "\(host):\(port)"
    }
}

public extension HubEndpoint {
    private static let hostKey = "hub.host"
    private static let portKey = "hub.port"

    /// The endpoint last stored with `save(to:)`, which the app reconnects to on launch.
    static func saved(in defaults: UserDefaults = .standard) -> HubEndpoint? {
        guard let host = defaults.string(forKey: hostKey) else { return nil }
        return HubEndpoint(host: host, port: defaults.integer(forKey: portKey))
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(host, forKey: Self.hostKey)
        defaults.set(port, forKey: Self.portKey)
    }
}
