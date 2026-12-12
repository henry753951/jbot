import Foundation
import JBotContracts
import Observation
import SwiftProtobuf

@MainActor
protocol AnyTopicChannel: AnyObject {
    var kind: TopicKind { get }
    func receive(payload: Data, seq: UInt64) throws
    func resetSequence()
}

/// Local fan-out and retained value for one topic.
@MainActor
@Observable
final class TopicChannel<Message: SwiftProtobuf.Message>: AnyTopicChannel {
    let topic: Topic<Message>
    private(set) var retained: Message?
    @ObservationIgnored private var lastSeq: UInt64?
    @ObservationIgnored private var subscribers: [UUID: AsyncStream<Message>.Continuation] = [:]

    init(topic: Topic<Message>) {
        self.topic = topic
    }

    var kind: TopicKind {
        topic.kind
    }

    func makeStream() -> AsyncStream<Message> {
        let (stream, continuation) = AsyncStream.makeStream(of: Message.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        subscribers[id] = continuation
        if let retained {
            continuation.yield(retained)
        }
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.subscribers[id] = nil }
        }
        return stream
    }

    func receive(payload: Data, seq: UInt64) throws {
        if topic.kind == .stream {
            if let lastSeq, seq <= lastSeq { return }
            lastSeq = seq
        }
        try deliver(Message(serializedBytes: payload))
    }

    func deliver(_ message: Message) {
        if topic.kind == .state {
            retained = message
        }
        for continuation in subscribers.values {
            continuation.yield(message)
        }
    }

    /// Publishers may restart their sequence while this client was away.
    func resetSequence() {
        lastSeq = nil
    }
}
