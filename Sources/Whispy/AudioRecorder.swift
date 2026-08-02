import AVFoundation
import AudioToolbox

/// Captures microphone audio while active and exposes it as mono, 16 kHz
/// Float32 samples — a format both WhisperKit and AVAudioFile handle well.
final class AudioRecorder {
    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    private var samples: [Float] = []
    private let lock = NSLock()
    private let targetSampleRate: Double = 16000
    private(set) var isRecording = false

    /// Starts capture. `deviceUID` selects a specific input; nil = system default.
    func start(deviceUID: String?) throws {
        samples.removeAll()
        let engine = AVAudioEngine()
        self.engine = engine
        let inputNode = engine.inputNode

        // Select a specific input device if configured.
        if let uid = deviceUID, var deviceID = AudioDevices.deviceID(forUID: uid),
           let audioUnit = inputNode.audioUnit {
            AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &deviceID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
        }

        let inputFormat = inputNode.inputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else {
            throw NSError(domain: "Whispy.AudioRecorder", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No usable microphone input (check Microphone permission)."])
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetSampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw NSError(domain: "Whispy.AudioRecorder", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Could not create target audio format."])
        }

        converter = AVAudioConverter(from: inputFormat, to: targetFormat)

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            self?.process(buffer: buffer, targetFormat: targetFormat)
        }

        engine.prepare()
        try engine.start()
        isRecording = true
    }

    private func process(buffer: AVAudioPCMBuffer, targetFormat: AVAudioFormat) {
        guard let converter else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var err: NSError?
        let inputBlock: AVAudioConverterInputBlock = { _, outStatus in
            outStatus.pointee = .haveData
            return buffer
        }
        converter.convert(to: out, error: &err, withInputFrom: inputBlock)
        guard err == nil, let channel = out.floatChannelData else { return }

        let frames = Int(out.frameLength)
        lock.lock()
        samples.append(contentsOf: UnsafeBufferPointer(start: channel[0], count: frames))
        lock.unlock()
    }

    /// Stops capture and returns everything recorded since `start()`.
    @discardableResult
    func stop() -> [Float] {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        converter = nil
        isRecording = false
        lock.lock()
        defer { lock.unlock() }
        return samples
    }

    var duration: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return Double(samples.count) / targetSampleRate
    }

    /// Writes samples to a mono 16 kHz Float32 WAV file (used by the Apple engine).
    static func writeWAV(samples: [Float], to url: URL) throws {
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false
        ) else {
            throw NSError(domain: "Whispy.AudioRecorder", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "Could not create WAV format."])
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
            throw NSError(domain: "Whispy.AudioRecorder", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "Could not allocate audio buffer."])
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress, let dst = buffer.floatChannelData?[0] {
                dst.update(from: base, count: samples.count)
            }
        }
        try file.write(from: buffer)
    }
}
