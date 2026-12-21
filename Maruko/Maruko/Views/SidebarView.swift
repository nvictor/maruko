import SwiftUI

struct SidebarView: View {
    @ObservedObject var store: ExtensionFormatStore
    @Binding var selection: SidebarItem?

    var body: some View {
        List(selection: $selection) {
            Section("Review") {
                ForEach(SidebarItem.allCases.filter(\.isReview), id: \.self) { item in
                    Label(item.title, systemImage: item.systemImage)
                        .badge(count(item))
                }
            }
            Section("Manage") {
                Label(SidebarItem.activity.title, systemImage: SidebarItem.activity.systemImage)
                    .tag(SidebarItem.activity)
                Label(SidebarItem.chrome.title, systemImage: SidebarItem.chrome.systemImage)
                    .badge(store.extensionConnected ? nil : Text("Set Up"))
                    .tag(SidebarItem.chrome)
            }
        }
    }

    /// Zero hides the badge.
    private func count(_ item: SidebarItem) -> Int {
        guard store.phase == .awaitingConfirmation else { return 0 }
        return item.rows(in: store.outline).reduce(0) { $0 + $1.changeCount }
    }
}
