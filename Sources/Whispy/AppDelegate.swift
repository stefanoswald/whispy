import AppKit
import SwiftUI
import AVFoundation
import Combine
import ServiceManagement

extension Notification.Name {
    static let whispyBeginHotkeyCapture = Notification.Name("WhispyBeginHotkeyCapture")
    static let whispyEndHotkeyCapture = Notification.Name("WhispyEndHotkeyCapture")
    static let whispyOpenCalibration = Notification.Name("WhispyOpenCalibration")
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    let settings = SettingsStore()
    let historyStore = HistoryStore()
    let overlay = OverlayController()
    private(set) var pipeline: PipelineController!
    private var hotkeyManager: HotkeyManager!

    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var calibrationWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []
    private var lastEngineKey = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        pipeline = PipelineController(settings: settings, history: historyStore, overlay: overlay)
        overlay.enabled = settings.s.overlayEnabled

        setUpStatusItem()
        requestPermissions()

        hotkeyManager = HotkeyManager(hotkey: settings.s.hotkey)
        hotkeyManager.onHotkeyDown = { [weak self] in self?.pipeline.hotkeyDown() }
        hotkeyManager.onHotkeyUp = { [weak self] in self?.pipeline.hotkeyUp() }
        hotkeyManager.start()

        pipeline.onStateChange = { [weak self] _ in self?.updateStatusIcon() }
        pipeline.warmUp()

        observeSettings()
        observeHotkeyCapture()
        lastEngineKey = engineKey(from: settings.s)

        // Re-register the login item on every launch: rebuilds/moves can
        // silently invalidate a previous registration.
        if settings.s.launchAtLogin, SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
        }
    }

    // MARK: - Permissions

    private func requestPermissions() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            if !granted {
                DispatchQueue.main.async {
                    self.pipeline.notify(title: "Microphone access needed",
                                         body: "Enable Whispy in System Settings > Privacy & Security > Microphone.")
                }
            }
        }
        if !TextInserter.accessibilityGranted {
            TextInserter.promptForAccessibility()
            // After a rebuild with a changed code signature, macOS silently
            // invalidates the old grant and does NOT re-prompt — the stale
            // entry has to be removed and re-added by hand. Make that loud.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.showAccessibilityAlert()
            }
        }
    }

    private func showAccessibilityAlert() {
        guard !TextInserter.accessibilityGranted else { return }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Whispy can't insert text yet"
        alert.informativeText = """
        Whispy needs Accessibility permission to paste text where your cursor is.

        If Whispy is already listed in System Settings > Privacy & Security > Accessibility, the entry is stale (this happens after rebuilds): select it, remove it with the “−” button, re-add Whispy.app with “+”, then relaunch Whispy.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn {
            openAccessibilitySettings()
        }
    }

    // MARK: - Settings observation

    private func observeSettings() {
        settings.$s
            .receive(on: DispatchQueue.main)
            .sink { [weak self] s in
                guard let self else { return }
                if self.hotkeyManager.hotkey != s.hotkey {
                    self.hotkeyManager.hotkey = s.hotkey
                }
                self.overlay.enabled = s.overlayEnabled
                let key = self.engineKey(from: s)
                if key != self.lastEngineKey {
                    self.lastEngineKey = key
                    self.pipeline.resetEngines()
                }
            }
            .store(in: &cancellables)
    }

    private func engineKey(from s: WhispySettings) -> String {
        "\(s.engine.rawValue)|\(s.whisperModel)|\(s.languageIdentifier)"
    }

    private func observeHotkeyCapture() {
        NotificationCenter.default.addObserver(forName: .whispyBeginHotkeyCapture, object: nil, queue: .main) { [weak self] _ in
            self?.hotkeyManager.stop()
        }
        NotificationCenter.default.addObserver(forName: .whispyEndHotkeyCapture, object: nil, queue: .main) { [weak self] _ in
            self?.hotkeyManager.start()
        }
        NotificationCenter.default.addObserver(forName: .whispyOpenCalibration, object: nil, queue: .main) { [weak self] _ in
            self?.openCalibration()
        }
    }

    // MARK: - Status item & menu

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let symbol: String
        switch pipeline?.state ?? .idle {
        case .idle: symbol = "mic"
        case .recording: symbol = "record.circle.fill"
        case .processing: symbol = "waveform.circle"
        }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Whispy")
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let stateTitle: String
        switch pipeline.state {
        case .idle: stateTitle = "Whispy — ready"
        case .recording: stateTitle = "Recording… (release hotkey to insert)"
        case .processing: stateTitle = "Processing…"
        }
        let stateItem = NSMenuItem(title: stateTitle, action: nil, keyEquivalent: "")
        stateItem.isEnabled = false
        menu.addItem(stateItem)

        let hotkeyInfo = NSMenuItem(title: "Hotkey: \(settings.s.hotkey.displayName)", action: nil, keyEquivalent: "")
        hotkeyInfo.isEnabled = false
        menu.addItem(hotkeyInfo)
        menu.addItem(.separator())

        let toggleTitle = pipeline.state == .recording ? "Stop & Insert" : "Start Dictation"
        menu.addItem(withTitle: toggleTitle, action: #selector(toggleDictation), keyEquivalent: "d")
        if pipeline.state == .recording {
            menu.addItem(withTitle: "Cancel Recording", action: #selector(cancelRecording), keyEquivalent: "")
        }
        menu.addItem(.separator())

        // Writing mode submenu.
        let modeItem = NSMenuItem(title: "Writing Mode", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        for mode in WritingMode.allCases {
            let item = NSMenuItem(title: mode.displayName, action: #selector(selectMode(_:)), keyEquivalent: "")
            item.representedObject = mode.rawValue
            item.state = (mode == pipeline.currentMode) ? .on : .off
            item.target = self
            modeMenu.addItem(item)
        }
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)
        menu.addItem(.separator())

        menu.addItem(withTitle: "History…", action: #selector(openHistory), keyEquivalent: "h")
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())

        if !TextInserter.accessibilityGranted {
            let warn = menu.addItem(withTitle: "⚠️ Grant Accessibility permission…",
                                    action: #selector(openAccessibilitySettings), keyEquivalent: "")
            warn.target = self
        }

        let quit = NSMenuItem(title: "Quit Whispy", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)

        for item in menu.items where item.action != nil && item.target == nil {
            item.target = self
        }
    }

    // MARK: - Actions

    @objc private func toggleDictation() {
        pipeline.toggleFromMenu()
    }

    @objc private func cancelRecording() {
        pipeline.cancelRecording()
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = WritingMode(rawValue: raw) else { return }
        pipeline.currentMode = mode
    }

    @objc private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView()
                .environmentObject(settings)
                .environmentObject(pipeline)
                .environmentObject(historyStore)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Whispy Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 620, height: 520))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func openCalibration() {
        if calibrationWindow == nil {
            let view = CalibrationView()
                .environmentObject(settings)
                .environmentObject(pipeline)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Whispy Voice Calibration"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 620, height: 640))
            window.center()
            calibrationWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        calibrationWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func openHistory() {
        if historyWindow == nil {
            let view = HistoryView()
                .environmentObject(settings)
                .environmentObject(pipeline)
                .environmentObject(historyStore)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Whispy History"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 640, height: 480))
            window.center()
            historyWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        historyWindow?.makeKeyAndOrderFront(nil)
    }
}
