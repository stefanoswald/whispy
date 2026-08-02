# Porting Whispy to Windows / Android

Notes for anyone (human or AI) converting this app to another platform. The
architecture separates portable logic from macOS-specific plumbing — roughly
half the app ports as pure logic, half needs platform equivalents.

## Portable as-is (pure logic, no macOS APIs)

| File | What it does |
|---|---|
| `CommandParser.swift` | Spoken commands ("new paragraph", "scratch that", "copy only") → text edits & directives. Regex-based; translates to any language 1:1. |
| `TextCleaner.swift` | Rule-based cleanup: filler removal, punctuation/capitalization fixes, run-on splitting, custom vocabulary correction (incl. camel-case matching). |
| `Modes.swift` | The 8 writing modes and their LLM cleanup prompts. |
| `Settings.swift` (model half) | Settings schema and tolerant JSON decoding. |
| The pipeline concept in `PipelineController.swift` | record → transcribe → parse commands → rule-clean → LLM-clean → vocab-fix → insert → history. Port the flow, not the code. |
| Prompt engineering in `AppleLLMCleaner.swift` | The rewrite-engine framing, the chat-reply/refusal detection heuristics, and output validation. These took iteration to get right — keep them. |

## Needs a platform equivalent

| macOS piece | Windows equivalent | Android equivalent |
|---|---|---|
| Global hotkey (`HotkeyManager`, NSEvent monitors) | `RegisterHotKey` / low-level keyboard hook | Not really possible system-wide; use a foreground service + notification tile, Quick Settings tile, volume-key long-press, or an IME (see below) |
| Mic capture (`AudioRecorder`, AVAudioEngine → 16 kHz mono float) | WASAPI / NAudio | AudioRecord (16 kHz mono PCM) |
| Transcription (`AppleSpeechEngine`, SpeechAnalyzer) | whisper.cpp or faster-whisper (local) | whisper.cpp (NDK) or Android SpeechRecognizer (on-device mode) |
| Transcription fallback (`WhisperEngine`, WhisperKit) | same whisper.cpp covers it | same |
| LLM cleanup (`AppleLLMCleaner`, Apple Foundation Models) | llama.cpp with a small local model (e.g. 3B), or optional user-keyed cloud API | Gemini Nano via AICore where available, llama.cpp, or optional cloud |
| Text insertion (`TextInserter`, clipboard + synthesized Cmd+V) | clipboard + `SendInput` Ctrl+V; save/restore clipboard | **Build it as an IME (keyboard app)** — `InputMethodService.currentInputConnection.commitText()`. This is the single biggest architectural difference: on Android the whole app is best structured as a voice keyboard, which also solves the hotkey and focus problems. Accessibility-service text injection is the fallback. |
| Menu bar app (`AppDelegate`, NSStatusItem) | System tray (NotifyIcon) | Foreground service notification / IME UI |
| Overlay (`OverlayPanel`, non-activating NSPanel) | Layered topmost window (WS_EX_NOACTIVATE) | Overlay permission (TYPE_APPLICATION_OVERLAY) or in-keyboard UI |
| Encrypted history (`HistoryStore` + `Keychain`, AES-GCM) | DPAPI or AES key in Windows Credential Manager | EncryptedSharedPreferences / Keystore-backed AES |
| Launch at login (SMAppService) | Run key / Startup folder | Boot receiver (for the service) |

## Hard-won lessons baked into this codebase — don't relearn them

1. **The cleanup LLM will answer the user instead of rewriting.** Dictations
   that sound like greetings or questions get chat replies ("I'm here to
   help!"). See `AppleLLMCleaner.swift`: frame the model as a rewrite engine,
   wrap the transcript in a labeled block, detect conversational replies, and
   always fall back to the rule-cleaned text — never insert an LLM refusal.
2. **Clipboard-paste is the only universal insertion method** on desktop.
   Direct-injection APIs fail in Electron apps, browsers, and Google Docs.
   Always restore the user's previous clipboard afterward, and when paste
   fails, leave the text on the clipboard and *tell the user visibly*.
3. **Permission grants go stale silently.** On macOS it's code-signature
   changes; on Windows it's UAC/elevation mismatches (SendInput can't type
   into elevated windows); on Android users revoke mic/overlay permissions.
   Surface broken permissions loudly at launch — silent failure here was the
   single most frustrating bug during development.
4. **Debounce accidental taps** (recordings under ~0.35 s are discarded) and
   never block on the LLM — 15 s timeout, then use the rules result.
5. **Custom vocabulary needs fuzzy joining**, not exact match: users speak
   "magic trick guy" for "MagicTrickGuy". See `Vocabulary.correct` — split
   terms on spaces/hyphens/camel-case and match case-insensitively across
   flexible separators.
