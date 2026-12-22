import JBotContracts
import JBotDesign
import JBotSync
import SwiftProtobuf
import SwiftUI

/// Edits a `state` topic as retained by the hub and publishes changes back.
/// Local edits survive hub updates until they are sent or reverted.
struct SyncedStateSection<Message: SwiftProtobuf.Message & Equatable, Fields: View>: View {
    private let topic: Topic<Message>
    private let sync: SyncClient
    private let title: LocalizedStringKey
    private let footer: LocalizedStringKey
    private let prepare: (Message) -> Message
    private let isValid: (Message) -> Bool
    private let fields: (Binding<Message>) -> Fields

    @State private var draft: Message?
    /// The hub value the draft was last reconciled with.
    @State private var base: Message?

    init(
        _ title: LocalizedStringKey,
        topic: Topic<Message>,
        sync: SyncClient,
        footer: LocalizedStringKey,
        prepare: @escaping (Message) -> Message = { $0 },
        isValid: @escaping (Message) -> Bool,
        @ViewBuilder fields: @escaping (Binding<Message>) -> Fields,
    ) {
        self.title = title
        self.topic = topic
        self.sync = sync
        self.footer = footer
        self.prepare = prepare
        self.isValid = isValid
        self.fields = fields
    }

    var body: some View {
        Section {
            if let draft = Binding($draft) {
                fields(draft)
                Button("Send to Hub") {
                    let value = prepare(draft.wrappedValue)
                    draft.wrappedValue = value
                    sync.publish(topic, value)
                }
                .disabled(!canSend)
                Button("Revert", role: .cancel) { self.draft = base }
                    .disabled(self.draft == base)
            } else {
                Text(sync.state == .connected ? "Waiting for the hub…" : "Connect to the hub to load these values.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(title)
        } footer: {
            Text(footer)
        }
        .task { await followHub() }
    }

    private var canSend: Bool {
        guard let draft, draft != base, sync.state == .connected else { return false }
        return isValid(draft)
    }

    private func followHub() async {
        for await value in sync.subscribe(topic) {
            if draft == nil || draft == base {
                draft = value
            }
            base = value
        }
    }
}

/// A decimal value with an optional unit, edited in place.
struct NumberRow: View {
    let title: LocalizedStringKey
    @Binding var value: Float
    let unit: String?

    init(_ title: LocalizedStringKey, value: Binding<Float>, unit: String? = nil) {
        self.title = title
        _value = value
        self.unit = unit
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: Spacing.xSmall) {
                TextField(title, value: $value, format: .number.precision(.fractionLength(0 ... 4)))
                    .keyboardType(.numbersAndPunctuation)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                if let unit {
                    Text(unit)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
