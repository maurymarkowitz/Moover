//
//  QueueToolbarDelegate.swift
//  Moover
//
//  Created by Damiano Galassi on 18/07/24.
//

import Cocoa

extension NSToolbarItem.Identifier {
    static let queueSettings: NSToolbarItem.Identifier = NSToolbarItem.Identifier(rawValue: "QueueSettings")
    static let queueAdd: NSToolbarItem.Identifier = NSToolbarItem.Identifier(rawValue: "QueueAdd")
    static let queueRemove: NSToolbarItem.Identifier = NSToolbarItem.Identifier(rawValue: "QueueRemove")
    static let queueItemSettings: NSToolbarItem.Identifier = NSToolbarItem.Identifier(rawValue: "QueueItemSettings")
    static let queueStartStop: NSToolbarItem.Identifier = NSToolbarItem.Identifier(rawValue: "QueueStartStop")
}

class QueueToolbarDelegate: NSObject, NSToolbarDelegate {

    weak var target: AnyObject?

    @MainActor func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {

        if itemIdentifier == .queueSettings {
            return ButtonToolbarItem(itemIdentifier: itemIdentifier,
                                     label: NSLocalizedString("Settings", comment: "Toolbar"),
                                     toolTip: NSLocalizedString("Open Moover settings.", comment: "Toolbar"),
                                     image: "NSPreferencesGeneral",
                                     symbolName: "gearshape",
                                     target: NSApp.delegate,
                                     action: #selector(AppDelegate.showPrefsWindow(_:)))
        } else if itemIdentifier == .queueAdd {
            let item = ButtonToolbarItem(itemIdentifier: itemIdentifier,
                                     label: NSLocalizedString("Add Item", comment: "Toolbar"),
                                     toolTip: NSLocalizedString("Add files or folders to the queue.", comment: "Toolbar"),
                                     image: "NSAddTemplate",
                                     symbolName: "doc.badge.plus",
                                     target: target,
                                     action: #selector(QueueController.open(_:)))
            setDocumentBadge("plus", on: item)
            return item
        } else if itemIdentifier == .queueRemove {
            let item = ButtonToolbarItem(itemIdentifier: itemIdentifier,
                                     label: NSLocalizedString("Remove Item", comment: "Toolbar"),
                                     toolTip: NSLocalizedString("Remove selected items from the queue.", comment: "Toolbar"),
                                     image: "NSRemoveTemplate",
                                     symbolName: "doc.badge.minus",
                                     target: target,
                                     action: #selector(QueueController.removeSelectedItems(_:)))
            setDocumentBadge("minus", on: item)
            return item
        } else if itemIdentifier == .queueStartStop {
            return ButtonToolbarItem(itemIdentifier: itemIdentifier,
                                     label: NSLocalizedString("Start conversion.", comment: "Toolbar"),
                                     toolTip: NSLocalizedString("Start conversion.", comment: "Toolbar"),
                                     image: "playBackTemplate",
                                     symbolName: "play.fill",
                                     target: target,
                                     action: #selector(QueueController.toggleStartStop(_:)))
        }

        return nil
    }

    @MainActor private func setDocumentBadge(_ symbol: String, on item: NSToolbarItem) {
        guard #available(macOS 11, *),
              let document = NSImage(systemSymbolName: "doc", accessibilityDescription: nil),
              let badge = NSImage(systemSymbolName: symbol + ".circle.fill", accessibilityDescription: nil) else { return }

        // Both actions share the same compact canvas and badge geometry.
        let image = NSImage(size: NSSize(width: 24, height: 26), flipped: false) { _ in
            document.draw(in: NSRect(x: 4, y: 2, width: 20, height: 24))
            let badgeRect = NSRect(x: 0, y: 0, width: 13, height: 13)
            NSGraphicsContext.current?.cgContext.clear(badgeRect.insetBy(dx: -0.75, dy: -0.75))
            badge.draw(in: badgeRect)
            return true
        }
        image.isTemplate = true
        item.image = image
        if let button = item.view as? NSButton {
            button.image = image
        }
    }

    @MainActor func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        return [.flexibleSpace, .queueSettings, .space, .queueAdd, .queueRemove, .space, .queueStartStop]
    }

    @MainActor func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        return [.queueStartStop, .queueSettings, .queueAdd, .queueRemove, .flexibleSpace, .space]
    }

    func setState(working: Bool, toolbar: NSToolbar) {
        guard let item = toolbar.items.first(where: { $0.itemIdentifier == .queueStartStop }) else { return }

        if working {
            item.setSymbol(symbolName: "stop.fill", fallbackName: "stopTemplate")
            item.label = NSLocalizedString("Stop conversion.", comment: "Toolbar")
            item.toolTip = NSLocalizedString("Stop conversion.", comment: "Toolbar")
        } else {
            item.setSymbol(symbolName: "play.fill", fallbackName: "playBackTemplate")
            item.label = NSLocalizedString("Start conversion.", comment: "Toolbar")
            item.toolTip = NSLocalizedString("Start conversion.", comment: "Toolbar")
        }
    }
}
