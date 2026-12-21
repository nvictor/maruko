import SwiftUI

/// The outline of proposed changes, or whatever stands in for it while
/// there is nothing to review.
struct ReviewView: View {
    @ObservedObject var store: ExtensionFormatStore
    @ObservedObject var review: ReviewModel
    @Environment(\.openURL) private var openURL
    @FocusState private var searchFocused: Bool

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .searchable(text: $review.query, placement: .toolbar, prompt: "Search")
            .searchFocused($searchFocused)
            .onChange(of: review.isSearching) { _, searching in
                if searching {
                    searchFocused = true
                    review.isSearching = false
                }
            }
            .inspector(isPresented: inspectorShown) {
                ChangeInspector(store: store, rows: review.selectedRows(in: store.outline))
                    .inspectorColumnWidth(min: 230, ideal: 270, max: 380)
                    .toolbar {
                        ToolbarSpacer(.flexible)
                        ToolbarItem {
                            Button("Inspector", systemImage: "sidebar.trailing") { review.showsInspector.toggle() }
                                .help(review.showsInspector ? "Hide the inspector" : "Show the inspector")
                                .disabled(store.phase != .awaitingConfirmation)
                        }
                    }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch store.phase {
        case .waitingForSession:
            ContentUnavailableView {
                Label("No Bookmarks Scanned", systemImage: "bookmark")
            } description: {
                Text(store.awaitingScan
                    ? "In Chrome, click the Maruko icon in the toolbar, then click Scan Bookmarks."
                    : "Scan your Chrome bookmarks to see what can be tidied up. Nothing changes until you apply.")
            } actions: {
                Button("Open Chrome") { store.requestScan() }
            }
        case .analyzing:
            ProgressView("Checking bookmarks…")
        case .missingRequiredFolders:
            ContentUnavailableView {
                Label("Folders Needed", systemImage: "folder.badge.plus")
            } description: {
                Text("Create \(missingFolders) anywhere in Chrome’s bookmarks, then scan again.")
            } actions: {
                Button("Open Chrome") { store.requestScan() }
            }
        case .awaitingConfirmation:
            outline
        case .waitingForExtension:
            ContentUnavailableView {
                Label("Continue in Chrome", systemImage: "puzzlepiece.extension")
            } description: {
                Text("Click the Maruko icon in Chrome’s toolbar to apply the changes.")
            } actions: {
                Button("Open Chrome") { store.openChrome() }
            }
        case .applying:
            VStack(spacing: 8) {
                ProgressView("Applying changes…")
                Text("Keep the Maruko popup open in Chrome.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .applied:
            ContentUnavailableView {
                Label("Changes Applied", systemImage: "checkmark.circle")
            } description: {
                Text(store.resultSummary ?? "")
            } actions: {
                Button("Show Activity") { review.section = .activity }
            }
        case .failed:
            ContentUnavailableView {
                Label("Changes Not Completed", systemImage: "exclamationmark.triangle")
            } description: {
                Text(store.resultSummary ?? "Scan again from Chrome to retry.")
            } actions: {
                Button("Open Chrome") { store.requestScan() }
            }
        }
    }

    /// Only a pending plan can be inspected or edited.
    private var inspectorShown: Binding<Bool> {
        Binding {
            review.showsInspector && store.phase == .awaitingConfirmation
        } set: { shown in
            if store.phase == .awaitingConfirmation { review.showsInspector = shown }
        }
    }

    private var missingFolders: String {
        store.missingFolders.map(\.rawValue).sorted()
            .map { "a “\($0)” folder" }
            .joined(separator: " and ")
    }

    // MARK: - Outline

    @ViewBuilder
    private var outline: some View {
        let rows = review.rows(in: store.outline)
        if rows.isEmpty {
            if review.query.isEmpty {
                ContentUnavailableView("No Changes", systemImage: "checkmark.circle", description: Text("Everything here is already tidy."))
            } else {
                ContentUnavailableView.search(text: review.query)
            }
        } else {
            Table(of: ChangeRow.self, selection: $review.selection) {
                TableColumn("Name") { ChangeNameCell(store: store, row: $0) }
                    .width(min: 180, ideal: 280)
                TableColumn("Change") { row in
                    let label = store.changeLabel(for: row)
                    Text(label)
                        .foregroundStyle(store.choices.includes(row) ? .primary : .secondary)
                        .help(label)
                }
                .width(min: 120, ideal: 150)
                TableColumn("Details") { row in
                    let detail = details(row)
                    Text(detail)
                        .foregroundStyle(.secondary)
                        .help(detail)
                }
                .width(min: 80, ideal: 180)
            } rows: {
                ForEach(rows) { row in
                    if row.children.isEmpty {
                        TableRow(row)
                    } else {
                        DisclosureTableRow(row) {
                            ForEach(row.children)
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: ChangeRow.ID.self) { ids in
                menu(for: ids)
            } primaryAction: { _ in
                review.showsInspector = true
            }
            .onKeyPress(.space) {
                let selected = review.selectedRows(in: store.outline)
                guard let first = selected.first(where: { $0.kind.isToggleable }) else { return .ignored }
                store.include(selected, !store.choices.includes(first))
                return .handled
            }
        }
    }

    private func details(_ row: ChangeRow) -> String {
        if case .duplicates = row.kind { return row.url.flatMap { URL(string: $0)?.host() } ?? "" }
        return row.detail
    }

    @ViewBuilder
    private func menu(for ids: Set<ChangeRow.ID>) -> some View {
        let rows = review.rows(in: store.outline).flatMap { [$0] + $0.children }.filter { ids.contains($0.id) }
        let toggleable = rows.filter(\.kind.isToggleable)
        if !toggleable.isEmpty {
            Button("Include") { store.include(toggleable, true) }
                .disabled(toggleable.allSatisfy(store.choices.includes))
            Button("Exclude") { store.include(toggleable, false) }
                .disabled(!toggleable.contains(where: store.choices.includes))
        }
        if rows.count == 1, let row = rows.first, case .copy(let key, let nodeID) = row.kind {
            Button("Keep This Copy") { store.keep(nodeID, for: key) }
                .disabled(store.isKept(row))
        }
        let urls = Array(Set(rows.compactMap(\.url))).sorted()
        if !urls.isEmpty {
            Divider()
            if urls.count == 1, let url = URL(string: urls[0]) {
                Button("Open in Browser") { openURL(url) }
            }
            Button(urls.count == 1 ? "Copy URL" : "Copy URLs") {
                store.copyToPasteboard(urls.joined(separator: "\n"))
            }
        }
    }
}

private struct ChangeNameCell: View {
    @ObservedObject var store: ExtensionFormatStore
    let row: ChangeRow

    var body: some View {
        HStack(spacing: 6) {
            if row.kind.isToggleable, !row.kind.isCopy {
                Toggle("Include \(row.title)", isOn: store.inclusion(of: row))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
            }
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(row.title)
                .lineLimit(1)
                .truncationMode(row.kind.isCopy ? .head : .tail)
                .help(row.url ?? row.title)
        }
    }

    private var symbol: String {
        switch row.kind {
        case .copy: "folder"
        case .sortRecent, .sortOther: "arrow.up.arrow.down"
        case .duplicates, .addition, .eviction, .unchanged: "bookmark"
        }
    }
}
