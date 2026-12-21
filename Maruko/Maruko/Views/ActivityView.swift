import AppKit
import SwiftUI

/// Past cleanups and the snapshots saved before them.
struct ActivityView: View {
    let entries: [ActivityEntry]
    @State private var selection: ActivityEntry.ID?

    var body: some View {
        if entries.isEmpty {
            ContentUnavailableView(
                "No Activity",
                systemImage: "clock.arrow.circlepath",
                description: Text("Applied changes appear here.")
            )
        } else {
            Table(entries, selection: $selection) {
                TableColumn("Date") { Text($0.date.formatted(date: .abbreviated, time: .shortened)) }
                    .width(min: 140, ideal: 180)
                TableColumn("Removed") { Text($0.removed.formatted()).monospacedDigit() }
                TableColumn("Added") { Text($0.created.formatted()).monospacedDigit() }
                TableColumn("Moved") { Text($0.moved.formatted()).monospacedDigit() }
                TableColumn("Result") { entry in
                    Text(entry.failures == 0 ? "Completed" : "\(entry.failures) failed")
                        .foregroundStyle(entry.failures == 0 ? Color.secondary : Color.red)
                }
            }
            .contextMenu(forSelectionType: ActivityEntry.ID.self) { ids in
                let entry = entries.first { ids.contains($0.id) }
                Button("Show Snapshot in Finder") { reveal(entry) }
                    .disabled(entry?.hasSnapshot != true)
            } primaryAction: { ids in
                reveal(entries.first { ids.contains($0.id) })
            }
        }
    }

    private func reveal(_ entry: ActivityEntry?) {
        guard let entry, entry.hasSnapshot, let snapshot = entry.snapshot else { return }
        NSWorkspace.shared.activateFileViewerSelecting([snapshot])
    }
}
