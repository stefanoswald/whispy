import Foundation
import Speech
import AVFoundation

/// Transcription via Apple's SpeechAnalyzer / SpeechTranscriber (macOS 26+).
/// Fully on-device; the language model assets are downloaded by the system
/// once and shared across apps.
final class AppleSpeechEngine: TranscriptionEngine {
    let name = "Apple SpeechAnalyzer"
    private var preparedLocaleID: String?

    func prepare() async throws {
        // Assets are checked per-locale at transcription time; nothing to
        // preload beyond a warm-up asset check for the default locale.
        try await ensureAssets(localeIdentifier: Locale.current.identifier)
    }

    private func ensureAssets(localeIdentifier: String) async throws {
        if preparedLocaleID == localeIdentifier { return }
        let locale = Locale(identifier: localeIdentifier)
        let supported = await SpeechTranscriber.supportedLocales
        guard supported.contains(where: {
            $0.identifier(.bcp47) == locale.identifier(.bcp47)
                || $0.language.languageCode == locale.language.languageCode
        }) else {
            throw WhispyError(message: "Apple transcription does not support locale \(localeIdentifier).")
        }
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: []
        )
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        preparedLocaleID = localeIdentifier
    }

    func transcribe(samples: [Float], audioFileURL: URL, localeIdentifier: String) async throws -> String {
        try await ensureAssets(localeIdentifier: localeIdentifier)
        let locale = Locale(identifier: localeIdentifier)

        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [],       // final results only
            attributeOptions: []
        )
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        // Collect results concurrently while the analyzer consumes the file.
        let resultsTask = Task<String, Error> {
            var pieces: [String] = []
            for try await result in transcriber.results {
                pieces.append(String(result.text.characters))
            }
            return pieces.joined()
        }

        do {
            let file = try AVAudioFile(forReading: audioFileURL)
            if let lastSample = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: lastSample)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            resultsTask.cancel()
            throw error
        }

        let text = try await resultsTask.value
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
