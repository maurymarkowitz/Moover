import Cocoa

/// Chapter preferences can also be presented independently of the settings window.
final class ChaptersPrefsViewController: NSViewController {
    override func loadView() {
        QueuePreferences.registerUserDefaults()
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 660, height: 290))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        let rename = checkBox("Rename chapter titles", key: "SBQueueRenameChapters")
        rename.toolTip = NSLocalizedString("Rename chapter titles to “Chapter N” format.", comment: "")
        let renameExample = NSTextField(labelWithString:
            NSLocalizedString("(Chapter 1, Chapter 2, etc.)", comment: "Example chapter titles"))
        renameExample.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        renameExample.textColor = .secondaryLabelColor
        let renameRow = NSStackView(views: [rename, renameExample])
        renameRow.alignment = .firstBaseline
        renameRow.spacing = 8
        stack.addArrangedSubview(renameRow)
        stack.setCustomSpacing(20, after: renameRow)

        let lookup = checkBox("Lookup chapters online", key: "SBQueueLookupChaptersOnline")
        let groupContent = NSStackView()
        groupContent.orientation = .vertical
        groupContent.alignment = .leading
        groupContent.spacing = 10
        let group = CheckboxGroupView(checkbox: lookup, content: groupContent)
        stack.addArrangedSubview(group)
        stack.setCustomSpacing(20, after: group)
        let provider = NSPopUpButton(frame: .zero, pullsDown: false)
        for database in ChapterDatabase.availableCases {
            provider.addItem(withTitle: database.displayName)
            provider.lastItem?.representedObject = database.rawValue
        }
        provider.bind(.selectedObject, to: NSUserDefaultsController.shared,
                      withKeyPath: "values.SBQueueChapterDatabase")
        let providerLabel = NSTextField(labelWithString: NSLocalizedString("Chapter provider:", comment: ""))
        providerLabel.bind(.enabled, to: NSUserDefaultsController.shared,
                           withKeyPath: "values.SBQueueLookupChaptersOnline")
        let providerRow = NSStackView(views: [providerLabel, provider])
        providerRow.spacing = 8
        groupContent.addArrangedSubview(providerRow)
        let namesOnly = checkBox("Override chapter names only", key: "SBQueueOverrideChapterNames")
        groupContent.addArrangedSubview(namesOnly)
        for control in [provider as NSControl, namesOnly] {
            control.bind(.enabled, to: NSUserDefaultsController.shared,
                         withKeyPath: "values.SBQueueLookupChaptersOnline")
        }
        let counts = checkBox("Only if chapter counts match", key: "SBQueueChapterNamesOnlyIfMatch")
        counts.bind(.enabled, to: NSUserDefaultsController.shared,
                    withKeyPath: "values.SBQueueOverrideChapterNames")
        counts.bind(NSBindingName("enabled2"), to: NSUserDefaultsController.shared,
                    withKeyPath: "values.SBQueueLookupChaptersOnline")
        let countsRow = NSView()
        counts.translatesAutoresizingMaskIntoConstraints = false
        countsRow.addSubview(counts)
        NSLayoutConstraint.activate([
            counts.leadingAnchor.constraint(equalTo: countsRow.leadingAnchor, constant: 18),
            counts.topAnchor.constraint(equalTo: countsRow.topAnchor),
            countsRow.trailingAnchor.constraint(equalTo: counts.trailingAnchor),
            countsRow.bottomAnchor.constraint(equalTo: counts.bottomAnchor)
        ])
        groupContent.addArrangedSubview(countsRow)

        let preview = checkBox("Create Preview Images at position:", key: "chaptersPreviewTrack")
        stack.addArrangedSubview(preview)

        let position = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
        position.numberOfTickMarks = 7
        position.bind(.value, to: NSUserDefaultsController.shared,
                      withKeyPath: "values.SBChaptersPreviewPosition")
        position.bind(.enabled, to: NSUserDefaultsController.shared,
                      withKeyPath: "values.chaptersPreviewTrack")
        stack.addArrangedSubview(position)
        position.widthAnchor.constraint(equalToConstant: 280).isActive = true

        let labels = NSStackView(views: ["Beginning", "Middle", "End"].map {
            let label = NSTextField(labelWithString: NSLocalizedString($0, comment: "Chapter preview position"))
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            return label
        })
        labels.distribution = .equalSpacing
        stack.addArrangedSubview(labels)
        labels.widthAnchor.constraint(equalTo: position.widthAnchor).isActive = true

        stack.setCustomSpacing(20, after: labels)
        let addDefaults = checkBox("Add default chapters if none exist", key: "SBQueueAddDefaultChapters")
        stack.addArrangedSubview(addDefaults)
        let intervalLabel = NSTextField(labelWithString: NSLocalizedString("Every", comment: "Default chapter interval"))
        let interval = NSPopUpButton(frame: .zero, pullsDown: false)
        for minutes in [1, 2, 5, 10, 15, 20, 30] {
            interval.addItem(withTitle: String(format: NSLocalizedString("%@ minutes", comment: "Default chapter interval"), "\(minutes)"))
            interval.lastItem?.tag = minutes
        }
        interval.bind(.selectedTag, to: NSUserDefaultsController.shared,
                      withKeyPath: "values.SBQueueDefaultChapterInterval")
        interval.bind(.enabled, to: NSUserDefaultsController.shared,
                      withKeyPath: "values.SBQueueAddDefaultChapters")
        let intervalRow = NSStackView(views: [intervalLabel, interval])
        intervalRow.spacing = 8
        intervalRow.edgeInsets = NSEdgeInsets(top: 0, left: 18, bottom: 0, right: 0)
        stack.addArrangedSubview(intervalRow)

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

    private func checkBox(_ title: String, key: String) -> NSButton {
        let button = NSButton(checkboxWithTitle: NSLocalizedString(title, comment: "Chapter preference"),
                              target: nil, action: nil)
        button.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values." + key)
        return button
    }
}


// Draw the border around a real checkbox, retaining native focus and accessibility.
final class CheckboxGroupView: NSView {
    private let checkbox: NSButton

    init(checkbox: NSButton, content: NSView) {
        self.checkbox = checkbox
        super.init(frame: .zero)
        for child in [checkbox, content] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            checkbox.topAnchor.constraint(equalTo: topAnchor),
            checkbox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            trailingAnchor.constraint(greaterThanOrEqualTo: checkbox.trailingAnchor, constant: 12),
            content.topAnchor.constraint(equalTo: checkbox.bottomAnchor, constant: 12),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: 16),
            bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: 16)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let clip = NSBezierPath(rect: bounds)
        clip.appendRect(checkbox.frame.insetBy(dx: -4, dy: -1))
        clip.windingRule = .evenOdd
        clip.addClip()
        var border = bounds.insetBy(dx: 0.5, dy: 0.5)
        border.size.height = checkbox.frame.midY - border.minY
        NSColor.separatorColor.setStroke()
        NSBezierPath(roundedRect: border, xRadius: 5, yRadius: 5).stroke()
    }
}
