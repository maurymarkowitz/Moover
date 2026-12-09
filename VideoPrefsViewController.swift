import Cocoa

final class VideoPrefsViewController: NSViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        title = NSLocalizedString("Video", comment: "Video preferences")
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

        let heading = NSTextField(labelWithString: NSLocalizedString("Track Organization", comment: "Video preferences section"))
        heading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)

        let organizeGroups = checkbox("Keep groups organized", key: "SBOrganizeAlternateGroups")
        let inferCharacteristics = checkbox("Infer media characteristics", key: "SBInferMediaCharacteristics")
        let clearTrackNames = checkbox("Clear track names", key: "SBQueueClearTrackName")
        inferCharacteristics.bind(NSBindingName("enabled"), to: NSUserDefaultsController.shared,
                                  withKeyPath: "values.SBOrganizeAlternateGroups", options: nil)

        let compatibility = NSTextField(labelWithString: NSLocalizedString("Compatibility", comment: "Video preferences section"))
        compatibility.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let forceQuickTimeCompatibility = checkbox("Force QuickTime Compatibility", key: "SBForceHvc1")

        let colorSpaceHeading = NSTextField(labelWithString: NSLocalizedString("Color Space", comment: "Video preferences section"))
        colorSpaceHeading.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        let applyColorSpace = checkbox("Apply color space", key: "SBQueueApplyColorSpace")
        let colorSpace = NSPopUpButton(frame: .zero, pullsDown: false)
        let colorSpaces: [(String, Int)] = [
            ("Implicit", 1),
            ("Rec. 601 (5-1-6)", 2),
            ("Rec. 601 (6-1-6)", 3),
            ("Rec. 709 (1-1-1)", 4),
            ("Rec. 2020 (9-1-9)", 5),
            ("Rec. 2100 PQ (9-16-9)", 6),
            ("Rec. 2100 HLG (9-18-9)", 7),
            ("P3-DCI (11-17-6)", 8),
            ("P3-D65 (12-17-6)", 9),
            ("sRGB (1-13-1)", 10)
        ]
        for (title, tag) in colorSpaces {
            colorSpace.addItem(withTitle: title)
            colorSpace.lastItem?.tag = tag
        }
        colorSpace.bind(.selectedTag, to: NSUserDefaultsController.shared,
                        withKeyPath: "values.SBQueueApplyColorSpaceValue")
        colorSpace.bind(.enabled, to: NSUserDefaultsController.shared,
                        withKeyPath: "values.SBQueueApplyColorSpace")
        let colorSpaceLabel = NSTextField(labelWithString: NSLocalizedString("Color space:", comment: "Video preference"))
        colorSpaceLabel.bind(.enabled, to: NSUserDefaultsController.shared,
                             withKeyPath: "values.SBQueueApplyColorSpace")
        let colorSpaceRow = NSStackView(views: [colorSpaceLabel, colorSpace])
        colorSpaceRow.spacing = 8
        colorSpaceRow.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 0)

        [heading as NSView, organizeGroups, inferCharacteristics, clearTrackNames, compatibility, forceQuickTimeCompatibility,
         colorSpaceHeading, applyColorSpace, colorSpaceRow]
            .forEach(content.addArrangedSubview)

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

    private func checkbox(_ title: String, key: String) -> NSButton {
        let button = NSButton(checkboxWithTitle: NSLocalizedString(title, comment: "Video preference"), target: nil, action: nil)
        button.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values.\(key)", options: nil)
        return button
    }
}
