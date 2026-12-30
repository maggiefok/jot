import AppKit
import SwiftUI

/// `@main` marks the program's entry point. `MenuBarExtra` is SwiftUI's menu bar item.
@main
struct JotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let recorder = Recorder.shared

    var body: some Scene {
        MenuBarExtra {
            RecorderPanel(recorder: recorder, jobs: MeetingJobs.shared)
        } label: {
            MenuBarLabel(recorder: recorder, jobs: MeetingJobs.shared)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MeetingJobs.shared.refresh()
        // Developer check: `--record-seconds 10` records, makes notes and quits without any clicking.
        let seconds = UserDefaults.standard.integer(forKey: "-record-seconds")
        guard seconds > 0 else { return }
        Task {
            await Recorder.shared.start()
            try? await Task.sleep(for: .seconds(seconds))
            Recorder.shared.stop()
            repeat { try? await Task.sleep(for: .seconds(0.2)) } while MeetingJobs.shared.current != nil
            NSApp.terminate(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Recorder.shared.stop()
        Ollama.stopNow()
    }
}
