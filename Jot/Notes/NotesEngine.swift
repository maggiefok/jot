import Foundation

/// Something that can turn a transcript into notes. LFM2 on this Mac is the default; Claude is the alternative.
protocol NotesEngine: Sendable {
    var name: String { get }
    /// `progress` receives 0...1.
    func write(transcript: Transcript, date: Date, progress: @escaping @Sendable (Double) -> Void) async throws -> MeetingNotes
}

enum NotesEngineChoice: String {
    case local, claude

    static var current: Self { UserDefaults.standard.string(forKey: SettingKey.engine).flatMap(Self.init) ?? .local }
}
