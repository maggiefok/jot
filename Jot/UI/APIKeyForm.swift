import SwiftUI

/// Only shown when Claude is chosen to write the notes.
struct APIKeyForm: View {
    let jobs: MeetingJobs
    let done: () -> Void
    @State private var key = ""
    @State private var error: String?
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Claude API key").font(.headline)
            Text("Stored in your Mac's Keychain.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField("Paste your key", text: $key).textFieldStyle(.roundedBorder).onSubmit(save)
            HStack {
                Button(checking ? "Checking" : "Save key", action: save).disabled(key.isEmpty || checking)
                if jobs.hasKey { Button("Cancel", action: done) }
                Spacer()
                Link("Get a key", destination: URL(string: "https://platform.claude.com/settings/keys")!).font(.callout)
            }
            if let error { Warning(text: error) }
        }
    }

    private func save() {
        guard !key.isEmpty, !checking else { return }
        checking = true
        Task {
            error = await jobs.saveKey(key)
            checking = false
            if error == nil { key = ""; done() }
        }
    }
}
