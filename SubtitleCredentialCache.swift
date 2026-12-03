import Foundation

/// Serializes Keychain access and remembers reads (including failures) for this process.
/// Closures keep the cache verifiable without touching the user's real Keychain.
final class SubtitleCredentialCache {
    private let lock = NSLock()
    private var values: [String: Result<String, Error>] = [:]
    private let read: (String) throws -> String
    private let write: (String, String) throws -> Void

    init(read: @escaping (String) throws -> String, write: @escaping (String, String) throws -> Void) {
        self.read = read
        self.write = write
    }

    func value(for account: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let value = values[account] { return (try? value.get()) ?? "" }
        let value = Result { try read(account) }
        values[account] = value
        return (try? value.get()) ?? ""
    }

    func set(_ value: String, for account: String) throws {
        lock.lock()
        defer { lock.unlock() }
        if let cached = values[account] {
            switch cached {
            case .success(let oldValue):
                guard oldValue != value else { return }
            case .failure:
                // An unreadable key appears blank in settings. Saving that unchanged
                // field must not delete a credential we couldn't retrieve.
                guard !value.isEmpty else { return }
            }
        } else if value.isEmpty {
            return
        }
        try write(value, account)
        values[account] = .success(value)
    }
}
