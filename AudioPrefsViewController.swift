import Cocoa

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
        let dtsConversion = checkbox("DTS audio to AAC", key: "SBAudioConvertDts")
        let dtsOptions = popup([
            ("Discard DTS", 0),
            ("Convert to AC-3", 1),
            ("Keep DTS", 2)
        ], key: "SBAudioDtsOptions")
        dtsOptions.bind(NSBindingName("enabled"), to: NSUserDefaultsController.shared,
                        withKeyPath: "values.SBAudioConvertDts", options: nil)
        let dtsOptionsRow = NSStackView()
        dtsOptionsRow.orientation = .horizontal
        dtsOptionsRow.alignment = .centerY
        dtsOptionsRow.spacing = 10
        let convertLabel = NSTextField(labelWithString: NSLocalizedString("Convert:", comment: "Audio conversion label"))
        convertLabel.widthAnchor.constraint(equalToConstant: 150).isActive = true
        dtsOptionsRow.addArrangedSubview(convertLabel)
        dtsOptionsRow.addArrangedSubview(dtsOptions)
        let ac3Conversion = checkbox("AC-3 audio to AAC", key: "SBAudioConvertAC3")
        let keepAC3 = checkbox("Keep AC-3", key: "SBAudioKeepAC3")
        keepAC3.bind(NSBindingName("enabled"), to: NSUserDefaultsController.shared,
                     withKeyPath: "values.SBAudioConvertAC3", options: nil)

        let downmix = sectionTitle("Downmix")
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

        let organization = sectionTitle("Track Organization")
        let organizeGroups = checkbox("Keep groups organized", key: "SBOrganizeAlternateGroups")
        let inferCharacteristics = checkbox("Infer media characteristics", key: "SBInferMediaCharacteristics")
        inferCharacteristics.bind(NSBindingName("enabled"), to: NSUserDefaultsController.shared,
                                  withKeyPath: "values.SBOrganizeAlternateGroups", options: nil)

        for view in [conversion, dtsConversion, dtsOptionsRow, ac3Conversion, keepAC3,
                     downmix, mixdown, bitrate, drc, organization, organizeGroups, inferCharacteristics] {
            content.addArrangedSubview(view)
        }

        let root = NSView()
        root.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            content.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor),
            content.topAnchor.constraint(equalTo: root.topAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor)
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
