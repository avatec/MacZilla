import SwiftUI
import AppKit
import MacZillaCore

private let maczillaDragType = NSPasteboard.PasteboardType("com.avatec.maczilla.drag")

/// Dane jednego przeciąganego wiersza. Każdy wiersz selekcji daje osobny
/// element pasteboardu, dzięki czemu po dropie można odtworzyć całą selekcję.
private struct DragItemPayload: Codable {
    var item: FileItem
    var sourcePath: String
    var sourceSide: Int
    var optionHeld: Bool
}

private final class RowDragItem: NSObject, NSPasteboardWriting {
    private let payload: DragItemPayload
    private let writeFileURL: Bool

    init(payload: DragItemPayload, writeFileURL: Bool) {
        self.payload = payload
        self.writeFileURL = writeFileURL
        super.init()
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types: [NSPasteboard.PasteboardType] = [maczillaDragType]
        if writeFileURL {
            types.append(.fileURL)
        }
        return types
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == maczillaDragType {
            return try? JSONEncoder().encode(payload)
        }
        if writeFileURL, type == .fileURL {
            return payload.item.path
        }
        return nil
    }
}

final class FileTableView: NSTableView {
    var onKey: ((NSEvent) -> Bool)?
    var menuBuilder: ((Int) -> NSMenu?)?
    var onParentClick: (() -> Void)?
    var onActivate: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: superview))
        if row == 0, let onParentClick {
            onActivate?()
            onParentClick()
            return
        }
        // Nadpisanie zmusza AppKit do ścieżki tracking-loop (działa też
        // w macOS 27), a super jest wołany najpierw, żeby zaznaczanie
        // działało jak zwykle.
        super.mouseDown(with: event)
        onActivate?()
    }

    override func keyDown(with event: NSEvent) {
        if let onKey, onKey(event) { return }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: superview))
        return menuBuilder?(row)
    }
}

/// Lista plików oparta na NSTableView: natywne wielozaznaczanie (Cmd+click, Shift+click),
/// przeciąganie zaznaczonych elementów do katalogu i między panelami oraz wrzucanie plików z Findera.
struct FileListView: NSViewRepresentable {
    let panel: PanelModel
    let side: PanelSide
    let app: AppState
    let isActive: Bool
    let onRename: (FileItem) -> Void
    let onPermissions: ([FileItem]) -> Void
    let onPattern: (Bool) -> Void

    func makeCoordinator() -> FileListCoordinator {
        FileListCoordinator(panel: panel, side: side, app: app)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.horizontalScroller = .none

        let table = FileTableView()
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 24
        table.intercellSpacing = NSSize(width: 8, height: 2)
        table.selectionHighlightStyle = .none
        table.registerForDraggedTypes([.fileURL, maczillaDragType])
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.setDraggingSourceOperationMask([.copy], forLocal: false)
        table.verticalMotionCanBeginDrag = true
        table.onKey = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKey(event) ?? false
        }
        table.menuBuilder = { [weak coordinator = context.coordinator] row in
            coordinator?.makeMenu(forRow: row)
        }
        table.onParentClick = { [weak coordinator = context.coordinator] in
            coordinator?.goUp()
        }
        table.onActivate = { [weak coordinator = context.coordinator] in
            coordinator?.activate()
        }

        let columns: [(id: String, title: String, width: CGFloat, minWidth: CGFloat)] = [
            ("name", "Nazwa", 260, 140),
            ("size", "Rozmiar", 90, 60),
            ("date", "Zmodyfikowano", 160, 110),
            ("permissions", "Uprawnienia", 95, 70),
        ]
        for spec in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            column.title = spec.title
            column.width = spec.width
            column.minWidth = spec.minWidth
            column.maxWidth = spec.id == "name" ? 4000 : 500
            column.resizingMask = [.userResizingMask]
            table.addTableColumn(column)
        }
        table.headerView = NSTableHeaderView()
        context.coordinator.attach(table)

        scrollView.documentView = table
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let table = scrollView.documentView as? FileTableView else { return }
        let coordinator = context.coordinator
        coordinator.panel = panel
        coordinator.side = side
        coordinator.app = app
        coordinator.onRename = onRename
        coordinator.onPermissions = onPermissions
        coordinator.onPattern = onPattern

        coordinator.syncTitles(table)
        if coordinator.revision != panel.revision {
            coordinator.revision = panel.revision
            table.reloadData()
            coordinator.syncSelection()
        }
        coordinator.syncSelection()

        if isActive, !coordinator.wasActive {
            coordinator.wasActive = true
            DispatchQueue.main.async { table.window?.makeFirstResponder(table) }
        } else if !isActive {
            coordinator.wasActive = false
        }
    }
}

@MainActor
final class FileListCoordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var panel: PanelModel
    var side: PanelSide
    var app: AppState
    var onRename: (FileItem) -> Void
    var onPermissions: ([FileItem]) -> Void
    var onPattern: (Bool) -> Void

    private weak var table: NSTableView?
    private var isApplyingSelection = false
    private var contextItem: FileItem?
    private var contextItems: [FileItem] = []
    var revision = -1
    var wasActive = false

    init(panel: PanelModel, side: PanelSide, app: AppState) {
        self.panel = panel
        self.side = side
        self.app = app
        self.onRename = { _ in }
        self.onPermissions = { _ in }
        self.onPattern = { _ in }
    }

    var otherPanel: PanelModel { side == .left ? app.right : app.left }

    func attach(_ table: NSTableView) {
        self.table = table
        syncTitles(table)
    }

    // MARK: - Dane

    func numberOfRows(in tableView: NSTableView) -> Int {
        panel.tableItems.count
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard let tableColumn, row >= 0, row < panel.tableItems.count else { return nil }
        let item = panel.tableItems[row]
        switch tableColumn.identifier.rawValue {
        case "name":
            return item.name
        case "size":
            return item.size ?? -1
        case "date":
            return item.modified ?? .distantPast
        case "permissions":
            return item.permissions ?? 0
        default:
            return nil
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn, row >= 0, row < panel.tableItems.count else { return nil }
        let item = panel.tableItems[row]
        switch tableColumn.identifier.rawValue {
        case "name":
            let cell = NSTableCellView()
            cell.imageView?.image = FileIcons.icon(for: item)
            cell.textField?.stringValue = item.name
            cell.textField?.lineBreakMode = .byClipping
            return cell
        case "size":
            let cell = NSTableCellView()
            if item.isDirectory {
                cell.textField?.stringValue = ""
            } else if let size = item.size {
                cell.textField?.stringValue = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            } else {
                cell.textField?.stringValue = "—"
            }
            cell.textField?.alignment = .right
            return cell
        case "date":
            let cell = NSTableCellView()
            cell.textField?.stringValue = item.modified?.formatted(date: .abbreviated, time: .shortened) ?? "—"
            return cell
        default:
            let cell = NSTableCellView()
            cell.textField?.stringValue = item.permissions.map { String($0, radix: 8) } ?? ""
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        row > 0
    }

    // MARK: - Zaznaczenie

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let table = notification.object as? NSTableView, !isApplyingSelection else { return }
        let selected = Set(table.selectedRowIndexes.compactMap { row -> FileItem.ID? in
            guard row > 0, Int(row) < panel.tableItems.count else { return nil }
            return panel.tableItems[Int(row)].id
        })
        if panel.selection != selected {
            panel.selection = selected
        }
    }

    func syncSelection() {
        guard let table else { return }
        let current = Set(table.selectedRowIndexes.compactMap { row -> FileItem.ID? in
            guard row > 0, Int(row) < panel.tableItems.count else { return nil }
            return panel.tableItems[Int(row)].id
        })
        let desired = Set(panel.selection)
        guard current != desired else { return }
        isApplyingSelection = true
        let rows = IndexSet(panel.selection.compactMap { id in
            guard let row = panel.tableItems.firstIndex(where: { $0.id == id }), row > 0 else { return nil }
            return row
        })
        table.selectRowIndexes(rows, byExtendingSelection: false)
        isApplyingSelection = false
    }

    // MARK: - Sortowanie nagłówkami

    func syncTitles(_ tableView: NSTableView) {
        let base: [String: String] = [
            "name": "Nazwa",
            "size": "Rozmiar",
            "date": "Zmodyfikowano",
            "permissions": "Uprawnienia",
        ]
        for column in tableView.tableColumns {
            let id = column.identifier.rawValue
            let arrow = panel.sortColumn == id ? (panel.sortAscending ? "  ▲" : "  ▼") : ""
            column.title = (base[id] ?? id) + arrow
        }
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        let id = tableColumn.identifier.rawValue
        guard ["name", "size", "date", "permissions"].contains(id) else { return }
        if panel.sortColumn == id {
            panel.sortAscending.toggle()
        } else {
            panel.sortColumn = id
            panel.sortAscending = true
        }
        syncTitles(tableView)
        tableView.reloadData()
        syncSelection()
    }

    // MARK: - Menu kontekstowe

    func makeMenu(forRow row: Int) -> NSMenu? {
        if row > 0, row < panel.tableItems.count {
            let item = panel.tableItems[row]
            contextItem = item
            contextItems = [item]
        } else {
            contextItem = nil
            contextItems = panel.selectedItems
        }

        let menu = NSMenu()
        if contextItems.isEmpty {
            menu.addItem(withTitle: "Zaznacz wszystko", action: #selector(selectAllAction), keyEquivalent: "")
        } else if contextItems.count == 1, let item = contextItems.first {
            menu.addItem(withTitle: "Otwórz", action: #selector(openAction), keyEquivalent: "")
            if !item.isDirectory {
                menu.addItem(withTitle: "Edytuj", action: #selector(editAction), keyEquivalent: "")
                menu.addItem(withTitle: "Podgląd", action: #selector(quickLookAction), keyEquivalent: "")
            }
            menu.addItem(withTitle: "Zmień nazwę…", action: #selector(renameAction), keyEquivalent: "")
            if panel.provider.capabilities.contains(.permissions) {
                menu.addItem(withTitle: "Zmień uprawnienia…", action: #selector(permissionsAction), keyEquivalent: "")
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Kopiuj do drugiego panelu", action: #selector(copyAction), keyEquivalent: "")
            menu.addItem(withTitle: "Przenieś do drugiego panelu", action: #selector(moveAction), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Przenieś do kosza", action: #selector(deleteAction), keyEquivalent: "")
        } else {
            menu.addItem(withTitle: "Kopiuj do drugiego panelu (\(contextItems.count))",
                         action: #selector(copyAction), keyEquivalent: "")
            menu.addItem(withTitle: "Przenieś do drugiego panelu (\(contextItems.count))",
                         action: #selector(moveAction), keyEquivalent: "")
            if panel.provider.capabilities.contains(.permissions) {
                menu.addItem(withTitle: "Zmień uprawnienia… (\(contextItems.count))",
                             action: #selector(permissionsAction), keyEquivalent: "")
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Przenieś do kosza", action: #selector(deleteAction), keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Nowy folder…", action: #selector(newFolderAction), keyEquivalent: "")
        menu.addItem(withTitle: "Odśwież", action: #selector(refreshAction), keyEquivalent: "")

        for item in menu.items {
            item.target = self
        }
        return menu
    }

    @objc private func selectAllAction() {
        panel.selectAll()
        syncSelection()
    }

    @objc private func openAction() {
        guard let item = contextItem else { return }
        Task { await app.open(item, in: panel) }
    }

    @objc private func editAction() {
        guard let item = contextItem, !item.isDirectory else { return }
        Task { await app.edit(item, in: panel) }
    }

    @objc private func quickLookAction() {
        app.quickLook(in: panel)
    }

    @objc private func renameAction() {
        guard let item = contextItem else { return }
        onRename(item)
    }

    @objc private func permissionsAction() {
        guard !contextItems.isEmpty else { return }
        onPermissions(contextItems)
    }

    @objc private func copyAction() {
        let items = contextItems.isEmpty ? panel.selectedItems : contextItems
        Task {
            await app.transferItems(items: items, from: panel, to: otherPanel,
                                   targetDirectory: otherPanel.path, move: false)
        }
    }

    @objc private func moveAction() {
        let items = contextItems.isEmpty ? panel.selectedItems : contextItems
        Task {
            await app.transferItems(items: items, from: panel, to: otherPanel,
                                   targetDirectory: otherPanel.path, move: true)
        }
    }

    @objc private func deleteAction() {
        let items = contextItems.isEmpty ? panel.selectedItems : contextItems
        guard !items.isEmpty else { return }
        Task { await app.delete(items, from: panel) }
    }

    @objc private func newFolderAction() {
        app.active = side
        app.showNewFolder = true
    }

    @objc private func refreshAction() {
        Task { await panel.refresh() }
    }

    func goUp() {
        Task { await panel.goUp() }
    }

    func activate() {
        app.active = side
    }

    // MARK: - Klawiatura

    func handleKey(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) {
            if event.keyCode == 0 { // Cmd+A
                panel.selectAll()
                syncSelection()
                return true
            }
            return false
        }
        if event.keyCode == 53 { // Escape
            panel.cancelQuickSearch()
            return true
        }
        guard let chars = event.characters, chars.count == 1,
              !event.modifierFlags.contains(.control) else { return false }
        if chars == "+" || chars == "-" {
            onPattern(chars == "+")
            return true
        }
        if chars == " ", panel.quickText.isEmpty { return false }
        panel.typeAhead(chars)
        return true
    }

    // MARK: - Drag & drop

    // macOS 27 wymaga nowego mechanizmu do drag & drop wielowierszowego.
    // Zwracamy osobny writer dla każdego wiersza selekcji; pasteboard
    // powstaje z ich połączenia.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row > 0, row < panel.tableItems.count else { return nil }
        let item = panel.tableItems[row]
        let payload = DragItemPayload(item: item,
                                      sourcePath: panel.path,
                                      sourceSide: side == .left ? 0 : 1,
                                      optionHeld: NSEvent.modifierFlags.contains(.option))
        return RowDragItem(payload: payload, writeFileURL: panel.provider.id == "local")
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int, proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        let pasteboard = info.draggingPasteboard
        let payloads = readPayloads(pasteboard)
        let hasFiles = pasteboard.types?.contains(.fileURL) == true
        guard payloads != nil || hasFiles else { return [] }

        let target = targetDirectory(for: row)
        if payloads == nil {
            let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [NSURL] ?? []
            let alreadyInside = !urls.isEmpty && urls.allSatisfy { url in
                guard let path = url.path else { return true }
                return path == target || path.hasPrefix(target.hasSuffix("/") ? target + "/" : target + "/")
            }
            if alreadyInside { return [] }
        }
        if let payloads {
            let first = payloads[0]
            let samePanel = first.sourceSide == (side == .left ? 0 : 1)
            if samePanel, target == first.sourcePath { return [] }
            if payloads.contains(where: { payload in
                payload.item.path == target || target.hasPrefix(payload.item.path.hasSuffix("/") ? payload.item.path + "/" : payload.item.path + "/")
            }) {
                return []
            }
            let move = samePanel ? !first.optionHeld : first.optionHeld
            return move ? .move : .copy
        }
        return .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        let pasteboard = info.draggingPasteboard
        let target = targetDirectory(for: row)

        if let payloads = readPayloads(pasteboard) {
            let first = payloads[0]
            let items = payloads.map(\.item)
            let samePanel = first.sourceSide == (side == .left ? 0 : 1)
            let move = samePanel ? !first.optionHeld : first.optionHeld
            let source: PanelModel? = first.sourceSide == 0 ? app.left : (first.sourceSide == 1 ? app.right : nil)
            Task { @MainActor in
                await app.transferItems(items: items, from: source, to: panel,
                                       targetDirectory: target, move: move)
            }
            return true
        }

        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [NSURL] ?? []
        Task { @MainActor in
            var items: [FileItem] = []
            for url in urls {
                guard let path = url.path else { continue }
                if let item = try? await LocalProvider().stat(path) { items.append(item) }
            }
            guard !items.isEmpty else { return }
            await app.transferItems(items: items, from: nil, to: panel,
                                   targetDirectory: target, move: false)
        }
        return true
    }

    private func readPayloads(_ pasteboard: NSPasteboard) -> [DragItemPayload]? {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return nil }
        var payloads: [DragItemPayload] = []
        for item in items {
            guard let data = item.data(forType: maczillaDragType),
                  let payload = try? JSONDecoder().decode(DragItemPayload.self, from: data)
            else { continue }
            payloads.append(payload)
        }
        return payloads.isEmpty ? nil : payloads
    }

    private func targetDirectory(for row: Int) -> String {
        if row > 0, row < panel.tableItems.count, panel.tableItems[row].isDirectory {
            return panel.tableItems[row].path
        }
        return panel.path
    }
}