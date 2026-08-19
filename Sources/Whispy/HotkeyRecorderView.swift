import SwiftUI
import AppKit

/// "Click, then press your keys" hotkey recorder.
/// - Press and release a modifier chord (e.g. hold Left ⌘ + Left ⌃, let go)
///   to set a modifier hotkey.
/// - Press a regular key (optionally with modifiers) to set a key hotkey.
struct HotkeyRecorderView: View {
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var recorder = HotkeyRecorder()

    var body: some View {
        HStack(spacing: 12) {
            Text(settings.s.hotkey.displayName)
                .font(.system(.body, design: .rounded).weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15)))

            Button(recorder.isCapturing ? "Press keys or mouse buttons… (Esc to cancel)" : "Change…") {
                if recorder.isCapturing {
                    recorder.cancel()
                } else {
                    recorder.begin { hotkey in
                        settings.s.hotkey = hotkey
                    }
                }
            }
        }
        .onDisappear { recorder.cancel() }
    }
}

final class HotkeyRecorder: ObservableObject {
    @Published var isCapturing = false

    private var monitors: [Any] = []
    private var accumulatedBits: UInt64 = 0
    private var accumulatedMouse: UInt64 = 0
    private var pressedMouse: UInt64 = 0
    private var completion: ((Hotkey) -> Void)?

    private static let allDeviceBits: UInt64 =
        Hotkey.leftControl | Hotkey.rightControl |
        Hotkey.leftShift | Hotkey.rightShift |
        Hotkey.leftCommand | Hotkey.rightCommand |
        Hotkey.leftOption | Hotkey.rightOption | Hotkey.fnKey

    func begin(completion: @escaping (Hotkey) -> Void) {
        cancel()
        self.completion = completion
        accumulatedBits = 0
        accumulatedMouse = 0
        pressedMouse = 0
        isCapturing = true
        NotificationCenter.default.post(name: .whispyBeginHotkeyCapture, object: nil)

        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .otherMouseDown, .otherMouseUp]
        // Local monitor: events routed to Whispy's own windows (swallowed).
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.handle(event)
            return nil
        }) {
            monitors.append(local)
        }
        // Global monitor: mouse buttons register even when the cursor is over
        // another app — you shouldn't have to aim at the settings window.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .otherMouseDown, .otherMouseUp], handler: { [weak self] event in
            self?.handle(event)
        }) {
            monitors.append(global)
        }
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            if event.keyCode == 53 { // Escape cancels
                cancel()
                return
            }
            let standard = UInt64(event.modifierFlags.intersection([.command, .option, .control, .shift]).rawValue)
            var name = ""
            if standard & UInt64(NSEvent.ModifierFlags.control.rawValue) != 0 { name += "⌃" }
            if standard & UInt64(NSEvent.ModifierFlags.option.rawValue) != 0 { name += "⌥" }
            if standard & UInt64(NSEvent.ModifierFlags.shift.rawValue) != 0 { name += "⇧" }
            if standard & UInt64(NSEvent.ModifierFlags.command.rawValue) != 0 { name += "⌘" }
            name += KeyNames.name(for: event.keyCode)
            finish(Hotkey(kind: .key, keyCode: event.keyCode,
                          requiredFlags: standard, displayName: name))
        case .flagsChanged:
            let bits = UInt64(event.modifierFlags.rawValue) & Self.allDeviceBits
            accumulatedBits |= bits
            // All modifiers released after something was pressed -> commit chord.
            if bits == 0 && accumulatedBits != 0 && accumulatedMouse == 0 {
                let chord = accumulatedBits
                finish(Hotkey(kind: .modifiers, modifierBits: chord,
                              displayName: Hotkey.name(forModifierBits: chord)))
            }
        case .otherMouseDown:
            let bit: UInt64 = 1 << UInt64(min(max(event.buttonNumber, 0), 63))
            pressedMouse |= bit
            accumulatedMouse |= bit
        case .otherMouseUp:
            let bit: UInt64 = 1 << UInt64(min(max(event.buttonNumber, 0), 63))
            pressedMouse &= ~bit
            // All mouse buttons released after something was pressed -> commit.
            if pressedMouse == 0 && accumulatedMouse != 0 {
                let chord = accumulatedMouse
                finish(Hotkey(kind: .mouseButtons, mouseButtonMask: chord,
                              displayName: Hotkey.name(forMouseMask: chord)))
            }
        default:
            break
        }
    }

    private func finish(_ hotkey: Hotkey) {
        let done = completion
        cancel()
        done?(hotkey)
    }

    func cancel() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors.removeAll()
        completion = nil
        accumulatedBits = 0
        accumulatedMouse = 0
        pressedMouse = 0
        if isCapturing {
            isCapturing = false
            NotificationCenter.default.post(name: .whispyEndHotkeyCapture, object: nil)
        }
    }
}
