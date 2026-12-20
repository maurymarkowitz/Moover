//
//  AppDelegate.swift
//  Moover
//
//  Created by Damiano Galassi on 16/02/2018.
//

import Cocoa
import MP42Foundation

final class DocumentController : NSDocumentController {

    private var openPanel: NSOpenPanel?

    override func openDocument(_ sender: Any?) {
        if let openPanel = self.openPanel {
            openPanel.makeKeyAndOrderFront(self)
        } else {
            QueueController.shared.showWindow(self)
            QueueController.shared.open(sender)
        }
    }

    override func beginOpenPanel(_ openPanel: NSOpenPanel, forTypes inTypes: [String]?, completionHandler: @escaping (Int) -> Void) {
        if self.openPanel == nil {
            self.openPanel = openPanel
        }
        super.beginOpenPanel(openPanel, forTypes: inTypes, completionHandler: { result in self.openPanel = nil; completionHandler(result) } )
    }

    private func dismissOpenPanel() {
        self.openPanel?.close()
        self.openPanel = nil
    }

    override func addDocument(_ document: NSDocument) {
        self.dismissOpenPanel()
        super.addDocument(document)
    }

    override func openDocument(withContentsOf url: URL, display displayDocument: Bool, completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        guard QueueController.shared.enqueueOpenedFile(url) else {
            completionHandler(nil, false, NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [NSLocalizedDescriptionKey: NSLocalizedString("Moover can only queue supported video files or folders containing them.", comment: "Open file error")]))
            return
        }

        completionHandler(nil, false, nil)
    }

    func openInEditor(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false

        if #available(macOS 11, *) {
            panel.allowedContentTypes = MP42FileImporter.supportedContentTypes()
        } else {
            panel.allowedFileTypes = MP42FileImporter.supportedFileFormats()
        }

        panel.begin { response in
            guard response == .OK else { return }
            for url in panel.urls {
                self.openDocumentInEditor(withContentsOf: url, display: true) { _, _, error in
                    if let error {
                        NSApp.presentError(error)
                    }
                }
            }
        }
    }

    private func openDocumentInEditor(withContentsOf url: URL, display displayDocument: Bool, completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        let ext = url.pathExtension.lowercased()

        if ["mkv", "mka", "mks", "mov", "264", "h264"].contains(ext) {
            do {
                let doc = try self.openUntitledDocumentAndDisplay(displayDocument)
                completionHandler(doc, false, nil)
                if let windowController = doc.windowControllers.first as? DocumentWindowController {
                    windowController.showImportSheet(fileURLs: [url])
                }
            } catch {
                completionHandler(nil, false, error)
            }
        }
        else {
            super.openDocument(withContentsOf: url, display: displayDocument, completionHandler: completionHandler)
        }
    }

    override func document(for url: URL) -> NSDocument? {
        return self.documents.first { $0.fileURL == url }
    }
}

@NSApplicationMain
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {

    @IBOutlet weak var sendToExternalApp: NSMenuItem!

    @MainActor private lazy var prefsController: PrefsWindowController = {
        return PrefsWindowController()
    }()

    // The hosted parser suite must not restore/save the user's queue or start lookups.
    private var isParserRegressionRun: Bool {
        ProcessInfo.processInfo.environment["MOOVER_PARSER_REGRESSION"] == "1"
    }

    private let logger = Logger.shared

    @MainActor private lazy var activityWindowController: ActivityWindowController = {
        return ActivityWindowController(logger: logger)
    }()

    @MainActor private lazy var documentController: DocumentController = {
        return DocumentController()
    }()

    @MainActor private func runDonateAlert() {
        let defaults = UserDefaults.standard
        let firstLaunch = defaults.bool(forKey: "SBFirstLaunch") ? false : true

        let donateNagTime = Double(60 * 60 * 24 * 7)
        let donateNagTimeLong = Double(60 * 60 * 24 * 180)

        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let lastVersion = defaults.string(forKey: "SBDonateAskVersion") ?? ""

        let versionChanged = currentVersion != lastVersion

        if versionChanged {
            defaults.set(currentVersion, forKey: "SBDonateAskVersion")

            let lastDonateDate = defaults.object(forKey: "SBDonateAskDate") as? Date
            let timePassed = lastDonateDate == nil || (-1 * (lastDonateDate?.timeIntervalSinceNow ?? 0)) >= donateNagTimeLong

            if timePassed {
                defaults.removeObject(forKey: "SBWarningDonate")
                defaults.removeObject(forKey: "SBFirstLaunch")
                defaults.removeObject(forKey: "SBDonateAskDate")
            }
        }

        if defaults.bool(forKey: "SBWarningDonate") == false {
            let lastDonateDate = defaults.object(forKey: "SBDonateAskDate") as? Date
            let timePassed = lastDonateDate == nil || (-1 * (lastDonateDate?.timeIntervalSinceNow ?? 0)) >= donateNagTime

            if firstLaunch == false && timePassed {
                defaults.set(Date(), forKey: "SBDonateAskDate")

                let alert = NSAlert()
                alert.messageText = NSLocalizedString("Support Moover", comment: "Donation -> title")
                alert.informativeText = NSLocalizedString(" A lot of time and effort have gone into development, coding, and refinement.\n If you enjoy using it, please consider showing your appreciation with a donation.", comment: "Donation -> message")
                alert.alertStyle = .informational

                alert.addButton(withTitle: NSLocalizedString("Donate", comment: "Donation -> button"))
                let noDonateButton = alert.addButton(withTitle: NSLocalizedString("Nope", comment: "Donation -> button"))
                noDonateButton.keyEquivalent = String(format: "%c", 0x1b) // escape key

                let allowAgain = lastDonateDate != nil //hide the "don't show again" check the first time - give them time to try the app
                alert.showsSuppressionButton = allowAgain

                if allowAgain {
                    alert.suppressionButton?.title = NSLocalizedString("Don't ask me about this again for this version.", comment: "Donation -> button")
                }

                let donateResult = alert.runModal()

                if donateResult == .alertFirstButtonReturn {
                    donate(self)
                }

                if allowAgain {
                    defaults.set(alert.suppressionButton?.state != .on, forKey: "SBWarningDonate")
                }
            }
        }

        if firstLaunch {
            defaults.set(true, forKey: "SBFirstLaunch")
        }
    }

    // MARK: delegates

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        let acceptedAllFiles = filenames
            .map { QueueController.shared.enqueueOpenedFile(URL(fileURLWithPath: $0)) }
            .allSatisfy { $0 }
        sender.reply(toOpenOrPrint: acceptedAllFiles ? .success : .failure)
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        if isParserRegressionRun { return }
        Prefs.register()
        MetadataPrefs.register()

        _ = documentController
        _ = activityWindowController

        logger.clear()
        MP42File.setGlobalLogger(logger)

        _ = QueueController.shared

        if Prefs.showQueueWindow {
            QueueController.shared.showWindow(self)
        }

        if #available(macOS 10.15, *) {
            sendToExternalApp.title = NSLocalizedString("Send to TV", comment: "Send to tv app menu item")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        //if Prefs.suppressDonationAlert == false {
        //    runDonateAlert()
        //}
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if isParserRegressionRun { return false }
        if !flag {
            QueueController.shared.showWindow(self)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isParserRegressionRun { return .terminateNow }
        let state = QueueController.shared.status

        if state == .working {
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("Are you sure you want to quit Moover?", comment: "Quit alert title.")
            alert.informativeText = NSLocalizedString("Your current queue will be lost. Do you want to quit anyway?", comment: "Quit alert description.")
            alert.addButton(withTitle: NSLocalizedString("Quit", comment: "Quit alert default action."))
            alert.addButton(withTitle: NSLocalizedString("Don't Quit", comment: "Quit alert cancel action."))
            alert.alertStyle = .critical

            let result = alert.runModal()
            return result == .alertFirstButtonReturn ? .terminateNow : .terminateCancel

        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        if isParserRegressionRun { return }
        do {
            try PresetManager.shared.save()
            try QueueController.shared.saveToDisk()
        } catch {
            logger.write(toLog: "Failed to save queue to disk!")
        }
        Prefs.showQueueWindow = QueueController.shared.window?.isVisible ?? false
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if isParserRegressionRun { return false }
        if Prefs.showOpenPanelAtLaunch {
            documentController.openDocument(self)
        }
        return false
    }

    @IBAction func toggleStartStop(_ sender: Any?) {
        QueueController.shared.toggleStartStop(sender)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if isParserRegressionRun { return false }
        let action = menuItem.action

        if action == #selector(toggleStartStop(_:)) {
            let state = QueueController.shared.status
            if state == .working {
                menuItem.title = NSLocalizedString("Stop Queue", comment: "Main Menu -> Stop Queue")
            } else {
                menuItem.title = NSLocalizedString("Start Queue", comment: "Main Menu -> Start Queue")
            }
        }

        return true
    }

    // MARK: actions

    @IBAction func openInQueue(_ sender: Any) {
        QueueController.shared.showWindow(self)
        QueueController.shared.open(sender)
    }

    @IBAction func openInEditor(_ sender: Any) {
        documentController.openInEditor(sender)
    }

    @IBAction func showQueueWindow(_ sender: Any) {
        QueueController.shared.showWindow(self)
    }

    @IBAction func showPrefsWindow(_ sender: Any) {
        prefsController.showWindow(self)
    }

    @MainActor func showSubtitlePreferences() {
        prefsController.showSubtitles()
    }

    @IBAction func showDebugLog(_ sender: Any) {
        activityWindowController.showWindow(self)
    }

    @IBAction func showAboutPanel(_ sender: Any?) {
        var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
        if let applicationIcon = NSApp.applicationIconImage {
            options[.applicationIcon] = applicationIcon
        }

        if let creditsURL = Bundle.main.url(forResource: "Credits", withExtension: "rtf"),
           let creditsData = try? Data(contentsOf: creditsURL),
           let parsedCredits = try? NSAttributedString(
               data: creditsData,
               options: [.documentType: NSAttributedString.DocumentType.rtf],
               documentAttributes: nil
           ) {
            let credits = NSMutableAttributedString(attributedString: parsedCredits)
            let providerLogos = [
                (
                    "Metadata and artwork for television shows is provided by TheTVDB.com",
                    "CreditsTheTVDB"
                ),
                (
                    "Metadata and artwork for movies is provided by TheMovieDB.com",
                    "CreditsTMDB"
                ),
                (
                    "Subtitle search and downloads are provided by OpenSubtitles.com",
                    "CreditsOpenSubtitles"
                )
            ]

            for (paragraphPrefix, logoName) in providerLogos {
                let currentText = credits.string as NSString
                let searchRange = currentText.range(of: paragraphPrefix)
                guard searchRange.location != NSNotFound,
                      let logoURL = Bundle.main.url(
                          forResource: logoName,
                          withExtension: "png"
                      ),
                      let logo = NSImage(contentsOf: logoURL),
                      searchRange.location > 0
                else {
                    continue
                }

                let tabLocation = searchRange.location - 1
                guard currentText.character(at: tabLocation) == 9 else { continue }

                let logoHeight: CGFloat = 40
                let scale = min(68 / logo.size.width, logoHeight / logo.size.height)
                let logoSize = NSSize(width: logo.size.width * scale, height: logo.size.height * scale)
                let attachment = NSTextAttachment()
                attachment.image = logo
                attachment.bounds = NSRect(origin: NSPoint(x: 0, y: -8), size: logoSize)

                let lineRange = currentText.lineRange(for: searchRange)
                let paragraphStyle = (
                    credits.attribute(.paragraphStyle, at: searchRange.location, effectiveRange: nil)
                    as? NSParagraphStyle
                )?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
                paragraphStyle.firstLineHeadIndent = 0
                paragraphStyle.headIndent = logoSize.width + 12
                credits.addAttribute(.paragraphStyle, value: paragraphStyle, range: lineRange)
                credits.replaceCharacters(
                    in: NSRange(location: tabLocation, length: 1),
                    with: NSAttributedString(attachment: attachment)
                )
            }

            options[.credits] = credits
        } else {
            NSLog("Could not load the localized Credits.rtf for the About panel.")
        }

        NSApp.orderFrontStandardAboutPanel(options: options)
    }

    @IBAction func donate(_ sender: Any) {
        guard let url = URL(string: "https://moover.org/donate.php") else { return }
        NSWorkspace.shared.open(url)
    }

    @IBAction func help(_ sender: Any) {
        guard let url = URL(string: "https://github.com/MooverApp/Moover/wiki") else { return }
        NSWorkspace.shared.open(url)
    }
}

extension AppDelegate {

    func application(_ sender: NSApplication, delegateHandlesKey key: String) -> Bool {
        if key == "queueItems" {
            return true
        } else {
            return false
        }
    }

    @MainActor @objc(queueItems) func queueItems() -> [QueueItem] {
        let queue = QueueController.shared
        let indexes = IndexSet(integersIn: 0..<Int(queue.count))
        return queue.items(at: indexes)
    }

    @MainActor @objc(insertObject:inQueueItemsAtIndex:) func insert(object: QueueItem, inQueueItemsAtIndex index: UInt) {
        QueueController.shared.insert(items: [object], at: IndexSet(integer: IndexSet.Element(index)))
    }

    @MainActor @objc(removeObjectFromQueueItemsAtIndex:) func removeObjectFromQueueItemsAtIndex(_ index: UInt) {
        QueueController.shared.remove(at: IndexSet(integer: IndexSet.Element(index)))
    }

}
