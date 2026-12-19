import Cocoa
import MP42Foundation

final class MetadataLookupPrefsViewController: NSViewController {
    private let options = QueuePreferences()
    private let movieLanguage = NSPopUpButton()
    private let tvLanguage = NSPopUpButton()

    override func loadView() {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 340))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        let intelligence = NSButton(checkboxWithTitle: NSLocalizedString("Allow Apple Intelligence to guess file (if needed)", comment: ""),
                                    target: self, action: #selector(intelligenceChanged(_:)))
        intelligence.isEnabled = FilenameParserMode.appleIntelligenceAvailable
        intelligence.state = Prefs.filenameParserMode == .appleIntelligence ? .on : .off
        stack.addArrangedSubview(intelligence)

        let fetch = checkbox("Look up missing info online", key: "SBQueueMetadata")
        let settings = NSStackView()
        settings.orientation = .vertical
        settings.alignment = .leading
        settings.spacing = 10
        let movies = providerPopup(MetadataSearch.movieProviders, selected: options.movieProvider, tag: 0)
        let television = providerPopup(MetadataSearch.tvProviders, selected: options.tvShowProvider, tag: 1)
        populateLanguages(movieLanguage, provider: options.movieProvider, language: options.movieProviderLanguage, tag: 0)
        populateLanguages(tvLanguage, provider: options.tvShowProvider, language: options.tvShowProviderLanguage, tag: 1)
        let grid = NSGridView(views: [
            [label("Movies:"), movies],
            [label("Language:"), movieLanguage],
            [label("TV shows:"), television],
            [label("Language:"), tvLanguage],
            [label("Artwork:"), taggedPopup(["Poster", "Season", "Episode", "Backdrop", "None"], key: "SBQueueProviderArtwork2")],
            [label("Artwork shape:"), taggedPopup(["Standard", "Square", "Rectangle"], key: "SBQueueProviderArtworkSize")]
        ])
        grid.columnSpacing = 10
        grid.rowSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 240
        settings.addArrangedSubview(grid)
        stack.addArrangedSubview(CheckboxGroupView(checkbox: fetch, content: settings))
        stack.addArrangedSubview(checkbox("Add original OpenSubtitles hash", key: "MooverAddOriginalHash"))
        stack.addArrangedSubview(checkbox("Add original filename", key: "MooverAddOriginalFilename"))
        stack.addArrangedSubview(checkbox("Remove existing metadata", key: "SBQueueClearExistingMetadata"))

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

    private func checkbox(_ title: String, key: String) -> NSButton {
        let button = NSButton(checkboxWithTitle: NSLocalizedString(title, comment: "Metadata preference"), target: nil, action: nil)
        button.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values." + key)
        return button
    }

    private func label(_ title: String) -> NSTextField {
        let field = NSTextField(labelWithString: NSLocalizedString(title, comment: "Metadata preference"))
        bindFetchEnabled(field)
        return field
    }

    private func bindFetchEnabled(_ control: NSControl) {
        control.bind(.enabled, to: NSUserDefaultsController.shared, withKeyPath: "values.SBQueueMetadata")
    }

    private func providerPopup(_ providers: [String], selected: String, tag: Int) -> NSPopUpButton {
        let popup = NSPopUpButton()
        popup.addItems(withTitles: providers)
        popup.selectItem(withTitle: selected)
        popup.tag = tag
        popup.target = self
        popup.action = #selector(providerChanged(_:))
        bindFetchEnabled(popup)
        return popup
    }

    private func populateLanguages(_ popup: NSPopUpButton, provider: String, language: String, tag: Int) {
        let service = MetadataSearch.service(name: provider)
        popup.removeAllItems()
        for code in MP42Languages.practicalProviderLanguages(service) {
            popup.addItem(withTitle: service.languageType.displayName(language: code))
            popup.lastItem?.representedObject = code
        }
        let selection = popup.itemArray.first { ($0.representedObject as? String) == language }
            ?? popup.itemArray.first { ($0.representedObject as? String) == service.defaultLanguage }
            ?? popup.itemArray.first
        popup.select(selection)
        popup.tag = tag
        popup.target = self
        popup.action = #selector(languageChanged(_:))
        if popup.infoForBinding(.enabled) == nil { bindFetchEnabled(popup) }
        if let code = selection?.representedObject as? String {
            if tag == 0 { options.movieProviderLanguage = code }
            else { options.tvShowProviderLanguage = code }
        }
    }

    private func taggedPopup(_ titles: [String], key: String) -> NSPopUpButton {
        let popup = NSPopUpButton()
        for (tag, title) in titles.enumerated() {
            popup.addItem(withTitle: NSLocalizedString(title, comment: "Artwork preference"))
            popup.lastItem?.tag = tag
        }
        popup.bind(.selectedTag, to: NSUserDefaultsController.shared, withKeyPath: "values." + key)
        bindFetchEnabled(popup)
        return popup
    }

    @objc private func providerChanged(_ sender: NSPopUpButton) {
        guard let provider = sender.titleOfSelectedItem else { return }
        if sender.tag == 0 {
            options.movieProvider = provider
            populateLanguages(movieLanguage, provider: provider, language: options.movieProviderLanguage, tag: 0)
        } else {
            options.tvShowProvider = provider
            populateLanguages(tvLanguage, provider: provider, language: options.tvShowProviderLanguage, tag: 1)
        }
    }

    @objc private func languageChanged(_ sender: NSPopUpButton) {
        guard let code = sender.selectedItem?.representedObject as? String else { return }
        if sender.tag == 0 { options.movieProviderLanguage = code }
        else { options.tvShowProviderLanguage = code }
    }

    @objc private func intelligenceChanged(_ sender: NSButton) {
        Prefs.filenameParserMode = sender.state == .on && FilenameParserMode.appleIntelligenceAvailable
            ? .appleIntelligence : .classic
    }
}
