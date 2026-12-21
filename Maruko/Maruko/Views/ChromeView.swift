import SwiftUI

/// Connection status and the one-time setup of the companion extension.
struct ChromeView: View {
    @ObservedObject var store: ExtensionFormatStore

    var body: some View {
        Form {
            Section {
                LabeledContent("Maruko Companion") {
                    Label(
                        store.extensionConnected ? "Paired" : "Not paired",
                        systemImage: store.extensionConnected ? "checkmark.circle.fill" : "circle.dashed"
                    )
                    .foregroundStyle(store.extensionConnected ? Color.green : Color.secondary)
                }
                LabeledContent("Local connection") { serverStatus }
                LabeledContent("Pairing code") {
                    if let code = store.pairingCode {
                        HStack {
                            Text(code)
                                .monospaced()
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                            Button("Copy") { store.copyToPasteboard(code) }
                        }
                    } else {
                        Text("Unavailable")
                    }
                }
            } footer: {
                Text("Bookmarks and history go straight from Chrome to this Mac.")
                    .foregroundStyle(.secondary)
            }

            Section("Set Up") {
                step(1, "Install the extension", "Finder opens with the ChromeExtension folder selected.") {
                    Menu("Install…") {
                        Button("Export to Folder…") { store.exportToChosenFolder() }
                    } primaryAction: {
                        store.installExtension()
                    }
                    .fixedSize()
                }
                step(2, "Turn on Developer mode", "Go to chrome://extensions in Chrome. The switch is at the top right.") {
                    Button("Copy Address") { store.copyToPasteboard("chrome://extensions") }
                }
                step(3, "Load the extension", "Drag the ChromeExtension folder onto that page.") {}
                step(4, "Pair with Maruko", "Click the Maruko icon in Chrome’s toolbar and paste the pairing code.") {}
                step(5, "Create two folders", "Add bookmark folders named Recent and Routine anywhere in Chrome.") {}
            }
        }
        .formStyle(.grouped)
        .defaultScrollAnchor(.top)
    }

    @ViewBuilder
    private var serverStatus: some View {
        switch store.serverState {
        case .stopped, .starting:
            Text("Starting…")
        case .listening(let port):
            Text("Ready on port \(String(port))")
        case .failed(let message):
            HStack {
                Text(message).foregroundStyle(.red)
                Button("Try Again") { store.start() }
            }
        }
    }

    private func step(
        _ number: Int,
        _ title: String,
        _ detail: String,
        @ViewBuilder action: () -> some View
    ) -> some View {
        LabeledContent {
            action()
        } label: {
            Label {
                Text(title)
                Text(detail)
            } icon: {
                Image(systemName: "\(number).circle")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
