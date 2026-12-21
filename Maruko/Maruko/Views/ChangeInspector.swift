import SwiftUI

/// Explains the selected change and holds the choices that go with it.
struct ChangeInspector: View {
    @ObservedObject var store: ExtensionFormatStore
    let rows: [ChangeRow]

    var body: some View {
        if rows.count == 1, let row = subject(rows[0]) {
            form(row)
        } else {
            ContentUnavailableView(
                rows.isEmpty ? "No Selection" : "\(rows.count) Items Selected",
                systemImage: "info.circle"
            )
        }
    }

    /// A selected copy is described by its group.
    private func subject(_ row: ChangeRow) -> ChangeRow? {
        guard case .copy(let key, _) = row.kind else { return row }
        return store.outline.duplicates.first { $0.kind == .duplicates(key: key) }
    }

    private func form(_ row: ChangeRow) -> some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title)
                        .font(.headline)
                    if let string = row.url {
                        if let url = URL(string: string) {
                            Link(string, destination: url)
                                .lineLimit(3)
                        } else {
                            Text(string)
                        }
                    }
                }
                .textSelection(.enabled)
            }

            Section {
                LabeledContent("Change", value: store.changeLabel(for: row))
                if !row.detail.isEmpty {
                    LabeledContent("Reason", value: row.detail)
                }
                if row.kind.isToggleable {
                    Toggle("Include", isOn: store.inclusion(of: row))
                }
            } footer: {
                Text(explanation(row))
                    .foregroundStyle(.secondary)
            }

            if case .duplicates(let key) = row.kind {
                Section("Copy to Keep") {
                    Picker("Copy to Keep", selection: keeper(of: row, key: key)) {
                        ForEach(row.children) { copy in
                            if case .copy(_, let nodeID) = copy.kind {
                                Text(copy.title).tag(nodeID)
                            }
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    .disabled(!store.choices.includes(row))
                }
            }
        }
        .formStyle(.grouped)
    }

    private func keeper(of row: ChangeRow, key: String) -> Binding<String> {
        Binding {
            guard case .copy(_, let nodeID) = store.choices.keeper(of: row)?.kind else { return "" }
            return nodeID
        } set: {
            store.keep($0, for: key)
        }
    }

    private func explanation(_ row: ChangeRow) -> String {
        switch row.kind {
        case .duplicates, .copy: "The other copies are removed from Chrome."
        case .addition(let folder, _): "\(folder.rawValue) gets a copy. The original stays in its folder."
        case .eviction(let folder, _, movesToOther: true): "This is the only copy, so it moves from \(folder.rawValue) to Other Bookmarks."
        case .eviction(let folder, _, movesToOther: false): "Only the copy in \(folder.rawValue) is removed. The original stays in its folder."
        case .unchanged(let folder): "Already in \(folder.rawValue)."
        case .sortRecent: "The most recently opened bookmarks come first."
        case .sortOther: "Only the top level is sorted. Subfolders keep their order."
        }
    }
}

extension ChangeRow.Kind {
    var isCopy: Bool {
        if case .copy = self { true } else { false }
    }

    var isToggleable: Bool {
        if case .unchanged = self { false } else { true }
    }
}

extension ExtensionFormatStore {
    func include(_ rows: [ChangeRow], _ included: Bool) {
        var updated = choices
        for row in rows { updated.set(row, included: included) }
        choices = updated
    }

    func inclusion(of row: ChangeRow) -> Binding<Bool> {
        Binding { self.choices.includes(row) } set: { self.choices.set(row, included: $0) }
    }

    /// Picking a copy also means the group should be cleaned up.
    func keep(_ nodeID: String, for key: String) {
        choices.keepers[key] = nodeID
        choices.skippedDuplicates.remove(key)
    }

    func isKept(_ row: ChangeRow) -> Bool {
        guard case .copy(let key, _) = row.kind,
              let group = outline.duplicates.first(where: { $0.kind == .duplicates(key: key) }) else { return false }
        return choices.keeper(of: group) == row
    }

    func changeLabel(for row: ChangeRow) -> String {
        guard choices.includes(row) else { return "No change" }
        switch row.kind {
        case .duplicates: return "Remove \(row.changeCount) \(row.changeCount == 1 ? "copy" : "copies")"
        case .copy: return isKept(row) ? "Keep" : "Remove"
        case .addition(let folder, _): return "Add to \(folder.rawValue)"
        case .eviction(let folder, _, let movesToOther):
            return movesToOther ? "Move to Other Bookmarks" : "Remove from \(folder.rawValue)"
        case .unchanged: return "No change"
        case .sortRecent, .sortOther: return "Reorder"
        }
    }
}
