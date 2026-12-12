import JBotDesign
import JBotSpatial
import SwiftUI

/// After capture: name the room and save once the layout is built and the
/// world map is good enough, guiding the user until it is.
struct SaveRoomSheet: View {
    let scan: any RoomScan
    let onRestart: () -> Void
    let onDiscard: () -> Void
    let onSaved: () -> Void

    @State private var name: String
    @State private var saveError: String?
    @FocusState private var isNameFocused: Bool

    init(
        scan: any RoomScan,
        defaultName: String,
        onRestart: @escaping () -> Void,
        onDiscard: @escaping () -> Void,
        onSaved: @escaping () -> Void,
    ) {
        self.scan = scan
        self.onRestart = onRestart
        self.onDiscard = onDiscard
        self.onSaved = onSaved
        _name = State(initialValue: defaultName)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch scan.phase {
                case let .failed(message):
                    failure(message)
                case .saved:
                    saved
                case .ready, .capturing, .processing, .review, .saving:
                    form
                }
            }
            .navigationTitle("Save Room")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .interactiveDismissDisabled()
        .sensoryFeedback(.success, trigger: isSaved) { _, saved in saved }
        .sensoryFeedback(.error, trigger: saveError) { _, error in error != nil }
        .alert(
            "Couldn’t Save the Room",
            isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } }),
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
    }

    private var isSaved: Bool {
        if case .saved = scan.phase { true } else { false }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var form: some View {
        Form {
            Section("Name") {
                TextField("Room name", text: $name)
                    .focused($isNameFocused)
                    .submitLabel(.done)
                    .textInputAutocapitalization(.words)
            }
            Section {
                LabeledContent("Layout") {
                    if scan.phase == .processing {
                        ProgressView()
                    } else {
                        Text(ScanCounts(progress: scan.progress).description)
                            .monospacedDigit()
                    }
                }
                LabeledContent("Map") {
                    MapQualityLabel(status: scan.mappingStatus)
                }
            } footer: {
                if !scan.mappingStatus.allowsSaving {
                    Text(
                        "Keep pointing the phone around the room slowly until the map is good. Saving needs it to find the room again later.",
                    )
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Discard", role: .destructive, action: onDiscard)
            }
            ToolbarItem(placement: .confirmationAction) {
                if scan.phase == .saving {
                    ProgressView()
                } else {
                    Button("Save", action: save)
                        .disabled(!scan.canSave || trimmedName.isEmpty)
                }
            }
        }
    }

    private var saved: some View {
        ContentUnavailableView {
            Label("Room Saved", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green, .primary)
        } description: {
            Text("The robot now uses “\(trimmedName)” to find its way.")
        }
        .task {
            try? await Task.sleep(for: .seconds(1.2))
            onSaved()
        }
    }

    private func failure(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Scan Didn’t Finish", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            Button("Scan Again", action: onRestart)
                .buttonStyle(.borderedProminent)
            Button("Close", action: onDiscard)
        }
    }

    private func save() {
        isNameFocused = false
        let name = trimmedName
        Task {
            do {
                _ = try await scan.save(named: name)
            } catch {
                saveError = error.localizedDescription
            }
        }
    }
}
