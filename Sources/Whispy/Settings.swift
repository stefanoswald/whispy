import Foundation
import Combine

// MARK: - Hotkey definition

/// A configurable global hotkey. Three kinds:
/// - `.modifiers`: a chord of physical modifier keys (e.g. Left ⌘ + Left ⌃),
///   matched via the device-dependent bits macOS sets in modifierFlags.
/// - `.key`: a regular key (e.g. F19), optionally with standard modifiers.
/// - `.mouseButtons`: a chord of extra mouse buttons (e.g. the side buttons
///   on a Logitech mouse). Buttons 0/1 (left/right click) are never used.
struct Hotkey: Codable, Equatable {
    enum Kind: String, Codable { case modifiers, key, mouseButtons }

    var kind: Kind
    var keyCode: UInt16 = 0          // used when kind == .key
    var modifierBits: UInt64 = 0     // device-dependent bits when kind == .modifiers
    var requiredFlags: UInt64 = 0    // standard modifier mask required when kind == .key
    var mouseButtonMask: UInt64 = 0  // bit per button number when kind == .mouseButtons
    var displayName: String

    // Device-dependent modifier bits (NX_DEVICE... masks, stable across macOS).
    static let leftControl: UInt64  = 0x0000_0001
    static let leftShift: UInt64    = 0x0000_0002
    static let rightShift: UInt64   = 0x0000_0004
    static let leftCommand: UInt64  = 0x0000_0008
    static let rightCommand: UInt64 = 0x0000_0010
    static let leftOption: UInt64   = 0x0000_0020
    static let rightOption: UInt64  = 0x0000_0040
    static let rightControl: UInt64 = 0x0000_2000
    static let fnKey: UInt64        = 0x0080_0000  // NSEvent.ModifierFlags.function

    static let defaultHotkey = Hotkey(
        kind: .modifiers,
        modifierBits: leftCommand | leftControl,
        displayName: "Left ⌘ + Left ⌃"
    )

    static func name(forMouseMask mask: UInt64) -> String {
        var parts: [String] = []
        for bit in 0..<64 where mask & (1 << UInt64(bit)) != 0 {
            parts.append("Mouse \(bit + 1)")
        }
        return parts.isEmpty ? "None" : parts.joined(separator: " + ")
    }

    static func name(forModifierBits bits: UInt64) -> String {
        var parts: [String] = []
        if bits & fnKey != 0 { parts.append("Fn") }
        if bits & leftControl != 0 { parts.append("Left ⌃") }
        if bits & rightControl != 0 { parts.append("Right ⌃") }
        if bits & leftOption != 0 { parts.append("Left ⌥") }
        if bits & rightOption != 0 { parts.append("Right ⌥") }
        if bits & leftShift != 0 { parts.append("Left ⇧") }
        if bits & rightShift != 0 { parts.append("Right ⇧") }
        if bits & leftCommand != 0 { parts.append("Left ⌘") }
        if bits & rightCommand != 0 { parts.append("Right ⌘") }
        return parts.isEmpty ? "None" : parts.joined(separator: " + ")
    }
}

// Tolerant decoding in an extension (keeps the memberwise initializer):
// settings saved by older Whispy versions lack newer fields like
// mouseButtonMask and must not reset the user's hotkey.
extension Hotkey {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Hotkey.defaultHotkey
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? d.kind
        keyCode = (try? c.decode(UInt16.self, forKey: .keyCode)) ?? 0
        modifierBits = (try? c.decode(UInt64.self, forKey: .modifierBits)) ?? 0
        requiredFlags = (try? c.decode(UInt64.self, forKey: .requiredFlags)) ?? 0
        mouseButtonMask = (try? c.decode(UInt64.self, forKey: .mouseButtonMask)) ?? 0
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? d.displayName
    }
}

// MARK: - Enums

enum HotkeyBehavior: String, Codable, CaseIterable {
    case pushToTalk, toggle
    var displayName: String {
        switch self {
        case .pushToTalk: return "Push-to-talk (hold)"
        case .toggle: return "Toggle (press to start/stop)"
        }
    }
}

enum EngineChoice: String, Codable, CaseIterable {
    case apple, whisper
    var displayName: String {
        switch self {
        case .apple: return "Apple SpeechAnalyzer (fastest, built-in)"
        case .whisper: return "WhisperKit (local Whisper)"
        }
    }
}

enum CleanupEngineChoice: String, Codable, CaseIterable {
    case appleLLM, rulesOnly
    var displayName: String {
        switch self {
        case .appleLLM: return "Rules + Apple Intelligence (on-device)"
        case .rulesOnly: return "Rules only (fastest)"
        }
    }
}

// MARK: - Corrections

/// A learned mishearing: when the transcript contains `heard`, replace it
/// with `replacement`. Matching is case-insensitive and tolerant of
/// spaces/hyphens and number words vs digits ("11 labs" == "eleven labs").
struct Correction: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var heard: String
    var replacement: String
}

// MARK: - Settings model

struct WhispySettings: Codable {
    var hotkey: Hotkey = .defaultHotkey
    var hotkeyBehavior: HotkeyBehavior = .pushToTalk

    var engine: EngineChoice = .apple
    var whisperModel: String = "small"       // tiny | base | small | medium
    var languageIdentifier: String = "en-US"

    var cleanupEngine: CleanupEngineChoice = .appleLLM
    var defaultMode: WritingMode = .clean
    var modePrompts: [String: String] = [:]  // mode rawValue -> custom prompt override

    var spokenPunctuation: Bool = true       // "comma", "period", ...
    var spokenCommands: Bool = true          // "new paragraph", "scratch that", ...
    var removeFillers: Bool = true
    var backspaceScratchThat: Bool = true    // standalone "scratch that" deletes last insertion

    var pressEnterInChatApps: Bool = false
    var restoreClipboard: Bool = true

    var historyEnabled: Bool = true
    var historyLimit: Int = 500
    var keepRecordings: Bool = false         // false = audio only exists for seconds, never stored

    var soundsEnabled: Bool = true
    var overlayEnabled: Bool = true
    var launchAtLogin: Bool = false
    var offlineOnly: Bool = true             // reserved for future cloud engines; nothing leaves the Mac

    var micDeviceUID: String? = nil          // nil = system default

    var vocabulary: [String] = WhispySettings.defaultVocabulary
    var corrections: [Correction] = []

    static let defaultVocabulary: [String] = [
        "Stefan Oswald",
        "The Magic Mansion",
        "MagicTrickGuy",
        "Oscorp",
        "Energy for Energy",
        "Fable 5",
        "ElevenLabs",
        "Hermes",
        "OpenClaw",
        "Codex",
        "Top Hat",
        "Lygia",
        "Whispy",
        "sleight of hand",
        "misdirection",
        "double lift",
        "palming",
        "close-up magic",
        "mentalism",
        "card force",
        "French drop"
    ]

    // Tolerant decoding: unknown/missing keys fall back to defaults, so old
    // settings files keep working when new options are added.
    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = WhispySettings()
        hotkey = c.value(.hotkey, d.hotkey)
        hotkeyBehavior = c.value(.hotkeyBehavior, d.hotkeyBehavior)
        engine = c.value(.engine, d.engine)
        whisperModel = c.value(.whisperModel, d.whisperModel)
        languageIdentifier = c.value(.languageIdentifier, d.languageIdentifier)
        cleanupEngine = c.value(.cleanupEngine, d.cleanupEngine)
        defaultMode = c.value(.defaultMode, d.defaultMode)
        modePrompts = c.value(.modePrompts, d.modePrompts)
        spokenPunctuation = c.value(.spokenPunctuation, d.spokenPunctuation)
        spokenCommands = c.value(.spokenCommands, d.spokenCommands)
        removeFillers = c.value(.removeFillers, d.removeFillers)
        backspaceScratchThat = c.value(.backspaceScratchThat, d.backspaceScratchThat)
        pressEnterInChatApps = c.value(.pressEnterInChatApps, d.pressEnterInChatApps)
        restoreClipboard = c.value(.restoreClipboard, d.restoreClipboard)
        historyEnabled = c.value(.historyEnabled, d.historyEnabled)
        historyLimit = c.value(.historyLimit, d.historyLimit)
        keepRecordings = c.value(.keepRecordings, d.keepRecordings)
        soundsEnabled = c.value(.soundsEnabled, d.soundsEnabled)
        overlayEnabled = c.value(.overlayEnabled, d.overlayEnabled)
        launchAtLogin = c.value(.launchAtLogin, d.launchAtLogin)
        offlineOnly = c.value(.offlineOnly, d.offlineOnly)
        micDeviceUID = (try? c.decodeIfPresent(String.self, forKey: .micDeviceUID)) ?? nil
        vocabulary = c.value(.vocabulary, d.vocabulary)
        corrections = c.value(.corrections, d.corrections)
    }
}

private extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        // `try?` flattens the nested optional from decodeIfPresent.
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}

// MARK: - Store

/// Observable wrapper that persists settings to
/// ~/Library/Application Support/Whispy/settings.json on every change.
final class SettingsStore: ObservableObject {
    @Published var s: WhispySettings {
        didSet { save() }
    }

    static let directory: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Whispy")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let fileURL = directory.appendingPathComponent("settings.json")

    init() {
        if let data = try? Data(contentsOf: SettingsStore.fileURL),
           let decoded = try? JSONDecoder().decode(WhispySettings.self, from: data) {
            s = decoded
        } else {
            s = WhispySettings()
        }
        save()
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(s) {
            try? data.write(to: SettingsStore.fileURL)
        }
    }

    /// Effective cleanup prompt for a mode (custom override or default).
    func prompt(for mode: WritingMode) -> String {
        if let custom = s.modePrompts[mode.rawValue], !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return custom
        }
        return mode.defaultPrompt
    }
}
