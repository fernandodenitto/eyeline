import AppKit
import Carbon.HIToolbox
import os

/// The commands that work while another app is frontmost.
enum HotKeyAction: String, CaseIterable, Codable, Identifiable {
    case playPause, faster, slower, nextCue, previousCue, backParagraph, togglePrompter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .playPause: "Play / Pause"
        case .faster: "Faster"
        case .slower: "Slower"
        case .nextCue: "Next cue"
        case .previousCue: "Previous cue"
        case .backParagraph: "Back one paragraph"
        case .togglePrompter: "Show / hide prompter"
        }
    }

    /// ⌃⌥ plus a key: free in browsers, web notebooks and common screen recorders.
    var defaultCombo: HotKeyCombo {
        let modifiers = UInt32(controlKey | optionKey)
        switch self {
        case .playPause: return HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: modifiers, label: "Space")
        case .faster: return HotKeyCombo(keyCode: UInt32(kVK_UpArrow), modifiers: modifiers, label: "↑")
        case .slower: return HotKeyCombo(keyCode: UInt32(kVK_DownArrow), modifiers: modifiers, label: "↓")
        case .nextCue: return HotKeyCombo(keyCode: UInt32(kVK_RightArrow), modifiers: modifiers, label: "→")
        case .previousCue: return HotKeyCombo(keyCode: UInt32(kVK_LeftArrow), modifiers: modifiers, label: "←")
        case .backParagraph: return HotKeyCombo(keyCode: UInt32(kVK_Delete), modifiers: modifiers, label: "⌫")
        case .togglePrompter: return HotKeyCombo(keyCode: UInt32(kVK_ANSI_P), modifiers: modifiers, label: "P")
        }
    }

    fileprivate var carbonID: UInt32 { UInt32(HotKeyAction.allCases.firstIndex(of: self)! + 1) }
}

struct HotKeyCombo: Codable, Equatable {
    var keyCode: UInt32
    /// Carbon modifier flags (`cmdKey`, `optionKey`, `controlKey`, `shiftKey`).
    var modifiers: UInt32
    /// The key as the user's keyboard prints it.
    var label: String

    /// Stored in place of a combo the user cleared.
    static let none = HotKeyCombo(keyCode: UInt32.max, modifiers: 0, label: "")

    var isEmpty: Bool { keyCode == UInt32.max }

    var display: String {
        guard !isEmpty else { return "—" }
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + label
    }

    var spokenDescription: String {
        guard !isEmpty else { return "not set" }
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("Control") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("Option") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("Shift") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("Command") }
        let names = ["↑": "Up Arrow", "↓": "Down Arrow", "←": "Left Arrow", "→": "Right Arrow", "⌫": "Delete", "↩": "Return"]
        parts.append(names[label] ?? label)
        return parts.joined(separator: " ")
    }

    /// Builds a combo from a key press, or nil when it has no usable modifier.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        let isFunctionKey = HotKeyCombo.functionKeys[Int(event.keyCode)] != nil
        // Shift alone would steal ordinary typing.
        guard carbon & UInt32(controlKey | optionKey | cmdKey) != 0 || isFunctionKey else { return nil }
        self.keyCode = UInt32(event.keyCode)
        self.modifiers = carbon
        self.label = HotKeyCombo.label(for: event)
    }

    init(keyCode: UInt32, modifiers: UInt32, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
    ]

    private static func label(for event: NSEvent) -> String {
        let code = Int(event.keyCode)
        if let name = specialKeys[code] ?? functionKeys[code] { return name }
        if let characters = event.charactersIgnoringModifiers, !characters.isEmpty {
            return characters.uppercased()
        }
        return "Key \(code)"
    }
}

/// Global hotkeys through Carbon's `RegisterEventHotKey`. Unlike an event tap this needs
/// no Accessibility or Input Monitoring permission.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    var handler: ((HotKeyAction) -> Void)?
    /// Actions whose combination the system refused (usually: taken by another app).
    private(set) var failed: Set<HotKeyAction> = []

    private var references: [EventHotKeyRef] = []
    private var handlerInstalled = false
    private static let signature: OSType = 0x4559_4C4E // 'EYLN'

    func register(_ combos: [HotKeyAction: HotKeyCombo]) {
        unregisterAll()
        installHandlerIfNeeded()
        failed = []
        for (action, combo) in combos where !combo.isEmpty {
            var reference: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: action.carbonID)
            let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &reference)
            if status == noErr, let reference {
                references.append(reference)
            } else {
                failed.insert(action)
            }
        }
        let refused = failed.map(\.rawValue).sorted().joined(separator: ", ")
        Self.log.info("Global shortcuts registered: \(self.references.count, privacy: .public), refused: [\(refused, privacy: .public)]")
    }

    private static let log = Logger(subsystem: "app.eyeline.Eyeline", category: "hotkeys")

    func unregisterAll() {
        for reference in references {
            UnregisterEventHotKey(reference)
        }
        references = []
    }

    fileprivate func fire(id: UInt32) {
        guard let action = HotKeyAction.allCases.first(where: { $0.carbonID == id }) else { return }
        handler?(action)
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyEventHandler, 1, &eventType, nil, nil)
    }
}

/// Carbon delivers hotkey events on the main thread, through the app's event target.
private nonisolated func hotKeyEventHandler(
    _ call: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    var id = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
        nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard status == noErr else { return status }
    let identifier = id.id
    MainActor.assumeIsolated {
        HotKeyCenter.shared.fire(id: identifier)
    }
    return noErr
}
