import Foundation
import WhisperKit

/// Local Whisper transcription via WhisperKit (CoreML, Apple Silicon
/// accelerated). Model weights download from Hugging Face on first use of
/// this engine, then everything is offline.
final class WhisperEngine: TranscriptionEngine {
    let name = "WhisperKit"
    private var kit: WhisperKit?
    private let modelName: String

    init(modelName: String) {
        self.modelName = modelName
    }

    func prepare() async throws {
        if kit != nil { return }
        kit = try await WhisperKit(WhisperKitConfig(model: modelName))
    }

    func transcribe(samples: [Float], audioFileURL: URL, localeIdentifier: String) async throws -> String {
        try await prepare()
        guard let kit else {
            throw WhispyError(message: "WhisperKit model failed to load.")
        }
        let results = try await kit.transcribe(audioArray: samples)
        return results.map { $0.text }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
