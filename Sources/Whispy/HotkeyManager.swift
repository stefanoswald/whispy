import AppKit

/// Global hotkey detection for both push-to-talk and toggle behavior.
///
/// Modifier-chord hotkeys (e.g. Left ⌘ + Left ⌃) are matched statelessly on
/// every flagsChanged event by checking the device-dependent bits in
/// `modifierFlags.rawValue` — macOS sets a distinct bit per physical key
/// (left vs. right ⌘, etc.), so no fragile down/up toggling is needed.
///
/// Regular-key hotkeys (e.g. F19) use keyDown/keyUp monitors.
///
/// Requires Accessibility permission (System Settings > Privacy & Security).
final class HotkeyManager {
    var hotkey: Hotkey
    var onHotkeyDown: (() -> Void)?
    var onHotkeyUp: (() -> Void)?

    private var monitors: [Any] = []
    private var isEngaged = false
    private var pressedMouseButtons: UInt64 = 0

    init(hotkey: Hotkey) {
        self.hotkey = hotkey
    }

    func start() {
        stop()
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp, .otherMouseDown, .otherMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event)
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event)
            return event
        }) {
            monitors.append(local)
        }
    }

    func stop() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        isEngaged = false
        pressedMouseButtons = 0
    }

    private func handle(_ event: NSEvent) {
        switch hotkey.kind {
        case .modifiers:
            guard event.type == .flagsChanged else { return }
            let bits = UInt64(event.modifierFlags.rawValue)
            transition(to: (bits & hotkey.modifierBits) == hotkey.modifierBits)
        case .key:
            guard event.type == .keyDown || event.type == .keyUp else { return }
            guard event.keyCode == hotkey.keyCode else { return }
            if event.type == .keyDown {
                if event.isARepeat { return }
                let standard = UInt64(event.modifierFlags.intersection([.command, .option, .control, .shift]).rawValue)
                let required = hotkey.requiredFlags
                guard (standard & required) == required else { return }
                transition(to: true)
            } else {
                transition(to: false)
            }
        case .mouseButtons:
            guard event.type == .otherMouseDown || event.type == .otherMouseUp else { return }
            let bit: UInt64 = 1 << UInt64(min(max(event.buttonNumber, 0), 63))
            if event.type == .otherMouseDown {
                pressedMouseButtons |= bit
            } else {
                pressedMouseButtons &= ~bit
            }
            transition(to: (pressedMouseButtons & hotkey.mouseButtonMask) == hotkey.mouseButtonMask)
        }
    }

    private func transition(to engaged: Bool) {
        guard engaged != isEngaged else { return }
        isEngaged = engaged
        if engaged {
            onHotkeyDown?()
        } else {
            onHotkeyUp?()
        }
    }
}

// MARK: - Key names for the hotkey recorder UI

enum KeyNames {
    private static let map: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "Return", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "Tab", 49: "Space", 50: "`", 51: "Delete",
        53: "Escape", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9",
        103: "F11", 105: "F13", 106: "F16", 107: "F14", 109: "F10", 111: "F12",
        113: "F15", 118: "F4", 120: "F2", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑",
        64: "F17", 79: "F18", 80: "F19"
    ]

    static func name(for keyCode: UInt16) -> String {
        map[keyCode] ?? "Key \(keyCode)"
    }
}
