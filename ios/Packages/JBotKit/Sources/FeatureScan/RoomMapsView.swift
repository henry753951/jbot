import JBotDesign
import JBotSpatial
import SwiftUI

/// Saved room maps: choose the active one, rename, delete, or scan a new room.
/// Present it in a sheet.
public struct RoomMapsView: View {
    private let spatial: any SpatialSession
    /// Nil when this device cannot scan.
    private let onScanRoom: (() -> Void)?

    @State private var renaming: RoomMapRecord?
    @State private var newName = ""
    @State private var deleting: RoomMapRecord?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss

    public init(spatial: any SpatialSession, onScanRoom: (() -> Void)?) {
        self.spatial = spatial
        self.onScanRoom = onScanRoom
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(spatial.maps.records) { map in
                        row(map)
                    }
                } footer: {
                    if !spatial.maps.records.isEmpty {
                        Text("The checkmark shows the current map. Tap another map to switch.")
                    }
                }
                if spatial.maps.active != nil {
                    Section {
                        Button {
                            spatial.activate(nil)
                        } label: {
                            Label("Stop Using Map", systemImage: "location.slash")
                                .fontWeight(.medium)
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .overlay {
                if spatial.maps.records.isEmpty {
                    ContentUnavailableView(
                        "No Saved Rooms",
                        systemImage: "map",
                        description: Text("Scan a room to create a map."),
                    )
                }
            }
            .tint(.primary)
            .navigationTitle("Saved Maps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                if let onScanRoom {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Scan Room", systemImage: "plus", action: onScanRoom)
                    }
                }
            }
            .alert("Rename Map", isPresented: isRenaming, presenting: renaming) { map in
                TextField("Name", text: $newName)
                    .textInputAutocapitalization(.words)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { rename(map) }
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog(
                deleting.map { "Delete “\($0.name)”?" } ?? "",
                isPresented: isDeleting,
                titleVisibility: .visible,
                presenting: deleting,
            ) { map in
                Button("Delete Map", role: .destructive) { delete(map) }
            } message: { _ in
                Text("The room layout and the map the robot uses to find its way are removed. This can’t be undone.")
            }
            .alert("Something Went Wrong", isPresented: isFailing) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
        }
    }

    private func row(_ map: RoomMapRecord) -> some View {
        let isActive = spatial.maps.active?.id == map.id
        return Button {
            guard !isActive else { return }
            spatial.activate(map)
            if spatial.maps.active?.id != map.id {
                failure = String(localized: "“\(map.name)” could not be opened. Delete it and scan the room again.")
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    Text(map.name)
                        .foregroundStyle(.primary)
                    Text(map.createdAt, format: .dateTime.day().month().year().hour().minute())
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Spacing.small)
                if isActive {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = map }
            Button("Rename", systemImage: "pencil") { beginRenaming(map) }
        }
        .contextMenu {
            Button("Rename", systemImage: "pencil") { beginRenaming(map) }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = map }
        }
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var isFailing: Binding<Bool> {
        Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    }

    private func beginRenaming(_ map: RoomMapRecord) {
        newName = map.name
        renaming = map
    }

    private func rename(_ map: RoomMapRecord) {
        do {
            try spatial.maps.rename(map, to: newName.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            failure = error.localizedDescription
        }
    }

    private func delete(_ map: RoomMapRecord) {
        do {
            try spatial.delete(map)
        } catch {
            failure = error.localizedDescription
        }
    }
}
