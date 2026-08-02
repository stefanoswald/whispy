import AppKit
import ApplicationServices

/// Inserts final text into the frontmost app via clipboard paste (the only
/// approach that works reliably everywhere: native fields, Electron apps,
/// Google Docs, terminals). Saves and restores the previous clipboard.
final class TextInserter {

    enum AppProfile {
        case chat, code, browser, normal
    }

    /// Best-effort bundle-ID classification of the target app.
    static func profile(forBundleID bundleID: String?) -> AppProfile {
        guard let id = bundleID?.lowercased() else { return .normal }
        let chat = ["com.apple.mobilesms", "com.apple.ichat", "com.tinyspeck.slackmacgap",
                    "com.hnc.discord", "ru.keepcoder.telegram", "net.whatsapp.whatsapp",
                    "com.microsoft.teams", "com.facebook.archon"]
        let code = ["com.microsoft.vscode", "com.todesktop.230313mzl4w4u92", // Cursor
                    "com.apple.dt.xcode", "dev.zed.zed", "com.googlecode.iterm2",
                    "com.apple.terminal", "com.jetbrains", "com.sublimetext"]
        let browser = ["com.apple.safari", "com.google.chrome", "company.thebrowser.browser",
                       "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.browser",
                       "com.vivaldi.vivaldi"]
        if chat.contains(where: { id.hasPrefix($0) }) { return .chat }
        if code.contains(where: { id.hasPrefix($0) }) { return .code }
        if browser.contains(where: { id.hasPrefix($0) }) { return .browser }
        return .normal
    }

    static var accessibilityGranted: Bool {
        AXIsProcessTrusted()
    }

    static func promptForAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// Inserts `text` into the frontmost app.
    /// Returns true if a paste was attempted, false if it fell back to copy-only.
    @discardableResult
    func insert(_ text: String,
                targetBundleID: String?,
                settings: WhispySettings) -> Bool {
        let pasteboard = NSPasteboard.general
        let saved = settings.restoreClipboard ? snapshot(pasteboard) : nil

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard Self.accessibilityGranted else {
            // Can't synthesize keystrokes — leave text on the clipboard.
            return false
        }

        // Give the pasteboard a beat to settle, then paste.
        usleep(60_000)
        sendKeystroke(keyCode: 9, flags: .maskCommand) // Cmd+V

        let profile = Self.profile(forBundleID: targetBundleID)
        if profile == .chat && settings.pressEnterInChatApps {
            usleep(150_000)
            sendKeystroke(keyCode: 36, flags: []) // Return
        }

        if let saved {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                Self.restore(saved, to: pasteboard)
            }
        }
        return true
    }

    /// Copies without pasting ("copy only" voice command / insertion failure).
    func copyOnly(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Deletes the previous insertion by sending backspaces (used by a
    /// standalone "scratch that"). Conservative cap to avoid runaway deletes.
    func deleteCharacters(count: Int) {
        guard Self.accessibilityGranted, count > 0 else { return }
        let capped = min(count, 1000)
        for _ in 0..<capped {
            sendKeystroke(keyCode: 51, flags: []) // Delete (backspace)
            usleep(3_000)
        }
    }

    // MARK: - Keystrokes

    private func sendKeystroke(keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(8_000)
        up.post(tap: .cghidEventTap)
    }

    // MARK: - Clipboard snapshot/restore

    private func snapshot(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict
        }
    }

    private static func restore(_ saved: [[NSPasteboard.PasteboardType: Data]], to pasteboard: NSPasteboard) {
        guard !saved.isEmpty else { return }
        pasteboard.clearContents()
        let items: [NSPasteboardItem] = saved.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }
}
