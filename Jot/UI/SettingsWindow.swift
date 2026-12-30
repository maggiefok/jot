import AppKit
import SwiftUI

/// An ordinary window. Menu bar apps have no Dock icon, so the app has to bring itself forward to show one.
@MainActor
enum SettingsWindow {
    private(set) static var window: NSWindow?

    static func show() {
        let isNew = window == nil
        let window = window ?? NSWindow(contentViewController: NSHostingController(rootView: SettingsView(jobs: .shared)))
        if isNew {
            window.title = "Jot Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
        }
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

struct SettingsView: View {
    let jobs: MeetingJobs
    /// `@AppStorage` reads and writes a UserDefaults value and redraws when it changes.
    @AppStorage(SettingKey.engine) private var engine = NotesEngineChoice.local
    @AppStorage(SettingKey.claudeModel) private var claudeModel = ClaudeClient.defaultModel
    @AppStorage(SettingKey.notesFolder) private var notesFolder: String?
    @AppStorage(SettingKey.keepAudio) private var keepAudio = false
    @State private var changingKey = false

    private var folder: URL { notesFolder.map { URL(filePath: $0) } ?? NotesFile.defaultFolder }

    var body: some View {
        Form {
            Section("Notes") {
                Picker("Written by", selection: $engine) {
                    Text("LFM2 on this Mac").tag(NotesEngineChoice.local)
                    Text("Claude").tag(NotesEngineChoice.claude)
                }
                if engine == .local {
                    caption("Nothing leaves your Mac.")
                } else {
                    caption("Transcripts are sent to Claude. Audio never is.")
                    TextField("Claude model", text: $claudeModel, prompt: Text(ClaudeClient.defaultModel))
                    if jobs.hasKey, !changingKey {
                        LabeledContent("API key") {
                            Text("Saved in Keychain").foregroundStyle(.secondary)
                            Button("Change") { changingKey = true }
                        }
                    } else {
                        APIKeyForm(jobs: jobs) { changingKey = false }
                    }
                }
            }
            Section("Files") {
                LabeledContent("Notes folder") {
                    Text((folder.path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).help(folder.path)
                    Button("Choose") { chooseFolder() }
                }
                if notesFolder != nil { Button("Use Documents/Jot") { notesFolder = nil } }
                Toggle("Keep audio after notes are saved", isOn: $keepAudio)
                caption(keepAudio ? "Audio takes about 230 MB per hour of meeting."
                                  : "Audio is deleted for good once the notes and transcript are saved.")
            }
            Section("General") { OpenAtLoginToggle() }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK, let url = panel.url { notesFolder = url.path }
    }
}
