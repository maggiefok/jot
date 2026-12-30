import Foundation

/// One recognised word with its place in the recording, in seconds.
struct Word: Codable, Equatable, Sendable {
    var text: String
    var start: Double
    var end: Double
}

/// A `protocol` is Swift's interface. A WhisperKit engine could be added by conforming to this one.
protocol TranscriptionEngine: Sendable {
    var name: String { get }
    /// Transcribes one audio file on this Mac. `progress` receives 0...1.
    func transcribe(_ file: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [Word]
}

struct TranscriptionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
