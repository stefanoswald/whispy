import Foundation

/// Common interface for the transcription backends.
protocol TranscriptionEngine: AnyObject {
    /// Human-readable name for status/errors.
    var name: String { get }

    /// One-time setup (asset/model download and load). Called once, off the
    /// main thread, before the first transcription. Safe to call again.
    func prepare() async throws

    /// Transcribes a finished recording.
    /// - Parameters:
    ///   - samples: mono 16 kHz Float32 audio.
    ///   - audioFileURL: the same audio as a WAV file on disk.
    ///   - localeIdentifier: e.g. "en-US".
    func transcribe(samples: [Float], audioFileURL: URL, localeIdentifier: String) async throws -> String
}

struct WhispyError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
