import SwiftUI

final class CalibrationModel: ObservableObject {
    enum Phase: Equatable { case ready, recording, analyzing, done, failed(String) }

    @Published var phase: Phase = .ready
    @Published var analysis: Calibration.Analysis?
    @Published var accepted: Set<UUID> = []
    @Published var saved = false

    var terms: [String] = []
}

/// Read the script, Whispy listens, then it shows how accurately it heard
/// you and which vocabulary terms it mangled — save those as corrections.
struct CalibrationView: View {
    @EnvironmentObject var settings: SettingsStore
    @EnvironmentObject var pipeline: PipelineController
    @StateObject private var model = CalibrationModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Voice Calibration")
                .font(.title2.weight(.semibold))
            Text("Read the script below at your normal pace. Whispy compares what it heard to what you said, scores its accuracy, and learns how to fix the words it gets wrong for your voice. (This teaches Whispy to repair mishearings — it can't retrain the speech model itself.)")
                .font(.callout)
                .foregroundStyle(.secondary)

            ScrollView {
                Text(Calibration.script(terms: currentTerms))
                    .font(.system(size: 15))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: 190)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))

            HStack {
                switch model.phase {
                case .ready, .done, .failed:
                    Button("Start recording") { start() }
                        .keyboardShortcut(.defaultAction)
                case .recording:
                    Button("Stop & analyze") { stop() }
                        .keyboardShortcut(.defaultAction)
                    Text("● Listening…").foregroundStyle(.red)
                case .analyzing:
                    ProgressView().controlSize(.small)
                    Text("Transcribing…")
                }
                Spacer()
                if case .failed(let message) = model.phase {
                    Text(message).foregroundStyle(.orange).font(.caption)
                }
            }

            if let analysis = model.analysis {
                Divider()
                resultsView(analysis)
            }
        }
        .padding(16)
        .frame(width: 620, height: 640)
        .onAppear { model.terms = currentTerms }
    }

    private var currentTerms: [String] {
        Array(settings.s.vocabulary.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .prefix(Calibration.maxTerms))
    }

    @ViewBuilder
    private func resultsView(_ analysis: Calibration.Analysis) -> some View {
        let percent = Int((analysis.accuracy * 100).rounded())
        HStack {
            Text("Recognition accuracy on the passage: \(percent)%")
                .font(.headline)
            Spacer()
        }
        if percent < 90 {
            Text("Below 90% usually means a noisy mic or a small model. Try a quieter room, a closer microphone, or a larger model in Settings > Transcription.")
                .font(.caption).foregroundStyle(.orange)
        }

        if analysis.suggestions.isEmpty {
            Text(analysis.missed.isEmpty
                 ? "Every vocabulary term was heard correctly — nothing to fix."
                 : "No mishearings to fix. \(analysis.missed.count) line(s) weren't found — read every \"Number N\" line and try again if needed.")
                .font(.callout)
        } else {
            Text("Whispy misheard these terms. Check the ones to fix automatically from now on:")
                .font(.callout)
            List(analysis.suggestions) { result in
                Toggle(isOn: Binding(
                    get: { model.accepted.contains(result.id) },
                    set: { on in
                        if on { model.accepted.insert(result.id) } else { model.accepted.remove(result.id) }
                    }
                )) {
                    HStack {
                        Text("“\(result.heard)”").foregroundStyle(.secondary)
                        Image(systemName: "arrow.right")
                        Text(result.term).fontWeight(.medium)
                    }
                }
            }
            .frame(minHeight: 120)
            HStack {
                Spacer()
                if model.saved {
                    Text("Saved").foregroundStyle(.green)
                }
                Button("Save corrections") { save(analysis) }
                    .disabled(model.accepted.isEmpty)
            }
        }
    }

    private func start() {
        model.terms = currentTerms
        model.analysis = nil
        model.accepted = []
        model.saved = false
        do {
            try pipeline.beginCalibrationRecording()
            model.phase = .recording
        } catch {
            model.phase = .failed(error.localizedDescription)
        }
    }

    private func stop() {
        let samples = pipeline.endCalibrationRecording()
        model.phase = .analyzing
        let terms = model.terms
        Task {
            do {
                let transcript = try await pipeline.transcribeRaw(samples: samples)
                let analysis = Calibration.analyze(transcript: transcript, terms: terms)
                await MainActor.run {
                    model.analysis = analysis
                    model.accepted = Set(analysis.suggestions.map { $0.id })
                    model.phase = .done
                }
            } catch {
                await MainActor.run { model.phase = .failed(error.localizedDescription) }
            }
        }
    }

    private func save(_ analysis: Calibration.Analysis) {
        for result in analysis.suggestions where model.accepted.contains(result.id) {
            let exists = settings.s.corrections.contains {
                Calibration.normalize($0.heard) == Calibration.normalize(result.heard)
            }
            if !exists {
                settings.s.corrections.append(Correction(heard: result.heard, replacement: result.term))
            }
        }
        model.saved = true
    }
}
