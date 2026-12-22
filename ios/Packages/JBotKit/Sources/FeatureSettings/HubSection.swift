import JBotDesign
import JBotSync
import SwiftUI

/// Which hub to use: Automatic, one of the hubs found on the network, or an
/// address typed in. One tap picks; the connection follows.
struct HubSection: View {
    let connector: HubConnector
    let sync: SyncClient
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            ChoiceRow(isSelected: connector.choice == .automatic) {
                connector.choose(.automatic)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic")
                    Text(automaticDetail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(connector.browse.hubs) { hub in
                ChoiceRow(isSelected: connector.choice == .named(hub.name)) {
                    connector.choose(.named(hub.name))
                } label: {
                    Text(verbatim: hub.name)
                }
            }
            NavigationLink {
                ManualHubForm(connector: connector)
            } label: {
                HStack {
                    Text("Other Address")
                    Spacer()
                    if case let .manual(endpoint) = connector.choice {
                        Text(verbatim: endpoint.description)
                            .foregroundStyle(.secondary)
                        Image(systemName: "checkmark")
                            .foregroundStyle(.tint)
                            .accessibilityLabel(Text("Selected"))
                    }
                }
            }
        } header: {
            Text("Hub")
        } footer: {
            if connector.browse.status == .localNetworkDenied {
                VStack(alignment: .leading, spacing: Spacing.small) {
                    Text(
                        "Local Network access is off for JBot, so it can’t find or reach the hub. Turn it on in Settings. If the hub still isn’t found, enter its address under Other Address.",
                    )
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    }
                    .font(.footnote.weight(.semibold))
                }
            } else if case let .failed(message) = connector.browse.status {
                Text(verbatim: message)
            } else {
                Text("Automatic connects to the hub on this network and follows it if its address changes.")
            }
        }

        if let hubKey = connector.hubKey {
            AccessTokenSection(connector: connector, sync: sync, hubKey: hubKey)
        }

        Section {
            LabeledContent("Status") {
                StatusLabel(statusTitle, tone: statusTone)
            }
            if sync.state == .connected {
                if let name = connector.hubName {
                    LabeledContent("Hub", value: name)
                }
                if let endpoint = sync.endpoint {
                    LabeledContent("Address", value: endpoint.description)
                }
                LabeledContent("Streams", value: sync.isDatagramAttached ? "UDP" : "WebSocket")
            }
            if connector.status == .off {
                Button("Connect") { connector.connect() }
            } else {
                Button("Disconnect", role: .destructive) { connector.disconnect() }
            }
        } header: {
            Text("Connection")
        } footer: {
            if case .retrying = connector.status, let error = sync.lastError {
                Text(error.localizedDescription)
            } else {
                Text("The app reconnects on launch and keeps the screen awake while connected.")
            }
        }
    }

    private var automaticDetail: String {
        if let hub = connector.chosenHub, connector.choice == .automatic {
            return hub.name
        }
        switch connector.browse.status {
        case .localNetworkDenied: return String(localized: "Needs Local Network access")
        case .failed: return String(localized: "Discovery isn’t working")
        case .searching:
            return connector.browse.hubs.first?.name ?? String(localized: "Searching this network…")
        }
    }

    var statusTitle: String {
        switch connector.status {
        case .off: String(localized: "Not connected")
        case .searching: String(localized: "Searching…")
        case .localNetworkDenied: String(localized: "No Local Network access")
        case .connecting: String(localized: "Connecting…")
        case .connected: String(localized: "Connected")
        case .tokenRequired: String(localized: "Access token required")
        case .tokenRejected: String(localized: "Access token rejected")
        case let .retrying(delay):
            String(
                localized: "Retrying in \(delay.formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))",
            )
        }
    }

    var statusTone: StatusTone {
        switch connector.status {
        case .off: .neutral
        case .searching, .connecting: .pending
        case .connected: .positive
        case .retrying, .localNetworkDenied, .tokenRequired, .tokenRejected: .negative
        }
    }
}

/// The access token for the current hub. The stored token is never shown;
/// entering one replaces it and reconnects.
private struct AccessTokenSection: View {
    let connector: HubConnector
    let sync: SyncClient
    let hubKey: String
    @State private var token = ""

    var body: some View {
        Section {
            HStack {
                SecureField(
                    "Access Token",
                    text: $token,
                    prompt: Text(connector.hasToken ? "Saved" : "Paste or type the token"),
                )
                .textContentType(.password)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit(save)
                PasteButton(payloadType: String.self) { strings in
                    guard let pasted = strings.first else { return }
                    Task { @MainActor in
                        token = pasted
                        save()
                    }
                }
                .labelStyle(.iconOnly)
                .buttonBorderShape(.capsule)
            }
            Button("Save Token", action: save)
                .disabled(trimmed.isEmpty)
            if connector.hasToken {
                Button("Remove Token", role: .destructive) {
                    token = ""
                    connector.setToken("")
                }
            }
        } header: {
            Text("Access Token")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.small) {
                if case let .tokenRejected(reason) = sync.state, !reason.isEmpty {
                    Text(verbatim: reason.prefix(1).uppercased() + reason.dropFirst() + ".")
                }
                Text(
                    "For \(hubKey). The hub prints its token when it starts (`just up`), and keeps it in hub/var/token on that computer.",
                )
            }
        }
    }

    private var trimmed: String {
        token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        connector.setToken(trimmed)
        token = ""
    }
}

/// A row that selects one option of a list, with a checkmark on the current one.
private struct ChoiceRow<Label: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            HStack {
                label
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .font(.body.weight(.semibold))
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Host and port typed in, for networks where discovery does not work.
private struct ManualHubForm: View {
    let connector: HubConnector
    @State private var host: String
    @State private var port: Int
    @Environment(\.dismiss) private var dismiss

    init(connector: HubConnector) {
        self.connector = connector
        let current: HubEndpoint? = if case let .manual(endpoint) = connector.choice { endpoint } else {
            HubEndpoint.saved()
        }
        _host = State(initialValue: current?.host ?? "")
        _port = State(initialValue: current?.port ?? HubEndpoint.defaultPort)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Host") {
                    TextField("Host", text: $host, prompt: Text(verbatim: "192.168.1.20"))
                        // `.URL` keeps the last input mode, e.g. Zhuyin; ASCII-capable
                        // guarantees a Latin keyboard for host names and addresses.
                        .keyboardType(.asciiCapable)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                        .submitLabel(.done)
                        .onSubmit(connect)
                }
                LabeledContent("Port") {
                    TextField("Port", value: $port, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                }
            } footer: {
                Text("The hub’s host name or IP address, as printed when it starts.")
            }
            Section {
                Button("Connect", action: connect)
                    .disabled(endpoint == nil)
            }
        }
        .navigationTitle("Other Address")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }

    private var endpoint: HubEndpoint? {
        HubEndpoint(host: host, port: port)
    }

    private func connect() {
        guard let endpoint else { return }
        connector.choose(.manual(endpoint))
        dismiss()
    }
}

/// Direct entry from the control centre when the phone needs a hub.
public struct ConnectionSheet: View {
    private let connector: HubConnector
    private let sync: SyncClient
    @Environment(\.dismiss) private var dismiss

    public init(connector: HubConnector, sync: SyncClient) {
        self.connector = connector
        self.sync = sync
    }

    public var body: some View {
        NavigationStack {
            Form { HubSection(connector: connector, sync: sync) }
                .navigationTitle("Connection")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .close) { dismiss() }
                    }
                }
        }
    }
}
