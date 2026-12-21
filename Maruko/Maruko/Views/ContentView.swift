import SwiftUI

struct ContentView: View {
    @ObservedObject var store: ExtensionFormatStore
    @ObservedObject var review: ReviewModel

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store, selection: $review.section)
                .navigationSplitViewColumnWidth(min: 180, ideal: 210, max: 280)
        } detail: {
            detail
                .safeAreaInset(edge: .top, spacing: 0) { notice }
                .navigationTitle((review.section ?? .all).title)
                .navigationSubtitle(subtitle)
                .toolbar { toolbar }
        }
        .frame(minWidth: 760, minHeight: 440)
        .confirmationDialog(
            "Apply \(selectedCount) \(selectedCount == 1 ? "change" : "changes") to Chrome?",
            isPresented: $review.confirmsApply
        ) {
            Button("Apply") { store.confirm() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(confirmationSummary)\n\nChrome Sync may carry these changes to your other devices. You can’t undo this automatically.")
        }
        .alert("Something went wrong", isPresented: errorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.errorMessage ?? "Unknown error")
        }
        .task {
            store.start()
            store.refreshInstallState()
            if !store.extensionConnected { review.section = .chrome }
        }
        .onChange(of: store.phase) { _, phase in
            // A new scan is what the user came for. Show it.
            if phase == .analyzing {
                review.selection = []
                if review.section?.isReview != true { review.section = .all }
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch review.section ?? .all {
        case .activity:
            ActivityView(entries: store.activity)
        case .chrome:
            ChromeView(store: store)
        case .all, .duplicates, .recent, .routine:
            ReviewView(store: store, review: review)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem {
            Button("Scan", systemImage: "arrow.clockwise") { store.requestScan() }
                .help("Open Chrome to scan bookmarks")
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button("Apply", systemImage: "checkmark") { review.confirmsApply = true }
                .buttonStyle(.glassProminent)
                .help("Apply the included changes")
                .disabled(!store.canApply)
        }
    }

    @ViewBuilder
    private var notice: some View {
        let warning = store.phase == .awaitingConfirmation ? store.plan?.warning : nil
        if let text = store.statusMessage ?? warning {
            VStack(spacing: 0) {
                HStack {
                    Label(text, systemImage: store.statusMessage == nil ? "exclamationmark.triangle" : "info.circle")
                    Spacer()
                    if store.statusMessage != nil {
                        Button("Dismiss", systemImage: "xmark") { store.statusMessage = nil }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                Divider()
            }
            .background(.bar)
        }
    }

    // MARK: - Text

    private var selectedCount: Int { store.choices.count(in: store.outline.changes) }

    private var subtitle: String {
        guard review.section?.isReview != false else { return "" }
        switch store.phase {
        case .awaitingConfirmation:
            let total = store.outline.changes.reduce(0) { $0 + $1.changeCount }
            let bookmarks = (store.plan?.totalBookmarks ?? 0).formatted()
            return "\(selectedCount) of \(total) changes included, \(bookmarks) bookmarks"
        case .analyzing: return "Checking bookmarks…"
        case .waitingForExtension: return "Waiting for Chrome"
        case .applying: return "Applying changes…"
        case .waitingForSession, .missingRequiredFolders, .applied, .failed: return ""
        }
    }

    private var confirmationSummary: String {
        let outline = store.outline
        return [
            ("Duplicates to remove", outline.duplicates),
            ("Recent updates", outline.recent),
            ("Routine updates", outline.routine),
            ("Other Bookmarks updates", outline.other),
        ]
        .map { ($0.0, store.choices.count(in: $0.1)) }
        .filter { $0.1 > 0 }
        .map { "\($0.0): \($0.1)" }
        .joined(separator: "\n")
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }
}
