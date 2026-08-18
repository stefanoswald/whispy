import AppKit
import SwiftUI

/// Floating status pill shown near the bottom of the screen while Whispy is
/// recording / transcribing / inserting. Non-activating: it never steals
/// focus from the app you're dictating into.
final class OverlayController: ObservableObject {
    enum OverlayState: Equatable {
        case hidden
        case recording
        case transcribing
        case cleaning
        case inserting
        case notice(String)

        var label: String {
            switch self {
            case .hidden: return ""
            case .recording: return "Listening…"
            case .transcribing: return "Transcribing…"
            case .cleaning: return "Cleaning up…"
            case .inserting: return "Inserting…"
            case .notice(let msg): return msg
            }
        }

        var symbol: String {
            switch self {
            case .hidden: return ""
            case .recording: return "mic.fill"
            case .transcribing: return "waveform"
            case .cleaning: return "sparkles"
            case .inserting: return "text.cursor"
            case .notice: return "info.circle"
            }
        }

        var isRecording: Bool { self == .recording }
    }

    @Published var state: OverlayState = .hidden

    private var panel: NSPanel?
    var enabled = true

    func show(_ state: OverlayState) {
        DispatchQueue.main.async {
            self.state = state
            guard self.enabled, state != .hidden else {
                self.panel?.orderOut(nil)
                return
            }
            self.ensurePanel().orderFrontRegardless()
        }
    }

    func hide(after delay: TimeInterval = 0) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            self.state = .hidden
            self.panel?.orderOut(nil)
        }
    }

    /// Hides after a short delay — but gives `.notice` messages (errors,
    /// "copied instead" hints) longer on screen, and never hides a state
    /// that changed after this was scheduled (e.g. a new recording started).
    func autoHide() {
        DispatchQueue.main.async {
            let current = self.state
            let delay: TimeInterval
            if case .notice = current { delay = 3.0 } else { delay = 0.6 }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard self.state == current else { return }
                self.state = .hidden
                self.panel?.orderOut(nil)
            }
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: OverlayView(controller: self))

        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            let x = frame.midX - 110
            let y = frame.minY + 96
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        self.panel = panel
        return panel
    }
}

private final class PulseModel: ObservableObject {
    @Published var on = false
}

private struct OverlayView: View {
    @ObservedObject var controller: OverlayController
    @StateObject private var pulse = PulseModel()

    var body: some View {
        HStack(spacing: 8) {
            if controller.state != .hidden {
                Image(systemName: controller.state.symbol)
                    .foregroundStyle(controller.state.isRecording ? .red : .white)
                    .scaleEffect(controller.state.isRecording && pulse.on ? 1.2 : 1.0)
                    .animation(
                        controller.state.isRecording
                            ? .easeInOut(duration: 0.6).repeatForever(autoreverses: true)
                            : .default,
                        value: pulse.on
                    )
                Text(controller.state.label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule().fill(Color.black.opacity(0.78))
        )
        .frame(maxWidth: 220)
        .onAppear { pulse.on = true }
    }
}
