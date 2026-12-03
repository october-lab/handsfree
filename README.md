# Handsfree

An on-device dictation and meeting-notes app for the Mac menu bar.

- **Dictate anywhere:** double-tap **Right Option** to start, tap once to stop, **Esc** to cancel. What you
  said is cleaned up and pasted at your cursor, in any app.
- **Meeting notes:** records your mic ("Me") and the call's audio ("Others"), shows a live transcript, and
  writes a summary with decisions and action items when you stop.
- **Private by design:** speech recognition and the language model both run on the Mac. No account, no
  server, no network calls. Audio is never saved.

Requirements: macOS 26 or later, Apple silicon. Smart cleanup and meeting summaries need Apple Intelligence
turned on; without it the app still works with rule-based cleanup and transcript-only meetings.

---

## Contents

- [Run it](#run-it)
- [Architecture](#architecture)
  - [Big picture](#big-picture)
  - [Dictation flow](#dictation-flow)
  - [Cleanup pipeline (CleanupKit)](#cleanup-pipeline-cleanupkit)
  - [Meeting notes](#meeting-notes)
  - [UI](#ui)
  - [Data and privacy](#data-and-privacy)
  - [Source map](#source-map)
- [Release a signed DMG](#release-a-signed-dmg)
- [Project rules](#project-rules)

---

## Run it

1. Install **Xcode 26** or later.
2. Clone and open the project:

   ```sh
   git clone https://github.com/october-lab/handsfree.git
   cd handsfree
   open handsfree.xcodeproj
   ```

3. Pick the **handsfree** scheme and **My Mac**, then press **⌘R**.
   To build from Terminal instead:

   ```sh
   export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
   xcodebuild -project handsfree.xcodeproj -scheme handsfree -configuration Debug build
   ```

4. The app lives in the **menu bar** (it has no Dock icon). On first launch a setup window walks through:
   - **Microphone**, to hear you.
   - **Accessibility**, to paste at your cursor and to watch the trigger key. No Input Monitoring grant is
     needed.
   - **Speech model**, a one-time download of Apple's on-device recogniser for your language.
5. Double-tap Right Option in any text field and speak. Tap it again to stop.

Meeting notes ask for **Screen & System Audio Recording** the first time you start one, so they can hear the
other people on the call. macOS applies that permission after the app reopens.

**Tips when developing**

- Only run one copy of the app at a time. Two copies both react to the trigger key. Quit any exported or
  installed copy before pressing ⌘R.
- When code signing changes, macOS may forget the Accessibility grant. Remove Handsfree in System Settings →
  Privacy & Security → Accessibility, then add it again.
- Debug builds show how the last dictation was handled (recogniser, flags, model outcome, timing) at the
  bottom of Settings.
- To start from a clean build, delete the derived data:
  `rm -rf ~/Library/Developer/Xcode/DerivedData/handsfree-*`

---

## Architecture

### Big picture

```
┌──────────────────────────── handsfree (app target, AppKit + SwiftUI) ─────────────────────────────┐
│                                                                                                    │
│  HotkeyMonitor ──taps──▶ SessionController ◀── menu bar / main window / HUD buttons                │
│   (CGEventTap)            (state machine)                                                          │
│                              │   │   │   │                                                         │
│            ┌─────────────────┘   │   │   └──────────────────┐                                      │
│            ▼                     ▼   ▼                      ▼                                      │
│      AudioCapture ──buffers──▶ AppleSpeechEngine      ContextProvider        HUDController         │
│      (AVAudioEngine)          (SpeechAnalyzer)        (frontmost app)        (floating pill)       │
│                                     │ raw text            │ mode                                   │
│                                     ▼                     ▼                                        │
│                        ┌──────────── CleanupKit (Swift package) ────────────┐                      │
│                        │  RuleCleaner → OutputGuard ← FoundationModelsCleaner│                      │
│                        │  TextCleanup (pipeline) → FinalFormatter            │                      │
│                        └─────────────────────────────────────────────────────┘                     │
│                                     │ clean text                                                   │
│                                     ▼                                                              │
│                               TextInserter ──⌘V──▶ app under the cursor                            │
│                                     │                                                              │
│                                     ▼                                                              │
│                               HistoryStore (optional)                                              │
│                                                                                                    │
│  MeetingRecorder ─┬─ AudioCapture (Me)      ─▶ MeetingTranscriber ─┐                               │
│                   └─ SystemAudioCapture (Others) ─▶ MeetingTranscriber ─┴─▶ MeetingStore (SwiftData) │
│                                                                       └─▶ MeetingSummarizer         │
└────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

The code is split in two:

| Part | What it holds | Depends on |
|---|---|---|
| **`CleanupKit/`**, a local Swift package | `CleanupKit`: every text rule, the output guard, the pipeline and formatter. Pure Swift with no Apple-framework imports, so it is fast and easy to test. `CleanupAI`: the Foundation Models cleaner behind the `TextAICleaner` protocol. | `CleanupAI` → `CleanupKit` → nothing |
| **`handsfree/`**, the app target | Hotkey, audio, speech, insertion, HUD, meeting notes, windows and settings. | Speech, AVFoundation, ScreenCaptureKit, FoundationModels, SwiftData, EventKit, AppKit, SwiftUI |

Build settings: Swift 6 with strict concurrency, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` (UI-facing types
are main-actor by default; audio-thread types are marked `nonisolated`). Hardened Runtime on, App Sandbox off,
because pasting into other apps needs Accessibility.

### Dictation flow

`SessionController` (`Core/SessionController.swift`) owns the state machine and is the only thing that starts
or stops the other modules.

```
         double-tap                 tap / Done / max duration
  idle ─────────────▶ listening ─────────────────────────────▶ processing ──▶ inserting ──▶ idle
   ▲                     │ Esc                                    │ Esc
   └─────────────────────┴────────────────────────────────────────┘
```

1. **Trigger:** `HotkeyMonitor` installs a `CGEventTap` that listens to `flagsChanged` and key-down events in
   every app. `TapGestureDetector` turns raw key transitions into a *clean tap*: the trigger key goes down and
   up with nothing else pressed and only a short hold, so shortcuts like ⌥← never count. Two clean taps inside
   the double-tap window start a session. Right Option, Right Command, Right Shift or Fn can be the trigger.
   Esc cancels. ⌃⌘V pastes the last dictation again.
2. **Start:** `ContextProvider` reads the frontmost app's bundle ID and picks a mode from
   `ContextMode.bundleTable`. `AppleSpeechEngine` starts a `SpeechAnalyzer` session with
   `DictationTranscriber`, falling back to `SpeechTranscriber`. `AudioCapture` runs `AVAudioEngine`, converts
   each mic buffer to the analyzer's format, and sends a 0–1 level to the HUD waveform. The model is
   prewarmed at the same time, so it is ready when you stop.
3. **Listening:** the HUD pill shows the live words (optional) and the waveform. Recording stops by itself
   after the "Stop automatically after" limit.
4. **Stop:** the audio stops, the analyzer finishes, and the raw text goes through `TextCleanup.clean`
   (below). The HUD shows "Cleaning up…" with a **Paste now** button. If you press it, the rule-only result
   is pasted straight away, which takes no time.
5. **Insert:** `TextInserter` saves the clipboard, puts the text on it (marked transient, so clipboard
   managers skip it), posts ⌘V, then restores the old clipboard 300 ms later, unless something else wrote to
   it meanwhile. With no Accessibility permission, or a password field focused (secure input), the text is
   only copied and the HUD says so.
6. **After:** the text is added to `HistoryStore` if "Keep history" is on, and a `DictationLog` (counts and
   timings only, never words) is kept for the debug panel.

Each session has an ID. Every async step checks it, so a late result from a cancelled session can never be
pasted.

### Cleanup pipeline (CleanupKit)

`TextCleanup.clean(raw, config:, ai:)` runs once per dictation, after the stop tap:

```
raw text
  │
  ▼
RuleCleaner (instant, always)
  spoken commands → fillers → dangling stops → repeats → self-corrections
  → emails/links/handles → numbers/times/dates/money → capitals → phrase punctuation
  → questions → tidy → personal dictionary
  │
  ├── code mode, Light/Raw mode, no model, or under 4 words ─────────────────────────┐
  ▼                                                                                  │
FoundationModelsCleaner (Smart mode)                                                 │
  whole text in one call (split into ~1000-word parts if very long),                 │
  greedy sampling, tone hint from the app, timeout 2 s + 60 ms/word                  │
  │                                                                                  │
  ▼                                                                                  │
OutputGuard: reject and keep the rule text if the model                              │
  dropped a number/URL/email/@handle/name, added content words, changed length       │
  > 40% without a reason, reordered, lost a question, or returned nothing             │
  │                                                                                  │
  ▼                                                                                  ▼
FinalFormatter: list bullets, final full stop (not in code mode or short chat lines) ──▶ text
```

**Rules** (`CleanupKit/Sources/CleanupKit/Rules/`). Each one is a small type working on `Token`s: a word with
its punctuation split off, or a line break.

| Rule | Example |
|---|---|
| `SpokenCommandRule` | "hello comma how are you question mark" → "Hello, how are you?" Not when it's a noun: "a comma separated list" is left as words. |
| `FillerRule` | Removes "um", "uh", "er", "erm", "hmm", "mm". Never "like" or "so". |
| `DanglingStopRule` | "The meeting is on. Tuesday." → "The meeting is on Tuesday." |
| `RepeatRule` | "I want to I want to go" → "I want to go". Longest phrase first. Allowlist: "very very", "bye bye"…; never numbers. |
| `SelfCorrectionRule` | "Tuesday no wait Wednesday" → "Wednesday". Unclear cases are left alone and flagged for the model. |
| `WebRule` | "sam at samwen dot com" → sam@samwen.com |
| `NumberRule` + `NumberParser` | "three thirty" → 3:30, money, dates, units, phone numbers. One to nine stay words unless clearly a figure. |
| `CapitalisationRule` | Brands, acronyms, weekdays, months. Ambiguous words ("zoom", "slack") need a clue from their neighbours. |
| `PhraseRule` | "no that's fine" → "No, that's fine". |
| `QuestionRule` | "can we…", "do you…" → ends with "?". Word order is never touched. |
| `TidyRule` | Sentence capitals, "I", spacing. |
| `DictionaryRule` | Your replacements from the Dictionary screen. |
| `CodeSymbolRule` | Code mode only: "open paren" → `(`, "camel case user name" → `userName`. |

**Modes**

| Setting | Effect |
|---|---|
| **Smart** | Rules, then the model. |
| **Light** | Rules only. |
| **Raw** | Spoken commands only. |

| App context (`ContextTable.swift`) | Behaviour |
|---|---|
| Code editors and terminals (Xcode, VS Code, Cursor, Terminal, iTerm, Warp, Zed, JetBrains…) | Code symbols, no model, no added capitals or full stop. |
| Writing (Mail, Notes, Pages, Word…) | Slightly formal tone hint. |
| Chat (Slack, Messages, WhatsApp, Discord, Telegram) | Casual, change as little as possible, no full stop on short lines. |
| Everything else | Standard. |

Golden rule: **never change the user's meaning.** When a rule or the model is unsure, the words stay as
spoken.

### Meeting notes

| Piece | Role |
|---|---|
| `MeetingRecorder` | Runs a session: phases `idle → needsSystemAudio → starting → recording → finishing`. Holds the live lines, My notes, title, pause state and levels. |
| `AudioCapture` (Me) + `SystemAudioCapture` (Others) | Mic via AVAudioEngine; call audio via ScreenCaptureKit (our own sounds excluded). An `AudioGate` drops buffers while paused. |
| `MeetingTranscriber` | One `SpeechTranscriber` stream per source, with audio time ranges, so lines get timestamps and a **Me / Others** label. No speaker diarization. |
| `MeetingStore` | SwiftData `Meeting` model. A draft is saved when recording starts and autosaved every 10 s, so a crash keeps what was said. |
| `MeetingSummarizer` | On stop: cuts the transcript into ~5-minute chunks (`MeetingText.chunks`) to fit the ~4K-token context, summarises each, then combines them with guided generation (`@Generable`) into title, summary bullets, decisions and action items with owners. My notes are treated as the priority. Without Apple Intelligence, only the transcript is saved and the app says so. |
| `MeetingAsk` | "Ask about this meeting…": answers from the summary plus the best-matching transcript chunks, or says "Not mentioned in this meeting." |
| `CalendarWatcher` | Optional (EventKit). Names a new meeting after the current event; a minute before an event with a video link, posts a "starting — start notes?" notification. |

### UI

| Surface | File | Notes |
|---|---|---|
| Menu bar icon + popover | `StatusBarController`, `MenuPopoverView` | Borderless non-activating panel with Liquid Glass tiles: Dictate, Note taker, last dictation, Open / Paste last / Settings / Quit. The icon turns red while recording. |
| HUD pill | `HUDController`, `HUDView` | Non-activating floating panel above the Dock, so focus stays in your app. States: listening, cleaning up, inserted, copied, error. |
| Main window | `MainWindow` | `NavigationSplitView`: Home, Meeting notes, Dictionary, Settings. The sidebar always has **Dictate** and **Take meeting notes**, plus a live card with timer, Pause and Stop while a meeting records. |
| Meeting screens | `MeetingsView`, `MeetingLiveView`, `AskBox` | List; recording view (notes + live transcript inspector); detail (Summary/Transcript + action items inspector, Copy as Markdown, Export .md). |
| Settings | `SettingsView` | Grouped form: Dictation, Cleanup, General, Permissions, About. |
| Onboarding | `OnboardingView` | 560 pt window, three steps, Continue enabled when all are done. |
| Theme | `Theme` | Colours and the yellow button style. Yellow is the accent only; text on yellow is always ink. |

The app is an `LSUIElement` (menu bar only). `AppDelegate` sets everything up at launch and opens the main
window when you launch the app again.

### Data and privacy

| What | Where | When |
|---|---|---|
| Settings, dictionary, repeat allowlist | `UserDefaults` | Always |
| Dictation history | `~/Library/Application Support/com.divya.handsfree/history.json` | Only with "Keep history" on (default on). "Clear history" deletes it. |
| Meetings (text only) | SwiftData store in Application Support | When you take notes. Delete per meeting. |
| Audio | Nowhere | Never kept |
| Debug log | Memory only | Counts and timings; debug builds also keep the last text in memory, never on disk |

The app makes no network calls. The only downloads are Apple's own speech assets, which macOS fetches.

### Source map

```
handsfree/
├── handsfreeApp.swift          App entry, AppDelegate (launch, reopen)
├── Core/
│   ├── SessionController.swift Dictation state machine
│   ├── AppSettings.swift       Settings, TriggerKey, SpeechModelChoice
│   ├── Permissions.swift       Mic + Accessibility status, live polling
│   ├── HistoryStore.swift      Dictation history (JSON)
│   └── DictationLog.swift      Per-dictation debug record
├── Hotkey/                     HotkeyMonitor (event tap), TapGestureDetector
├── Audio/                      AudioCapture, AudioConversion
├── Speech/                     TranscriptionEngine protocol, AppleSpeechEngine
├── Cleanup/                    ContextProvider (frontmost app → mode)
├── Insertion/                  TextInserter (clipboard + ⌘V)
├── HUD/                        Floating pill
├── Meetings/                   Recorder, capture, transcriber, store, summarizer, views
├── UI/                         Main window, menu bar, settings, onboarding, theme
└── Assets.xcassets             App icon, MenuBarIcon
CleanupKit/
├── Sources/CleanupKit/         RuleCleaner, Rules/, OutputGuard, TextCleanup, FinalFormatter,
│                               ContextTable, MeetingText, Token, Models
└── Sources/CleanupAI/          FoundationModelsCleaner
scripts/
├── release.sh                  Build → sign → DMG → notarize → staple
└── ExportOptions.plist         Developer ID export settings
docs/RELEASE.md                 Release details
CLAUDE.md                       Product spec and project rules
use-cases.md                    Spoken input → expected output examples
```

---

## Release a signed DMG

Handsfree ships as a **Developer ID signed, notarized DMG**, not through the App Store.
`scripts/release.sh` does everything in one command. More detail is in [docs/RELEASE.md](docs/RELEASE.md).

### One-time setup

1. **Apple Developer Program** membership (paid). The Account Holder creates the certificate.
2. **Developer ID Application certificate** in your login keychain. Either:
   - Xcode → Settings → Accounts → your team → Manage Certificates → **+** → Developer ID Application, or
   - without Xcode: make a CSR with `openssl req -new -newkey rsa:2048 -nodes -keyout devid.key -out devid.csr`,
     upload it at developer.apple.com → Certificates → **+** → Developer ID Application (G2 Sub-CA), then
     import the downloaded `.cer` together with `devid.key` into the login keychain.
3. **Notarization login**, saved in the keychain as `AC_NOTARY`. Either:
   - an App Store Connect API key (recommended, never expires):

     ```sh
     xcrun notarytool store-credentials AC_NOTARY \
       --key AuthKey_<KEYID>.p8 --key-id <KEYID> --issuer <ISSUER-UUID>
     ```

   - or an Apple ID with an app-specific password: `scripts/release.sh setup`
4. Check everything:

   ```sh
   scripts/release.sh check
   ```

   You should see ✓ for Xcode, the Developer ID signing identity, and the notarization login.

The team ID (`MXPWZQSK3D`) is set in `scripts/release.sh` and `scripts/ExportOptions.plist`. Change both if
you release under another team.

### Each release

```sh
scripts/release.sh --bump patch --tag
```

| Step | What happens |
|---|---|
| Checks | Xcode, certificate, notarization login, clean git tree |
| Version | 1.0.3 → 1.0.4 (`MARKETING_VERSION`), build number + 1 |
| 1. Archive | `xcodebuild archive`, Release |
| 2. Export | `xcodebuild -exportArchive`, method `developer-id` |
| 3. Verify | `codesign --verify --deep --strict` |
| 4. DMG | App + Applications shortcut (`create-dmg` if installed, else `hdiutil`) → `build/release/Handsfree-<version>.dmg` |
| 5. Sign DMG | Developer ID, with a secure timestamp |
| 6. Notarize | `notarytool submit --wait`; if Apple rejects it, Apple's log is printed |
| 7. Staple | `stapler staple`, so the DMG opens offline without a warning |
| 8. Gatekeeper | `spctl` must say `accepted · source=Notarized Developer ID` |
| Tag | Commits the version change and tags `v<version>` |

Then push the tag: `git push --follow-tags`. A `.sha256` file is written next to the DMG, and the DMG is shown
in Finder.

| Command | Use |
|---|---|
| `scripts/release.sh` | Release the current version, no bump, no tag |
| `scripts/release.sh --bump minor` / `--bump major` | 1.0.4 → 1.1.0 / 2.0.0 |
| `scripts/release.sh --version 2.0.0` | Exact version |
| `scripts/release.sh --test` | Development-signed DMG without notarization, for your own Mac only |
| `scripts/release.sh --help` | All options |

The whole run takes about 1–2 minutes plus Apple's notarization queue (usually 1–5 minutes).

**Troubleshooting**

| Message | Fix |
|---|---|
| `no 'Developer ID Application' certificate` | Finish setup step 2. `security find-identity -v -p codesigning` should list it. |
| `notarization login 'AC_NOTARY' not saved` | Finish setup step 3. |
| `uncommitted changes` | Commit or stash first; `--bump` and `--tag` need a clean tree. |
| Notarization `Invalid` | Read the printed log. Usually a binary not signed with Hardened Runtime or a missing secure timestamp. |

Not in v1: Sparkle auto-update.

---

## Project rules

The full product spec and working rules are in [CLAUDE.md](CLAUDE.md). The short version:

- No third-party dependencies and no network calls. Everything stays on the Mac.
- Text rules stay in `CleanupKit`, as pure Swift with no Apple-framework imports.
- Never change the user's meaning. When unsure, keep the words as spoken.
- Never log or store transcripts unless the user has turned on history.
- Keep functions small; no force unwraps outside tests.
