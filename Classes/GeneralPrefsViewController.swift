//
//  GeneralPrefsViewController.swift
//  Moover
//
//  Created by Damiano Galassi on 06/02/2018.
//

import Cocoa
import MP42Foundation

class GeneralPrefsViewController: NSViewController {

    init() {
        super.init(nibName: nil, bundle: nil)
        self.title = NSLocalizedString("General", comment: "")
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var nibName: NSNib.Name? {
        return "GeneralPrefsViewController"
    }

    // MARK: Save As location popUp

    @IBOutlet var saveLocationPopUp: NSPopUpButton!
    @IBOutlet var ratingsCountryPopUp: NSPopUpButton!

    private let customLocationTag = 2

    override func viewDidLoad() {
        super.viewDidLoad()
        prepareSaveLocationPopUp()
        addQueueDefaultsControls()
    }

    private func addQueueDefaultsControls() {
        QueuePreferences.registerUserDefaults()

        let controls = [
            (NSLocalizedString("Optimize MP4 output files", comment: "General queue setting"), "SBQueueOptimize"),
            (NSLocalizedString("Send completed files to Apple TV / iTunes", comment: "General queue setting"), "SBQueueSendToiTunes"),
            (NSLocalizedString("Show Notification When Done", comment: "General queue setting"), "SBQueueShowDoneNotification")
        ]
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (title, key) in controls {
            let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
            button.bind(.value, to: NSUserDefaultsController.shared, withKeyPath: "values." + key)
            stack.addArrangedSubview(button)
        }

        view.addSubview(stack)
        if let ratingsTopConstraint = ratingsCountryPopUp.superview?.constraints.first(where: {
            $0.firstItem === ratingsCountryPopUp && $0.firstAttribute == .top
        }) {
            ratingsTopConstraint.isActive = false
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: saveLocationPopUp.leadingAnchor),
            stack.topAnchor.constraint(equalTo: saveLocationPopUp.bottomAnchor, constant: 8),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            ratingsCountryPopUp.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 12)
        ])
    }

    private func menuItem(url: URL) -> NSMenuItem {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 16, height: 16)

        let values = try? url.resourceValues(forKeys: [.localizedNameKey])
        let title = values?.localizedName ?? url.lastPathComponent

        let item = NSMenuItem(title: title, action: #selector(setSaveLocation(_:)), keyEquivalent: "")
        item.image = icon
        item.target = self
        item.representedObject = url
        item.toolTip = url.path
        item.tag = customLocationTag
        return item
    }

    /// Rebuilds the custom folder item, then selects the current location.
    private func prepareSaveLocationPopUp() {
        guard let menu = saveLocationPopUp.menu else { return }

        if let item = menu.items.first(where: { $0.tag == customLocationTag }) {
            menu.removeItem(item)
        }

        if let url = Prefs.saveAsCustomLocation {
            menu.insertItem(NSMenuItem.separator(), at: 2)
            menu.insertItem(menuItem(url: url), at: 3)
        }

        selectCurrentSaveLocation()
    }

    private func selectCurrentSaveLocation() {
        let location = Prefs.saveAsLocation

        if location == .custom && Prefs.saveAsCustomLocation == nil {
            saveLocationPopUp.selectItem(withTag: SaveAsLocation.automatic.rawValue)
        } else {
            saveLocationPopUp.selectItem(withTag: location.rawValue)
        }
    }

    @IBAction func setSaveLocation(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL {
            Prefs.saveAsCustomLocation = url
            Prefs.saveAsLocation = .custom
        } else {
            Prefs.saveAsLocation = SaveAsLocation(rawValue: sender.tag) ?? .automatic
        }
    }

    @IBAction func chooseSaveLocation(_ sender: Any) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true

        panel.begin { response in
            if response == .OK, let url = panel.url {
                Prefs.saveAsCustomLocation = url
                Prefs.saveAsLocation = .custom
            }
            self.prepareSaveLocationPopUp()
        }
    }

    @IBAction func clearRecentSearches(_ sender: Any) {
        MetadataSearchController.clearRecentSearches()
    }

    @IBAction func deleteCachedMetadata(_ sender: Any) {
        MetadataSearchController.deleteCachedMetadata()
    }

    @IBAction func updateRatingsCountry(_ sender: Any) {
        // Unused
    }

    @objc dynamic var ratingsCountries: [String] { return Ratings.shared.countries.map { $0.displayName } }

    @objc dynamic var logFormatOptions: [String] {
        return [
            NSLocalizedString("Time Only", comment: ""),
            NSLocalizedString("Date and Time", comment: "")
        ]
    }
    
}
