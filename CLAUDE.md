# Dictation App — Full Build Brief (CLAUDE.md)

Single file. Save as CLAUDE.md in the project root (or paste into Claude Code). Part 1 = project rules, Part 2 = v1 build, Part 3 = fast cleanup spec.

---

# PART 1 — Project rules

## What this app is
A menu bar Mac app for dictation. Double-tap a trigger key (default Right Option) to start recording, tap it once to stop, Esc to cancel. Speech becomes text on-device, gets cleaned up, and is pasted at the user's cursor in whatever app they're in. Nothing leaves the Mac.

## Platform and stack
- macOS 26+, Apple silicon only. Swift 6 with strict concurrency. SwiftUI + AppKit where needed.
- Speech: `Speech` framework — `SpeechAnalyzer` + `SpeechTranscriber` (streaming, on-device).
- Cleanup AI: `FoundationModels` — `SystemLanguageModel` / `LanguageModelSession`.
- No third-party dependencies unless I approve them. No network calls, ever.
- Not sandboxed (needs Accessibility to paste). Distributed with Developer ID, not the App Store.

## Architecture (keep these boundaries)
- `SessionController` (actor): owns state — idle, listening, processing, inserting. The only thing that starts/stops other modules.
- `HotkeyMonitor`: CGEventTap, clean-tap and double-tap detection.
- `AudioCapture`: AVAudioEngine → analyzer input format.
- `TranscriptionEngine` (protocol) → `AppleSpeechEngine`.
- `CleanupEngine` (protocol) → `FastCleanup` (see Part 3).
- `ContextProvider`: frontmost app bundle ID → cleanup mode.
- `TextInserter`: save clipboard, paste with Cmd-V, restore clipboard; Accessibility typing fallback.
- `HUDPanel`: non-activating floating NSPanel.

## How to use this file
- Part 2 = v1 scope, UI/theme, meeting notes, DMG release, phase order (Phases 1–4).
- Part 3 = the cleanup pipeline and its tests (sub-phases A–E, done inside Phase 1).
- Start each session: "Read CLAUDE.md. Do Phase N only. Keep replies short." Commit + `/clear` after each phase.

## Rules for working in this repo
- Save context: read only files you need; don't re-read whole specs every step; keep plans short; no long explanations in replies.
- Pure logic (text rules, guards, joining) lives in plain Swift types with no Apple-framework imports, so it is unit-testable and fast.
- Tests use Swift Testing (`import Testing`). Every text rule gets table-driven tests before or with the implementation.
- Never change user meaning. When unsure, leave the user's words as they were.
- Never log or persist transcripts unless the user turned on history.
- Keep functions small; no force unwraps outside tests.
- Before a large change, show me a short plan and wait for OK.
- Run `swift test` (or the Xcode test scheme) after each step and fix failures before moving on.

---

# PART 2 — v1 build

Source of truth for v1. Cleanup follows Part 3.
Work one phase per session. After each phase: tests pass, commit, then `/clear`.

## Scope (keep small — NOT a Wispr Flow clone)
IN: dictation (double-tap ⌥), fast cleanup, meeting notes, history, dictionary, settings, signed DMG.
OUT: snippets, transforms, scratchpad, insights/streaks, teams, accounts, cloud, word limits.

## 1. Look and feel — pastel, peppy, calm
- Font: SF Pro Rounded (`.fontDesign(.rounded)`) everywhere.
- Colours (define once in `Theme.swift`, light + dark):
  - Background cream `#FFFBEA` (dark: `#1F1D17`)
  - Primary butter yellow `#FFD966`, deep yellow `#F5B83D` (buttons, waveform)
  - Ink `#2B2A26`, secondary text `#6B665A`
  - Pastel tags: mint `#CDEFD8`, lilac `#E3DAF7`, peach `#FFD8C2`, sky `#D4E8FA`
- Big rounded corners (16–20), soft cards, no heavy shadows, generous spacing. Text on yellow is ink, never white.
- Small delights: waveform bars bounce in yellow; a gentle "pop" on insert; friendly empty states ("Nothing yet — double-tap ⌥ and say hi").

## 2. Main window (opens from menu bar)
Sidebar: **Home · Meetings · Dictionary · Settings**. That's all.
- **Home:** greeting, one card "Double-tap ⌥ to talk, tap to stop", today's and yesterday's dictations list (time, text, Copy, Delete). Simple count "words this week" — no streaks, no limits.
- **Meetings:** list of meeting notes (title, date, duration, pastel tag). Detail view with tabs: Summary · Action items · Transcript. Buttons: Copy as Markdown, Export .md, Delete.
- **Dictionary:** add/remove words and replacements (feeds cleanup) + the repeat-allowlist from fast-cleanup.
- **Settings:** trigger key, double-tap speed, cleanup mode (Smart/Light/Raw), sounds, open at login, keep history on/off, microphone picker, permissions status with "Fix" buttons.

## 3. Menu bar menu
Start dictation · Start meeting notes / Stop meeting (with live timer) · Paste last transcript (⌃⌘V) · Open [App] · Settings… · Quit.

## 4. HUD pill
Dark ink pill, yellow waveform, live text, states: Listening · Cleaning up · Inserted · Couldn't paste (copied). During a meeting, a small separate pill: red dot + timer + Stop.

## 5. Meeting notes (all on-device)
- Start/stop from the menu bar. Record two sources:
  - **Mic** (me) via AVAudioEngine.
  - **System audio** (others on Zoom/Meet/Teams) via ScreenCaptureKit audio capture (needs Screen & System Audio Recording permission).
- Transcribe each source with its own `SpeechTranscriber` stream; label lines **Me** / **Others** with timestamps. No speaker diarization in v1.
- Live transcript visible in the meeting pill's expanded view.
- On stop, summarise with Foundation Models. The context window is ~4K tokens, so:
  1. Split the transcript into ~5-minute chunks; summarise each chunk (can run during the meeting).
  2. Combine chunk summaries into the final result using guided generation (`@Generable`): `title`, `summary` (5 bullets max), `decisions`, `actionItems` (text + owner if said).
  3. If Apple Intelligence is unavailable: save the transcript only and say so.
- Store meetings in SwiftData (title, date, duration, transcript lines, summary). Audio is NOT kept by default (setting: "Keep audio", off).
- First-time meeting start shows a one-line reminder: "Let people know you're taking notes."

## 6. Permissions onboarding (4 steps)
Microphone · Input Monitoring · Accessibility · Screen & System Audio Recording (only asked the first time the user starts meeting notes). Each step: why, "Open System Settings" button, live green tick when granted.

## 7. Release: signed + notarized DMG
Manual steps for me (Claude Code: list these for me, don't attempt them):
1. Apple Developer Program membership.
2. Create a **Developer ID Application** certificate in Xcode → Settings → Accounts → Manage Certificates.
3. Create an app-specific password at appleid.apple.com, then run once:
   `xcrun notarytool store-credentials "AC_NOTARY" --apple-id <me> --team-id <TEAMID>`

Claude Code builds:
- Target settings: Hardened Runtime ON, App Sandbox OFF, entitlement `com.apple.security.device.audio-input`; Info.plist usage strings for microphone and screen/system audio capture; bundle ID + version from one place.
- `scripts/release.sh` that does, in order, and stops on any error:
  1. `xcodebuild archive` (Release).
  2. `xcodebuild -exportArchive` with an `ExportOptions.plist` (method `developer-id`).
  3. Verify the app signature (`codesign --verify --deep --strict`).
  4. Build the DMG (app + Applications shortcut; `create-dmg` if installed, else `hdiutil`), named `<App>-<version>.dmg`.
  5. Sign the DMG with the Developer ID Application identity.
  6. Notarize: `xcrun notarytool submit <dmg> --keychain-profile AC_NOTARY --wait`.
  7. Staple: `xcrun stapler staple <dmg>`.
  8. Check: `spctl -a -t open --context context:primary-signature -v <dmg>`.
- `docs/RELEASE.md`: the manual steps above + "run scripts/release.sh".
- Sparkle auto-update: NOT in v1 (note it as next).

## Phases (in this order — ship even if quota runs out mid-way)
1. **Dictation core works end-to-end** (hotkey, audio, transcription, fast cleanup rules + AI, paste, HUD).
2. **UI pass:** Theme, main window (Home/Dictionary/Settings), menu bar menu, onboarding.
3. **Meeting notes:** capture, live transcript, chunked summary, Meetings screen.
4. **Release:** entitlements, `release.sh`, `RELEASE.md`. Produce a test DMG.

Done when: I can install the DMG on a clean Mac without warnings, dictate into Slack/Notes/VS Code, and get a summary after a 20-minute call.

---

# PART 3 — Fast cleanup

Built during Part 2, Phase 1. Do sub-phases A–E in order.

---

## Goal
Clean up dictated text so it appears almost instantly after the stop tap.
Most of the work happens WHILE the user is talking: each sentence is cleaned as soon as SpeechAnalyzer marks it final. When the user taps stop, only the last sentence or two still needs work.

Fixes it must make:
1. Filler words ("um", "uh", "er", "hmm").
2. **Repeated words and phrases** ("the the", "I I I think", "I want to I want to go").
3. Spoken commands ("comma", "full stop", "new line", "new paragraph", "question mark").
4. Self-corrections ("Tuesday, no wait, Wednesday" → "Wednesday").
5. Spoken lists ("three things, first X, second Y, third Z" → a bulleted or numbered list).
6. Punctuation and capitalisation.
7. Code mode in code editors and terminals (no rewriting; spoken symbols to characters).

Targets:
- After the stop tap, cleaned text ready in under 300 ms for a typical 15–30 second dictation.
- Rule step for one sentence: under 5 ms.
- Never changes names, numbers, URLs, or meaning.

---

## The pipeline (per sentence)

```
SpeechAnalyzer final phrase
  → SentenceQueue (serial, in order)
  → RuleCleaner          (always, instant)
  → needsAI? ──no──────────────→ Assembler
        └─yes→ AICleaner (Foundation Models, timeout) → Guard → Assembler
                                         (fail/timeout/reject → use rule output)
```

On stop: flush the remaining partial text as a last sentence, wait for the queue (max 1.5 s total), then Assembler joins everything and hands it to TextInserter. If the wait runs out, insert whatever is done plus rule-only output for the rest.

---

## Components

### 1. SentenceQueue
- Receives final phrases from the transcription stream in order, each with an index.
- Processes one at a time (one LanguageModelSession can only handle one request at a time).
- Keeps results by index so the order never changes, even if a sentence falls back.
- Cancel (Esc) drops everything.

### 2. RuleCleaner (pure Swift, no framework imports)
Runs in this order. Each rule is its own small type with its own tests.

**a. Spoken commands** (word-boundary, case-insensitive):
"comma" → `,` · "full stop" / "period" → `.` · "question mark" → `?` · "exclamation mark" → `!` · "colon" → `:` · "new line" → `\n` · "new paragraph" → `\n\n` · "open bracket"/"close bracket" → `(` `)`.
Only when the word is clearly a command: not "a comma-separated list", not "the period of time". Rule: treat as a command only when it's a standalone word between other words with no article ("a", "the") before it.

**b. Fillers:** remove "um", "uh", "er", "erm", "hmm", "mm" as standalone words, and clean up the comma or space they leave behind. Do NOT remove "like", "you know", "so", "actually" in the rule step (they are often meaningful); the AI step may.

**c. Repeated words and phrases (must have):**
- Collapse immediate repeats of the same word, case-insensitive, ignoring punctuation between them:
  "the the cat" → "the cat" · "I I I think" → "I think" · "to, to go" → "to go".
- Collapse immediate repeats of a short phrase (2–4 words):
  "I want to I want to go" → "I want to go" · "can you can you send" → "can you send".
  Check the longest phrase first (4 → 3 → 2 words), then single words.
- Keep the first copy's casing and the last copy's trailing punctuation.
- **Allowlist of intentional repeats** (never collapsed; a user-editable set). Default:
  `very very, really really, so so, bye bye, no no, yes yes, ha ha, had had, that that, there there, knock knock`.
  Note: "no no" is also a correction cue — treat it as a cue only when followed by a replacement word of the same kind (see d).
- Never collapse repeated numbers or digits ("1 1 2", "2020 2020"), or anything in code mode.
- Repeats that span a self-correction cue ("Tuesday no wait Tuesday") are left for rule (d).

**d. Simple self-corrections:**
Cues: "no wait", "no sorry", "sorry I mean", "I mean", "actually no", "scratch that", "no no".
- "X, <cue>, Y" where X and Y are the same kind (weekday, month, time, number, single word) → keep Y only.
  "meet on Tuesday no wait Wednesday" → "meet on Wednesday".
- "scratch that" at the start of a sentence → drop the previous sentence; elsewhere → drop the text before it in the same sentence.
- Anything less clear → leave the text as is and mark the sentence `needsAI = true`.

**e. Tidy:** collapse double spaces, fix space before punctuation, capitalise sentence starts and "I", add a final full stop if the sentence has no ending punctuation (not in code mode or chat mode).

RuleCleaner returns: `text`, `needsAI: Bool`, and `reasons` (for debugging/tests).

### 3. needsAI — when to call the model
Call the AI only if one is true; otherwise skip it:
- An unresolved self-correction cue (from 2d).
- List markers: "first … second", "number one", "point one", "one … two … three" at clause starts, "bullet".
- A run-on: more than 25 words with no punctuation.
- Leftover soft fillers ("like", "you know") at mode Smart.
- The cleanup mode is Smart (not Light or Raw).
Code mode: never call the AI.

### 4. AICleaner (Foundation Models)
- Create ONE `LanguageModelSession` per dictation, and call `prewarm()` the moment recording starts.
- Check `SystemLanguageModel.default.availability`; if not available, AICleaner is a no-op (rules only).
- Short instructions; include 4–6 tiny input → output examples covering: self-correction, list, repeated words, run-on, "leave it alone" (already clean).
- Use guided generation (`@Generable`) so the output is structured, not free text:
  - `kind`: plain | bulletList | numberedList
  - `text`: for plain
  - `items`: for lists
- Pass only the current sentence plus the previous cleaned sentence as context (stays far under the ~4K-token limit).
- Use greedy / low-temperature sampling so output is stable.
- Timeout: 800 ms per sentence. On timeout or error → use the rule output.
- Tone hint from ContextProvider: Mail = slightly formal; Slack/Messages = casual, change as little as possible.

### 5. Guard (pure Swift)
Reject the AI result and use the rule output if any is true:
- A number, URL, email, @mention or word with a capital letter mid-sentence (likely a name) is in the input but missing from the output (unless removed by a correction cue).
- The output adds content words that were not in the input (ignore punctuation, list markers, and function words like "a/the/and").
- Length changed by more than 40% and the sentence had no correction cue or fillers.
- Output is empty.
Log the reject reason in debug builds only.

### 6. Assembler
- Joins sentences in index order with correct spacing.
- Merges list items that arrive across sentences into one list.
- Applies the mode's final format (bullets "• " or "- ", numbered "1. ").
- Returns the final string to SessionController.

### 7. ContextProvider → mode
- Code editors and terminals (Xcode, VS Code, Cursor, Terminal, iTerm, Warp, Zed, JetBrains IDEs): **code mode** — rules (a, e-lite) only; spoken symbols: "open paren" `(`, "close paren" `)`, "dot" `.`, "equals" `=`, "underscore" `_`, "camel case X Y" → `xY`, "snake case X Y" → `x_y`. No AI, no capital/full stop added.
- Mail, Notes, Pages, Word, Google Docs in a browser: **writing mode** (formal tone hint).
- Slack, Messages, WhatsApp, Discord, Telegram: **chat mode** (casual, no final full stop on single short sentences).
- Everything else: **default**.
- Bundle ID list lives in one editable table.

### 8. Settings
Cleanup mode: **Smart** (rules + AI), **Light** (rules only), **Raw** (nothing but spoken commands). Repeat allowlist is user-editable. Personal dictionary replacements run after the rules, before the AI.

---

## Tests (Swift Testing, table-driven)

RuleCleaner — must pass, at minimum:

| Input | Expected |
| --- | --- |
| `the the meeting is at five` | `The meeting is at five.` |
| `I I I think we should go` | `I think we should go.` |
| `I want to I want to go home` | `I want to go home.` |
| `can you can you send the file` | `Can you send the file.` *(rules don't guess questions; the AI step may turn it into `?`)* |
| `it was very very good` | `It was very very good.` |
| `bye bye see you` | `Bye bye see you.` |
| `the code is 1 1 2 3` | `The code is 1 1 2 3.` |
| `um so uh the plan is ready` | `So the plan is ready.` |
| `meet on Tuesday no wait Wednesday` | `Meet on Wednesday.` |
| `send it at 3 sorry I mean 4` | `Send it at 4.` |
| `hello comma how are you question mark` | `Hello, how are you?` |
| `a comma separated list` | `A comma separated list.` |
| `first line new line second line` | `First line\nSecond line.` |

Also test:
- Guard: rejects output that drops "Priya", "42", "https://…"; rejects added words; accepts filler-only removal.
- Queue order: 5 sentences where sentence 2 times out → output order still 1-2-3-4-5, sentence 2 = rule output.
- Code mode: `camel case user name` → `userName`; `the the` is NOT collapsed.
- Cancel: Esc mid-queue → nothing inserted.

Benchmarks (XCTest `measure` or a simple timer test):
- RuleCleaner on 1,000 sentences: average under 5 ms each.
- End-to-end on a recorded 20-second sample: stop tap to text ready under 300 ms (log it; target, not a hard fail).

Add a `Fixtures/dictation-samples.json` with ~30 real-world messy sentences and expected outputs; grow it over time.

---

## Build phases (one at a time, wait for OK between)

**Phase A — RuleCleaner + tests.** Pure Swift. All rule tests above passing, including repeated words and phrases. No UI, no frameworks.

**Phase B — SentenceQueue + Assembler + Guard.** With a fake AI cleaner (protocol + stub) to test order, timeouts and fallbacks.

**Phase C — AICleaner with Foundation Models.** Prewarm, guided generation, timeout, availability check. Wire into the queue behind the protocol.

**Phase D — Wire to live transcription.** Feed SpeechAnalyzer final results into the queue during recording; flush on stop; respect the 1.5 s cap. Add the timing log (stop tap → ready).

**Phase E — Context modes + Settings.** Bundle-ID table, code mode symbols, Smart/Light/Raw, editable repeat allowlist.

Done when: all tests pass, typical dictations are ready under 300 ms after stop, and 30 fixture samples look right to me.