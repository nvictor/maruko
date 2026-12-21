import SwiftUI

/// Maruko's Settings window (Cmd+,). What Maruko does is opinionated by
/// design (Recent and Routine curation always runs); deduplication is the one
/// independent, low-risk toggle.
struct SettingsView: View {
    @ObservedObject var extensionStore: ExtensionFormatStore

    var body: some View {
        Form {
            Toggle(isOn: $extensionStore.formatOptions.removeDuplicates) {
                Text("Find duplicates")
                Text("Matching bookmarks inside Recent and Routine are handled separately.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}
