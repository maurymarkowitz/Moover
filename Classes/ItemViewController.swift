//
//  ItemViewController.swift
//  Moover
//
//  Created by Damiano Galassi on 11/11/2017.
//

import Cocoa

protocol ItemViewDelegate: AnyObject {
    @MainActor func edit(item: QueueItem)
}

final class ItemViewController : NSViewController {

    @objc dynamic let item: QueueItem
    
    @objc dynamic let name: String
    @objc dynamic let path: String
    @objc dynamic var destPath: String

    @IBOutlet private var sourcePathField: NSTextField!
    @IBOutlet private var destinationPathField: NSTextField!

    private var delegate: ItemViewDelegate

    private var statusObserver: NSKeyValueObservation?
    private var actionsObserver: NSKeyValueObservation?

    @IBOutlet var editButton: NSButton!
    @IBOutlet var spinner: NSProgressIndicator!
    @IBOutlet var tableHeight: NSLayoutConstraint!
    @IBOutlet var tableView: NSTableView!

    override var nibName: NSNib.Name? {
        return "QueueItem"
    }

    init(item: QueueItem, delegate: ItemViewDelegate) {
        self.item = item
        self.name = item.fileURL.lastPathComponent
        self.path = Self.displayPath(item.fileURL.path)
        self.destPath = Self.displayPath(item.destURL.path)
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
        destinationPathField.toolTip = item.destURL.path
        tableView.deselectAll(self)

        // Observe the item status
        statusObserver = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, change in
            guard let s = self else { return }
            DispatchQueue.main.async {
                s.destPath = Self.displayPath(observed.destURL.path)
                s.destinationPathField.toolTip = observed.destURL.path

                let canEdit = observed.status == .ready || observed.status == .completed
                s.editButton.isEnabled = canEdit
                if observed.status != .editing {
                    s.spinner.stopAnimation(nil)
                    s.spinner.isHidden = true
                }
            }
        }

        // Observe the item actions
        actionsObserver = item.observe(\.actions, options: [.initial, .new, .old]) { [weak self] observed, change in
            guard let s = self, let newCount = change.newValue?.count else { return }
            let count = newCount - (change.oldValue?.count ?? 0)
            let height = 16.0 * CGFloat(count >= 0 ? count : 1)
            DispatchQueue.main.async {
                s.tableHeight.constant = height
            }
        }
    }

    @IBAction func edit(_ sender: Any) {
        spinner.isHidden = false
        spinner.startAnimation(nil)
        delegate.edit(item: item)
    }
}
