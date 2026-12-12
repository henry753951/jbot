import Foundation

/// Converts between the local wall clock and the hub's clock, estimated from
/// NTP-style `TimeSync` round trips. Until the first round trip completes the
/// two clocks are assumed equal.
public struct HubClock: Sendable {
    private struct Sample {
        let roundTrip: UInt64
        let offset: Int64
    }

    /// Queueing delay only ever adds error, so of the recent round trips the
    /// fastest gives the best offset. The window lets the estimate follow drift.
    private static let window = 8

    private var samples: [Sample] = []

    /// Hub clock minus local wall clock, in nanoseconds.
    public private(set) var offsetNanoseconds: Int64 = 0

    /// The most recent TimeSync round trip; nil until the first completes.
    public private(set) var latestRoundTrip: Duration?

    /// The fastest round trip of the recent ones, which the offset comes
    /// from: the hub time estimate is off by at most half of it. Nil until
    /// the first round trip completes.
    public var bestRoundTrip: Duration? {
        samples.map(\.roundTrip).min().map { .nanoseconds($0) }
    }

    public var isSynchronized: Bool {
        !samples.isEmpty
    }

    public init() {}

    /// Adds one round trip. `sent` and `received` are local Unix nanoseconds
    /// around the exchange, `hub` the hub's Unix nanoseconds in between.
    public mutating func record(sent: UInt64, hub: UInt64, received: UInt64) {
        guard received >= sent else { return }
        let roundTrip = received - sent
        latestRoundTrip = .nanoseconds(roundTrip)
        let midpoint = sent + roundTrip / 2
        samples.append(Sample(roundTrip: roundTrip, offset: Int64(bitPattern: hub &- midpoint)))
        if samples.count > Self.window {
            samples.removeFirst(samples.count - Self.window)
        }
        if let best = samples.min(by: { $0.roundTrip < $1.roundTrip }) {
            offsetNanoseconds = best.offset
        }
    }

    /// `date` as Unix nanoseconds on the hub clock.
    public func hubTime(at date: Date) -> UInt64 {
        UInt64(max(0, Self.unixNanoseconds(date) + offsetNanoseconds))
    }

    /// The local date at which the hub clock reads `hubTime` Unix nanoseconds.
    public func date(atHubTime hubTime: UInt64) -> Date {
        let local = Int64(clamping: hubTime) - offsetNanoseconds
        return Date(timeIntervalSince1970: Double(local) / 1_000_000_000)
    }

    static func unixNanoseconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970 * 1_000_000_000)
    }
}
