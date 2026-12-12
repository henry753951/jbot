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

    private var statusTitle: String {
        switch connector.status {
        case .off: String(localized: "Not connected")
        case .searching: String(localized: "Searching…")
        case .localNetworkDenied: String(localized: "No Local Network access")
        case .connecting: String(localized: "Connecting…")
        case .connected: String(localized: "Connected")
        case let .retrying(delay):
            String(
                localized: "Retrying in \(delay.formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))",
            )
        }
    }

    private var statusTone: StatusTone {
        switch connector.status {
        case .off: .neutral
        case .searching, .connecting: .pending
        case .connected: .positive
        case .retrying, .localNetworkDenied: .negative
        }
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
