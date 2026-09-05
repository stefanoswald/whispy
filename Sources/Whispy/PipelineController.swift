import AppKit
import Combine
import UserNotifications

/// Orchestrates the whole dictation flow:
/// hotkey ▶ record ▶ transcribe ▶ parse commands ▶ clean ▶ insert ▶ history.
final class PipelineController: ObservableObject {

    enum State: Equatable {
        case idle, recording, processing
    }

    @Published private(set) var state: State = .idle
    @Published var currentMode: WritingMode

    let settings: SettingsStore
    let history: HistoryStore
    let overlay: OverlayController

    private let recorder = AudioRecorder()
    private let inserter = TextInserter()
    private let llm = AppleLLMCleaner()

    private var appleEngine: AppleSpeechEngine?
    private var whisperEngine: WhisperEngine?

    private var targetApp: NSRunningApplication?
    private var lastInsertedText: String?
    private var lastInsertedAt: Date?

    var onStateChange: ((State) -> Void)?

    init(settings: SettingsStore, history: HistoryStore, overlay: OverlayController) {
        self.settings = settings
        self.history = history
        self.overlay = overlay
        self.currentMode = settings.s.defaultMode
    }

    /// Warm up the selected engine in the background so the first dictation is fast.
    func warmUp() {
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            _ = try? await self.engine().prepare()
        }
    }

    // MARK: - Hotkey entry points

    func hotkeyDown() {
        switch settings.s.hotkeyBehavior {
        case .pushToTalk:
            startRecording()
        case .toggle:
            if state == .recording {
                stopAndProcess()
            } else {
                startRecording()
            }
        }
    }

    func hotkeyUp() {
        guard settings.s.hotkeyBehavior == .pushToTalk else { return }
        if state == .recording {
            stopAndProcess()
        }
    }

    func toggleFromMenu() {
        if state == .recording {
            stopAndProcess()
        } else {
            startRecording()
        }
    }

    // MARK: - Recording

    private func startRecording() {
        guard state == .idle else { return }
        targetApp = NSWorkspace.shared.frontmostApplication
        do {
            try recorder.start(deviceUID: settings.s.micDeviceUID)
        } catch {
            notify(title: "Whispy can't record", body: error.localizedDescription)
            return
        }
        setState(.recording)
        overlay.enabled = settings.s.overlayEnabled
        overlay.show(.recording)
        playSound("Tink")
    }

    private func stopAndProcess() {
        guard state == .recording else { return }
        let samples = recorder.stop()
        playSound("Pop")
        setState(.processing)

        // Ignore accidental taps.
        guard Double(samples.count) / 16000.0 > 0.35 else {
            overlay.hide()
            setState(.idle)
            return
        }

        overlay.show(.transcribing)
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            await self.process(samples: samples)
        }
    }

    /// Cancel a recording without transcribing (menu item / Esc-style bailout).
    func cancelRecording() {
        guard state == .recording else { return }
        _ = recorder.stop()
        overlay.hide()
        setState(.idle)
    }

    // MARK: - Processing

    private func process(samples: [Float]) async {
        defer {
            overlay.autoHide()
            setState(.idle)
        }
        do {
            // 1. Write audio to a temp WAV (needed by the Apple engine).
            let audioDir = settings.s.keepRecordings
                ? SettingsStore.directory.appendingPathComponent("Recordings")
                : FileManager.default.temporaryDirectory
            try? FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
            let audioURL = audioDir.appendingPathComponent("whispy-\(UUID().uuidString).wav")
            try AudioRecorder.writeWAV(samples: samples, to: audioURL)
            defer {
                if !settings.s.keepRecordings {
                    try? FileManager.default.removeItem(at: audioURL)
                }
            }

            // 2. Transcribe.
            let raw = try await transcribe(samples: samples, audioURL: audioURL)
            guard !raw.isEmpty else {
                overlay.show(.notice("Didn't catch that"))
                return
            }

            // 3. Voice commands.
            let parsed = CommandParser.parse(raw, settings: settings.s)

            // Standalone "scratch that": delete the previous insertion.
            if parsed.deletePreviousInsertion {
                await MainActor.run { self.performScratchThat() }
                return
            }
            guard !parsed.text.isEmpty else {
                overlay.show(.notice("Nothing to insert"))
                return
            }

            // 4. Cleanup (rules always; LLM on top when available).
            let mode = parsed.modeOverride ?? currentMode
            overlay.show(.cleaning)
            var cleaned = TextCleaner.clean(parsed.text, mode: mode, settings: settings.s)
            if settings.s.cleanupEngine == .appleLLM, mode.usesLLM, AppleLLMCleaner.isAvailable {
                if let better = try? await llm.clean(
                    cleaned,
                    modePrompt: settings.prompt(for: mode),
                    vocabulary: settings.s.vocabulary,
                    extraInstruction: parsed.extraInstruction
                ) {
                    cleaned = Vocabulary.correct(better, vocabulary: settings.s.vocabulary, corrections: settings.s.corrections)
                }
            }
            guard !cleaned.isEmpty else {
                overlay.show(.notice("Nothing to insert"))
                return
            }

            // 5. History.
            if settings.s.historyEnabled {
                history.add(
                    HistoryEntry(rawText: raw, cleanedText: cleaned, mode: mode,
                                 appName: targetApp?.localizedName),
                    limit: settings.s.historyLimit
                )
            }

            // 6. Insert (or copy only).
            let finalText = cleaned
            let copyOnly = parsed.copyOnly
            let bundleID = targetApp?.bundleIdentifier
            await MainActor.run {
                if copyOnly {
                    self.inserter.copyOnly(finalText)
                    self.overlay.show(.notice("Copied to clipboard"))
                } else {
                    self.overlay.show(.inserting)
                    let pasted = self.inserter.insert(finalText, targetBundleID: bundleID, settings: self.settings.s)
                    if pasted {
                        self.lastInsertedText = finalText
                        self.lastInsertedAt = Date()
                    } else {
                        self.overlay.show(.notice("Couldn't paste — text is on your clipboard"))
                        self.notify(title: "Text copied instead",
                                    body: "Whispy couldn't paste (Accessibility permission?). Your text is on the clipboard.")
                    }
                }
            }
        } catch {
            overlay.show(.notice("Transcription failed"))
            notify(title: "Whispy error", body: error.localizedDescription)
        }
    }

    /// Vocabulary list handed to Whisper as a spelling prompt.
    private var vocabularyPrompt: String {
        let terms = settings.s.vocabulary.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return terms.isEmpty ? "" : "Vocabulary: " + terms.joined(separator: ", ") + "."
    }

    private func transcribe(samples: [Float], audioURL: URL) async throws -> String {
        let primary = try await engine()
        (primary as? WhisperEngine)?.vocabularyPrompt = vocabularyPrompt
        do {
            return try await primary.transcribe(
                samples: samples,
                audioFileURL: audioURL,
                localeIdentifier: settings.s.languageIdentifier
            )
        } catch {
            // If the Apple engine fails (e.g. assets missing), try Whisper once.
            if settings.s.engine == .apple {
                let fallback = try await whisperFallback()
                fallback.vocabularyPrompt = vocabularyPrompt
                return try await fallback.transcribe(
                    samples: samples,
                    audioFileURL: audioURL,
                    localeIdentifier: settings.s.languageIdentifier
                )
            }
            throw error
        }
    }

    // MARK: - Engines

    private func engine() async throws -> TranscriptionEngine {
        switch settings.s.engine {
        case .apple:
            if let appleEngine { return appleEngine }
            let engine = AppleSpeechEngine()
            appleEngine = engine
            return engine
        case .whisper:
            return try await whisperFallback()
        }
    }

    private func whisperFallback() async throws -> WhisperEngine {
        if let whisperEngine { return whisperEngine }
        let engine = WhisperEngine(modelName: settings.s.whisperModel)
        try await engine.prepare()
        whisperEngine = engine
        return engine
    }

    /// Settings changed in a way that invalidates cached engines.
    func resetEngines() {
        appleEngine = nil
        whisperEngine = nil
        warmUp()
    }

    // MARK: - Scratch that (undo previous insertion)

    private func performScratchThat() {
        guard settings.s.backspaceScratchThat,
              let text = lastInsertedText,
              let at = lastInsertedAt,
              Date().timeIntervalSince(at) < 120 else {
            overlay.show(.notice("Nothing recent to delete"))
            return
        }
        overlay.show(.notice("Deleting last dictation"))
        inserter.deleteCharacters(count: text.count)
        lastInsertedText = nil
        lastInsertedAt = nil
    }

    // MARK: - Calibration (driven by CalibrationView)

    func beginCalibrationRecording() throws {
        guard state == .idle else {
            throw WhispyError(message: "Whispy is busy — try again in a moment.")
        }
        try recorder.start(deviceUID: settings.s.micDeviceUID)
        setState(.recording)
    }

    func endCalibrationRecording() -> [Float] {
        let samples = recorder.stop()
        setState(.processing)
        return samples
    }

    /// Raw engine transcript (no cleanup) — calibration needs to see the
    /// engine's actual mistakes.
    func transcribeRaw(samples: [Float]) async throws -> String {
        defer { setState(.idle) }
        let audioURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("whispy-calibration-\(UUID().uuidString).wav")
        try AudioRecorder.writeWAV(samples: samples, to: audioURL)
        defer { try? FileManager.default.removeItem(at: audioURL) }
        return try await transcribe(samples: samples, audioURL: audioURL)
    }

    // MARK: - Re-clean from history

    func reclean(entry: HistoryEntry, as mode: WritingMode) async -> String {
        var cleaned = TextCleaner.clean(entry.rawText, mode: mode, settings: settings.s)
        if settings.s.cleanupEngine == .appleLLM, mode.usesLLM, AppleLLMCleaner.isAvailable {
            if let better = try? await llm.clean(
                cleaned,
                modePrompt: settings.prompt(for: mode),
                vocabulary: settings.s.vocabulary,
                extraInstruction: nil
            ) {
                cleaned = Vocabulary.correct(better, vocabulary: settings.s.vocabulary, corrections: settings.s.corrections)
            }
        }
        return cleaned
    }

    /// Re-insert text from the history window: hide our window first so focus
    /// returns to the previous app, then paste.
    func reinsertFromHistory(_ text: String) {
        NSApp.hide(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            self.inserter.insert(text, targetBundleID: bundleID, settings: self.settings.s)
        }
    }

    // MARK: - Helpers

    private func setState(_ new: State) {
        DispatchQueue.main.async {
            self.state = new
            self.onStateChange?(new)
        }
    }

    private func playSound(_ name: String) {
        guard settings.s.soundsEnabled else { return }
        NSSound(named: name)?.play()
    }

    func notify(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request)
        }
    }
}
