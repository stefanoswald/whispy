import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var pipeline: PipelineController

    var body: some View {
        TabView {
            GeneralTab()
                .tabItem { Label("General", systemImage: "gearshape") }
            TranscriptionTab()
                .tabItem { Label("Transcription", systemImage: "waveform") }
            CleanupTab()
                .tabItem { Label("Cleanup", systemImage: "sparkles") }
            VocabularyTab()
                .tabItem { Label("Vocabulary", systemImage: "character.book.closed") }
            HistoryTab()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
            PrivacyTab()
                .tabItem { Label("Privacy", systemImage: "lock.shield") }
        }
        .frame(width: 620, height: 520)
    }
}

// MARK: - Tab view models
// Plain ObservableObjects instead of @State: the standalone Command Line
// Tools lack the SwiftUIMacros plugin the newer SDK's @State macro needs.

private final class GeneralTabModel: ObservableObject {
    @Published var devices: [AudioInputDevice] = []
}

private final class CleanupTabModel: ObservableObject {
    @Published var selectedMode: WritingMode = .clean
}

private final class VocabularyTabModel: ObservableObject {
    @Published var newTerm = ""
    @Published var newHeard = ""
    @Published var newReplacement = ""
}

// MARK: - General

private struct GeneralTab: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var pipeline: PipelineController
    @StateObject private var model = GeneralTabModel()

    var body: some View {
        Form {
            Section("Hotkey") {
                HotkeyRecorderView()
                Picker("Behavior", selection: $settings.s.hotkeyBehavior) {
                    ForEach(HotkeyBehavior.allCases, id: \.self) { b in
                        Text(b.displayName).tag(b)
                    }
                }
                Text("Works with keyboard keys, modifier chords, or extra mouse buttons (e.g. Logitech side buttons) — click Change…, then press the combination. For mouse buttons, Toggle behavior is usually more comfortable than holding.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Dictation") {
                Picker("Default writing mode", selection: $settings.s.defaultMode) {
                    ForEach(WritingMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .onChange(of: settings.s.defaultMode) { _, newMode in
                    pipeline.currentMode = newMode
                }
                Picker("Microphone", selection: $settings.s.micDeviceUID) {
                    Text("System default").tag(nil as String?)
                    ForEach(model.devices) { device in
                        Text(device.name).tag(device.uid as String?)
                    }
                }
            }

            Section("Insertion") {
                Toggle("Press Enter automatically in chat apps", isOn: $settings.s.pressEnterInChatApps)
                Toggle("Restore previous clipboard after inserting", isOn: $settings.s.restoreClipboard)
            }

            Section("App") {
                Toggle("Launch at login", isOn: launchAtLoginBinding)
                Toggle("Play sound on start/stop", isOn: $settings.s.soundsEnabled)
                Toggle("Show floating status overlay", isOn: $settings.s.overlayEnabled)
            }
        }
        .formStyle(.grouped)
        .onAppear { model.devices = AudioDevices.inputDevices() }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { settings.s.launchAtLogin },
            set: { newValue in
                settings.s.launchAtLogin = newValue
                do {
                    if newValue {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    // Registration fails when running outside /Applications; harmless.
                }
            }
        )
    }
}

// MARK: - Transcription

private struct TranscriptionTab: View {
    @EnvironmentObject var settings: SettingsStore

    private let whisperModels = ["tiny", "base", "small", "medium", "large-v3"]

    var body: some View {
        Form {
            Section("Engine") {
                Picker("Transcription engine", selection: $settings.s.engine) {
                    ForEach(EngineChoice.allCases, id: \.self) { e in
                        Text(e.displayName).tag(e)
                    }
                }
                Text("Apple SpeechAnalyzer is the fastest option and fully on-device. WhisperKit downloads a Whisper model once (from Hugging Face), then also runs fully offline.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if settings.s.engine == .whisper {
                Section("WhisperKit") {
                    Picker("Model", selection: $settings.s.whisperModel) {
                        ForEach(whisperModels, id: \.self) { Text($0).tag($0) }
                    }
                    Text("Bigger models are more accurate but slower. \"small\" is a good balance on Apple Silicon.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Language") {
                TextField("Locale (e.g. en-US)", text: $settings.s.languageIdentifier)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Cleanup

private struct CleanupTab: View {
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var model = CleanupTabModel()

    var body: some View {
        Form {
            Section("Engine") {
                Picker("Cleanup engine", selection: $settings.s.cleanupEngine) {
                    ForEach(CleanupEngineChoice.allCases, id: \.self) { e in
                        Text(e.displayName).tag(e)
                    }
                }
                if settings.s.cleanupEngine == .appleLLM && !AppleLLMCleaner.isAvailable {
                    Text(AppleLLMCleaner.unavailabilityHint)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("Rules") {
                Toggle("Remove filler words (um, uh, you know…)", isOn: $settings.s.removeFillers)
                Toggle("Spoken punctuation (\"comma\", \"period\"…)", isOn: $settings.s.spokenPunctuation)
                Toggle("Spoken commands (\"new paragraph\", \"scratch that\"…)", isOn: $settings.s.spokenCommands)
                Toggle("\"Scratch that\" deletes the last insertion", isOn: $settings.s.backspaceScratchThat)
            }

            Section("Mode prompts (used by the on-device model)") {
                Picker("Mode", selection: $model.selectedMode) {
                    ForEach(WritingMode.allCases.filter { $0.usesLLM }) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                TextEditor(text: promptBinding)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 130)
                HStack {
                    if settings.s.modePrompts[model.selectedMode.rawValue] != nil {
                        Text("Customized").font(.caption).foregroundStyle(.blue)
                    } else {
                        Text("Default prompt").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reset to default") {
                        settings.s.modePrompts.removeValue(forKey: model.selectedMode.rawValue)
                    }
                    .disabled(settings.s.modePrompts[model.selectedMode.rawValue] == nil)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var promptBinding: Binding<String> {
        Binding(
            get: { settings.s.modePrompts[model.selectedMode.rawValue] ?? model.selectedMode.defaultPrompt },
            set: { settings.s.modePrompts[model.selectedMode.rawValue] = $0 }
        )
    }
}

// MARK: - Vocabulary

private struct VocabularyTab: View {
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var model = VocabularyTabModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Words Whispy should spell exactly — names, brands, magic terms, apps. Case-insensitive, and number words match digits (\"ElevenLabs\" catches \"11 labs\").")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                TextField("Add a word or phrase…", text: $model.newTerm)
                    .onSubmit(addTerm)
                Button("Add", action: addTerm)
                    .disabled(model.newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Calibrate my voice…") {
                    NotificationCenter.default.post(name: .whispyOpenCalibration, object: nil)
                }
            }

            List {
                ForEach(settings.s.vocabulary, id: \.self) { term in
                    HStack {
                        Text(term)
                        Spacer()
                        Button {
                            settings.s.vocabulary.removeAll { $0 == term }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .frame(minHeight: 120)

            Text("Corrections — what Whispy hears → what you meant. Calibration fills this in automatically; you can also add your own.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                TextField("Heard as… (e.g. 11 labs)", text: $model.newHeard)
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                TextField("Meant… (e.g. ElevenLabs)", text: $model.newReplacement)
                    .onSubmit(addCorrection)
                Button("Add", action: addCorrection)
                    .disabled(model.newHeard.trimmingCharacters(in: .whitespaces).isEmpty
                              || model.newReplacement.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            List {
                ForEach(settings.s.corrections) { correction in
                    HStack {
                        Text(correction.heard).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(correction.replacement)
                        Spacer()
                        Button {
                            settings.s.corrections.removeAll { $0.id == correction.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .frame(minHeight: 90)

            HStack {
                Spacer()
                Button("Restore default list") {
                    settings.s.vocabulary = WhispySettings.defaultVocabulary
                }
            }
        }
        .padding()
    }

    private func addTerm() {
        let term = model.newTerm.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty, !settings.s.vocabulary.contains(term) else { return }
        settings.s.vocabulary.insert(term, at: 0)
        model.newTerm = ""
    }

    private func addCorrection() {
        let heard = model.newHeard.trimmingCharacters(in: .whitespaces)
        let meant = model.newReplacement.trimmingCharacters(in: .whitespaces)
        guard !heard.isEmpty, !meant.isEmpty else { return }
        settings.s.corrections.append(Correction(heard: heard, replacement: meant))
        model.newHeard = ""
        model.newReplacement = ""
    }
}

// MARK: - History

private struct HistoryTab: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var historyStore: HistoryStore

    var body: some View {
        Form {
            Section("Dictation history") {
                Toggle("Save dictation history", isOn: $settings.s.historyEnabled)
                Stepper("Keep at most \(settings.s.historyLimit) entries",
                        value: $settings.s.historyLimit, in: 50...5000, step: 50)
                Text("History is stored only on this Mac, AES-encrypted; the key never leaves your computer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Audio") {
                Toggle("Never save audio recordings", isOn: neverSaveAudioBinding)
                Text("When on (recommended), audio exists only for the seconds needed to transcribe it, then is deleted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button("Clear all history (\(historyStore.entries.count) entries)", role: .destructive) {
                    historyStore.clearAll()
                }
            }
        }
        .formStyle(.grouped)
    }

    private var neverSaveAudioBinding: Binding<Bool> {
        Binding(
            get: { !settings.s.keepRecordings },
            set: { settings.s.keepRecordings = !$0 }
        )
    }
}

// MARK: - Privacy

private struct PrivacyTab: View {
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        Form {
            Section("Local-first") {
                Toggle("Offline-only mode", isOn: $settings.s.offlineOnly)
                Text("""
                Whispy is local-first by design:
                • Transcription runs on this Mac (Apple SpeechAnalyzer or WhisperKit).
                • Cleanup runs on this Mac (rules + Apple Intelligence on-device model).
                • No account, no subscription, no telemetry — the app makes no network requests at all, except one-time model downloads (Apple speech assets via the system, or a Whisper model if you select WhisperKit).
                • History is optional and encrypted; audio is never stored unless you turn that on.
                """)
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Status") {
                LabeledContent("Apple Intelligence cleanup",
                               value: AppleLLMCleaner.isAvailable ? "Available" : "Unavailable")
                LabeledContent("Accessibility permission",
                               value: TextInserter.accessibilityGranted ? "Granted" : "Not granted")
            }
        }
        .formStyle(.grouped)
    }
}
