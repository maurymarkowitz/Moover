//
//  QueueScriptCommand.swift
//  Moover
//
//  Created by Damiano Galassi on 16/03/2018.
//

import Foundation
import MP42Foundation

@objc(SBQueueScriptCommand) class QueueScriptCommand: NSScriptCommand {

    @MainActor override func performDefaultImplementation() -> Any? {
        do {
            let urls = try Self.validatedFileURLs(directParameter)
            QueueController.shared.performScriptedInsertion {
                QueueController.shared.insert(contentOf: urls, at: QueueController.shared.count)
            }
        } catch {
            let error = error as NSError
            scriptErrorNumber = error.code
            scriptErrorString = error.localizedDescription
        }
        return nil
    }

    /// Validate the entire argument before inserting anything, including mixed lists.
    static func validatedFileURLs(_ parameter: Any?) throws -> [URL] {
        func invalid(_ code: Int, _ message: String) -> NSError {
            NSError(domain: NSOSStatusErrorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: message])
        }
        guard let parameter, !(parameter is NSNull) else {
            throw invalid(-1701, "add to queue requires a file or a nonempty list of files or folders.")
        }
        let values: [Any] = (parameter as? [Any]) ?? [parameter]
        guard !values.isEmpty else {
            throw invalid(-1701, "add to queue requires at least one file or folder.")
        }
        let supported = MP42FileImporter.supportedFileFormats()
        return try values.map { value in
            guard let url = value as? URL, url.isFileURL else {
                throw invalid(-1700, "add to queue expects file references, for example POSIX file \"/path/movie.mkv\", or a list of file references.")
            }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) else {
                throw invalid(-43, "add to queue could not find: \(url.path)")
            }
            guard FileManager.default.isReadableFile(atPath: url.path) else {
                throw invalid(-54, "add to queue cannot read: \(url.path)")
            }
            guard directory.boolValue || supported.contains(url.pathExtension.lowercased()) else {
                throw invalid(-1700, "add to queue does not support this file type: \(url.lastPathComponent)")
            }
            return url
        }
    }

}

@objc(SBQueueStartAndWaitScriptCommand) class QueueStartAndWaitScriptCommand: NSScriptCommand {

    @MainActor override func performDefaultImplementation() -> Any? {
        self.suspendExecution()
        QueueController.shared.add(script: self)
        QueueController.shared.start(self)
        return nil
    }

}

@objc(SBQueueStartScriptCommand) class QueueStartScriptCommand: NSScriptCommand {

    @MainActor override func performDefaultImplementation() -> Any? {
        QueueController.shared.start(self)
        return nil
    }

}

@objc(SBQueueStopScriptCommand) class QueueStopScriptCommand: NSScriptCommand {

    @MainActor override func performDefaultImplementation() -> Any? {
        QueueController.shared.stop(self)
        return nil
    }

}

@objc(SBQueueRemoveCompletedScriptCommand) class QueueRemoveCompletedScriptCommand: NSScriptCommand {

    @MainActor override func performDefaultImplementation() -> Any? {
        QueueController.shared.removeCompletedItems(self)
        return nil
    }

}

/// Raw values 0–2 preserve the existing scripting dictionary contract.
enum QueueAutomationStatus: Int {
    case idle = 0
    case running = 1
    case completed = 2
    case waitingForLookups = 3
    case stopped = 4

    static func resolve(status: Queue.Status, stopped: Bool, startPending: Bool) -> Self {
        // A requested stop is not complete until the active worker finishes.
        if status == .working { return .running }
        if startPending { return .waitingForLookups }
        if stopped { return .stopped }
        return status == .completed ? .completed : .idle
    }
}

@objc(SBQueueStatusScriptCommand) class SBQueueStatusScriptCommand: NSScriptCommand {

    @MainActor override func performDefaultImplementation() -> Any? {
        QueueController.shared.automationStatus.rawValue
    }

}
