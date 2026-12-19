import Cocoa
import MP42Foundation

final class AudioPrefsViewController: NSViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        title = NSLocalizedString("Audio", comment: "Audio preferences")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 12
        content.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        content.translatesAutoresizingMaskIntoConstraints = false

        let conversion = sectionTitle("Audio Conversion")
        let dtsConversion = checkbox("Convert DTS audio to AAC", key: "SBAudioConvertDts")
        let dtsOptions = popup([
            ("Discard the DTS", 0),
            ("Convert it to AC-3", 1),
            ("Keep the DTS", 2)
        ], key: "SBAudioDtsOptions")
        dtsOptions.bind(NSBindingName("enabled"), to: NSUserDefaultsController.shared,
                        withKeyPath: "values.SBAudioConvertDts", options: nil)
        let dtsOptionsRow = NSStackView()
        dtsOptionsRow.orientation = .horizontal
        dtsOptionsRow.alignment = .centerY
        dtsOptionsRow.spacing = 0
        dtsOptionsRow.edgeInsets = NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 0)
        let convertLabel = NSTextField(labelWithString: NSLocalizedString("And then:", comment: "Audio conversion label"))
        dtsOptionsRow.addArrangedSubview(convertLabel)
        dtsOptionsRow.addArrangedSubview(dtsOptions)
        let ac3Conversion = checkbox("AC-3 audio to AAC", key: "SBAudioConvertAC3")
        let keepAC3 = checkbox("Keep AC-3", key: "SBAudioKeepAC3")
        let keepAC3Row = NSStackView(views: [keepAC3])
        keepAC3Row.edgeInsets = NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 0)
        keepAC3.bind(NSBindingName("enabled"), to: NSUserDefaultsController.shared,
                     withKeyPath: "values.SBAudioConvertAC3", options: nil)

        let downmix = sectionTitle("Conversion downmixing")
        let mixdown = labeledPopup("Downmix audio to:", [
            ("Dolby Pro Logic II", 1),
            ("Dolby Pro Logic", 2),
            ("Stereo", 3),
            ("Mono", 4),
            ("Multi-Channel", 5)
        ], key: "SBAudioMixdown")
        let bitrate = labeledPopup("Bitrate (per channel):", [
            ("64", 64), ("80", 80), ("96", 96), ("112", 112),
            ("128", 128), ("144", 144), ("160", 160), ("192", 192),
            ("224", 224), ("256", 256), ("288", 288), ("320", 320)
        ], key: "SBAudioBitrate")
        let drc = labeledPopup("DRC:", [
            ("0", 0), ("1", 1), ("2", 2), ("3", 3), ("4", 4)
        ], key: "SBAudioDRC")

        let trackOrganization = sectionTitle("Track Organization")
        let fixAudioFallbacks = checkbox("Fix audio fallbacks", key: "SBQueueFixFallbacks")
        let prettifyAudioTrackNames = checkbox("Prettify audio track names", key: "SBQueuePrettifyAudioTrackName")

        let trackLanguages = sectionTitle("Track Languages")
        let renameUnknownLanguages = checkbox("Rename unknown languages to:", key: "SBQueueFixTrackLanguage")
        let languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for name in MP42Languages.practicalLanguageNames {
            languagePopup.addItem(withTitle: name)
        }
        let languageManager = MP42Languages.defaultManager
        let selectedLanguageCode = UserDefaults.standard.string(forKey: "SBQueueFixTrackLanguageValue") ?? "en"
        languagePopup.selectItem(withTitle: languageManager.practicalLanguageName(for: selectedLanguageCode))
        languagePopup.target = self
        languagePopup.action = #selector(trackLanguageChanged(_:))
        languagePopup.bind(.enabled, to: NSUserDefaultsController.shared,
                           withKeyPath: "values.SBQueueFixTrackLanguage")
        let enableAudioTrack = checkbox("Enable audio track with language", key: "SBQueueChangeAudioLanguage")
        let audioLanguagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for name in MP42Languages.practicalLanguageNames {
            audioLanguagePopup.addItem(withTitle: name)
        }
        let selectedAudioLanguage = UserDefaults.standard.string(forKey: "SBQueueChangeAudioLanguageValue") ?? "en"
        audioLanguagePopup.selectItem(withTitle: languageManager.practicalLanguageName(for: selectedAudioLanguage))
        audioLanguagePopup.target = self
        audioLanguagePopup.action = #selector(audioTrackLanguageChanged(_:))
        audioLanguagePopup.bind(.enabled, to: NSUserDefaultsController.shared,
                                withKeyPath: "values.SBQueueChangeAudioLanguage")
        let audioLanguageRow = NSStackView(views: [audioLanguagePopup])
        audioLanguageRow.edgeInsets = NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 0)

        let subtitleNote = NSTextField(labelWithString: NSLocalizedString("Also applies to subtitles", comment: "Track language preference help"))
        subtitleNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        subtitleNote.bind(.enabled, to: NSUserDefaultsController.shared,
                          withKeyPath: "values.SBQueueFixTrackLanguage")
        let languageRow = NSStackView(views: [languagePopup, subtitleNote])
        languageRow.orientation = .horizontal
        languageRow.alignment = .centerY
        languageRow.spacing = 8
        languageRow.edgeInsets = NSEdgeInsets(top: 0, left: 24, bottom: 0, right: 0)

        for view in [conversion, dtsConversion, dtsOptionsRow, ac3Conversion, keepAC3Row,
                     downmix, mixdown, bitrate, drc, trackOrganization, fixAudioFallbacks, prettifyAudioTrackNames,
                     trackLanguages, renameUnknownLanguages, languageRow, enableAudioTrack, audioLanguageRow] {
            content.addArrangedSubview(view)
        }

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 1))
        root.addSubview(content)
        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(greaterThanOrEqualToConstant: 660),
            content.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            content.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(greaterThanOrEqualTo: content.trailingAnchor, constant: 20),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: 20)
        ])
        view = root
    }

    private func sectionTitle(_ title: String) -> NSView {
        let label = NSTextField(labelWithString: NSLocalizedString(title, comment: "Audio preferences section"))
        label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        return label
    }

    private func checkbox(_ title: String, key: String) -> NSButton {
        let button = NSButton(checkboxWithTitle: NSLocalizedString(title, comment: "Audio preference"), target: nil, action: nil)
        button.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values.\(key)", options: nil)
        return button
    }

    private func popup(_ items: [(String, Int)], key: String) -> NSPopUpButton {
        let popup = NSPopUpButton()
        for (title, tag) in items {
            popup.addItem(withTitle: NSLocalizedString(title, comment: "Audio preference option"))
            popup.lastItem?.tag = tag
        }
        popup.bind(NSBindingName("selectedTag"), to: NSUserDefaultsController.shared,
                   withKeyPath: "values.\(key)", options: nil)
        return popup
    }

    @objc private func audioTrackLanguageChanged(_ sender: NSPopUpButton) {
        guard let name = sender.titleOfSelectedItem else { return }
        UserDefaults.standard.set(MP42Languages.defaultManager.practicalLanguageTag(for: name),
                                  forKey: "SBQueueChangeAudioLanguageValue")
    }

    @objc private func trackLanguageChanged(_ sender: NSPopUpButton) {
        guard let name = sender.titleOfSelectedItem else { return }
        UserDefaults.standard.set(MP42Languages.defaultManager.practicalLanguageTag(for: name),
                                  forKey: "SBQueueFixTrackLanguageValue")
    }

    private func labeledPopup(_ title: String, _ items: [(String, Int)], key: String) -> NSView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        let label = NSTextField(labelWithString: NSLocalizedString(title, comment: "Audio preference label"))
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 150).isActive = true
        row.addArrangedSubview(label)
        row.addArrangedSubview(popup(items, key: key))
        if key == "SBAudioBitrate" {
            row.addArrangedSubview(NSTextField(labelWithString: NSLocalizedString("kbps", comment: "Audio bitrate unit")))
        }
        return row
    }
}
