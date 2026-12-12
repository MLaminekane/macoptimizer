import Foundation

enum Phase { case intro, scanning, results, working, done }

enum RemovalMode {
    /// Empty a folder but keep it (caches, logs). Permanent.
    case deleteContents
    /// Permanent deletion.
    case delete
    /// Move to the Trash (recoverable).
    case trash
}

enum SelState { case none, some, all }

struct CleanItem: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let size: Int64
    var label: String? = nil
    var date: Date? = nil
    var risk: Risk = .safe
    var riskNote: String? = nil
    var name: String { label ?? url.lastPathComponent }
}

struct CleanCategory: Identifiable {
    let id: String
    let title: String
    let icon: String
    let detail: String
    var mode: RemovalMode
    var items: [CleanItem]
    var selected: Set<String>
    var note: String?

    init(id: String, title: String, icon: String, detail: String, mode: RemovalMode,
         items: [CleanItem], preselect: Bool, note: String? = nil) {
        self.id = id
        self.title = title
        self.icon = icon
        self.detail = detail
        self.mode = mode
        let assessed = RiskAssessor.assess(items, category: id)
        self.items = assessed
        // Sensitive items are never selected automatically.
        self.selected = preselect ? Set(assessed.filter { $0.risk < .sensitive }.map(\.id)) : []
        self.note = note
    }

    /// Items "Select all" may pick: everything except sensitive ones.
    var autoSelectable: [CleanItem] { items.filter { $0.risk < .sensitive } }
    var maxRisk: Risk { items.map(\.risk).max() ?? .safe }
    var selectedSensitive: [CleanItem] { selectedItems.filter { $0.risk == .sensitive } }

    var total: Int64 { items.reduce(0) { $0 + $1.size } }
    var selectedItems: [CleanItem] { items.filter { selected.contains($0.id) } }
    var selectedSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }

    var selectionState: SelState {
        if selected.isEmpty || items.isEmpty { return .none }
        let auto = Set(autoSelectable.map(\.id))
        if selected.count >= items.count || (!auto.isEmpty && auto.isSubset(of: selected)) { return .all }
        return .some
    }

    /// Selects everything safe/caution; sensitive items must be ticked one by one.
    mutating func toggleAll() {
        if selectionState == .all { selected = [] }
        else {
            let auto = autoSelectable
            selected = Set((auto.isEmpty ? [] : auto).map(\.id)).union(selected)
        }
    }

    mutating func deselectSensitive() {
        for it in items where it.risk == .sensitive { selected.remove(it.id) }
    }

    mutating func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
}

extension Array where Element == CleanCategory {
    var selectedSize: Int64 { reduce(0) { $0 + $1.selectedSize } }
    var total: Int64 { reduce(0) { $0 + $1.total } }
    var selectedCount: Int { reduce(0) { $0 + $1.selected.count } }
    var selectedSensitive: [CleanItem] { flatMap(\.selectedSensitive) }
    mutating func deselectSensitive() { for i in indices { self[i].deselectSensitive() } }
}

// MARK: - Removal

enum Remover {
    struct Result {
        var freed: Int64 = 0
        var removed = 0
        var failed: [String] = []
    }

    /// Removes items as the user; anything refused is retried as root in one
    /// authentication (Touch ID or password).
    /// `privileged: false` never asks for a password (background agent).
    static func remove(_ items: [CleanItem], mode: RemovalMode, privileged: Bool = true) -> Result {
        var r = Result()
        var refused: [CleanItem] = []
        for it in items {
            do {
                switch mode {
                case .trash:
                    try FS.fm.trashItem(at: it.url, resultingItemURL: nil)
                    r.freed += it.size
                case .delete:
                    try FS.fm.removeItem(at: it.url)
                    r.freed += it.size
                case .deleteContents:
                    if FS.isDir(it.url) {
                        var failed = false
                        for c in FS.children(it.url) {
                            do { try FS.fm.removeItem(at: c) } catch { failed = true }
                        }
                        if failed { refused.append(it); continue }
                        r.freed += max(0, it.size - FS.size(it.url))
                    } else {
                        try FS.fm.removeItem(at: it.url)
                        r.freed += it.size
                    }
                }
                r.removed += 1
            } catch {
                if FS.exists(it.url) { refused.append(it) }
            }
        }

        if !refused.isEmpty && !privileged {
            r.failed += refused.map { $0.url.lastPathComponent }
        } else if !refused.isEmpty {
            let ok = Privileged.remove(refused, mode: mode)
            for it in refused {
                if ok.contains(it.id) {
                    r.removed += 1
                    r.freed += mode == .deleteContents ? max(0, it.size - FS.size(it.url)) : it.size
                } else {
                    r.failed.append(it.url.lastPathComponent)
                }
            }
        }
        return r
    }

    static func remove(categories: [CleanCategory]) -> Result {
        var total = Result()
        for c in categories where !c.selected.isEmpty {
            let r = remove(c.selectedItems, mode: c.mode)
            total.freed += r.freed
            total.removed += r.removed
            total.failed += r.failed
        }
        return total
    }
}
