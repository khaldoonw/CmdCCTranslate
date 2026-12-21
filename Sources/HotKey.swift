import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// A system-wide keyboard shortcut (works in every app, needs no permission).
final class HotKeyManager {
    static let shared = HotKeyManager()

    /// Called on the main thread when the shortcut is pressed.
    var onPress: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    var isRegistered: Bool { hotKeyRef != nil }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    /// Returns false if the combination is invalid or already used by macOS or another app.
    @discardableResult
    func register(keyCode: Int, modifiers: NSEvent.ModifierFlags) -> Bool {
        unregister()
        installHandler()
        let mods = HotKeyManager.carbonModifiers(modifiers)
        guard mods != 0 else { return false }
        let id = EventHotKeyID(signature: OSType(0x434D4343), id: 1)   // "CMCC"
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), mods, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
            return true
        }
        return false
    }

    private func installHandler() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            DispatchQueue.main.async { HotKeyManager.shared.onPress?() }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    private static func carbonModifiers(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }
}

/// Text for showing a shortcut, such as "⌥T".
enum ShortcutText {
    private static let special: [Int: String] = [
        49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 53: "Esc",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]

    static func label(for event: NSEvent) -> String {
        if let s = special[Int(event.keyCode)] { return s }
        let ch = (event.charactersIgnoringModifiers ?? "").uppercased()
        return ch.isEmpty ? "?" : ch
    }

    static func describe(modifiers: NSEvent.ModifierFlags, label: String) -> String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + label
    }
}
