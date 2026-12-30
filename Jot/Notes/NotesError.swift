import Foundation

struct NotesError: LocalizedError, Equatable {
    let errorDescription: String?
    /// True if asking again could help, such as after a garbled answer.
    let canRetry: Bool
    init(_ message: String, canRetry: Bool = false) { errorDescription = message; self.canRetry = canRetry }
}
