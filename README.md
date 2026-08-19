# Whispy

Local push-to-talk dictation for macOS — a full Wispr Flow replacement. Hold a hotkey, speak, release: clean, polished text appears in whatever app you're using. Everything runs on your Mac. No account, no subscription, no telemetry.

## Requirements

- macOS 26 (Tahoe), Apple Silicon
- Xcode Command Line Tools: `xcode-select --install` (full Xcode not needed)
- For the best cleanup quality: Apple Intelligence enabled (System Settings > Apple Intelligence & Siri). Whispy falls back to fast rule-based cleanup when it's off.

## Build

```
cd "Whispy (1)"
chmod +x build.sh
./build.sh
```

This produces `Whispy.app`. First build downloads WhisperKit's Swift dependencies (one-time, a few minutes).

### Stable code signing (recommended, one-time)

macOS ties Accessibility permission to the app's code signature. Ad-hoc signing changes on every rebuild and silently revokes your grants. To avoid re-granting after each build:

1. Open **Keychain Access** → menu **Keychain Access > Certificate Assistant > Create a Certificate…**
2. Name: `Whispy Local Signing` · Identity Type: **Self Signed Root** · Certificate Type: **Code Signing** → Create.
3. In Keychain Access, double-click the certificate → **Trust** → set **Code Signing** to **Always Trust**.

`build.sh` detects and uses it automatically from then on.

## Install & first run

1. Drag `Whispy.app` to `/Applications` and launch it. A mic icon appears in the menu bar.
2. Grant the permission prompts (System Settings > Privacy & Security if they don't appear):
   - **Microphone** — to hear you.
   - **Accessibility** — to detect the hotkey system-wide and paste text. **Restart Whispy after granting this one.**
3. First dictation with the Apple engine may trigger a one-time system download of speech assets.

## Use

Hold **Left ⌘ + Left ⌃** (default), speak, release. Text is cleaned up and pasted at your cursor — Messages, Slack, Chrome, Google Docs, ChatGPT, Cursor, VS Code, anywhere.

- **Push-to-talk or toggle**: choose in Settings > General.
- **Change the hotkey**: Settings > General > Change… (modifier chords like Right ⌥, or keys like F19).
- **Writing modes**: menu bar icon > Writing Mode — Raw Transcript, Clean Text, Friendly Message, Professional Email, Social Caption, Idea Capture, Prompt Mode, Code/Technical. Or say "turn this into an email" / "turn this into a prompt" while dictating.

### Voice commands

"new paragraph", "new line", "bullet point", "numbered list", "comma", "period", "question mark", "scratch that", "delete that", "delete last sentence", "make that shorter", "make that professional", "make that casual", "turn this into an email", "turn this into a prompt", "copy only", "do not insert".

A dictation consisting only of "scratch that" deletes the text from your previous dictation.

### Custom vocabulary

Settings > Vocabulary. Pre-seeded with your names and terms (Stefan Oswald, The Magic Mansion, MagicTrickGuy, Oscorp, Energy for Energy, Fable 5, Hermes, OpenClaw, Codex, Top Hat, Lygia, and common magic vocabulary). Terms are fixed in transcripts case-insensitively and passed to the cleanup model.

### History

Menu bar > History…: search, copy, re-insert, or re-run cleanup in another mode. Stored AES-256-encrypted at `~/Library/Application Support/Whispy/` (key in an owner-only local file — the login keychain prompted for a password on every launch of a self-signed build). Disable entirely in Settings > History.

## Architecture

| File | Role |
|---|---|
| `AppDelegate.swift` | Menu bar UI, permissions, wiring |
| `HotkeyManager.swift` | Global hotkey (modifier chords via device-dependent flag bits, or regular keys) |
| `AudioRecorder.swift` / `AudioDevices.swift` | 16 kHz mono capture, mic selection |
| `AppleSpeechEngine.swift` | SpeechAnalyzer/SpeechTranscriber (primary, macOS 26) |
| `WhisperEngine.swift` | WhisperKit fallback/alternative |
| `CommandParser.swift` | Spoken commands → text edits & directives |
| `TextCleaner.swift` | Rule-based cleanup + custom vocabulary correction |
| `AppleLLMCleaner.swift` | On-device Foundation Models cleanup per writing mode |
| `TextInserter.swift` | App-aware clipboard paste, clipboard restore, backspace-undo |
| `PipelineController.swift` | Orchestrates record → transcribe → clean → insert |
| `HistoryStore.swift` / `Keychain.swift` | Encrypted local history |
| `SettingsView.swift` / `HistoryView.swift` / `OverlayPanel.swift` | UI |

## Troubleshooting

- **Hotkey does nothing / text doesn't paste** → Accessibility permission missing or stale. System Settings > Privacy & Security > Accessibility: remove Whispy with "−", re-add `/Applications/Whispy.app`, relaunch.
- **"Transcription failed" with the Apple engine** → switch Settings > Transcription to WhisperKit (downloads a model once), or check the speech asset download finished (retry after a minute).
- **Cleanup feels too basic** → Apple Intelligence is probably off; Settings > Cleanup shows its status.
- **Nothing recorded** → check Settings > General > Microphone selection and the Microphone permission.
- **Enter is pressed in Slack/Messages when you don't want it** → Settings > General > "Press Enter automatically in chat apps" (off by default).

## Honest caveat

This code was written in a sandboxed Linux environment without a Mac to compile on. The APIs used (SpeechAnalyzer, FoundationModels, WhisperKit) are current as of writing, but a first build may surface a compiler error or two — paste the exact error back to me and I'll fix it.
