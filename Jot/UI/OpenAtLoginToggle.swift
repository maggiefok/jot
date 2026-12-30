import ServiceManagement
import SwiftUI

/// macOS keeps the real setting and it can be changed in System Settings too, so it is read from there
/// each time and never saved by the app. `SMAppService.mainApp` stands for this app as a login item.
struct OpenAtLoginToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var problem: String?

    var body: some View {
        Toggle("Open at login", isOn: Binding(get: { status == .enabled }, set: change))
            // The window is kept after closing, so check again whenever the app comes to the front.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                status = SMAppService.mainApp.status
                problem = nil
            }
        if status == .requiresApproval {
            LabeledContent {
                Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
            } label: {
                caption("Jot is turned off in System Settings. Allow it there first.")
            }
        } else if let problem {
            caption(problem)
        } else {
            caption("Jot waits in the menu bar. It never starts recording by itself.")
        }
    }

    private func change(to on: Bool) {
        problem = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "That didn't work: \(error.localizedDescription)"
        }
        status = SMAppService.mainApp.status
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
    }
}
