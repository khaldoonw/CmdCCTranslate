import AppKit

/// Window that lists everything saved on this Mac (translations) so it can be checked before deleting.
final class SavedWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private let win: NSWindow
    private let table = NSTableView()
    private let summary = NSTextField(labelWithString: "")
    private let deleteSelected = NSButton(title: "Delete selected", target: nil, action: nil)
    private let bag = ClosureBag()
    private var rows: [(key: String, source: String, result: StoredResult)] = []

    /// Called after something was deleted (so other windows can refresh their numbers).
    var onChange: (() -> Void)?

    override init() {
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 480),
                       styleMask: [.titled, .closable, .resizable],
                       backing: .buffered, defer: false)
        win.title = "Saved translations"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 520, height: 320)
        super.init()
        build()
    }

    private func addColumn(_ id: String, _ title: String, _ width: CGFloat) {
        let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
        c.title = title
        c.width = width
        c.minWidth = 70
        table.addTableColumn(c)
    }

    private func button(_ title: String, x: CGFloat, width: CGFloat, mask: NSView.AutoresizingMask = [],
                        _ action: @escaping () -> Void) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.bezelStyle = .rounded
        b.frame = NSRect(x: x, y: 14, width: width, height: 28)
        b.autoresizingMask = mask
        bag.bind(b, action)
        return b
    }

    private func build() {
        guard let content = win.contentView else { return }

        summary.font = NSFont.systemFont(ofSize: 12)
        summary.textColor = NSColor.secondaryLabelColor
        summary.frame = NSRect(x: 16, y: 446, width: 628, height: 18)
        summary.autoresizingMask = [.width, .minYMargin]
        content.addSubview(summary)

        addColumn("src", "Original", 230)
        addColumn("dst", "Translation", 270)
        addColumn("lang", "Languages", 120)
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 56, width: 628, height: 382))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.autoresizingMask = [.width, .height]
        content.addSubview(scroll)

        deleteSelected.bezelStyle = .rounded
        deleteSelected.frame = NSRect(x: 16, y: 14, width: 130, height: 28)
        bag.bind(deleteSelected) { [weak self] in self?.removeSelected() }
        content.addSubview(deleteSelected)

        content.addSubview(button("Delete all translations…", x: 152, width: 190) { [weak self] in
            self?.confirmDeleteAll()
        })
        content.addSubview(button("Delete audio…", x: 348, width: 120) { [weak self] in
            self?.confirmDeleteAudio()
        })
        content.addSubview(button("Close", x: 564, width: 80, mask: [.minXMargin]) { [weak self] in
            self?.win.orderOut(nil)
        })
    }

    func show() {
        reload()
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func reload() {
        rows = TranslationCache.savedEntries()
        table.reloadData()
        let mb = Double(AudioDiskCache.totalBytes()) / 1_048_576
        summary.stringValue = "\(rows.count) translations saved · " + String(format: "%.1f MB of audio", mb)
            + (Settings.persistCache ? "" : " · saving is currently OFF")
        deleteSelected.isEnabled = !table.selectedRowIndexes.isEmpty
    }

    private func confirm(_ message: String, _ detail: String, _ button: String) -> Bool {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = message
        a.informativeText = detail
        a.addButton(withTitle: button)
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    private func removeSelected() {
        let keys = table.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0].key : nil }
        guard !keys.isEmpty else { return }
        TranslationCache.removeSaved(keys: keys)
        reload()
        onChange?()
    }

    private func confirmDeleteAll() {
        guard !rows.isEmpty,
              confirm("Delete all \(rows.count) saved translations?", "This cannot be undone.", "Delete") else { return }
        TranslationCache.removeSaved(keys: rows.map { $0.key })
        reload()
        onChange?()
    }

    private func confirmDeleteAudio() {
        guard AudioDiskCache.totalBytes() > 0,
              confirm("Delete all saved audio?", "The sounds will be downloaded again when you press Hear.", "Delete") else { return }
        AudioDiskCache.clear()
        reload()
        onChange?()
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn, row >= 0, row < rows.count else { return nil }
        let r = rows[row]
        let text: String
        switch col.identifier.rawValue {
        case "src": text = r.source.isEmpty ? "(not recorded)" : r.source
        case "dst": text = r.result.text
        default: text = "\(r.result.sourceName) → \(r.result.targetName)"
        }
        let f = NSTextField(labelWithString: text.replacingOccurrences(of: "\n", with: " "))
        f.lineBreakMode = .byTruncatingTail
        f.toolTip = text
        return f
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        deleteSelected.isEnabled = !table.selectedRowIndexes.isEmpty
    }
}
