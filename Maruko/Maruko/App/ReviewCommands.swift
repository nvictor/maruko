import SwiftUI

struct ReviewCommands: Commands {
    @ObservedObject var store: ExtensionFormatStore
    @ObservedObject var review: ReviewModel

    var body: some Commands {
        // One review at a time, so one window.
        CommandGroup(replacing: .newItem) {}

        CommandGroup(after: .textEditing) {
            Button("Find") { review.isSearching = true }
                .keyboardShortcut("f")
                .disabled(!reviewing)
        }

        CommandGroup(after: .sidebar) {
            Button(review.showsInspector ? "Hide Inspector" : "Show Inspector") {
                review.showsInspector.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(!reviewing)
            Divider()
            ForEach(Array(SidebarItem.allCases.enumerated()), id: \.element) { index, item in
                Button(item.title) { review.section = item }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
            }
            Divider()
        }

        CommandMenu("Changes") {
            Button("Scan in Chrome") { store.requestScan() }
                .keyboardShortcut("r")
            Button("Apply Changes…") { review.confirmsApply = true }
                .keyboardShortcut(.return)
                .disabled(!store.canApply)
            Divider()
            Button("Include Selected") { include(selected, true) }
                .keyboardShortcut("i")
                .disabled(!reviewing || selected.isEmpty)
            Button("Exclude Selected") { include(selected, false) }
                .keyboardShortcut("e")
                .disabled(!reviewing || selected.isEmpty)
            Divider()
            Button("Include All") { include(review.rows(in: store.outline), true) }
                .disabled(!reviewing)
            Button("Exclude All") { include(review.rows(in: store.outline), false) }
                .disabled(!reviewing)
        }
    }

    private var reviewing: Bool {
        store.phase == .awaitingConfirmation && review.section?.isReview == true
    }

    private var selected: [ChangeRow] { review.selectedRows(in: store.outline) }

    private func include(_ rows: [ChangeRow], _ included: Bool) {
        store.include(rows, included)
    }
}
