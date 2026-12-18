# Whispy

## Working with Stefan
- Stefan Oswald is a magician and creator (MagicTrickGuy). He is not a Swift developer. Do the work, then report the result in a few plain sentences.
- Writing rules for replies: semi-formal, short sentences, eighth-grade words. Never use em dashes. No semicolons.
- He wants local-first tools with no account, no subscription and no telemetry. Keep Whispy that way. No cloud calls, no Ollama.
- Commit and push finished work to GitHub. His Macs' internal drives are small, so nothing should live only on a Mac. Build output (`.build`, `Whispy.app`) stays out of git.

## What Whispy is
- A local push-to-talk dictation app for macOS that replaces Wispr Flow. Hold a hotkey, speak, release, and clean text is pasted where the cursor is.
- Swift package, about 3,600 lines, in `Sources/Whispy`. Menu bar app. macOS 26 (Tahoe) on Apple Silicon only.
- Speech: Apple SpeechAnalyzer first, WhisperKit as the fallback.
- Cleanup: rules first, then Apple Intelligence on-device Foundation Models. It falls back to rules only when Apple Intelligence is off.
- Default hotkey: Left Command + Left Control, push-to-talk. Stefan triggers it with Logitech mouse buttons 4 and 5, through a CGEventTap that swallows those buttons.
- `README.md` covers features. `PORTING.md` covers the Windows and Android plans.

## Build
- `./build.sh` builds `Whispy.app` with the Xcode Command Line Tools. Full Xcode is not needed and Stefan does not use it.
- Install by moving `Whispy.app` to `/Applications`. Keep only one copy on the Mac. Two copies confuse macOS permissions.
- Signing: `build.sh` signs with "Whispy Local Signing", or falls back to "WhisperPTT Local Signing". That certificate lives in the keychain of the Mac where it was made. On a Mac without it, the build warns, and the README explains how to make one.

## Rules learned the hard way
1. Do not use `@State` or `@Binding` in SwiftUI. Stefan's Command Line Tools lack the SwiftUIMacros plugin the newer SDK needs. Use `@StateObject` view models.
2. Never store keys in the login keychain. Self-signed builds change their code hash on every rebuild, which causes password prompts on every launch. The history key is an owner-only file (`HistoryKey`).
3. LLM cleanup is chunked (about 160 words), filtered for vocabulary, and checked for overlap with the input. The model once echoed its own instructions on long dictations. Keep these guards.
4. Speech models can't be retrained by reading a passage. Voice Calibration learns repair rules (heard to meant) instead. Say so if Stefan asks.

## If Stefan says text is not being placed after a rebuild
This is almost always macOS permissions, not the code. A changed signature silently drops the Accessibility grant, paste fails with no error, and macOS does not ask again. Before touching the insertion code:
1. Look for the warning item in Whispy's menu or the launch alert.
2. In System Settings > Privacy & Security > Accessibility, remove Whispy, add it back, then relaunch.
3. Make sure only one copy exists, in `/Applications`.
4. Turning the switch off and on is not enough. On Dec 18, 2026 that did not help, and a reset did. With Stefan's OK, quit Whispy, run `tccutil reset Accessibility com.stefanoswald.whispy`, and open it again. Stefan then turns the switch on and relaunches once more.

The "Couldn't paste" notice shows only when `AXIsProcessTrusted()` is false, so it always means this permission. Before replacing the installed copy, compare signatures with `codesign -dvv`. If they differ, warn Stefan that the permission will need a reset.

## If the mouse button also does something in other apps
Whispy blocks the button with a CGEventTap. Without Accessibility permission it can only listen, so the click also reaches the app underneath (Claude seemed to jump to its Settings page). Since Dec 18, 2026, `HotkeyManager` checks every 2 seconds and turns the block on once permission arrives. If it happens again, check `CGGetEventTapList` for an enabled tap owned by Whispy, then relaunch Whispy.

## If the build hangs at signing
`codesign` may be waiting on a macOS password window for the signing key. Stefan has to approve it himself.

## Status
- Last change (Sep 5, 2026): corrections table, number-word matching ("11 labs" to ElevenLabs), Whisper prompt priming, and the Voice Calibration window. Built with no errors and installed on Dec 18, 2026, signed with "Whispy Local Signing". Stefan confirmed pasting works. The Voice Calibration window has not been tested yet.
- Custom vocabulary is seeded with Stefan's names and terms: Stefan Oswald, The Magic Mansion, MagicTrickGuy, Oscorp, Energy for Energy, Fable 5, Hermes, OpenClaw, Codex, Top Hat, Lygia, and magic words like sleight of hand, double lift and mentalism.
- The repo is public on GitHub. Never commit dictation history, keys or private vocabulary.
- Windows port: a separate repo, `stefanoswald/whispy-windows` (C#, .NET 8, WinForms, Whisper.net). Stefan builds it with `build.bat` on his Windows PC. Android comes later as a voice keyboard. The iPhone version was skipped because iOS keyboards can't use the mic.
