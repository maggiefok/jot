import Foundation

/// The finished notes. `nil` means the meeting didn't say.
struct MeetingNotes: Codable, Equatable, Sendable {
    struct Decision: Codable, Equatable, Sendable {
        var decision: String
        var unclear: String?
        var time: String?
    }
    struct ActionItem: Codable, Equatable, Sendable {
        var task: String
        var owner: String?
        var due: String?
        var unclear: String?
        var time: String?
    }
    var title: String
    var summary: String
    var keyPoints: [String]
    var decisions: [Decision]
    var actionItems: [ActionItem]
}
