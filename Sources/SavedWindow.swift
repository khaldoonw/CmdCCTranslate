import AppKit
import AVFoundation

/// Window that lists everything saved on this Mac (translations and voices) so it can be checked,
/// played and deleted.
final class SavedWindowController: NSObject, NSTableViewDataSource, NSTableViewDelegate, AVAudioPlayerDelegate {
    private enum Kind { case translation, voice }

    private struct Row {
        let kind: Kind
        let key: String      // cache key (translation) or file hash (voice)
        let src: String
        let dst: String
        let lang: String
    }

    private let win: NSWindow
    private let table = NSTableView()
    private let summary = NSTextField(labelWithString: "")
    private let filter = NSSegmentedControl(labels: ["All", "Translations", "Voices"],
                                            trackingMode: .selectOne, target: nil, action: nil)
    private let playButton = NSButton(title: "Play", target: nil, action: nil)
    private let deleteSelected = NSButton(title: "Delete selected", target: nil, action: nil)
    private let bag = ClosureBag()
    private var rows: [Row] = []
    private var player: AVAudioPlayer?
    private let review = ReviewWindowController()

    /// Called after something was deleted (so other windows can refresh their numbers).
    var onChange: (() -> Void)?

    override init() {
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 480),
                       styleMask: [.titled, .closable, .resizable],
                       backing: .buffered, defer: false)
        win.title = "Saved translations and voices"
        win.isReleasedWhenClosed = false
        win.minSize = NSSize(width: 600, height: 320)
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

    private func button(_ title: String, x: CGFloat, y: CGFloat = 14, width: CGFloat, mask: NSView.AutoresizingMask = [],
                        _ action: @escaping () -> Void) -> NSButton {
        let b = NSButton(title: title, target: nil, action: nil)
        b.bezelStyle = .rounded
        b.frame = NSRect(x: x, y: y, width: width, height: 28)
        b.autoresizingMask = mask
        bag.bind(b, action)
        return b
    }

    private func build() {
        guard let content = win.contentView else { return }

        filter.selectedSegment = 0
        filter.frame = NSRect(x: 16, y: 442, width: 270, height: 24)
        filter.autoresizingMask = [.minYMargin]
        bag.bind(filter) { [weak self] in self?.reload() }
        content.addSubview(filter)

        summary.font = NSFont.systemFont(ofSize: 12)
        summary.textColor = NSColor.secondaryLabelColor
        summary.alignment = .right
        summary.frame = NSRect(x: 296, y: 446, width: 428, height: 18)
        summary.autoresizingMask = [.width, .minYMargin]
        content.addSubview(summary)

        addColumn("type", "Type", 90)
        addColumn("src", "Original / spoken text", 240)
        addColumn("dst", "Translation / voice", 250)
        addColumn("lang", "Languages", 110)
        table.dataSource = self
        table.delegate = self
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        table.target = self
        table.doubleAction = #selector(rowDoubleClicked)

        let scroll = NSScrollView(frame: NSRect(x: 16, y: 92, width: 708, height: 340))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.autoresizingMask = [.width, .height]
        content.addSubview(scroll)

        playButton.bezelStyle = .rounded
        playButton.frame = NSRect(x: 16, y: 54, width: 80, height: 28)
        bag.bind(playButton) { [weak self] in self?.togglePlay() }
        content.addSubview(playButton)

        deleteSelected.bezelStyle = .rounded
        deleteSelected.frame = NSRect(x: 102, y: 54, width: 130, height: 28)
        bag.bind(deleteSelected) { [weak self] in self?.removeSelected() }
        content.addSubview(deleteSelected)

        content.addSubview(button("Delete all translations…", x: 238, y: 54, width: 190) { [weak self] in
            self?.confirmDeleteAll()
        })
        content.addSubview(button("Delete voices…", x: 434, y: 54, width: 120) { [weak self] in
            self?.confirmDeleteAudio()
        })
        content.addSubview(button("Export for Anki…", x: 16, width: 150) { [weak self] in
            self?.exportForAnki()
        })
        content.addSubview(button("Review cards…", x: 172, width: 130) { [weak self] in
            self?.startReview()
        })
        content.addSubview(button("Close", x: 644, width: 80, mask: [.minXMargin]) { [weak self] in
            self?.stopPlayback()
            self?.win.orderOut(nil)
        })
    }

    func show() {
        reload()
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func engineName(_ raw: String) -> String {
        switch raw {
        case "google": return "Google voice"
        case "openai": return "OpenAI voice"
        default: return raw.isEmpty ? "Voice" : raw
        }
    }

    private func reload() {
        let translations = TranslationCache.savedEntries()
        let voices = AudioDiskCache.savedEntries()
        let mode = filter.selectedSegment   // 0 all, 1 translations, 2 voices

        var list: [Row] = []
        if mode != 2 {
            for t in translations {
                list.append(Row(kind: .translation, key: t.key,
                                src: t.source.isEmpty ? "(not recorded)" : t.source,
                                dst: t.result.text,
                                lang: "\(t.result.sourceName) → \(t.result.targetName)"))
            }
        }
        if mode != 1 {
            for v in voices {
                let kb = max(1, v.size / 1024)
                list.append(Row(kind: .voice, key: v.hash,
                                src: v.meta?.text ?? "(text not recorded)",
                                dst: "\(engineName(v.meta?.engine ?? "")) · \(kb) KB",
                                lang: (v.meta?.lang ?? "").uppercased()))
            }
        }
        rows = list
        table.reloadData()

        let mb = Double(AudioDiskCache.totalBytes()) / 1_048_576
        summary.stringValue = "\(translations.count) translations · \(voices.count) voices (" + String(format: "%.1f MB", mb) + ")"
            + (Settings.persistCache ? "" : " · saving is OFF")
        updateButtons()
    }

    private func updateButtons() {
        deleteSelected.isEnabled = !table.selectedRowIndexes.isEmpty
        if player?.isPlaying == true {
            playButton.title = "Stop"
            playButton.isEnabled = true
        } else {
            playButton.title = "Play"
            let sel = table.selectedRowIndexes
            playButton.isEnabled = sel.count == 1 && sel.first.map { $0 < rows.count && rows[$0].kind == .voice } == true
        }
    }

    // MARK: Playback

    private func stopPlayback() {
        player?.stop()
        player = nil
        updateButtons()
    }

    @objc private func rowDoubleClicked() {
        let r = table.clickedRow
        guard r >= 0, r < rows.count, rows[r].kind == .voice else { return }
        table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false)
        play(rows[r])
    }

    private func togglePlay() {
        if player?.isPlaying == true {
            stopPlayback()
            return
        }
        let r = table.selectedRow
        guard r >= 0, r < rows.count, rows[r].kind == .voice else { return }
        play(rows[r])
    }

    private func play(_ row: Row) {
        stopPlayback()
        guard let data = AudioDiskCache.data(forHash: row.key),
              let p = try? AVAudioPlayer(data: data) else {
            NSSound.beep()
            return
        }
        p.delegate = self
        p.enableRate = true
        p.rate = Settings.playbackRate
        player = p
        p.play()
        updateButtons()
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.player = nil
            self?.updateButtons()
        }
    }

    // MARK: Study

    /// Saved translations that still know their original text.
    private func cards() -> [(front: String, back: String, frontLang: String, frontCode: String)] {
        TranslationCache.savedEntries().compactMap { e in
            let src = e.source.trimmed
            guard !src.isEmpty else { return nil }
            return (src, e.result.text, e.result.sourceName, e.result.sourceCode)
        }
    }

    /// Tab-separated text file that Anki imports directly (File > Import).
    private func exportForAnki() {
        let list = cards()
        guard !list.isEmpty else {
            let a = NSAlert()
            a.messageText = "Nothing to export yet"
            a.informativeText = "Turn on \"Save translations and audio on this Mac\" (Settings > More). Translations you make afterwards can be exported."
            a.runModal()
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "InsTran-translations-for-Anki.txt"
        panel.message = "In Anki: File > Import, choose this file. Front = original, Back = translation."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        func clean(_ t: String) -> String {
            t.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
        }
        var out = "#separator:tab\n#html:false\n"
        for c in list.reversed() { out += clean(c.front) + "\t" + clean(c.back) + "\n" }
        do {
            try out.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            let a = NSAlert()
            a.messageText = "Could not save the file"
            a.informativeText = error.localizedDescription
            a.runModal()
        }
    }

    private func startReview() {
        let list = cards()
        guard !list.isEmpty else {
            let a = NSAlert()
            a.messageText = "No cards yet"
            a.informativeText = "Turn on \"Save translations and audio on this Mac\" (Settings > More). Translations you make afterwards become cards."
            a.runModal()
            return
        }
        review.start(list)
    }

    // MARK: Deleting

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
        stopPlayback()
        let chosen = table.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0] : nil }
        guard !chosen.isEmpty else { return }
        let tKeys = chosen.filter { $0.kind == .translation }.map { $0.key }
        let vKeys = chosen.filter { $0.kind == .voice }.map { $0.key }
        if !tKeys.isEmpty { TranslationCache.removeSaved(keys: tKeys) }
        if !vKeys.isEmpty { AudioDiskCache.remove(hashes: vKeys) }
        reload()
        onChange?()
    }

    private func confirmDeleteAll() {
        let keys = TranslationCache.savedEntries().map { $0.key }
        guard !keys.isEmpty,
              confirm("Delete all \(keys.count) saved translations?", "This cannot be undone.", "Delete") else { return }
        TranslationCache.removeSaved(keys: keys)
        reload()
        onChange?()
    }

    private func confirmDeleteAudio() {
        guard AudioDiskCache.totalBytes() > 0,
              confirm("Delete all saved voices?", "The sounds will be downloaded again when you press Hear.", "Delete") else { return }
        stopPlayback()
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
        case "type": text = r.kind == .voice ? "🔊 Voice" : "Translation"
        case "src": text = r.src
        case "dst": text = r.dst
        default: text = r.lang
        }
        let f = NSTextField(labelWithString: text.replacingOccurrences(of: "\n", with: " "))
        f.lineBreakMode = .byTruncatingTail
        f.toolTip = text
        return f
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButtons()
    }
}
