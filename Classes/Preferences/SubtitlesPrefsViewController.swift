import Cocoa
import MP42Foundation

final class SubtitlesPrefsViewController: NSViewController {
    private var languages: SubtitleLanguageSelectionView?

    override func loadView() {
        UserDefaults.standard.register(defaults: ["MooverSubtitleLookupEnabled": true])
        let settings = QueueSubtitleSettings.load()
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 460))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        let languages = SubtitleLanguageSelectionView(selectedLanguages: settings.selectedLanguages)
        languages.onSelectionChanged = { selected in
            let defaults = UserDefaults.standard
            defaults.set(selected.first ?? "", forKey: "MooverSubtitleLanguage")
            defaults.set(Array(selected.dropFirst()), forKey: "MooverSubtitleAdditionalLanguages")
        }
        self.languages = languages
        stack.addArrangedSubview(languages)
        NSLayoutConstraint.activate([
            languages.widthAnchor.constraint(equalToConstant: 460),
            languages.heightAnchor.constraint(equalToConstant: 260)
        ])

        stack.addArrangedSubview(checkbox("Add missing languages from local files if found", key: "MooverSubtitleSearchLocalFiles"))
        stack.addArrangedSubview(checkbox("Add missing languages from VobSub if available", key: "SBSubtitleConvertBitmap"))
        let keepVobSub = checkbox("And keep the VobSub", key: "MooverSubtitleKeepVobSub")
        keepVobSub.bind(.enabled, to: NSUserDefaultsController.shared, withKeyPath: "values.SBSubtitleConvertBitmap")
        keepVobSub.bind(NSBindingName("enabled2"), to: NSUserDefaultsController.shared,
                        withKeyPath: "values.MooverSubtitleRemoveAllVobSub",
                        options: [.valueTransformerName: "NSNegateBoolean"])
        let keepRow = NSView()
        keepVobSub.translatesAutoresizingMaskIntoConstraints = false
        keepRow.addSubview(keepVobSub)
        NSLayoutConstraint.activate([
            keepVobSub.leadingAnchor.constraint(equalTo: keepRow.leadingAnchor, constant: 18),
            keepVobSub.topAnchor.constraint(equalTo: keepRow.topAnchor),
            keepRow.trailingAnchor.constraint(equalTo: keepVobSub.trailingAnchor),
            keepRow.bottomAnchor.constraint(equalTo: keepVobSub.bottomAnchor)
        ])
        stack.addArrangedSubview(keepRow)

        let defaultTrackLanguage = checkbox("Enable subtitles track with language", key: "SBQueueChangeSubtitleLanguage")
        stack.addArrangedSubview(defaultTrackLanguage)
        let trackLanguage = NSPopUpButton(frame: .zero, pullsDown: false)
        for name in MP42Languages.practicalLanguageNames {
            trackLanguage.addItem(withTitle: name)
            trackLanguage.lastItem?.representedObject = MP42Languages.defaultManager.practicalLanguageTag(for: name)
        }
        let selectedTrackLanguage = UserDefaults.standard.string(forKey: "SBQueueChangeSubtitleLanguageValue") ?? "en"
        if let item = trackLanguage.itemArray.first(where: { $0.representedObject as? String == selectedTrackLanguage }) {
            trackLanguage.select(item)
        }
        trackLanguage.target = self
        trackLanguage.action = #selector(trackLanguageChanged(_:))
        trackLanguage.bind(.enabled, to: NSUserDefaultsController.shared,
                           withKeyPath: "values.SBQueueChangeSubtitleLanguage")
        let trackLanguageLabel = NSTextField(labelWithString: NSLocalizedString("Language:", comment: "Default subtitle track language"))
        trackLanguageLabel.bind(.enabled, to: NSUserDefaultsController.shared,
                                withKeyPath: "values.SBQueueChangeSubtitleLanguage")
        let trackLanguageRow = NSStackView(views: [trackLanguageLabel, trackLanguage])
        trackLanguageRow.spacing = 8
        trackLanguageRow.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 0)
        stack.addArrangedSubview(trackLanguageRow)

        let enabled = checkbox("Lookup missing languages online", key: "MooverSubtitleLookupEnabled")
        // Match the existing lookup default when no preference has been saved yet.
        enabled.state = settings.enabled ? .on : .off
        let options = NSStackView()
        options.orientation = .vertical
        options.alignment = .leading
        options.spacing = 8
        let group = CheckboxGroupView(checkbox: enabled, content: options)
        stack.addArrangedSubview(group)

        let provider = NSPopUpButton(frame: .zero, pullsDown: false)
        for source in QueueSubtitleSettings.Provider.allCases {
            provider.addItem(withTitle: source.title)
            provider.lastItem?.representedObject = source.rawValue
        }
        provider.selectItem(at: QueueSubtitleSettings.Provider.allCases.firstIndex(of: settings.provider) ?? 0)
        provider.target = self
        provider.action = #selector(providerChanged(_:))
        bindLookupEnabled(provider)
        let providerLabel = NSTextField(labelWithString: NSLocalizedString("Source:", comment: "Subtitle provider"))
        bindLookupEnabled(providerLabel)
        let providerRow = NSStackView(views: [providerLabel, provider])
        providerRow.spacing = 8
        options.addArrangedSubview(providerRow)
        stack.addArrangedSubview(checkbox("Remove any existing languages not selected", key: "MooverSubtitleRemoveUnselected"))
        stack.addArrangedSubview(checkbox("Remove all VobSub", key: "MooverSubtitleRemoveAllVobSub"))
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 660),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(greaterThanOrEqualTo: stack.trailingAnchor, constant: 20),
            content.bottomAnchor.constraint(equalTo: stack.bottomAnchor, constant: 20)
        ])
        view = content
    }

    private func checkbox(_ title: String, key: String, lookupControlled: Bool = false) -> NSButton {
        let button = NSButton(checkboxWithTitle: NSLocalizedString(title, comment: "Subtitle preference"), target: nil, action: nil)
        button.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values." + key)
        if lookupControlled { bindLookupEnabled(button) }
        return button
    }

    private func bindLookupEnabled(_ control: NSControl) {
        control.bind(.enabled, to: NSUserDefaultsController.shared, withKeyPath: "values.MooverSubtitleLookupEnabled")
    }

    @objc private func providerChanged(_ sender: NSPopUpButton) {
        guard let source = sender.selectedItem?.representedObject as? String else { return }
        UserDefaults.standard.set(source, forKey: "MooverSubtitleProvider")
    }

    @objc private func trackLanguageChanged(_ sender: NSPopUpButton) {
        guard let language = sender.selectedItem?.representedObject as? String else { return }
        UserDefaults.standard.set(language, forKey: "SBQueueChangeSubtitleLanguageValue")
    }
}

final class AccountsPrefsViewController: NSViewController, NSTextFieldDelegate {
    override func loadView() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 230))
        let grid = NSGridView(views: QueueSubtitleSettings.Provider.allCases.map { provider in
            let label = NSTextField(labelWithString: provider.title + " API key:")
            let field = NSSecureTextField()
            field.placeholderString = NSLocalizedString("API key", comment: "")
            field.setAccessibilityLabel(provider.title + " API key")
            field.identifier = NSUserInterfaceItemIdentifier(provider.title)
            field.stringValue = SubtitleCredentialPreferences(defaults: .standard).value(for: provider.title)
            field.delegate = self
            return [label, field]
        })
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 300
        grid.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(greaterThanOrEqualToConstant: 660),
            content.heightAnchor.constraint(equalToConstant: 230),
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            grid.centerXAnchor.constraint(equalTo: content.centerXAnchor)
        ])
        view = content
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let account = field.identifier?.rawValue else { return }
        SubtitleCredentialPreferences(defaults: .standard).set(
            field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines), for: account)
    }

}
