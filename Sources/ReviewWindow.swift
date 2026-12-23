import AppKit
import AVFoundation

/// Simple flash-card review of the saved translations: see the front, show the answer, then mark it
/// "Again" (it comes back later) or "Good" (it is done for this session).
final class ReviewWindowController: NSObject {
    typealias Card = (front: String, back: String, frontLang: String, frontCode: String)

    private let win: NSWindow
    private let langLabel = NSTextField(labelWithString: "")
    private let frontLabel = NSTextField(wrappingLabelWithString: "")
    private let backLabel = NSTextField(wrappingLabelWithString: "")
    private let counter = NSTextField(labelWithString: "")
    private let direction = NSSegmentedControl(labels: ["Original → Translation", "Translation → Original"],
                                               trackingMode: .selectOne, target: nil, action: nil)
    private let showButton = NSButton(title: "Show answer", target: nil, action: nil)
    private let againButton = NSButton(title: "Again", target: nil, action: nil)
    private let goodButton = NSButton(title: "Good", target: nil, action: nil)
    private let hearButton = NSButton(title: "Hear", target: nil, action: nil)
    private let bag = ClosureBag()
    private let synth = AVSpeechSynthesizer()

    private var all: [Card] = []
    private var queue: [Card] = []
    private var revealed = false

    override init() {
        win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                       styleMask: [.titled, .closable],
                       backing: .buffered, defer: false)
        win.title = "Review cards"
        win.isReleasedWhenClosed = false
        super.init()
        build()
    }

    private func build() {
        guard let content = win.contentView else { return }

        direction.selectedSegment = 0
        direction.frame = NSRect(x: 16, y: 340, width: 330, height: 24)
        bag.bind(direction) { [weak self] in self?.restart() }
        content.addSubview(direction)

        counter.font = NSFont.systemFont(ofSize: 12)
        counter.textColor = NSColor.secondaryLabelColor
        counter.alignment = .right
        counter.frame = NSRect(x: 356, y: 344, width: 188, height: 18)
        content.addSubview(counter)

        langLabel.font = NSFont.systemFont(ofSize: 11, weight: .bold)
        langLabel.textColor = NSColor.controlAccentColor
        langLabel.frame = NSRect(x: 24, y: 305, width: 512, height: 16)
        content.addSubview(langLabel)

        frontLabel.font = NSFont.systemFont(ofSize: 24, weight: .semibold)
        frontLabel.frame = NSRect(x: 24, y: 200, width: 512, height: 100)
        content.addSubview(frontLabel)

        backLabel.font = NSFont.systemFont(ofSize: 22)
        backLabel.textColor = NSColor.labelColor
        backLabel.frame = NSRect(x: 24, y: 90, width: 512, height: 100)
        content.addSubview(backLabel)

        for b in [showButton, againButton, goodButton, hearButton] { b.bezelStyle = .rounded }
        hearButton.frame = NSRect(x: 16, y: 20, width: 80, height: 30)
        showButton.frame = NSRect(x: 380, y: 20, width: 164, height: 30)
        againButton.frame = NSRect(x: 290, y: 20, width: 120, height: 30)
        goodButton.frame = NSRect(x: 424, y: 20, width: 120, height: 30)
        bag.bind(hearButton) { [weak self] in self?.hear() }
        bag.bind(showButton) { [weak self] in self?.reveal() }
        bag.bind(againButton) { [weak self] in self?.answer(good: false) }
        bag.bind(goodButton) { [weak self] in self?.answer(good: true) }
        for b in [showButton, againButton, goodButton, hearButton] { content.addSubview(b) }
    }

    func start(_ cards: [Card]) {
        all = cards
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        restart()
    }

    private func restart() {
        queue = all.shuffled()
        revealed = false
        showCurrent()
    }

    private var reversed: Bool { direction.selectedSegment == 1 }

    private func showCurrent() {
        guard let card = queue.first else {
            langLabel.stringValue = ""
            frontLabel.stringValue = "Done for now 🎉"
            backLabel.stringValue = ""
            counter.stringValue = "0 left"
            showButton.isHidden = true
            againButton.isHidden = true
            goodButton.isHidden = true
            hearButton.isHidden = true
            return
        }
        hearButton.isHidden = reversed
        counter.stringValue = "\(queue.count) left"
        langLabel.stringValue = reversed ? "TRANSLATION" : card.frontLang.uppercased()
        frontLabel.stringValue = reversed ? card.back : card.front
        backLabel.stringValue = revealed ? (reversed ? card.front : card.back) : ""
        showButton.isHidden = revealed
        againButton.isHidden = !revealed
        goodButton.isHidden = !revealed
    }

    private func reveal() {
        revealed = true
        showCurrent()
    }

    private func answer(good: Bool) {
        guard !queue.isEmpty else { return }
        let card = queue.removeFirst()
        if !good { queue.append(card) }
        revealed = false
        showCurrent()
    }

    /// Reads the original text aloud with the system voice (works without internet).
    private func hear() {
        guard let card = queue.first, !reversed else { return }
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: card.front)
        if let lang = Languages.speech(for: card.frontCode) {
            u.voice = AVSpeechSynthesisVoice(language: lang)
        }
        u.rate = Settings.speechRate
        synth.speak(u)
    }
}
