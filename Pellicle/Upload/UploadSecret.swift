import Foundation
import Observation
import OSLog
import Security

/// The upload secret key. It lives only in the login Keychain, never in settings, backups or logs. Quiet mode
/// keeps it in memory instead, so a self-test never touches the Keychain or raises one of its prompts.
@Observable
final class UploadSecret {
    static let shared = UploadSecret()

    private static let service = "com.rebelcode.pellicle.upload"
    private static let account = "secret-access-key"

    @ObservationIgnored private var memory: String?
    /// Whether a key is saved; reading it only looks for the item, not its contents.
    private(set) var isSaved = false

    private init() {
        refresh()
    }

    func refresh() {
        if QuietMode.isOn {
            isSaved = memory != nil
            return
        }
        var query = Self.query
        query[kSecReturnAttributes] = true
        isSaved = SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    /// The key, read only to sign a request.
    func read() -> String? {
        if QuietMode.isOn { return memory }
        var query = Self.query
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let text = String(data: data, encoding: .utf8), !text.isEmpty else { return nil }
        return text
    }

    @discardableResult
    func save(_ secret: String) -> Bool {
        let secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty, secret.utf8.count <= 1024 else { return false }
        if QuietMode.isOn {
            memory = secret
            isSaved = true
            return true
        }
        let data = Data(secret.utf8)
        var status = SecItemUpdate(Self.query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = Self.query
            add[kSecValueData] = data
            add[kSecAttrLabel] = "Pellicle upload secret key"
            add[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlocked
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status != errSecSuccess {
            Logger.pellicle.error("Saving the upload key to the Keychain failed: OSStatus \(status, privacy: .public)")
        }
        refresh()
        return status == errSecSuccess
    }

    func remove() {
        memory = nil
        if !QuietMode.isOn { SecItemDelete(Self.query as CFDictionary) }
        refresh()
    }

    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }
}
