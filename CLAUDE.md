# Jot

Personal macOS menu bar app that records meetings, transcribes them locally and writes notes with a model that also runs locally.
Built for one user on one Mac (Apple silicon, macOS 26+), with the code shared for others to build. No accounts, backend, analytics or App Store.
The owner is an experienced web developer who is new to Swift: explain Swift and Xcode specifics briefly.

## Build order (stop after each step so it can be tested)
1. [done] Record mic and system audio to files
2. [done] Local transcription with Me/Them labels
3. [done] Summary by LFM2 on this Mac and Markdown file (Claude is still in the code as an option)
4. [done] Settings (local or Claude, Claude model, notes folder, keep audio)
5. [done] Error handling and a real one-hour test

Not now, but don't block: calendar detection, search, sync, multiple remote speakers, live transcription.

## Commands
Build: `xcodebuild -project Jot.xcodeproj -scheme Jot -configuration Debug -derivedDataPath build build`
Quit the running app before `open`, or macOS just brings the old build forward.
Run: `open build/Build/Products/Debug/Jot.app`
Record 10 seconds, transcribe and quit with no clicking: `open -n build/Build/Products/Debug/Jot.app --args --record-seconds 10`
Test: same as build, with `test` instead of the final `build`
Logs: `/usr/bin/log show --last 10m --predicate 'subsystem == "local.jot.app"'`

Model setup, once (already done on this Mac): `brew install ollama`, then `scripts/setup-model.sh` (2.7 GB download).
It fetches the file directly, because `ollama pull` ends in "no Location header" for this model, then registers it as `jot-lfm2`.
For a test, add `-notesFolder <path>` after `--args` to send the notes elsewhere, `-keepAudio YES` to keep the audio,
and `-recordingsFolder <path>` to keep test recordings out of the real folder.

New Swift files under `Jot/` join the build automatically (synchronized folder); don't edit the project file for them.

## Layout
- `Recorder.swift`: state the UI shows; starts and stops recordings
- `Audio/CaptureSource.swift`: one stream (mic or system audio) plus its health checks
- `Audio/TrackWriter.swift`: resamples and keeps the file aligned to the clock
- `Audio/CAFWriter.swift`: crash-safe audio file
- `MeetingJobs.swift`: takes finished recordings through transcribe, summarize, save; progress and retry
- `Notes/NotesEngine.swift`: the protocol both note writers follow, and the choice between them
- `Notes/LocalNotesWriter.swift`: LFM2 prompts, splitting long meetings, tidying its text
- `Notes/EvidenceChecker.swift`: tests every decision, owner and date against the transcript
- `Notes/Ollama.swift`: starts Ollama for the job, asks the model, stops it
- `Notes/ClaudeClient.swift`: HTTPS request, retries, error messages
- `Notes/MeetingNotes.swift`: the prompt, the JSON schema and checks on what comes back
- `Notes/NotesFile.swift`: Markdown layout and file naming
- `Notes/APIKeyStore.swift`: Keychain
- `Transcription/MeetingTranscriber.swift`: the pipeline (transcribe both, remove leakage, merge, save)
- `Transcription/AppleSpeechEngine.swift`: the engine, behind the `TranscriptionEngine` protocol
- `Transcription/EchoRemover.swift`: drops "Them" words the mic heard through the speakers
- `JotTests/`: tests for leakage removal, merging, notes and the Claude client (fake server, no key needed)
- `DiskSpace.swift`: free space limits
- `Settings.swift`: names of the saved settings
- `AppIcon.icon`: the app icon (Icon Composer format). The art is a full square; macOS rounds the corners
- `Assets.xcassets`: the one-color bird for the menu bar, made from the same art
- `UI/`: menu bar label and panel, the settings window
- `Config/`: Info.plist, entitlements, signing

Recordings: `~/Library/Application Support/Jot/Jot recordings/<date time>/` with `me.caf`, `them.caf`, `session.json`, then `transcript.json` and `transcript.md`.
Then `notes.json`; its `savedTo` is set once the Markdown file exists. Each stage resumes from the last file present, so a retry
never pays for the same summary twice.
No `transcript.json` means not transcribed yet; the panel offers to do it.
A `session.json` with no `endedAt` means the app died mid-recording; the audio is still good.

## Decisions
- System audio uses a Core Audio process tap of all apps, read through a private aggregate device holding only the tap.
  No output device is included, because Apple says a Bluetooth one there adds latency.
- Each file is 16 kHz mono 16-bit CAF, about 115 MB per hour. The header says "read to end of file", so a crash loses nothing already written.
- Both tracks share one start time. Gaps are filled with silence, so timestamps are comparable.
- Device changes are found by checking twice a second instead of with listeners, which are awkward to remove from Swift.
- Pause mic stops the device; it doesn't just discard audio.
- If one stream fails, the other keeps recording and the failed one retries.
- Transcription starts with Apple's SpeechAnalyzer (no dependency, English model already installed), kept swappable for WhisperKit.
- Leakage: runs of 3+ matching words mark the leak and show its delay and volume. Other phrases said over "Them" go only if the
  leak alone explains how loud the mic was. When unsure, keep the words. Thresholds were set on one real recording.
- Audio is deleted after the notes file is saved, unless "Keep audio" is on (off by default, as the spec asks). First the app reads
  the transcript and notes file back from disk and checks that one contains the other. No speech found means the audio is kept.
- No rough notes: built in step 4, then removed because the owner takes them elsewhere.
- Settings is its own NSWindow, because SwiftUI's Settings scene is awkward to open from a menu bar app.
- "Open at login" uses `SMAppService.mainApp`. macOS holds the setting, so it is read from there and not saved in UserDefaults.
  Off unless the owner turns it on. It applies to the copy of the app that was running when it was switched on.
- Notes are written by LFM2-2.6B-Transcript (Liquid AI, made for meeting summaries) through Ollama, chosen by the owner so
  nothing leaves the Mac and no key is needed. License lfm1.0: free, except commercial use by companies with $10M+ yearly revenue.
- Ollama runs only while notes are being written, unless it was already running. Homebrew's version, no login item.
- A failed or garbled LFM2 answer is asked again up to twice with a new seed; the same seed gives the same bad answer.
  If Ollama died, it is restarted first. Quitting the app stops an Ollama that the app started.
- Audio is also kept if "Them" had over a minute of sound but no words, since that points to a failed transcription.
- The menu bar icon turns into an orange triangle while recording if a side probably isn't being captured or the disk is nearly full,
  and shows an exclamation mark afterwards if notes failed. A quiet "Them" later in a call only shows in the panel, as it's usually normal.
- Recording won't start with under 100 MB free, and warns under 1 GB.
- LFM2 invents things, so it must quote the transcript for each decision and action item. EvidenceChecker drops owners, dates and
  years nobody said, takes a name or "by Thursday" from the sentence itself, and marks the rest Unclear.
  A due date must also say when, since LFM2 sometimes puts the task there.
- Long meetings are read in parts of about 1,500 words. Given everything at once, LFM2 skipped whole topics.
- Claude stays available in Settings, where the key is entered.
- Claude model `claude-sonnet-5-6`, editable in settings. Swift has no official SDK, so call the HTTPS API directly.
- Notes come back through structured outputs. Owner and due date may be null and show as "not stated"; due dates keep the words used.
  The app also drops an owner of "Them" and any timestamp that isn't in the transcript.
- Notes are saved in `~/Documents/Jot` unless Settings says otherwise.
- The app was called Notetaker (`local.notetaker.app`) until 30 Dec 2026. Notes, recordings and the Ollama model were moved by hand.
  There is no migration code, because no settings or API key had been saved under the old name.
- The Markdown file is never overwritten, since it may have been edited. A clash gets " 2".
- Server-side refusal fallback to another model isn't used; a refusal shows a message and keeps the transcript.
- The API key lives only in Keychain. Never ask for it in chat, log it or write it to a file. Audio never leaves the Mac.
- No App Sandbox. The repo signs for the local Mac only, so anyone can build it. The owner's free Personal Team certificate is set in
  `Config/Signing.local.xcconfig`, which git ignores.
- The code is public under MIT; there is no download to install, so no notarization.

## Known issues
- macOS has no public way to ask whether system audio permission was granted. Denied looks like silence, hence the warning.
- Sound played while the very first permission prompt is open isn't captured.
- With a Bluetooth speaker, "Them" leaks into "Me" about 230 ms late (measured). EchoRemover handles it; a leak of only one or two words in a whole recording is not caught.
- Transcription is US English only for now (`AppleSpeechEngine.locale`).
- The signing certificate expires 29 Dec 2027. macOS may ask for permissions again after it's replaced.
- Simulated 62-minute meeting (synthetic voices, leakage, some overlap): 38 s to transcribe, 97% of "Them" and 99% of "Me" words right.
  Real voices, accents and call audio will score lower.
- LFM2's summary and key points are not checked against the transcript, only decisions and action items are. It can still
  misread small talk as a decision. A 34-minute test meeting took about 2 minutes and 3.3 GB of memory.
- If the app is force-quit while writing notes, `ollama serve` stays running (about 25 MB). The next run uses it but won't stop it.
  If `ollama serve` itself is force-killed, its `llama-server` child (about 3 GB) can stay running; quit it in Activity Monitor.
- One-hour live recording (61 min, synthetic meetings played through the speakers): memory stayed under 85 MB, both files were the
  same length and nothing drifted. 95-97% of "Them" words were right, and one line leaked into "Me". Transcript and notes took 3 minutes.
- Any other sound on the Mac, such as a video, is recorded into "Them" and ends up in the notes. The first minutes of that test had some.
- Notes for an hour are long (about 30 action items, over 20 decisions), and most decisions are marked Unclear.
- Not yet tested: switching on "Open at login" and restarting, a real Claude summary, a real call, closing the lid while recording.
