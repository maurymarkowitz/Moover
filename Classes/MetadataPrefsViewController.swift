//
//  MetadataPrefsViewController.swift
//  Moover
//
//  Created by Damiano Galassi on 10/08/2017.
//

import Cocoa
import MP42Foundation

class MetadataPrefsViewController : NSViewController, NSTableViewDelegate, NSTableViewDataSource, TokenChangeObserver {

    @IBOutlet var builtInTokenField: NSTokenField!
    @IBOutlet var addMetadataPopUpButton: NSPopUpButton!
    @IBOutlet var removeMetadataButton: NSButton!

    @IBOutlet var tableView: NSTableView!
    @IBOutlet var availableValuesLabel: NSTextField!
    @IBOutlet private var headingLabel: NSTextField!

    @IBOutlet var typesController: NSArrayController!
    @objc var types: [String]

    var movieMap: MetadataResultMap
    var tvShowMap: MetadataResultMap

    var map: MetadataResultMap

    var currentTokens: [String]

    var selectionObserver: NSKeyValueObservation?
    let sort: (MetadataResultMapItem, MetadataResultMapItem) -> Bool

    let tokenDelegate: TokenDelegate
    let tableTokenDelegate: TokenDelegate
    private let applySetPopUp = NSPopUpButton()
    private var presetsObserver: NSObjectProtocol?
    private let savesToPreferences: Bool

    override var nibName: NSNib.Name? {
        return "MetadataPrefsViewController"
    }

    convenience init() {
        self.init(
            movieMap: MetadataPrefs.movieResultMap,
            tvShowMap: MetadataPrefs.tvShowResultMap,
            savesToPreferences: true
        )
    }

    init(movieMap: MetadataResultMap,
         tvShowMap: MetadataResultMap,
         savesToPreferences: Bool) {
        self.types = [NSLocalizedString("Movie", comment: ""), NSLocalizedString("TV Show", comment: "")]
        self.movieMap = movieMap
        self.tvShowMap = tvShowMap
        self.map = movieMap
        self.currentTokens = []
        self.savesToPreferences = savesToPreferences

        let context = MP42Metadata.availableMetadata
        self.sort = { (obj1: MetadataResultMapItem ,obj2: MetadataResultMapItem) -> Bool in
            if let right = context.firstIndex(of: obj1.key),
                let left = context.firstIndex(of: obj2.key) {
                return right > left ? false : true
            }
            return false
        }

        self.tokenDelegate = TokenDelegate(displayMenu: false, displayString: { MetadataResult.Key.localizedDisplayName(key: $0.text) })
        self.tableTokenDelegate = TokenDelegate(displayMenu: true, displayString: { MetadataResult.Key.localizedDisplayName(key: $0.text) })

        super.init(nibName: nil, bundle: nil)

        self.title = NSLocalizedString("Fields", comment: "")
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        if savesToPreferences {
            addApplySetControl()
        }

        tokenDelegate.delegate = self
        tableTokenDelegate.delegate = self

        builtInTokenField.tokenizingCharacterSet = CharacterSet(charactersIn: "/")
        builtInTokenField.delegate = tokenDelegate

        if let menu = addMetadataPopUpButton.menu {
            for (index, key) in MP42Metadata.writableMetadata.enumerated() {
                let item = NSMenuItem(title: localizedMetadataKeyName(key), action: nil, keyEquivalent: "")
                item.tag = index
                item.representedObject = key
                menu.addItem(item)
            }
        }

        selectionObserver = typesController.observe(\.selectionIndex, options: [.initial, .new]) { [weak self] observed, change in
            guard let s = self else { return }
            if observed.selectionIndex > 0 {
                s.currentTokens = MetadataResult.Key.tvShowKeysStrings
                s.map = s.tvShowMap
            }
            else {
                s.currentTokens = MetadataResult.Key.movieKeysStrings
                s.map = s.movieMap
            }
            s.map.items.sort(by: s.sort)
            s.tableView.reloadData()
            s.builtInTokenField.stringValue = s.currentTokens.reduce("", { "\($0)/\($1)" })

            s.updateControlsState()
        }

        updateControlsState()
    }

    private func addApplySetControl() {
        let label = NSTextField(labelWithString: NSLocalizedString("Apply Set:", comment: "Metadata preference"))
        label.translatesAutoresizingMaskIntoConstraints = false
        applySetPopUp.translatesAutoresizingMaskIntoConstraints = false
        applySetPopUp.target = self
        applySetPopUp.action = #selector(applySetChanged(_:))
        applySetPopUp.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        view.addSubview(label)
        view.addSubview(applySetPopUp)

        if let topConstraint = headingLabel.superview?.constraints.first(where: {
            $0.firstItem === headingLabel && $0.firstAttribute == .top && $0.secondItem === view
        }) {
            topConstraint.isActive = false
        }

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            label.centerYAnchor.constraint(equalTo: applySetPopUp.centerYAnchor),
            applySetPopUp.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            applySetPopUp.topAnchor.constraint(equalTo: view.topAnchor, constant: 20),
            applySetPopUp.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
            headingLabel.topAnchor.constraint(equalTo: applySetPopUp.bottomAnchor, constant: 12)
        ])

        rebuildApplySetMenu()
        presetsObserver = NotificationCenter.default.addObserver(forName: PresetManager.updateNotification,
                                                                object: nil,
                                                                queue: .main) { [weak self] _ in
            self?.rebuildApplySetMenu()
        }
    }

    private func rebuildApplySetMenu() {
        let selectedTitle = UserDefaults.standard.string(forKey: "SBQueueSet")
        applySetPopUp.removeAllItems()
        applySetPopUp.addItem(withTitle: NSLocalizedString("None", comment: "No metadata preset"))
        applySetPopUp.lastItem?.representedObject = NSNull()
        for preset in PresetManager.shared.metadataPresets {
            applySetPopUp.addItem(withTitle: preset.title)
            applySetPopUp.lastItem?.representedObject = preset
        }
        if let selectedTitle, applySetPopUp.itemTitles.contains(selectedTitle) {
            applySetPopUp.selectItem(withTitle: selectedTitle)
        } else {
            applySetPopUp.selectItem(at: 0)
            UserDefaults.standard.removeObject(forKey: "SBQueueSet")
        }
    }

    @objc private func applySetChanged(_ sender: NSPopUpButton) {
        if let preset = sender.selectedItem?.representedObject as? MetadataPreset {
            UserDefaults.standard.set(preset.title, forKey: "SBQueueSet")
        } else {
            UserDefaults.standard.removeObject(forKey: "SBQueueSet")
        }
    }

    private func updateControlsState() {
        removeMetadataButton.isEnabled = tableView.selectedRow != -1
    }

    private func save() {
        guard savesToPreferences else { return }
        MetadataPrefs.movieResultMap = movieMap
        MetadataPrefs.tvShowResultMap = tvShowMap
    }

    @IBAction func addMetadataItem(_ sender: NSPopUpButton) {
        if let key = sender.selectedItem?.representedObject as? String {
            let item = MetadataResultMapItem(key: key)
            map.items.append(item)
            map.items.sort(by: sort)
            if let index = map.items.firstIndex(where: { $0 === item }) {
                tableView.insertRows(at: IndexSet(integer: index), withAnimation: .slideUp)
            }
            save()
        }
    }

    @IBAction func removeMetadata(_ sender: Any) {
        for index in tableView.selectedRowIndexes.reversed() {
            map.items.remove(at: index)
        }
        tableView.removeRows(at: tableView.selectedRowIndexes, withAnimation: .slideDown)
        save()
    }

    @IBAction func restoreDefaults(_ sender: Any) {
        if typesController.selectionIndex > 0 {
            tvShowMap = MetadataResultMap.tvShowDefaultMap;
            map = tvShowMap;
        }
        else {
            movieMap = MetadataResultMap.movieDefaultMap;
            map = movieMap;
        }
        map.items.sort(by: sort)
        tableView.reloadData()
        save()
    }

    // MARK: Table View

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateControlsState()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView == self.tableView {
            return map.items.count
        } else {
            return 0
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView == self.tableView {

            let item = map.items[row]

            if tableColumn?.identifier == NSUserInterfaceItemIdentifier("annotation"),
                let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("annotation"), owner: self) as? NSTableCellView {
                cell.textField?.stringValue = item.localizedKeyDisplayName
                return cell
            }
            else if tableColumn?.identifier == NSUserInterfaceItemIdentifier("value"),
                let cell = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier("value"), owner: self) as? TokenCellView {
                cell.tokenView.delegate = tableTokenDelegate
                cell.tokenView.tokenizingCharacterSet = CharacterSet(charactersIn: "/")
                cell.tokenView.objectValue = item.value
                return cell
            }
        }

        return nil
    }

    // MARK: Format Token Field Delegate

    func tokenDidChange(_ obj: Notification?) {
        if let tokenField = obj?.object as? NSTokenField {
            let row = tableView.row(for: tokenField)

            if row != -1, let tokens = tokenField.objectValue as? [Token] {
                map.items[row].value = tokens
            }
        }

        save()
    }

}
