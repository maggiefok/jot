import AVFoundation
import Foundation
import Testing
@testable import Jot

struct FailureTests {
    let folder = FileManager.default.temporaryDirectory.appending(path: "jot-fail-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    @Test func aRecordingNeverReusesAFolder() throws {
        let first = try Recorder.newFolder(named: "2026-11-01 01.30.00", in: folder)
        try Data("audio".utf8).write(to: first.appending(path: "me.caf"))
        let second = try Recorder.newFolder(named: "2026-11-01 01.30.00", in: folder)
        #expect(first.path != second.path)
        #expect(FileManager.default.fileExists(atPath: first.appending(path: "me.caf").path))
    }
    @MainActor @Test func aDamagedDetailsFileDoesNotHideTheRecording() throws {
        try Data("{".utf8).write(to: folder.appending(path: "session.json"))
        #expect(MeetingJobs.info(for: folder) == nil)
        try Data("audio".utf8).write(to: folder.appending(path: "me.caf"))
        #expect(MeetingJobs.info(for: folder) != nil)
    }
    @Test func anEmptyTrackIsNotAnError() async throws {
        _ = try CAFWriter(url: folder.appending(path: "me.caf"), sampleRate: 16_000)
        #expect(try await AppleSpeechEngine().transcribe(folder.appending(path: "me.caf")) { _ in }.isEmpty)
    }
    @Test func missingAudioSaysSo() async {
        await #expect(throws: TranscriptionError.self) { try await MeetingTranscriber().transcribe(folder) { _ in } }
    }
    @Test func diskSpaceLimits() {
        #expect(DiskSpace.warning(5_000_000_000) == nil && DiskSpace.warning(600_000_000) != nil)
        #expect(DiskSpace.tooLowToStart(50_000_000) && !DiskSpace.tooLowToStart(600_000_000))
        #expect(DiskSpace.free(at: folder.appending(path: "not/made/yet")) ?? 0 > 0)
    }
}
