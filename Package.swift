// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Whispy",
    platforms: [
        // macOS 26 (Tahoe): required for SpeechAnalyzer/SpeechTranscriber and
        // the on-device Foundation Models used for text cleanup.
        .macOS("26.0")
    ],
    dependencies: [
        // Local Whisper (CoreML) fallback engine. Downloaded once at build time.
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.9.0")
    ],
    targets: [
        .executableTarget(
            name: "Whispy",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit")
            ],
            path: "Sources/Whispy"
        )
    ]
)
