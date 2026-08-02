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

            Button(recorder.isCapturing ? "Press keys… (Esc to cancel)" : "Change…") {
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

    private var monitor: Any?
    private var accumulatedBits: UInt64 = 0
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
        isCapturing = true
        NotificationCenter.default.post(name: .whispyBeginHotkeyCapture, object: nil)

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self else { return event }
            switch event.type {
            case .keyDown:
                if event.keyCode == 53 { // Escape cancels
                    self.cancel()
                    return nil
                }
                let standard = UInt64(event.modifierFlags.intersection([.command, .option, .control, .shift]).rawValue)
                var name = ""
                if standard & UInt64(NSEvent.ModifierFlags.control.rawValue) != 0 { name += "⌃" }
                if standard & UInt64(NSEvent.ModifierFlags.option.rawValue) != 0 { name += "⌥" }
                if standard & UInt64(NSEvent.ModifierFlags.shift.rawValue) != 0 { name += "⇧" }
                if standard & UInt64(NSEvent.ModifierFlags.command.rawValue) != 0 { name += "⌘" }
                name += KeyNames.name(for: event.keyCode)
                self.finish(Hotkey(kind: .key, keyCode: event.keyCode,
                                   requiredFlags: standard, displayName: name))
                return nil
            case .flagsChanged:
                let bits = UInt64(event.modifierFlags.rawValue) & Self.allDeviceBits
                self.accumulatedBits |= bits
                // All modifiers released after something was pressed -> commit chord.
                if bits == 0 && self.accumulatedBits != 0 {
                    let chord = self.accumulatedBits
                    self.finish(Hotkey(kind: .modifiers, modifierBits: chord,
                                       displayName: Hotkey.name(forModifierBits: chord)))
                }
                return nil
            default:
                return event
            }
        }
    }

    private func finish(_ hotkey: Hotkey) {
        let done = completion
        cancel()
        done?(hotkey)
    }

    func cancel() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        completion = nil
        accumulatedBits = 0
        if isCapturing {
            isCapturing = false
            NotificationCenter.default.post(name: .whispyEndHotkeyCapture, object: nil)
        }
    }
}
