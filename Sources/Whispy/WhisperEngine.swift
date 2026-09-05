import Foundation
import WhisperKit

/// Local Whisper transcription via WhisperKit (CoreML, Apple Silicon
/// accelerated). Model weights download from Hugging Face on first use of
/// this engine, then everything is offline.
final class WhisperEngine: TranscriptionEngine {
    let name = "WhisperKit"
    private var kit: WhisperKit?
    private let modelName: String

    /// Vocabulary priming: Whisper conditions on a text prompt, so listing
    /// the user's terms biases it toward their spellings ("ElevenLabs"
    /// instead of "11 Labs"). Set by the pipeline before each transcription.
    var vocabularyPrompt: String = ""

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
        var options = DecodingOptions()
        if !vocabularyPrompt.isEmpty, let tokenizer = kit.tokenizer {
            // Encode without special tokens; Whisper prompts conventionally start with a space.
            let tokens = tokenizer.encode(text: " " + vocabularyPrompt)
                .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
            if !tokens.isEmpty {
                options.promptTokens = tokens
                options.usePrefillPrompt = true
            }
        }
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        return results.map { $0.text }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
