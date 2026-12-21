import AppKit
import SwiftUI

@main
struct MarukoApp: App {
    @StateObject private var updater = AppUpdater()
    @StateObject private var store = ExtensionFormatStore()
    @StateObject private var review = ReviewModel()

    init() {
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        WindowGroup {
            ContentView(store: store, review: review)
        }
        .defaultSize(width: 1080, height: 660)
        .commands {
            CheckForUpdatesCommands(updater: updater)
            SidebarCommands()
            ReviewCommands(store: store, review: review)
        }

        Settings {
            SettingsView(extensionStore: store)
        }
    }
}
