import Foundation
import Security

/// Keeps the Claude API key in the macOS Keychain. It is never logged or written to a file.
enum APIKeyStore {
    private static var item: [CFString: Any] { [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "local.jot.app",
        kSecAttrAccount: "claude-api-key",
    ] }

    static func save(_ key: String) throws {
        let value = [kSecValueData: Data(key.utf8)] as CFDictionary
        var status = SecItemUpdate(item as CFDictionary, value)
        if status == errSecItemNotFound {
            status = SecItemAdd(item.merging([kSecValueData: Data(key.utf8), kSecAttrLabel: "Jot Claude API key"]) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw NotesError("Couldn't save the key to Keychain: \(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")")
        }
    }

    static func read() -> String? {
        var result: CFTypeRef?
        let query = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Checks for a key without reading it.
    static var exists: Bool { SecItemCopyMatching(item as CFDictionary, nil) == errSecSuccess }
}

struct NotesError: LocalizedError, Equatable {
    let errorDescription: String?
    /// True if asking again could help, such as after a garbled answer.
    let canRetry: Bool
    init(_ message: String, canRetry: Bool = false) { errorDescription = message; self.canRetry = canRetry }
}
