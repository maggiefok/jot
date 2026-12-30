import Foundation

/// An hour of meeting takes about 230 MB while the audio exists.
enum DiskSpace {
    static func free(at folder: URL) -> Int64? {
        // Ask about the nearest folder that exists; the recordings folder may not have been made yet.
        var folder = folder
        while !FileManager.default.fileExists(atPath: folder.path), folder.pathComponents.count > 1 { folder.deleteLastPathComponent() }
        return (try? FileManager.default.attributesOfFileSystem(forPath: folder.path))?[.systemFreeSize] as? Int64
    }

    static func tooLowToStart(_ free: Int64) -> Bool { free < 100_000_000 }

    static func warning(_ free: Int64) -> String? {
        guard free < 1_000_000_000 else { return nil }
        return "Your Mac has only \(free / 1_000_000) MB free. An hour of recording needs about 230 MB."
    }
}
