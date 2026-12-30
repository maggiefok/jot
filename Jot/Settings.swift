import Foundation

/// Names of the values the settings window saves. UserDefaults is macOS's per-app preferences store.
enum SettingKey {
    static let engine = "notesEngine"
    static let claudeModel = "claudeModel"
    static let notesFolder = "notesFolder"
    static let keepAudio = "keepAudio"
}
