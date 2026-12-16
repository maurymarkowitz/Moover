//
//  ItemViewController.swift
//  Moover
//
//  Created by Damiano Galassi on 11/11/2017.
//

import Cocoa
import MP42Foundation

enum QueueOutputOption {
    case rename(Bool)
    case format(String)
    case optimize(Bool)
    case sendToAppleTV(Bool)
}

protocol ItemViewDelegate: AnyObject {
    @MainActor func edit(item: QueueItem)
    @MainActor func setOutputName(_ name: String, for item: QueueItem) throws
    @MainActor func setOutputDirectory(_ directory: URL, for item: QueueItem) throws
    @MainActor func setOutputOption(_ option: QueueOutputOption, for item: QueueItem) throws
}

final class ItemViewController : NSViewController, NSTextFieldDelegate {

    @objc dynamic let item: QueueItem
    
    @objc dynamic let name: String
    @objc dynamic let path: String
    @objc dynamic var destPath: String

    @IBOutlet private var sourcePathField: NSTextField!
    @IBOutlet private var destinationPathField: NSTextField!
    @IBOutlet private var destinationNameField: NSTextField!

    private var delegate: ItemViewDelegate

    private var statusObserver: NSKeyValueObservation?
    private var actionsObserver: NSKeyValueObservation?

    @IBOutlet var editButton: NSButton!
    @IBOutlet var spinner: NSProgressIndicator!
    private let renameCheckbox = NSButton(checkboxWithTitle: "Set output filename", target: nil, action: nil)
    private let chooseButton = NSButton(title: "Choose…", target: nil, action: nil)
    private let formatPopup = NSPopUpButton()
    private let optimizeCheckbox = NSButton(checkboxWithTitle: "Optimize", target: nil, action: nil)
    private let appleTVCheckbox = NSButton(checkboxWithTitle: "Send to Apple TV", target: nil, action: nil)
    @IBOutlet var tableHeight: NSLayoutConstraint!
    @IBOutlet var tableView: NSTableView!

    override var nibName: NSNib.Name? {
        return "QueueItem"
    }

    init(item: QueueItem, delegate: ItemViewDelegate) {
        self.item = item
        self.name = item.fileURL.lastPathComponent
        self.path = Self.displayPath(item.fileURL.deletingLastPathComponent().path)
        self.destPath = Self.displayPath(item.destURL.deletingLastPathComponent().path)
        self.delegate = delegate
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func displayPath(_ path: String) -> String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let resolvedHomePath = (homePath as NSString).resolvingSymlinksInPath
        let homePaths = [homePath, resolvedHomePath].sorted { $0.count > $1.count }

        for homePath in homePaths where path == homePath || path.hasPrefix(homePath + "/") {
            return "~" + path.dropFirst(homePath.count)
        }
        return path
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        sourcePathField.toolTip = item.fileURL.path
        destinationPathField.toolTip = item.destURL.deletingLastPathComponent().path
        destinationNameField.delegate = self
        refreshDestinationName()
        tableView.deselectAll(self)

        installOutputControls()

        // Observe the item status
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, change in
            guard let s = self else { return }
            DispatchQueue.main.async {
                s.destPath = Self.displayPath(observed.destURL.deletingLastPathComponent().path)
                s.destinationPathField.toolTip = observed.destURL.deletingLastPathComponent().path
                s.refreshDestinationName()

                let canEdit = observed.status == .ready || observed.status == .completed
                s.editButton.isEnabled = canEdit
                s.refreshOutputControls()
                if observed.status != .editing {
                    s.spinner.stopAnimation(nil)
                    s.spinner.isHidden = true
                }
            }
        }

        // Observe the item actions
        actionsObserver = item.observe(\.actions, options: [.initial, .new, .old]) { [weak self] observed, change in
            guard let s = self, let newCount = change.newValue?.count else { return }
            let height = 16.0 * CGFloat(newCount)
            DispatchQueue.main.async {
                s.tableHeight.constant = height
                s.refreshOutputControls()
                s.refreshDestinationName()
            }
        }
    }

    private func installOutputControls() {
        for constraint in view.constraints where
            (constraint.firstItem as AnyObject?) === destinationPathField && constraint.firstAttribute == .trailing ||
            (constraint.firstItem as AnyObject?) === destinationNameField && constraint.firstAttribute == .trailing {
            constraint.isActive = false
        }
        renameCheckbox.target = self
        renameCheckbox.action = #selector(changeRename(_:))
        renameCheckbox.controlSize = .small
        renameCheckbox.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(renameCheckbox)

        chooseButton.target = self
        chooseButton.action = #selector(chooseOutputDirectory(_:))
        chooseButton.controlSize = .small
        chooseButton.bezelStyle = .rounded
        chooseButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(chooseButton)

        formatPopup.addItems(withTitles: ["mp4", "m4v"])
        formatPopup.controlSize = .small
        formatPopup.target = self
        formatPopup.action = #selector(changeOutputFormat(_:))
        optimizeCheckbox.target = self
        optimizeCheckbox.action = #selector(changeOptimize(_:))
        appleTVCheckbox.target = self
        appleTVCheckbox.action = #selector(changeAppleTV(_:))
        optimizeCheckbox.controlSize = .small
        appleTVCheckbox.controlSize = .small
        let formatLabel = NSTextField(labelWithString: NSLocalizedString("Format:", comment: "Output format"))
        formatLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let controls = NSStackView(views: [formatLabel, formatPopup, optimizeCheckbox, appleTVCheckbox])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 12
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)
        if let actions = tableView.enclosingScrollView {
            NSLayoutConstraint.activate([
                controls.leadingAnchor.constraint(equalTo: destinationNameField.leadingAnchor),
                controls.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: 5)
            ])
        }
        NSLayoutConstraint.activate([
            renameCheckbox.leadingAnchor.constraint(equalTo: destinationNameField.trailingAnchor, constant: 8),
            renameCheckbox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            renameCheckbox.centerYAnchor.constraint(equalTo: destinationNameField.centerYAnchor),
            chooseButton.leadingAnchor.constraint(equalTo: destinationPathField.trailingAnchor, constant: 8),
            chooseButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            chooseButton.centerYAnchor.constraint(equalTo: destinationPathField.centerYAnchor)
        ])
        refreshOutputControls()
    }

    private func refreshOutputControls() {
        let enabled = item.status == .ready
        renameCheckbox.isEnabled = enabled
        renameCheckbox.state = item.outputFilenameEnabled ? .on : .off
        chooseButton.isEnabled = enabled
        formatPopup.isEnabled = enabled
        formatPopup.selectItem(withTitle: item.destURL.pathExtension.lowercased() == "m4v" ? "m4v" : "mp4")
        optimizeCheckbox.isEnabled = enabled
        optimizeCheckbox.state = item.actions.contains { $0 is QueueOptimizeAction } ? .on : .off
        appleTVCheckbox.isEnabled = enabled
        appleTVCheckbox.state = item.actions.contains { $0 is QueueSendToiTunesAction } ? .on : .off
        destinationNameField.isEditable = enabled && item.outputFilenameEnabled
    }

    private func apply(_ option: QueueOutputOption) {
        do { try delegate.setOutputOption(option, for: item) }
        catch { presentError(error) }
        refreshOutputControls()
        refreshDestinationName()
    }

    @objc private func changeRename(_ sender: NSButton) { apply(.rename(sender.state == .on)) }
    @objc private func changeOutputFormat(_ sender: NSPopUpButton) {
        if let format = sender.titleOfSelectedItem { apply(.format(format)) }
    }
    @objc private func changeOptimize(_ sender: NSButton) { apply(.optimize(sender.state == .on)) }
    @objc private func changeAppleTV(_ sender: NSButton) { apply(.sendToAppleTV(sender.state == .on)) }

    @objc private func chooseOutputDirectory(_ sender: NSButton) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = item.destURL.deletingLastPathComponent()
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        do {
            try delegate.setOutputDirectory(directory, for: item)
            destPath = Self.displayPath(item.destURL.deletingLastPathComponent().path)
            destinationPathField.toolTip = item.destURL.deletingLastPathComponent().path
            refreshDestinationName()
        } catch { presentError(error) }
    }

    private var displayedDestinationName = ""

    private func refreshDestinationName() {
        let automatic = item.actions.compactMap { $0 as? QueueSetOutputFilenameAction }.first
        if let automatic, item.status != .completed {
            let previewFile: MP42File?
            if let workingFile = item.mp4File, automatic.formattedName(for: workingFile) != nil {
                previewFile = workingFile
            } else if item.metadataLookupFinished || !item.mediaName.isEmpty {
                let file = MP42File()
                if item.actions.contains(where: { $0 is QueueMetadataAction }),
                   let metadata = item.metadataLookupResultForProcessing {
                    file.metadata.merge(metadata, overwrite: true)
                }
                // The lookup cache is transient; the selected identification is
                // persisted with the queue and can still provide a useful preview.
                func addIfMissing(_ key: String, value: any NSCopying & NSObjectProtocol, type: MP42MetadataItemDataType) {
                    guard file.metadata.metadataItemsFiltered(byIdentifier: key).isEmpty else { return }
                    file.metadata.addItem(MP42MetadataItem(identifier: key, value: value,
                                                           dataType: type, extendedLanguageTag: nil))
                }
                if item.format == .movie || item.format == .tv {
                    let kind: MediaKind = item.format == .tv ? .tvShow : .movie
                    addIfMissing(MP42MetadataKeyMediaKind, value: NSNumber(value: kind.rawValue), type: .integer)
                    if !item.mediaName.isEmpty {
                        let key = item.format == .tv ? MP42MetadataKeyTVShow : MP42MetadataKeyName
                        addIfMissing(key, value: item.mediaName as NSString, type: .string)
                    }
                    if let season = item.seasonNumber {
                        addIfMissing(MP42MetadataKeyTVSeason, value: NSNumber(value: season), type: .integer)
                    }
                    if let episode = item.episodeNumber {
                        addIfMissing(MP42MetadataKeyTVEpisodeNumber, value: NSNumber(value: episode), type: .integer)
                    }
                }
                previewFile = file
            } else {
                previewFile = nil
            }
            if let previewFile, let name = automatic.formattedName(for: previewFile) {
                destinationNameField.stringValue = name + "." + item.destURL.pathExtension
                destinationNameField.placeholderString = ""
            } else {
                destinationNameField.stringValue = ""
                destinationNameField.placeholderString = NSLocalizedString("Calculated when prepared", comment: "Pending output filename")
            }
        } else {
            destinationNameField.stringValue = item.destURL.lastPathComponent
            destinationNameField.placeholderString = ""
        }
        destinationNameField.textColor = automatic != nil && item.status != .completed ? .secondaryLabelColor : .controlTextColor
        displayedDestinationName = destinationNameField.stringValue
        destinationNameField.toolTip = automatic == nil ? item.destURL.path : NSLocalizedString("The automatic name may change if the metadata changes. Enter a name to use it instead.", comment: "Automatic output filename")
        destinationNameField.isEditable = item.status == .ready && item.outputFilenameEnabled
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        if notification.object as? NSTextField === destinationNameField {
            destinationNameField.currentEditor()?.textColor = .controlTextColor
        }
    }

    @IBAction private func changeOutputName(_ sender: NSTextField) {
        guard sender.stringValue != displayedDestinationName else {
            refreshDestinationName()
            return
        }
        do {
            try delegate.setOutputName(sender.stringValue, for: item)
        } catch {
            presentError(error)
        }
        refreshDestinationName()
    }

    @IBAction func edit(_ sender: Any) {
        spinner.isHidden = false
        spinner.startAnimation(nil)
        delegate.edit(item: item)
    }

}
