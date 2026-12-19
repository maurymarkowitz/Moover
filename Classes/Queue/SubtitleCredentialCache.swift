import Foundation

/// Subtitle API keys are stored only in user preferences.
final class SubtitleCredentialPreferences {
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    private func preferenceKey(_ account: String) -> String {
        "MooverSubtitleAPIKey." + account
    }

    func value(for account: String) -> String {
        defaults.string(forKey: preferenceKey(account)) ?? ""
    }

    func set(_ value: String, for account: String) {
        defaults.set(value, forKey: preferenceKey(account))
    }
}
