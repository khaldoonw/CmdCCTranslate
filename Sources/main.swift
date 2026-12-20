import AppKit

// MARK: - Translation (free, no API key)

enum Translator {
    struct Result { let text: String; let sourceLang: String }

    static func translate(_ input: String, to target: String) async throws -> Result {
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        comps.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: target),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: String(input.prefix(1500)))
        ]
        let (data, _) = try await URLSession.shared.data(from: comps.url!)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [Any],
              let sentences = json.first as? [Any] else {
            throw URLError(.cannotParseResponse)
        }
        let out = sentences.compactMap { ($0 as? [Any])?.first as? String }.joined()
        let src = json.count > 2 ? (json[2] as? String ?? "") : ""
        return Result(text: out, sourceLang: src)
    }
}

// MARK: - Popup

final class PopupController {
    private var panel: NSPanel?
    private var globalMonitor: Any?
    private var localMonitor: Any?

    func show(_ text: String, near point: NSPoint) {
        close()

        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 14)
        label.isSelectable = true
        label.preferredMaxLayoutWidth = 360
        label.alignment = text.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) ? .right : .left
        let pad: CGFloat = 12
        let size = label.fittingSize
        label.frame = NSRect(x: pad, y: pad, width: size.width, height: size.height)

        let content = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: size.width + pad * 2, height: size.height + pad * 2))
        content.material = .popover
        content.state = .active
        content.wantsLayer = true
        content.layer?.cornerRadius = 10
        content.layer?.masksToBounds = true
        content.addSubview(label)

        let p = NSPanel(contentRect: content.frame,
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.contentView = content
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating

        var origin = NSPoint(x: point.x + 8, y: point.y - content.frame.height - 16)
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main {
            let v = screen.visibleFrame
            origin.x = min(max(origin.x, v.minX + 4), v.maxX - content.frame.width - 4)
            origin.y = min(max(origin.y, v.minY + 4), v.maxY - content.frame.height - 4)
        }
        p.setFrameOrigin(origin)
        p.orderFrontRegardless()
        panel = p

        // Dismiss on any click elsewhere or Escape
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] _ in
            self?.close()
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            if e.keyCode == 53 { self?.close() }
            return e
        }
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
        if let g = globalMonitor { NSEvent.removeMonitor(g); globalMonitor = nil }
        if let l = localMonitor { NSEvent.removeMonitor(l); localMonitor = nil }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let languages: [(name: String, code: String)] = [
        ("Arabic", "ar"), ("English", "en"), ("German", "de"), ("French", "fr"),
        ("Spanish", "es"), ("Turkish", "tr"), ("Persian", "fa"), ("Kurdish (Kurmanji)", "ku")
    ]
    private var statusItem: NSStatusItem!
    private let popup = PopupController()
    private let pasteboard = NSPasteboard.general
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var lastCopyTime: Date?
    private var timer: Timer?

    private var targetLang: String {
        get { UserDefaults.standard.string(forKey: "targetLang") ?? "ar" }
        set { UserDefaults.standard.set(newValue, forKey: "targetLang") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "🌐"
        rebuildMenu()

        // Cmd+C twice = the clipboard changes twice within 0.6s.
        // Watching the clipboard needs no Accessibility / Input Monitoring permission.
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    private func tick() {
        let c = pasteboard.changeCount
        guard c != lastChangeCount else { return }
        lastChangeCount = c
        let now = Date()
        if let t = lastCopyTime, now.timeIntervalSince(t) < 0.6 {
            lastCopyTime = nil
            translateClipboard()
        } else {
            lastCopyTime = now
        }
    }

    private func translateClipboard() {
        guard let text = pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        let point = NSEvent.mouseLocation
        let target = targetLang
        popup.show("…", near: point)
        Task { @MainActor in
            do {
                let r = try await Translator.translate(text, to: target)
                self.popup.show(r.text, near: point)
            } catch {
                self.popup.show("Translation failed: \(error.localizedDescription)", near: point)
            }
        }
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        let header = NSMenuItem(title: "Translate to:", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for lang in languages {
            let item = NSMenuItem(title: lang.name, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = lang.code
            item.state = lang.code == targetLang ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        if let code = sender.representedObject as? String {
            targetLang = code
            rebuildMenu()
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // menu bar only, no Dock icon
let delegate = AppDelegate()
app.delegate = delegate
app.run()
