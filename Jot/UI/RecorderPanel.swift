import AppKit
import SwiftUI

struct RecorderPanel: View {
    let recorder: Recorder
    let jobs: MeetingJobs
    @AppStorage(SettingKey.engine) private var engine = NotesEngineChoice.local
    private var usesClaude: Bool { engine == .claude }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if recorder.phase == .recording { recording } else { idle }
            if recorder.phase == .idle { meetings }
            Divider()
            HStack {
                Text("Jot").foregroundStyle(.secondary)
                Spacer()
                Button("Settings") { SettingsWindow.show() }.buttonStyle(.borderless)
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.borderless)
            }
            .font(.callout)
        }
        .padding(16)
        .frame(width: 320)
    }

    @ViewBuilder private var idle: some View {
        Button { Task { await recorder.start() } } label: {
            Label("Start recording", systemImage: "record.circle").frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .buttonStyle(.borderedProminent)
        .disabled(recorder.phase != .idle)

        if let problem = recorder.problem {
            Warning(text: problem)
            if recorder.microphoneDenied { SettingsButton(pane: "Privacy_Microphone") }
        }
        if let last = recorder.lastRecording {
            VStack(alignment: .leading, spacing: 6) {
                Text("Recording saved").font(.headline)
                result("Me", last.info.microphone)
                result("Them", last.info.systemAudio)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([last.folder]) }
            }
        }
    }

    @ViewBuilder private var meetings: some View {
        if jobs.current != nil {
            if jobs.stage == .summarizing, usesClaude {
                HStack { ProgressView().controlSize(.small); Text("Claude is writing your notes").font(.callout) }
            } else {
                ProgressView(value: jobs.progress) { Text(jobs.stage == .transcribing ? "Transcribing on this Mac" : "Writing notes on this Mac").font(.callout) }
            }
        } else {
            if let problem = jobs.problem {
                Warning(text: problem)
                Button("Dismiss") { jobs.clearProblem() }
            }
            if let message = jobs.message { Text(message).font(.callout) }
            HStack {
                if let notes = jobs.latestNotes { Button("Open notes", systemImage: "doc.text") { open(notes) } }
                if let transcript = jobs.latestTranscript { Button("Open transcript", systemImage: "text.bubble") { open(transcript) } }
            }
        }
        if usesClaude, !jobs.hasKey { Warning(text: "Add your Claude API key in Settings to make notes.") }
        if jobs.current == nil, !jobs.waiting.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Recordings without notes").font(.headline)
                ForEach(jobs.waiting.prefix(5)) { item in
                    HStack {
                        Text(item.startedAt.formatted(.dateTime.month().day().hour().minute())).font(.callout)
                        Spacer()
                        Button("Make notes") { jobs.process(item.folder) }.disabled(usesClaude && !jobs.hasKey)
                    }
                }
                if jobs.waiting.count > 5 { Text("And \(jobs.waiting.count - 5) older").font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    /// Markdown often has no default app on a Mac, so open it in TextEdit.
    private func open(_ file: URL) {
        NSWorkspace.shared.open([file], withApplicationAt: URL(filePath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }

    @ViewBuilder private var recording: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(recorder.elapsedText).font(.system(.largeTitle, design: .rounded).monospacedDigit())
            Spacer()
            Button("Stop") { recorder.stop() }.controlSize(.large).buttonStyle(.borderedProminent).tint(.red)
        }
        Label("Remember to tell people you're recording.", systemImage: "person.wave.2").font(.callout)

        if let warning = recorder.diskWarning { Warning(text: warning) }
        TrackRow(title: "Me", meter: recorder.microphone, paused: recorder.microphonePaused)
        Button(recorder.microphonePaused ? "Resume mic" : "Pause mic",
               systemImage: recorder.microphonePaused ? "mic" : "mic.slash") { recorder.toggleMicrophone() }
        Text("Muting in your call doesn't mute this recording.").font(.caption).foregroundStyle(.secondary)

        TrackRow(title: "Them", meter: recorder.systemAudio, paused: false)
        if recorder.systemAudio.warning != nil { SettingsButton(pane: "Privacy_ScreenCapture") }
    }

    private func result(_ name: String, _ track: SessionInfo.Track?) -> some View {
        let seconds = track?.soundSeconds ?? 0
        return Label(seconds > 0 ? "\(name): \(Int(seconds.rounded(.up))) seconds of sound" : "\(name): no sound recorded",
                     systemImage: seconds > 0 ? "checkmark.circle" : "exclamationmark.triangle")
            .font(.callout)
    }
}

private struct TrackRow: View {
    let title: String
    let meter: Recorder.Meter
    let paused: Bool

    /// Speech sits low on a linear scale, so show decibels: -60 dB is empty, 0 dB is full.
    private var fraction: Double { meter.level > 0 ? max(0, min(1, 1 + 20 * log10(Double(meter.level)) / 60)) : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(paused ? "Paused" : meter.device).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            ProgressView(value: fraction).accessibilityLabel("\(title) sound level")
            if let warning = meter.warning { Warning(text: warning) }
        }
    }
}

struct Warning: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }
}

private struct SettingsButton: View {
    let pane: String
    var body: some View {
        Button("Open System Settings") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
        }
    }
}
