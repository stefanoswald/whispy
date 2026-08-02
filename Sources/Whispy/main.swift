import AppKit

// Whispy — local push-to-talk dictation for macOS.
// Runs as a background "accessory" app: no Dock icon, only a menu bar item.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
