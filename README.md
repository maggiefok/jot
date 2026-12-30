# Jot

A macOS menu bar app that records your meetings, transcribes them on your Mac and writes notes with a model that also runs on your Mac.

Jot records your microphone and your Mac's sound as two separate tracks, so the transcript can label who spoke: "Me" for you, "Them" for everyone else. The notes are saved as a Markdown file.

## What you need

- A Mac with Apple silicon, on macOS 26 or later
- Xcode 26 or later
- [Homebrew](https://brew.sh)
- About 6 GB free while setting up (the notes model is 2.7 GB)

Transcription is US English only for now.

## Set it up

Install Ollama, which runs the notes model:

```bash
brew install ollama
```

Clone this repo, then from its folder download the model:

```bash
./scripts/setup-model.sh
```

Build the app and open it:

```bash
xcodebuild -project Jot.xcodeproj -scheme Jot -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/Jot.app
```

Look for the bird icon in the menu bar. The first time you record, macOS asks for permission to use the microphone and record system audio.

No Apple developer account is needed. Without one, macOS may ask for those permissions again each time you rebuild. `Config/Signing.xcconfig` explains how to avoid that.

## Where things go

- Notes: `~/Documents/Jot`, which you can change in Settings
- Recordings and transcripts: `~/Library/Application Support/Jot/Jot recordings`

Audio is deleted once the notes are saved, unless you turn on "Keep audio after notes are saved". It is also kept if the transcription looks like it failed.

## Privacy

Jot has no accounts, analytics or server. Audio never leaves your Mac. By default, neither do the transcript and notes.

You can choose Claude in Settings to write the notes instead. That sends the transcript to Anthropic and needs your own API key, which is stored in your Keychain.

## Before you record

Laws on recording conversations vary, and some places require everyone's permission. Tell people you're recording and get their OK first.

## Known limits

- Notes can be wrong. Decisions and action items are checked against the transcript, but the summary and key points aren't.
- Any sound on your Mac, such as a video, is recorded as "Them".
- Everyone else on the call shares the "Them" label.
- Muting yourself in the call doesn't mute Jot. Use "Pause mic".

This is a personal project, shared as it is.

## License

Jot's code is under the [MIT License](LICENSE).

The notes model, [LFM2-2.6B-Transcript](https://huggingface.co/LiquidAI/LFM2-2.6B-Transcript-GGUF) by Liquid AI, isn't included and has [its own license](https://huggingface.co/LiquidAI/LFM2-2.6B-Transcript-GGUF/blob/main/LICENSE). It doesn't cover commercial use by companies with $10 million or more in yearly revenue.
