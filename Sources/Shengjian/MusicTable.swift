// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx

import AppKit
import SwiftUI

struct MusicEntry: Identifiable, Equatable {
    var id: String
    var track: Track
}

/// NSTableView only creates cells for visible rows, including during queue updates.
struct MusicTable: NSViewRepresentable {
    var entries: [MusicEntry]
    var favorites: Set<String>
    var currentID: String?
    var compact = false
    var canReorder = false
    var sortField: String?
    var sortAscending = true
    var columnResetID: UUID?
    static let sortFields = ["title": "名称", "artist": "歌手", "album": "专辑", "duration": "时长"]
    @Binding var selection: Set<String>
    var play: (String) -> Void
    var favorite: (Track) -> Void
    var menu: (MusicEntry) -> NSMenu
    var remove: (Set<String>) -> Void = { _ in }
    var move: (IndexSet, Int) -> Void = { _, _ in }
    var sortChanged: (String, Bool) -> Void = { _, _ in }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView { makeScrollView(coordinator: context.coordinator) }
    func makeScrollView(coordinator: Coordinator) -> NSScrollView {
        let table = PlayerTable()
        table.coordinator = coordinator
        table.delegate = coordinator; table.dataSource = coordinator
        table.target = coordinator; table.doubleAction = #selector(Coordinator.doubleClick(_:))
        table.allowsMultipleSelection = true; table.allowsColumnReordering = false
        table.allowsColumnResizing = true
        table.style = .plain; table.backgroundColor = .clear
        table.rowHeight = compact ? 52 : 50
        table.intercellSpacing = NSSize(width: 12, height: 0)
        table.focusRingType = .none
        table.usesAlternatingRowBackgroundColors = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        let columns: [(String, String, CGFloat)] = compact ? [("title", "歌曲", 245)] : [("title", "歌曲", 270), ("artist", "歌手", 120), ("album", "专辑", 140), ("duration", "时长", 48), ("favorite", "", 32)]
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title; column.width = width
            column.minWidth = compact ? 100 : id == "title" ? 180 : id == "artist" ? 90 : id == "album" ? 120 : id == "duration" ? 56 : 32
            column.resizingMask = id == "favorite" ? [] : .userResizingMask
            if id == "favorite" { column.maxWidth = 32 }
            if !compact, Self.sortFields[id] != nil {
                column.sortDescriptorPrototype = NSSortDescriptor(key: id, ascending: true)
            }
            table.addTableColumn(column)
        }
        if compact { table.headerView = nil }
        table.registerForDraggedTypes([.init("dongx.shengjian.track")])
        let scroll = MusicScrollView()
        scroll.fillsViewport = true
        scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false; scroll.borderType = .noBorder
        scroll.autohidesScrollers = true
        coordinator.table = table
        return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) { context.coordinator.update(self) }
    @MainActor
    final class Coordinator: NSObject, NSTableViewDelegate, NSTableViewDataSource {
        var parent: MusicTable
        weak var table: PlayerTable?
        var updatingSelection = false
        private var updatingSort = false
        init(_ parent: MusicTable) { self.parent = parent }
        func update(_ next: MusicTable) {
            let old = parent
            parent = next
            let entries = next.entries, currentID = next.currentID, favorites = next.favorites, selection = next.selection
            guard let table else { return }
            synchronizeSort()
            if old.columnResetID != next.columnResetID { (table.enclosingScrollView as? MusicScrollView)?.resetColumnWidths() }
            if old.entries != entries {
                updatingSelection = true
                table.reloadData()
                updatingSelection = false
            } else {
                // Playback and favorites only affect a few visible rows.
                let favoriteChanges = old.favorites.symmetricDifference(favorites)
                let visible = table.rows(in: table.visibleRect)
                if visible.location != NSNotFound {
                    for row in visible.location..<min(entries.count, visible.location + visible.length) {
                        let entry = entries[row]
                        if old.currentID != currentID && (entry.id == old.currentID || entry.id == currentID),
                           let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? MusicTitleCell {
                            cell.configure(entry.track, current: entry.id == currentID)
                        }
                        if favoriteChanges.contains(entry.track.id),
                           let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == "favorite" }) {
                            table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: column))
                        }
                    }
                }
            }
            let selected = IndexSet(entries.indices.filter { selection.contains(entries[$0].id) })
            if selected != table.selectedRowIndexes {
                updatingSelection = true
                table.selectRowIndexes(selected, byExtendingSelection: false)
                updatingSelection = false
            }
        }
        private func synchronizeSort() {
            guard let table else { return }
            let key = MusicTable.sortFields.first(where: { $0.value == parent.sortField })?.key
            let existing = table.sortDescriptors.first
            guard existing?.key != key || (key != nil && existing?.ascending != parent.sortAscending) else { return }
            updatingSort = true
            table.sortDescriptors = key.map { [NSSortDescriptor(key: $0, ascending: parent.sortAscending)] } ?? []
            updatingSort = false
        }
        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !updatingSort, let descriptor = tableView.sortDescriptors.first,
                  let key = descriptor.key, let field = MusicTable.sortFields[key] else { return }
            parent.sortChanged(field, descriptor.ascending)
        }
        func tableViewColumnDidResize(_ notification: Notification) {
            guard let table else { return }
            let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn
            (table.enclosingScrollView as? MusicScrollView)?.fitColumns(preserving: column)
        }
        func numberOfRows(in tableView: NSTableView) -> Int { parent.entries.count }
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updatingSelection, let table else { return }
            parent.selection = Set(table.selectedRowIndexes.compactMap { parent.entries.indices.contains($0) ? parent.entries[$0].id : nil })
        }
        @objc func doubleClick(_ sender: NSTableView) {
            let row = sender.clickedRow
            guard parent.entries.indices.contains(row) else { return }
            parent.play(parent.entries[row].id)
        }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard parent.entries.indices.contains(row), let column = tableColumn else { return nil }
            let entry = parent.entries[row], track = entry.track
            let id = column.identifier.rawValue
            if id == "title" {
                let cell = (tableView.makeView(withIdentifier: column.identifier, owner: self) as? MusicTitleCell) ?? MusicTitleCell(compact: parent.compact)
                cell.identifier = column.identifier
                cell.configure(track, current: parent.currentID == entry.id)
                return cell
            }
            if id == "favorite" {
                let button = (tableView.makeView(withIdentifier: column.identifier, owner: self) as? FavoriteCell) ?? FavoriteCell()
                button.identifier = column.identifier
                button.image = NSImage(systemSymbolName: parent.favorites.contains(track.id) ? "heart.fill" : "heart", accessibilityDescription: "收藏歌曲")
                button.contentTintColor = parent.favorites.contains(track.id) ? .controlAccentColor : .secondaryLabelColor
                button.callback = { [weak self] in self?.parent.favorite(track) }
                return button
            }
            let cell = (tableView.makeView(withIdentifier: column.identifier, owner: self) as? NSTableCellView) ?? NSTableCellView()
            cell.identifier = column.identifier
            if cell.textField == nil {
                let text = NSTextField(labelWithString: "")
                text.font = .systemFont(ofSize: 11); text.lineBreakMode = .byTruncatingTail
                text.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(text); cell.textField = text
                NSLayoutConstraint.activate([text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2), text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            }
            cell.textField?.stringValue = id == "artist" ? track.artist : id == "album" ? track.album : clockText(track.duration.rounded())
            cell.textField?.textColor = .secondaryLabelColor
            cell.textField?.alignment = id == "duration" ? .right : .left
            cell.toolTip = cell.textField?.stringValue
            return cell
        }
        func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
            (rowView.view(atColumn: 0) as? MusicTitleCell)?.cancelArtwork()
        }
        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            guard parent.canReorder, parent.entries.indices.contains(row) else { return nil }
            let item = NSPasteboardItem()
            item.setString(parent.entries[row].id, forType: .init("dongx.shengjian.track"))
            return item
        }
        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
            guard parent.canReorder, info.draggingSource as? NSTableView === tableView else { return [] }
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }
        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
            guard parent.canReorder else { return false }
            let ids = info.draggingPasteboard.pasteboardItems?.compactMap { $0.string(forType: .init("dongx.shengjian.track")) } ?? []
            let indices = IndexSet(parent.entries.indices.filter { ids.contains(parent.entries[$0].id) })
            guard !indices.isEmpty else { return false }
            parent.move(indices, row); return true
        }
    }
}

/// Keep a bounded, fully occupied table while preserving the column being dragged.
@MainActor
final class MusicScrollView: NSScrollView {
    var fillsViewport = false
    private var balancing = false
    private var previousViewport: CGFloat = -1
    private var resetPending = true
    override func layout() {
        super.layout()
        if fillsViewport, abs(contentSize.width - previousViewport) > 0.5 || resetPending { fitColumns() }
    }
    func resetColumnWidths() { resetPending = true; fitColumns() }
    func fitColumns(preserving changed: NSTableColumn? = nil) {
        guard fillsViewport, !balancing, contentSize.width > 0,
              let table = documentView as? NSTableView, !table.tableColumns.isEmpty else { return }
        balancing = true
        defer { balancing = false }
        let columns = table.tableColumns
        if columns.count > 1, let title = columns.first { title.minWidth = max(180, min(320, contentSize.width * 0.30)) }
        let gutter = table.intercellSpacing.width * CGFloat(columns.count)
        let minimum = columns.reduce(0) { $0 + $1.minWidth }
        let budget = max(minimum, contentSize.width - gutter)
        var limits: [CGFloat] = []
        for column in columns {
            let maxWidth: CGFloat
            switch column.identifier.rawValue {
            case "artist": maxWidth = min(300, budget * 0.32)
            case "album": maxWidth = min(440, budget * 0.45)
            case "duration": maxWidth = 88
            case "favorite": maxWidth = 32
            default: maxWidth = budget - minimum + column.minWidth
            }
            limits.append(max(column.minWidth, maxWidth))
        }
        let defaults: [String: CGFloat] = ["artist": 132, "album": 152, "duration": 64, "favorite": 32]
        var widths = columns.enumerated().map { index, column in
            let width = resetPending ? (defaults[column.identifier.rawValue] ?? column.minWidth) : column.width
            return min(limits[index], max(column.minWidth, width))
        }
        let priority = ["title", "album", "artist", "duration", "favorite"]
        var indices = columns.indices.sorted {
            (priority.firstIndex(of: columns[$0].identifier.rawValue) ?? 0) < (priority.firstIndex(of: columns[$1].identifier.rawValue) ?? 0)
        }
        if let changedIndex = columns.firstIndex(where: { $0 === changed }) {
            indices = Array(columns.indices.filter { $0 > changedIndex })
                + Array(columns.indices.filter { $0 < changedIndex }.reversed()) + [changedIndex]
        }
        var difference = budget - widths.reduce(0, +)
        for index in indices {
            let adjustment = difference > 0 ? min(difference, limits[index] - widths[index]) : max(difference, columns[index].minWidth - widths[index])
            widths[index] += adjustment; difference -= adjustment
        }
        for index in columns.indices {
            columns[index].maxWidth = limits[index]
            if abs(columns[index].width - widths[index]) > 0.1 { columns[index].width = widths[index] }
        }
        resetPending = false; previousViewport = contentSize.width
        table.sizeToFit()
    }
}

@MainActor
class PlayerTable: NSTableView {
    weak var coordinator: MusicTable.Coordinator?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Establish the content's native key view before the window chooses a text field.
        if let window, !window.isVisible,
           window.initialFirstResponder == nil || window.initialFirstResponder is NSTextField || window.initialFirstResponder is NSTextView {
            window.initialFirstResponder = self
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        guard let coordinator, coordinator.parent.entries.indices.contains(row) else { return nil }
        if !selectedRowIndexes.contains(row) { selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        return coordinator.parent.menu(coordinator.parent.entries[row])
    }
    override func keyDown(with event: NSEvent) {
        guard let coordinator else { super.keyDown(with: event); return }
        if event.keyCode == 36 || event.keyCode == 76 {
            if coordinator.parent.entries.indices.contains(selectedRow) { coordinator.parent.play(coordinator.parent.entries[selectedRow].id) }
        } else if event.keyCode == 51 || event.keyCode == 117 {
            coordinator.parent.remove(coordinator.parent.selection)
        } else { super.keyDown(with: event) }
    }
}

@MainActor
private final class MusicTitleCell: NSTableCellView {
    private let cover = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private var request: Task<Void, Never>?
    private var representedID: String?
    private let compact: Bool
    private static let placeholder = NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)
    init(compact: Bool) {
        self.compact = compact
        super.init(frame: .zero)
        cover.imageScaling = .scaleProportionallyUpOrDown
        cover.wantsLayer = true; cover.layer?.cornerRadius = 5; cover.layer?.masksToBounds = true
        cover.contentTintColor = .secondaryLabelColor
        for view in [cover, title, subtitle] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        title.font = .systemFont(ofSize: 12); title.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: 10); subtitle.textColor = .secondaryLabelColor; subtitle.lineBreakMode = .byTruncatingTail
        subtitle.isHidden = !compact
        NSLayoutConstraint.activate([
            cover.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8), cover.widthAnchor.constraint(equalToConstant: 34), cover.heightAnchor.constraint(equalToConstant: 34), cover.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.leadingAnchor.constraint(equalTo: cover.trailingAnchor, constant: 12), title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4), title.centerYAnchor.constraint(equalTo: centerYAnchor, constant: compact ? -8 : 0),
            subtitle.leadingAnchor.constraint(equalTo: title.leadingAnchor), subtitle.trailingAnchor.constraint(equalTo: title.trailingAnchor), subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3)
        ])
        textField = title
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ track: Track, current: Bool) {
        title.stringValue = track.title
        title.textColor = current ? .controlAccentColor : track.available ? .labelColor : .tertiaryLabelColor
        title.font = .systemFont(ofSize: 12, weight: current ? .semibold : .regular)
        subtitle.stringValue = track.available ? track.artist : "文件暂时不可用"
        toolTip = "\(track.title) · \(track.artist)"
        let key = "\(track.id)-\(track.modified.timeIntervalSince1970)"
        guard representedID != key else { return }
        representedID = key; request?.cancel()
        cover.image = Self.placeholder
        cover.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
        if let cached = ArtworkRepository.shared.cachedImage(for: track, pixelSize: 80) {
            cover.image = cached; return
        }
        request = Task { [weak self] in
            // Recycled cells that pass during a fast scroll never start a disk read.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard !Task.isCancelled else { return }
            let image = await ArtworkRepository.shared.image(for: track, pixelSize: 80)
            guard !Task.isCancelled, let self, self.representedID == key else { return }
            if let image { self.cover.image = image }
        }
    }
    func cancelArtwork() { request?.cancel(); request = nil; representedID = nil }
    deinit { request?.cancel() }
}

@MainActor
private final class FavoriteCell: NSButton {
    var callback: (() -> Void)?
    init() {
        super.init(frame: .zero)
        isBordered = false; bezelStyle = .inline; imagePosition = .imageOnly
        focusRingType = .none; title = ""; target = self; action = #selector(invoke)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { wantsLayer = true; layer?.cornerRadius = 6; layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor }
        return result
    }
    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { layer?.backgroundColor = nil }
        return result
    }
    @objc private func invoke() { callback?() }
}

@MainActor
final class ActionMenuItem: NSMenuItem {
    private let callback: () -> Void
    init(_ title: String, action: @escaping () -> Void) {
        callback = action
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { callback() }
}

@MainActor
func trackContextMenu(_ track: Track, model: AppModel) -> NSMenu {
    let menu = NSMenu()
    menu.addItem(ActionMenuItem("播放") { model.play(track) })
    menu.addItem(ActionMenuItem("下一首播放") { model.enqueue(track, next: true) })
    menu.addItem(ActionMenuItem("加入播放队列") { model.enqueue(track) })
    menu.addItem(.separator())
    menu.addItem(ActionMenuItem(model.library.favorites.contains(track.id) ? "取消收藏" : "收藏歌曲") { model.favorite(track) })
    let playlists = NSMenu()
    for playlist in model.library.playlists { playlists.addItem(ActionMenuItem(playlist.name) { model.add(track, to: playlist) }) }
    if model.library.playlists.isEmpty { let item = NSMenuItem(title: "请先新建播放列表", action: nil, keyEquivalent: ""); item.isEnabled = false; playlists.addItem(item) }
    let parent = NSMenuItem(title: "添加到播放列表", action: nil, keyEquivalent: ""); parent.submenu = playlists; menu.addItem(parent)
    if let playlist = model.selectedPlaylist {
        menu.addItem(ActionMenuItem("从播放列表移除") { model.remove(track, from: playlist) })
        if model.sort == "列表顺序", model.query.isEmpty, let index = playlist.trackIDs.firstIndex(of: track.id) {
            if index > 0 { menu.addItem(ActionMenuItem("在列表中上移") { model.movePlaylist(from: IndexSet(integer: index), to: index - 1) }) }
            if index < playlist.trackIDs.count - 1 { menu.addItem(ActionMenuItem("在列表中下移") { model.movePlaylist(from: IndexSet(integer: index), to: index + 2) }) }
        }
    }
    menu.addItem(.separator())
    menu.addItem(ActionMenuItem("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([track.url]) })
    return menu
}
