import AppKit
import AVFoundation
import Observation

/// Saved as session.json beside the audio, so a recording can be found and retried later.
struct SessionInfo: Codable, Sendable {
    struct Track: Codable, Sendable {
        var file: String
        var soundSeconds: Double
        var peakDecibels: Double?       // nil if the track was completely silent
        var restarts: Int
        var error: String?
    }
    var startedAt: Date
    var endedAt: Date?
    var microphone: Track?
    var systemAudio: Track?
}

/// Runs a recording and publishes what the UI shows.
///
/// `@Observable` makes SwiftUI redraw when these properties change. `@MainActor` keeps them on the UI thread.
@MainActor @Observable
final class Recorder {
    static let shared = Recorder()

    enum Phase { case idle, starting, recording, stopping }

    struct Meter: Equatable {
        var level: Float = 0
        var device = ""
        var warning: String?
        var urgent = false          // worth showing in the menu bar: this side probably isn't being recorded
    }

    struct Finished {
        var folder: URL
        var info: SessionInfo
    }

    private(set) var phase = Phase.idle
    private(set) var elapsedSeconds = 0
    private(set) var microphone = Meter()
    private(set) var systemAudio = Meter()
    private(set) var microphonePaused = false
    private(set) var lastRecording: Finished?
    private(set) var problem: String?
    private(set) var microphoneDenied = false
    private(set) var diskWarning: String?
    var needsAttention: Bool { phase == .recording && (microphone.urgent || systemAudio.urgent || diskWarning != nil) }

    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var sleepBlocker: NSObjectProtocol?

    private struct Session {
        let folder: URL
        let startedAt: Date
        let startHost: Double
        let mic: CaptureSource
        let system: CaptureSource
        var micResumedAt: Double
    }

    var elapsedText: String {
        let (h, m, s) = (elapsedSeconds / 3600, elapsedSeconds / 60 % 60, elapsedSeconds % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    var activeFolder: URL? { session?.folder }

    /// `-recordingsFolder <path>` points tests somewhere else.
    static let recordingsFolder = UserDefaults.standard.string(forKey: "recordingsFolder").map { URL(filePath: $0) }
        ?? URL.applicationSupportDirectory.appending(path: "Jot/Jot recordings")

    /// Never reuses a folder: when the clocks go back, the same time of day happens twice.
    nonisolated static func newFolder(named name: String, in parent: URL) throws -> URL {
        var folder = parent.appending(path: name), number = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = parent.appending(path: "\(name) \(number)")
            number += 1
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func start() async {
        guard phase == .idle else { return }
        phase = .starting
        problem = nil
        microphoneDenied = !(await AVCaptureDevice.requestAccess(for: .audio))
        guard !microphoneDenied else {
            problem = "Jot isn't allowed to use the microphone."
            phase = .idle
            return
        }

        let free = DiskSpace.free(at: Self.recordingsFolder)
        if let free, DiskSpace.tooLowToStart(free) {
            problem = "There isn't enough space to record. \(DiskSpace.warning(free) ?? "")"
            phase = .idle
            return
        }
        diskWarning = free.flatMap(DiskSpace.warning)

        var created: URL?
        do {
            let now = Date()
            let name = now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                               locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
            let folder = try Self.newFolder(named: name, in: Self.recordingsFolder)
            created = folder
            try save(SessionInfo(startedAt: now), in: folder)

            let host = HAL.nowSeconds
            let session = Session(
                folder: folder, startedAt: now, startHost: host,
                mic: CaptureSource(kind: .microphone, writer: try TrackWriter(url: folder.appending(path: "me.caf"), start: host)),
                system: CaptureSource(kind: .systemAudio, writer: try TrackWriter(url: folder.appending(path: "them.caf"), start: host)),
                micResumedAt: host)
            self.session = session
            session.mic.start()
            session.system.start()
        } catch {
            if let created { try? FileManager.default.removeItem(at: created) }     // nothing was recorded in it
            problem = "Couldn't start recording: \(error.localizedDescription)"
            phase = .idle
            return
        }

        elapsedSeconds = 0
        microphonePaused = false
        microphone = Meter()
        systemAudio = Meter()
        lastRecording = nil
        sleepBlocker = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Recording a meeting")
        phase = .recording

        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)   // .common keeps it ticking while menus are open
        self.timer = timer
    }

    func stop() {
        guard phase == .recording, let session else { return }
        phase = .stopping
        timer?.invalidate()
        session.mic.stop()
        session.system.stop()
        let end = HAL.nowSeconds
        let info = SessionInfo(startedAt: session.startedAt, endedAt: Date(),
                               microphone: track("me.caf", session.mic, end),
                               systemAudio: track("them.caf", session.system, end))
        do { try save(info, in: session.folder) } catch { problem = "Audio is saved, but session.json isn't: \(error.localizedDescription)" }
        lastRecording = Finished(folder: session.folder, info: info)
        self.session = nil
        if let sleepBlocker { ProcessInfo.processInfo.endActivity(sleepBlocker) }
        sleepBlocker = nil
        phase = .idle
        MeetingJobs.shared.process(session.folder)
    }

    func toggleMicrophone() {
        guard phase == .recording else { return }
        microphonePaused.toggle()
        if microphonePaused {
            session?.mic.stop()
        } else {
            session?.micResumedAt = HAL.nowSeconds
            session?.mic.start()
        }
        refresh()
    }

    private func track(_ file: String, _ source: CaptureSource, _ end: Double) -> SessionInfo.Track {
        let stats = source.writer.finish(at: end)
        return .init(file: file, soundSeconds: (stats.soundSeconds * 10).rounded() / 10,
                     peakDecibels: stats.peak > 0 ? (200 * log10(Double(stats.peak))).rounded() / 10 : nil,
                     restarts: source.status.restarts, error: stats.writeError ?? source.status.error)
    }

    private func save(_ info: SessionInfo, in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(info).write(to: folder.appending(path: "session.json"), options: .atomic)
    }

    private func refresh() {
        guard phase == .recording, let session else { return }
        let now = HAL.nowSeconds
        let seconds = Int(now - session.startHost)
        if seconds != elapsedSeconds {
            elapsedSeconds = seconds
            if seconds % 30 == 0 { diskWarning = DiskSpace.free(at: session.folder).flatMap(DiskSpace.warning) }
        }

        var mic = meter(session.mic, now: now, since: session.micResumedAt, silentAfter: 15) { _ in
            "Your mic is silent. Is it muted, or is the wrong mic selected?"
        }
        mic.urgent = mic.warning != nil
        if microphonePaused { mic.level = 0; mic.warning = nil; mic.urgent = false }
        if mic != microphone { microphone = mic }

        var system = meter(session.system, now: now, since: session.startHost, silentAfter: 30) { neverHeard in
            neverHeard ? "No sound from your Mac yet. If people are talking, check the permission in System Settings."
                       : "No sound from your Mac for a while. Fine if nobody is talking."
        }
        // Silence later in a call is often just a quiet moment, so only show that in the panel.
        let stats = session.system.writer.snapshot
        system.urgent = system.warning != nil && (stats.lastSoundAt == nil || stats.writeError != nil || session.system.status.error != nil)
        if system != systemAudio { systemAudio = system }
    }

    private func meter(_ source: CaptureSource, now: Double, since: Double, silentAfter: Double,
                       message: (_ neverHeard: Bool) -> String) -> Meter {
        let stats = source.writer.snapshot
        let status = source.status
        var meter = Meter(level: stats.level, device: status.deviceName)
        if let error = stats.writeError {
            meter.warning = "Can't write audio to disk: \(error)"
        } else if let error = status.error {
            meter.warning = "\(error). Retrying."
        } else if now - max(stats.lastSoundAt ?? 0, since) > silentAfter {
            meter.warning = message(stats.lastSoundAt == nil)
        }
        return meter
    }
}
