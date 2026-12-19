// adds to the original language list and utilities found in
// MP42Foundation. This adds a list of common and very common
// languages, which are used to sort the language listings in
// various places so the more common ones show up at the top.

import Foundation
import MP42Foundation

/// Practical BCP 47 choices shared by the app's language selectors.
extension MP42Languages {
    struct PracticalLanguage {
        let tag: String
        let name: String
    }

    static let veryCommonLanguageTags: Set<String> = ["en", "fr", "de", "zh", "ja"]
    static let commonLanguageTags: Set<String> = [
        "ar", "bn", "cs", "da", "nl", "fi", "el", "he", "hi", "hu",
        "id", "it", "ko", "ms", "no", "fa", "pl", "pt", "ro", "ru",
        "es", "sv", "ta", "te", "th", "tr", "uk", "ur", "vi"
    ]

    static let practicalVariantTags = [
        "pt-BR", "pt-PT", "es-ES", "es-419", "es-MX", "fr-FR", "fr-CA",
        "en-US", "en-GB", "zh-Hans", "zh-Hant", "sr-Latn", "sr-Cyrl",
        "nb", "nn", "fa-IR", "prs"
    ]

    private static let catalog: [PracticalLanguage] = {
        let codes = Set(MP42Languages.defaultManager.iso_639_1Languages + practicalVariantTags)
        return codes.map { PracticalLanguage(tag: $0, name: defaultManager.practicalLanguageName(for: $0)) }.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }()

    /// Alphabetical by default; optionally place very common and common languages first.
    static func practicalLanguages(commonFirst: Bool = false) -> [PracticalLanguage] {
        guard commonFirst else { return catalog }
        return catalog.sorted {
            let lhs = practicalLanguagePriority(for: $0.tag), rhs = practicalLanguagePriority(for: $1.tag)
            return lhs == rhs
                ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                : lhs < rhs
        }
    }

    static let practicalLanguageNames = practicalLanguages(commonFirst: true).map(\.name)
    static let practicalLanguageTags = practicalLanguages(commonFirst: true).map(\.tag)

    static func practicalLanguagePriority(for tag: String) -> Int {
        var base = tag.lowercased().split(separator: "-").first.map(String.init) ?? tag
        if base == "prs" { base = "fa" }
        if base == "nb" || base == "nn" { base = "no" }
        if veryCommonLanguageTags.contains(base) { return 0 }
        return commonLanguageTags.contains(base) ? 1 : 2
    }

    /// Use the library's cached names, with a fallback only for tags absent from its cache.
    func practicalLanguageName(for tag: String) -> String {
        let name = localizedLang(forExtendedTag: tag)
        guard name == tag else { return name }
        return Locale.current.localizedString(forIdentifier: tag) ?? name
    }

    func practicalLanguageTag(for name: String) -> String {
        let tag = extendedTag(forLocalizedLang: name)
        guard tag == name else { return tag }
        return Self.catalog.first { $0.name == name }?.tag ?? tag
    }

    /// Match system preferences to available tags, falling back from a variant to its parent.
    static func preferredPracticalLanguageTags(
        available: [String] = practicalLanguageTags,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> [String] {
        let availableByTag = Dictionary(available.map {
            ($0.replacingOccurrences(of: "_", with: "-").lowercased(), $0)
        }, uniquingKeysWith: { first, _ in first })
        var result: [String] = []
        for preference in preferredLanguages {
            let normalized = defaultManager.normalizedExtendedTag(preference) ?? preference
            var parts = normalized.replacingOccurrences(of: "_", with: "-").lowercased().split(separator: "-")
            while !parts.isEmpty {
                if let tag = availableByTag[parts.joined(separator: "-")] {
                    if !result.contains(tag) { result.append(tag) }
                    break
                }
                parts.removeLast()
            }
        }
        return result
    }

    static func orderedPracticalLanguageTags(_ available: [String], preservingOtherLanguages: Bool = false) -> [String] {
        let availableSet = Set(available)
        let supported = practicalLanguageTags.filter { availableSet.contains($0) }
        guard preservingOtherLanguages else { return supported }
        // Existing file tracks must remain visible even if outside the practical list.
        return supported + availableSet.subtracting(practicalLanguageTags).sorted {
            defaultManager.practicalLanguageName(for: $0).localizedCaseInsensitiveCompare(defaultManager.practicalLanguageName(for: $1)) == .orderedAscending
        }
    }

    /// Keep provider-supported choices and wire codes, while applying the same priority order.
    static func practicalProviderLanguages(_ service: MetadataService) -> [String] {
        guard service.languageType != .custom else { return service.languages }
        func extendedTag(_ code: String) -> String {
            service.languageType == .ISO_639_2
                ? MP42Languages.defaultManager.extendedTag(forISO_639_2: code) : code
        }
        let practicalTags = Set(practicalLanguageTags)
        return service.languages.filter { practicalTags.contains(extendedTag($0)) }.sorted {
            let lhs = practicalLanguagePriority(for: extendedTag($0)), rhs = practicalLanguagePriority(for: extendedTag($1))
            return lhs == rhs
                ? service.languageType.displayName(language: $0).localizedCaseInsensitiveCompare(service.languageType.displayName(language: $1)) == .orderedAscending
                : lhs < rhs
        }
    }
}
