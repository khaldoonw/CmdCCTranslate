import AppKit
import ServiceManagement

/// Wraps an action so it can be attached to a menu item.
final class Choice: NSObject {
    let apply: () -> Void
    init(_ apply: @escaping () -> Void) { self.apply = apply }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let popup = PopupController()
    private let pasteboard = NSPasteboard.general
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var lastCopyTime: Date?
    private var timer: Timer?
    private var settingsController: SettingsWindowController?
    private var lastOriginal = ""
    private var lastPoint = NSPoint.zero
    private var lastResults: [TranslationResult] = []

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let img = NSImage(systemSymbolName: "character.bubble", accessibilityDescription: "Translate") {
            img.isTemplate = true
            statusItem.button?.image = img
        } else {
            statusItem.button?.title = "🌐"
        }
        rebuildMenu()

        popup.onCopied = { [weak self] in self?.resetDetection() }
        popup.onLanguageChange = { [weak self] index, code in self?.retranslate(index: index, to: code) }
        lastChangeCount = pasteboard.changeCount

        // Cmd+C twice = the clipboard changes twice within a short time.
        // Watching the clipboard needs no Accessibility / Input Monitoring permission.
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    /// Accessory apps have no menu bar of their own; without an Edit menu, Cmd+V/Cmd+C don't work in text fields.
    private func installMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit CmdCC Translate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit

        NSApp.mainMenu = main
    }

    // MARK: Double-copy detection

    private func resetDetection() {
        lastChangeCount = pasteboard.changeCount
        lastCopyTime = nil
    }

    private func tick() {
        let c = pasteboard.changeCount
        guard c != lastChangeCount else { return }
        lastChangeCount = c
        let now = Date()
        if let t = lastCopyTime, now.timeIntervalSince(t) < Settings.copyWindow {
            lastCopyTime = nil
            translateClipboard()
        } else {
            lastCopyTime = now
        }
    }

    // MARK: Translation

    private func translateClipboard() {
        guard let text = pasteboard.string(forType: .string)?.trimmed, !text.isEmpty else { return }
        let point = NSEvent.mouseLocation
        lastOriginal = text
        lastPoint = point
        popup.showLoading(near: point)
        Task { @MainActor in
            do {
                let results = try await Translator.translateAll(text)
                self.lastResults = results
                self.present(results, original: text, near: point)
                if Settings.saveHistory {
                    for r in results {
                        History.add(HistoryItem(source: text, translation: r.text,
                                                from: r.sourceName, to: r.targetName, date: Date()))
                    }
                    self.rebuildMenu()
                }
            } catch {
                self.popup.show(header: "Error", text: error.localizedDescription, speech: nil, near: point)
            }
        }
    }

    private func present(_ results: [TranslationResult], original: String, near point: NSPoint) {
        let sections = results.map { r -> PopupSection in
            let header = r.sourceName.isEmpty ? "→ \(r.targetName)" : "\(r.sourceName) → \(r.targetName)"
            return PopupSection(header: header, text: r.text,
                                speech: Languages.speech(for: r.targetCode), targetCode: r.targetCode)
        }
        popup.show(sections: sections, original: original,
                   originalSpeech: Languages.speech(for: results.first?.sourceCode ?? ""), near: point)
    }

    /// Called when the user picks another language for one of the translations inside the popup.
    private func retranslate(index: Int, to code: String) {
        let text = lastOriginal
        let point = lastPoint
        let current = lastResults
        guard !text.isEmpty, index >= 0, index < current.count else { return }
        popup.showLoading(near: point)
        Task { @MainActor in
            do {
                let r = try await Translator.translate(text, targetOverride: code)
                var updated = current
                updated[index] = r
                self.lastResults = updated
                self.present(updated, original: text, near: point)
            } catch {
                self.popup.show(header: "Error", text: error.localizedDescription, speech: nil, near: point)
            }
        }
    }

    // MARK: Menu

    private func item(_ title: String, checked: Bool = false, apply: @escaping () -> Void) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: #selector(runChoice(_:)), keyEquivalent: "")
        it.target = self
        it.representedObject = Choice(apply)
        it.state = checked ? .on : .off
        return it
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let m = NSMenu(title: title)
        for i in items { m.addItem(i) }
        parent.submenu = m
        return parent
    }

    @objc private func runChoice(_ sender: NSMenuItem) {
        (sender.representedObject as? Choice)?.apply()
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()

        // Target language
        menu.addItem(submenu("Translate to", Languages.all.map { l in
            item(l.name, checked: l.code == Settings.targetLang) { Settings.targetLang = l.code }
        }))

        // Second translation (shown together with the first)
        var secondItems = [item("None", checked: Settings.secondLang.isEmpty) { Settings.secondLang = "" }]
        secondItems += Languages.all.map { l in
            item(l.name, checked: l.code == Settings.secondLang) { Settings.secondLang = l.code }
        }
        menu.addItem(submenu("Also show in (second translation)", secondItems))

        // Source language
        var fromItems = [item("Auto-detect", checked: Settings.sourceLang == "auto") { Settings.sourceLang = "auto" }]
        fromItems += Languages.all.map { l in
            item(l.name, checked: l.code == Settings.sourceLang) { Settings.sourceLang = l.code }
        }
        menu.addItem(submenu("Translate from", fromItems))

        // Fallback language
        menu.addItem(submenu("If text is already in target, translate to", Languages.all.map { l in
            item(l.name, checked: l.code == Settings.fallbackLang) { Settings.fallbackLang = l.code }
        }))

        // Engine
        menu.addItem(submenu("Engine", Engine.allCases.map { e in
            item(e.title, checked: e == Settings.engine) { Settings.engine = e }
        }))

        // Text size of the popup
        let sizes: [(String, CGFloat)] = [("Small", 14), ("Medium", 16), ("Large", 18), ("Extra large", 22), ("Huge", 26)]
        menu.addItem(submenu("Text size", sizes.map { s in
            item(s.0, checked: abs(Settings.fontSize - s.1) < 0.5) { Settings.fontSize = s.1 }
        }))

        // Double-copy speed
        let speeds: [(String, Double)] = [("Fast (0.4 s)", 0.4), ("Normal (0.6 s)", 0.6), ("Slow (0.9 s)", 0.9)]
        menu.addItem(submenu("Double-copy speed", speeds.map { s in
            item(s.0, checked: abs(Settings.copyWindow - s.1) < 0.01) { Settings.copyWindow = s.1 }
        }))

        menu.addItem(.separator())

        // History
        var historyItems: [NSMenuItem] = []
        let history = History.load()
        if history.isEmpty {
            let empty = NSMenuItem(title: "No history yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            historyItems.append(empty)
        } else {
            for h in history {
                let oneLine = h.translation.replacingOccurrences(of: "\n", with: " ")
                let title = String(oneLine.prefix(45))
                let it = item(title) { [weak self] in
                    guard let self = self else { return }
                    let code = Languages.code(forName: h.to) ?? Settings.targetLang
                    let r = TranslationResult(text: h.translation, sourceName: h.from,
                                              sourceCode: Languages.code(forName: h.from) ?? "",
                                              targetName: h.to, targetCode: code)
                    let point = NSEvent.mouseLocation
                    self.lastOriginal = h.source
                    self.lastPoint = point
                    self.lastResults = [r]
                    self.present([r], original: h.source, near: point)
                }
                it.toolTip = h.source
                historyItems.append(it)
            }
        }
        historyItems.append(.separator())
        historyItems.append(item("Save history", checked: Settings.saveHistory) {
            Settings.saveHistory.toggle()
        })
        historyItems.append(item("Clear history") { History.clear() })
        menu.addItem(submenu("History", historyItems))

        menu.addItem(.separator())

        menu.addItem(item("Launch at login", checked: SMAppService.mainApp.status == .enabled) { [weak self] in
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                self?.popup.show(header: "Launch at login", text: error.localizedDescription,
                                 speech: nil, near: NSEvent.mouseLocation)
            }
        })

        let settingsItem = item("Settings…") { [weak self] in
            guard let self = self else { return }
            if self.settingsController == nil { self.settingsController = SettingsWindowController() }
            self.settingsController?.present()
        }
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
let delegate = AppDelegate()
app.delegate = delegate
app.run()
