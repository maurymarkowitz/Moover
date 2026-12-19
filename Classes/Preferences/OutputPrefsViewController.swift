//
//  OutputPrefsViewController.swift
//  Moover
//
//  Created by Damiano Galassi on 30/11/2017.
//

import Cocoa
import MP42Foundation

class OutputPrefsViewController: NSViewController, TokenChangeObserver {

    @IBOutlet var setQueueOutputFilenameButton: NSButton!
    @IBOutlet var movieField: NSTokenField!
    @IBOutlet var tvShowField: NSTokenField!

    var moviePopover: NSPopover?
    var tvShowPopover: NSPopover?

    let tokenDelegate: TokenDelegate
    private let queuePreferences = QueuePreferences()
    private var rowEditing = false
    private var rowMovieTokens: [Token] = []
    private var rowTVShowTokens: [Token] = []
    private let locationPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let fileTypePopUp = NSPopUpButton(frame: .zero, pullsDown: false)

    override var nibName: NSNib.Name? {
        return "OutputPrefsViewController"
    }

    init() {
        let separators: CharacterSet = CharacterSet(charactersIn: "{}")
        self.tokenDelegate = TokenDelegate(displayMenu: true,
                                           displayString: { localizedMetadataKeyName($0.text.trimmingCharacters(in: separators)) })
        super.init(nibName: nil, bundle: nil)
        self.title = NSLocalizedString("Filename", comment: "")
    }

    convenience init(rowMovieTokens: [Token], rowTVShowTokens: [Token]) {
        self.init()
        rowEditing = true
        self.rowMovieTokens = Self.copyTokens(rowMovieTokens)
        self.rowTVShowTokens = Self.copyTokens(rowTVShowTokens)
    }

    var editedMovieTokens: [Token] { Self.copyTokens(rowMovieTokens) }
    var editedTVShowTokens: [Token] { Self.copyTokens(rowTVShowTokens) }

    private static func copyTokens(_ tokens: [Token]) -> [Token] {
        guard let data = try? JSONEncoder().encode(tokens),
              let copy = try? JSONDecoder().decode([Token].self, from: data) else { return tokens }
        return copy
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()

        if rowEditing {
            setQueueOutputFilenameButton.isHidden = true
        } else {
            addQueueOutputControls()
        }

        tokenDelegate.delegate = self

        movieField.delegate = tokenDelegate
        tvShowField.delegate = tokenDelegate

        movieField.tokenizingCharacterSet = CharacterSet(charactersIn: "/")
        tvShowField.tokenizingCharacterSet = CharacterSet(charactersIn: "/")

        movieField.objectValue = rowEditing ? rowMovieTokens : MetadataPrefs.movieFormatTokens
        tvShowField.objectValue = rowEditing ? rowTVShowTokens : MetadataPrefs.tvShowFormatTokens
    }

    private func addQueueOutputControls() {
        let locationLabel = NSTextField(labelWithString: NSLocalizedString("Location:", comment: "Filename preference"))
        let fileTypeLabel = NSTextField(labelWithString: NSLocalizedString("File Type:", comment: "Filename preference"))
        locationPopUp.translatesAutoresizingMaskIntoConstraints = false
        fileTypePopUp.translatesAutoresizingMaskIntoConstraints = false
        locationPopUp.target = self
        locationPopUp.action = #selector(selectLocation(_:))
        fileTypePopUp.target = self
        fileTypePopUp.action = #selector(selectFileType(_:))
        fileTypePopUp.addItems(withTitles: ["MP4", "M4V"])

        let locationRow = NSStackView(views: [locationLabel, locationPopUp])
        locationRow.orientation = .horizontal
        locationRow.alignment = .centerY
        locationRow.spacing = 8
        let fileTypeRow = NSStackView(views: [fileTypeLabel, fileTypePopUp])
        fileTypeRow.orientation = .horizontal
        fileTypeRow.alignment = .centerY
        fileTypeRow.spacing = 8
        let controls = NSStackView(views: [locationRow, fileTypeRow])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 8
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)

        if let topConstraint = setQueueOutputFilenameButton.superview?.constraints.first(where: {
            $0.firstItem === setQueueOutputFilenameButton && $0.firstAttribute == .top
        }) {
            topConstraint.isActive = false
        }

        NSLayoutConstraint.activate([
            locationLabel.widthAnchor.constraint(equalToConstant: 64),
            fileTypeLabel.widthAnchor.constraint(equalTo: locationLabel.widthAnchor),
            locationPopUp.widthAnchor.constraint(equalToConstant: 260),
            fileTypePopUp.widthAnchor.constraint(equalToConstant: 120),
            controls.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 69),
            controls.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            setQueueOutputFilenameButton.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: 16)
        ])

        prepareLocationPopUp()
        fileTypePopUp.selectItem(at: queuePreferences.fileType == "m4v" ? 1 : 0)
    }

    private func prepareLocationPopUp() {
        locationPopUp.removeAllItems()

        let sameAsFile = NSMenuItem(title: NSLocalizedString("Same as file", comment: "Queue destination"), action: nil, keyEquivalent: "")
        sameAsFile.representedObject = NSNull()
        locationPopUp.menu?.addItem(sameAsFile)
        locationPopUp.menu?.addItem(.separator())

        var destinations: [URL] = []
        if let moviesFolder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first {
            destinations.append(moviesFolder)
        }
        if let currentDestination = queuePreferences.destination, !destinations.contains(currentDestination) {
            destinations.insert(currentDestination, at: 0)
        }
        if let recentPaths = UserDefaults.standard.array(forKey: "SBQueueRecentDestinations") as? [String] {
            for path in recentPaths {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                if FileManager.default.fileExists(atPath: url.path), !destinations.contains(url) {
                    destinations.append(url)
                }
            }
        }

        for url in destinations {
            let values = try? url.resourceValues(forKeys: [.localizedNameKey])
            let item = NSMenuItem(title: values?.localizedName ?? url.lastPathComponent, action: nil, keyEquivalent: "")
            item.representedObject = url
            locationPopUp.menu?.addItem(item)
        }

        locationPopUp.menu?.addItem(.separator())
        let other = NSMenuItem(title: NSLocalizedString("Other…", comment: "Queue destination"), action: nil, keyEquivalent: "")
        other.representedObject = "chooseDestination"
        locationPopUp.menu?.addItem(other)

        if let destination = queuePreferences.destination,
           let item = locationPopUp.menu?.items.first(where: { ($0.representedObject as? URL) == destination }) {
            locationPopUp.select(item)
        } else {
            locationPopUp.selectItem(at: 0)
        }
    }

    @objc private func selectLocation(_ sender: NSPopUpButton) {
        guard let selectedItem = sender.selectedItem else { return }
        if selectedItem.representedObject as? String == "chooseDestination" {
            chooseDestination(nil)
            return
        }
        queuePreferences.destination = selectedItem.representedObject as? URL
    }

    @objc private func chooseDestination(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.queuePreferences.destination = url
            var recentPaths = UserDefaults.standard.array(forKey: "SBQueueRecentDestinations") as? [String] ?? []
            recentPaths.removeAll { $0 == url.path }
            recentPaths.insert(url.path, at: 0)
            UserDefaults.standard.set(Array(recentPaths.prefix(6)), forKey: "SBQueueRecentDestinations")
            self.prepareLocationPopUp()
        }
    }

    @objc private func selectFileType(_ sender: NSPopUpButton) {
        queuePreferences.fileType = sender.indexOfSelectedItem == 1 ? "m4v" : "mp4"
    }

    private func save() {
        guard let movieTokens = movieField.objectValue as? [Token],
              let tvTokens = tvShowField.objectValue as? [Token] else { return }
        if rowEditing {
            rowMovieTokens = Self.copyTokens(movieTokens)
            rowTVShowTokens = Self.copyTokens(tvTokens)
        } else {
            MetadataPrefs.movieFormatTokens = movieTokens
            MetadataPrefs.tvShowFormatTokens = tvTokens
        }
    }

    // MARK: Actions

    @IBAction func showMovieTokens(_ sender: NSView) {
        if let popover = tvShowPopover {
            popover.close()
            tvShowPopover = nil
        }
        if let popover = moviePopover {
            popover.close()
            moviePopover = nil
        }
        else {
            moviePopover = showTokensPopover(tokens: MP42Metadata.writableMetadata, view: sender)
        }
    }

    @IBAction func showTvShowTokens(_ sender: NSView) {
        if let popover = moviePopover {
            popover.close()
            moviePopover = nil
        }
        if let popover = tvShowPopover {
            popover.close()
            tvShowPopover = nil
        }
        else {
            tvShowPopover = showTokensPopover(tokens: MP42Metadata.writableMetadata, view: sender)
        }
    }

    private func showTokensPopover(tokens: [String], view: NSView) -> NSPopover {
        let tokensController = TokensViewController(tokens: tokens)
        let p = NSPopover()
        p.contentViewController = tokensController
        p.show(relativeTo: view.bounds, of: view, preferredEdge: NSRectEdge.maxY)
        return p
    }

    // MARK: Format Token Field Delegate

    func tokenDidChange(_ obj: Notification?) {
        save()
    }

}
