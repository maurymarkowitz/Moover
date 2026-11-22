//
//  QueueItem.swift
//  Moover
//
//  Created by Damiano Galassi on 28/01/2019.
//

import Cocoa
import MP42Foundation

@objc(SBQueueItem) final class QueueItem: NSObject, NSSecureCoding {

    enum Format: Int, CaseIterable {
        case tv
        case movie
        case video
    }

    enum FormatReadiness {
        case unchanged
        case ready
        case minorIssues
        case blocked
        case notApplicable

        var color: NSColor {
            switch self {
            case .unchanged: return .systemBlue
            case .ready: return .systemGreen
            case .minorIssues: return .systemYellow
            case .blocked: return .systemRed
            case .notApplicable: return .black
            }
        }
    }

    private struct VideoFormatAnalysis {
        let readiness: FormatReadiness
        let tooltip: String
    }

    private struct AudioFormatAnalysis {
        let readiness: FormatReadiness
        let tooltip: String
    }

    private struct SubtitleFormatAnalysis {
        let readiness: FormatReadiness
        let tooltip: String
    }

    @objc enum Status: Int {
        case ready
        case editing
        case working
        case completed
        case failed
        case cancelled
    }

    private var destURLInternal: URL
    #if SB_SANDBOX
    private let destURLInternalBookmark: Data?
    #endif

    @objc dynamic let fileURL: URL
    #if SB_SANDBOX
    private let fileURLBookmark: Data?
    #endif

    @objc dynamic var destURL: URL {
        get {
            return queue.sync { destURLInternal }
        }
        set (value) {
            queue.sync { destURLInternal = value }
            containerReadinessLock.lock()
            cachedContainerFormatReadiness = nil
            containerReadinessLock.unlock()
            videoFormatAnalysisLock.lock()
            cachedVideoFormatAnalysis = nil
            videoFormatAnalysisLock.unlock()
            audioFormatAnalysisLock.lock()
            cachedAudioFormatAnalysis = nil
            audioFormatAnalysisLock.unlock()
            subtitleFormatAnalysisLock.lock()
            cachedSubtitleFormatAnalysis = nil
            subtitleFormatAnalysisLock.unlock()
        }
    }

    var mp4File: MP42File?
    var localizedWorkingDescription: String?

    weak var delegate: Queue?

    private var statusInternal: Status
    @objc private let uniqueID: String
    private var attributes: [String : Any]
    private var actionsInternal: [QueueActionProtocol]

    private var cancelled: Bool
    private let queue: DispatchQueue
    private let containerReadinessLock = NSLock()
    private var cachedContainerFormatReadiness: FormatReadiness?
    private let videoFormatAnalysisLock = NSLock()
    private var cachedVideoFormatAnalysis: VideoFormatAnalysis?
    private let audioFormatAnalysisLock = NSLock()
    private var cachedAudioFormatAnalysis: AudioFormatAnalysis?
    private let subtitleFormatAnalysisLock = NSLock()
    private var cachedSubtitleFormatAnalysis: SubtitleFormatAnalysis?

    private static let formatAttributeKey = "MooverQueueItemFormat"
    private static let seasonAttributeKey = "MooverQueueItemSeason"
    private static let episodeAttributeKey = "MooverQueueItemEpisode"
    private static let mediaNameAttributeKey = "MooverQueueItemMediaName"

    private init(fileURL: URL, destURL: URL) {
        statusInternal = .ready
        uniqueID = UUID().uuidString
        actionsInternal = []
        attributes = [:]
        cancelled = false
        self.fileURL = fileURL
        self.destURLInternal = destURL
        #if SB_SANDBOX
        fileURLBookmark = nil
        destURLInternalBookmark = nil
        #endif
        queue = DispatchQueue(label: "org.moover.itemQueue")
    }

    convenience init(fileURL: URL, destination: URL) {
        self.init(fileURL: fileURL, destURL: destination)

        var url = fileURL
        url.removeCachedResourceValue(forKey: URLResourceKey.fileSizeKey)
        let value = try? url.resourceValues(forKeys: [URLResourceKey.fileSizeKey])

        if let fileSize = value?.fileSize, fileSize > 3800000000 {
            attributes[MP4264BitData] = true
        }

        if Prefs.chaptersPreviewTrack {
            attributes[MP42GenerateChaptersPreviewTrack] = true
            attributes[MP42ChaptersPreviewPosition] = Prefs.chaptersPreviewPosition
        }

        VideoFormatPolicy.applySaveOption(to: &attributes)
    }

    convenience init(mp4: MP42File) {
        self.init(fileURL: mp4.url!, destURL: mp4.url!)
        mp4File = mp4

        if Prefs.chaptersPreviewTrack {
            attributes[MP42GenerateChaptersPreviewTrack] = true
            attributes[MP42ChaptersPreviewPosition] = Prefs.chaptersPreviewPosition
        }
    }

    convenience init(mp4: MP42File, destURL: URL, attributes: [String : Any] = [:], optimize: Bool = false) {
        self.init(fileURL: destURL, destURL: destURL)
        self.mp4File = mp4
        self.attributes = attributes

        if optimize {
            addAction(QueueOptimizeAction())
        }
    }

    // MARK: Public properties

    @objc dynamic var status: Status {
        get {
            return queue.sync { statusInternal }
        }
        set (newStatus) {
            queue.sync { statusInternal = newStatus }
        }
    }

    var format: Format {
        get {
            queue.sync {
                Format(rawValue: (attributes[Self.formatAttributeKey] as? NSNumber)?.intValue ?? Format.video.rawValue) ?? .video
            }
        }
        set {
            queue.sync {
                attributes[Self.formatAttributeKey] = NSNumber(value: newValue.rawValue)
            }
        }
    }

    var seasonNumber: Int? {
        get {
            queue.sync { (attributes[Self.seasonAttributeKey] as? NSNumber)?.intValue }
        }
        set {
            queue.sync {
                if let newValue {
                    attributes[Self.seasonAttributeKey] = NSNumber(value: newValue)
                } else {
                    attributes.removeValue(forKey: Self.seasonAttributeKey)
                }
            }
        }
    }

    var episodeNumber: Int? {
        get {
            queue.sync { (attributes[Self.episodeAttributeKey] as? NSNumber)?.intValue }
        }
        set {
            queue.sync {
                if let newValue {
                    attributes[Self.episodeAttributeKey] = NSNumber(value: newValue)
                } else {
                    attributes.removeValue(forKey: Self.episodeAttributeKey)
                }
            }
        }
    }

    var mediaName: String {
        get {
            queue.sync { attributes[Self.mediaNameAttributeKey] as? String ?? "" }
        }
        set {
            queue.sync {
                let trimmedName = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmedName.isEmpty {
                    attributes.removeValue(forKey: Self.mediaNameAttributeKey)
                } else {
                    attributes[Self.mediaNameAttributeKey] = trimmedName
                }
            }
        }
    }

    var containerFormatReadiness: FormatReadiness {
        containerReadinessLock.lock()
        defer { containerReadinessLock.unlock() }
        if let cachedContainerFormatReadiness {
            return cachedContainerFormatReadiness
        }

        let readiness = determineContainerFormatReadiness()
        cachedContainerFormatReadiness = readiness
        return readiness
    }

    var containerFormatTooltip: String {
        "Input: \(containerDescription(for: fileURL))\nOutput: \(containerDescription(for: destURL))"
    }

    private func containerDescription(for url: URL) -> String {
        let extensionName = url.pathExtension.lowercased()
        let containerName: String
        switch extensionName {
        case "mp4", "m4v": containerName = "MPEG-4"
        case "m4a", "m4b", "m4r": containerName = "MPEG-4 Audio"
        case "mov": containerName = "QuickTime"
        case "mkv": containerName = "Matroska"
        case "avi": containerName = "AVI"
        case "webm": containerName = "WebM"
        case "ts", "m2ts": containerName = "MPEG Transport Stream"
        case "wmv": containerName = "Windows Media"
        default: containerName = extensionName.isEmpty ? "Unknown container" : extensionName.uppercased()
        }
        return containerName
    }

    private func determineContainerFormatReadiness() -> FormatReadiness {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return .blocked }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        let typeIdentifier = try? fileURL.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        let isExistingMP4Representation = ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier)

        if isExistingMP4Representation {
            // Existing MPEG-4 files are edited in place when the output extension
            // stays the same. A different extension takes the copy-and-update path.
            guard (try? MP42File(url: fileURL)) != nil else { return .blocked }
            return queueReadiness(from: ContainerFormatPolicy.readiness(
                isMP42Representation: true,
                hasConvertibleTracks: true,
                sourceURL: fileURL,
                destinationURL: destURL
            ))
        }

        // Other readable formats are imported into a new MP42File and written as
        // a new container. The track checks mirror QueueItem.prepare().
        guard let importer = try? MP42FileImporter(url: fileURL) else { return .blocked }
        let convertibleTracks = importer.tracks.filter {
            isTrackMuxable($0.format) || trackNeedConversion($0.format)
        }
        return queueReadiness(from: ContainerFormatPolicy.readiness(
            isMP42Representation: false,
            hasConvertibleTracks: !convertibleTracks.isEmpty,
            sourceURL: fileURL,
            destinationURL: destURL
        ))
    }

    private func queueReadiness(from readiness: ContainerFormatPolicy.Readiness) -> FormatReadiness {
        switch readiness {
        case .unchanged: return .unchanged
        case .simpleChange: return .ready
        case .fullRewrite: return .minorIssues
        case .unavailable: return .blocked
        }
    }

    var videoFormatReadiness: FormatReadiness {
        videoFormatAnalysis().readiness
    }

    var videoFormatTooltip: String {
        videoFormatAnalysis().tooltip
    }

    private func videoFormatAnalysis() -> VideoFormatAnalysis {
        videoFormatAnalysisLock.lock()
        defer { videoFormatAnalysisLock.unlock() }
        if let cachedVideoFormatAnalysis {
            return cachedVideoFormatAnalysis
        }

        let analysis = determineVideoFormatAnalysis()
        cachedVideoFormatAnalysis = analysis
        return analysis
    }

    private func determineVideoFormatAnalysis() -> VideoFormatAnalysis {
        let blockedTooltip = "Input: Unreadable video format\nOutput: No video conversion available"
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return VideoFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        let typeIdentifier = try? fileURL.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        let isExistingMP4Representation = ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier)

        let tracks: [MP42Track]
        if isExistingMP4Representation {
            guard let file = try? MP42File(url: fileURL) else {
                return VideoFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
            }
            tracks = file.tracks
        } else {
            guard let importer = try? MP42FileImporter(url: fileURL) else {
                return VideoFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
            }
            tracks = importer.tracks
        }

        let videoTracks = tracks.compactMap { $0 as? MP42VideoTrack }
        guard !videoTracks.isEmpty else {
            return VideoFormatAnalysis(readiness: .blocked, tooltip: "Input: No video track\nOutput: No video conversion available")
        }

        let unsupportedTracks = videoTracks.filter {
            !isTrackMuxable($0.format) && !trackNeedConversion($0.format)
        }
        let inputFormats = videoTracks.map { $0.formatSummary }.reduce(into: [String]()) { result, format in
            if !result.contains(format) { result.append(format) }
        }
        let outputFormats = videoTracks.map { track in
            let preferredFormat = VideoFormatPolicy.preferredFormat(for: track.format)
            return VideoFormatPolicy.displayName(for: preferredFormat, fallback: track.formatSummary)
        }.reduce(into: [String]()) { result, format in
            if !result.contains(format) { result.append(format) }
        }
        let tooltip = "Input: \(inputFormats.joined(separator: ", "))\nOutput: \(outputFormats.joined(separator: ", "))"

        guard unsupportedTracks.isEmpty else {
            return VideoFormatAnalysis(readiness: .blocked, tooltip: tooltip)
        }

        let requiresPreferredFormatChange = videoTracks.contains {
            VideoFormatPolicy.preferredFormat(for: $0.format) != $0.format
        }
        guard requiresPreferredFormatChange else {
            return VideoFormatAnalysis(readiness: .unchanged, tooltip: tooltip)
        }

        // HEVC sample-entry normalization can happen during an in-place MP4
        // update. Imported formats need a complete mux into the output container.
        return VideoFormatAnalysis(
            readiness: isExistingMP4Representation ? .ready : .minorIssues,
            tooltip: tooltip
        )
    }

    var audioFormatReadiness: FormatReadiness {
        audioFormatAnalysis().readiness
    }

    var audioFormatTooltip: String {
        audioFormatAnalysis().tooltip
    }

    private func audioFormatAnalysis() -> AudioFormatAnalysis {
        audioFormatAnalysisLock.lock()
        defer { audioFormatAnalysisLock.unlock() }
        if let cachedAudioFormatAnalysis {
            return cachedAudioFormatAnalysis
        }

        let analysis = determineAudioFormatAnalysis()
        cachedAudioFormatAnalysis = analysis
        return analysis
    }

    private func determineAudioFormatAnalysis() -> AudioFormatAnalysis {
        let blockedTooltip = "Input: Unreadable audio format\nOutput: No audio conversion available"
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return AudioFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        let typeIdentifier = try? fileURL.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        let isExistingMP4Representation = ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier)

        let tracks: [MP42Track]
        if isExistingMP4Representation {
            guard let file = try? MP42File(url: fileURL) else {
                return AudioFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
            }
            tracks = file.tracks
        } else {
            guard let importer = try? MP42FileImporter(url: fileURL) else {
                return AudioFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
            }
            tracks = importer.tracks
        }

        let audioTracks = tracks.compactMap { $0 as? MP42AudioTrack }
        guard !audioTracks.isEmpty else {
            return AudioFormatAnalysis(readiness: .blocked, tooltip: "Input: No audio track\nOutput: No audio conversion available")
        }

        let plans = audioTracks.map { AudioFormatPolicy.plan(for: $0) }
        func unique(_ values: [String]) -> [String] {
            values.reduce(into: [String]()) { result, value in
                if !result.contains(value) {
                    result.append(value)
                }
            }
        }
        let inputFormats = unique(audioTracks.map(\.formatSummary))
        let outputFormats = unique(plans.flatMap(\.outputFormats))
        let tooltip = "Input: \(inputFormats.joined(separator: ", "))\nOutput: \(outputFormats.joined(separator: ", "))"

        guard plans.allSatisfy(\.isSupported) else {
            return AudioFormatAnalysis(readiness: .blocked, tooltip: tooltip)
        }
        guard plans.contains(where: \.requiresConversion) else {
            return AudioFormatAnalysis(readiness: .unchanged, tooltip: tooltip)
        }

        // Audio codec changes require encoding samples and rewriting the output.
        return AudioFormatAnalysis(readiness: .minorIssues, tooltip: tooltip)
    }

    var subtitleFormatReadiness: FormatReadiness {
        subtitleFormatAnalysis().readiness
    }

    var subtitleFormatTooltip: String {
        subtitleFormatAnalysis().tooltip
    }

    private func subtitleFormatAnalysis() -> SubtitleFormatAnalysis {
        subtitleFormatAnalysisLock.lock()
        defer { subtitleFormatAnalysisLock.unlock() }
        if let cachedSubtitleFormatAnalysis {
            return cachedSubtitleFormatAnalysis
        }

        let analysis = determineSubtitleFormatAnalysis()
        cachedSubtitleFormatAnalysis = analysis
        return analysis
    }

    private func determineSubtitleFormatAnalysis() -> SubtitleFormatAnalysis {
        let blockedTooltip = "Input: Unreadable subtitle format\nOutput: No subtitle conversion available"
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return SubtitleFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        let typeIdentifier = try? fileURL.resourceValues(forKeys: [.typeIdentifierKey]).typeIdentifier
        let isExistingMP4Representation = ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: typeIdentifier)

        let tracks: [MP42Track]
        if isExistingMP4Representation {
            guard let file = try? MP42File(url: fileURL) else {
                return SubtitleFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
            }
            tracks = file.tracks
        } else {
            guard let importer = try? MP42FileImporter(url: fileURL) else {
                return SubtitleFormatAnalysis(readiness: .blocked, tooltip: blockedTooltip)
            }
            tracks = importer.tracks
        }

        let subtitleTracks = tracks.compactMap { $0 as? MP42SubtitleTrack }
        guard !subtitleTracks.isEmpty else {
            return SubtitleFormatAnalysis(readiness: .notApplicable, tooltip: "Input: No text track\nOutput: No text track needed")
        }

        let plans = subtitleTracks.map { SubtitleFormatPolicy.plan(for: $0) }
        func unique(_ values: [String]) -> [String] {
            values.reduce(into: [String]()) { result, value in
                if !result.contains(value) {
                    result.append(value)
                }
            }
        }
        let inputFormats = unique(subtitleTracks.map(\.formatSummary))
        let outputFormats = unique(plans.map(\.outputFormat))
        let tooltip = "Input: \(inputFormats.joined(separator: ", "))\nOutput: \(outputFormats.joined(separator: ", "))"

        guard plans.allSatisfy(\.isSupported) else {
            return SubtitleFormatAnalysis(readiness: .blocked, tooltip: tooltip)
        }
        guard plans.contains(where: \.requiresConversion) else {
            return SubtitleFormatAnalysis(readiness: .unchanged, tooltip: tooltip)
        }

        // Subtitle conversion requires rewriting the affected subtitle samples.
        return SubtitleFormatAnalysis(readiness: .minorIssues, tooltip: tooltip)
    }

    // TODO: Check required metadata fields and report whether details are complete.
    var detailsReadiness: FormatReadiness { .ready }

    // TODO: Check for suitable embedded or downloadable artwork.
    var artworkReadiness: FormatReadiness { .ready }

    // MARK: Actions

    @objc dynamic var actions: [QueueActionProtocol] {
        get {
            return queue.sync { actionsInternal }
        }
    }

    func addAction(_ action: QueueActionProtocol) {
        willChangeValue(for: \.actions)
        queue.sync { actionsInternal.append(action) }
        didChangeValue(for: \.actions)
    }

    func removeAction(at index: Int) {
        willChangeValue(for: \.actions)
        _ = queue.sync { actionsInternal.remove(at: index) }
        didChangeValue(for: \.actions)
    }

    // MARK: Item processing

    enum ProcessError: Error {
        case fileExists
        case fileNotFound
        case outOfDiskSpace
        case optimizationFailure
    }

    private func checkDiskSpace(at url: URL) -> Int {
        var directoryURL = url
        directoryURL.removeCachedResourceValue(forKey: .volumeAvailableCapacityKey)
        let value = try? directoryURL.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        if let availableCapacity = value?.volumeAvailableCapacity {
            return availableCapacity
        } else {
            return 0
        }
    }

    private func configureAudio(track: MP42AudioTrack, mp4: MP42File) {
        AudioFormatPolicy.configure(track: track, in: mp4)
    }

    private func configureSubtitles(track: MP42SubtitleTrack, mp4: MP42File) {
        SubtitleFormatPolicy.configure(track: track)
    }

    func prepare() throws {

        defer {
            localizedWorkingDescription = nil
            delegate?.updateProgress(0)
        }

        if FileManager.default.fileExists(atPath: fileURL.path) == false {
            throw ProcessError.fileNotFound
        }

        #if SB_SANDBOX
        let fileToken = MP42SecurityAccessToken(object: fileURL as NSURL)
        #endif

        if mp4File == nil {
            let value = try? fileURL.resourceValues(forKeys: [URLResourceKey.typeIdentifierKey])

            if ContainerFormatPolicy.opensAsMP42Representation(typeIdentifier: value?.typeIdentifier) {
                mp4File = try MP42File(url: fileURL)
            } else {
                let mp4 = MP42File()
                let importer = try MP42FileImporter(url: fileURL)
                let activeTracks = importer.tracks.filter { isTrackMuxable($0.format) || trackNeedConversion($0.format) }

                mp4.metadata.merge(importer.metadata, overwrite: true)

                for track in activeTracks {

                    if let track = track as? MP42AudioTrack {
                        configureAudio(track: track, mp4: mp4)
                    } else if let track = track as? MP42SubtitleTrack {
                        configureSubtitles(track: track, mp4: mp4)
                    }

                    mp4.addTrack(track)
                }
                mp4File = mp4
            }
        }

        for action in actions.filter({ $0.type == .pre }) {
            localizedWorkingDescription = action.localizedDescription
            delegate?.updateProgress(0)
            _ = action.runAction(self)
        }
    }

    func process() throws {

        guard let filePathURL = (fileURL as NSURL?)?.filePathURL else { return }

        #if SB_SANDBOX
        let destToken = MP42SecurityAccessToken(object: destURL as NSURL)
        #endif

        defer {
            mp4File?.progressHandler = nil
            mp4File = nil
        }

        // The file has been added directly to the queue
        if mp4File == nil {
            try prepare()
        }

        guard let mp4 = mp4File else { return }

        #if SB_SANDBOX
        let mp4Token = MP42SecurityAccessToken(object: mp4)
        #endif

        mp4.progressHandler = { [weak self] in self?.delegate?.updateProgress($0) }

        // Check if there is enough space on the destination disk
        if filePathURL != destURL {
            let availableCapacity = checkDiskSpace(at: destURL.deletingLastPathComponent())
            if mp4.dataSize > availableCapacity {
                throw ProcessError.outOfDiskSpace
            }
        }

        if cancelled == false {
            switch ContainerFormatPolicy.saveOperation(
                sourceURL: filePathURL,
                destinationURL: destURL,
                hasFileRepresentation: mp4.hasFileRepresentation
            ) {
            case .updateInPlace:
                // We have an existing mp4 file, update it
                try mp4.update(options: attributes)
            case .copyAndUpdate, .importAndWrite:
                // Write the new file to disk
                try mp4.write(to: destURL, options: attributes)
            }
        }

        if cancelled == false {
            for action in actions.filter( { $0.type == .post }) {
                localizedWorkingDescription = action.localizedDescription
                delegate?.updateProgress(0)
                let result = action.runAction(self)
                if result == false, let _ = action as? QueueOptimizeAction {
                    throw ProcessError.optimizationFailure
                }
            }
            localizedWorkingDescription = nil
        }
    }

    func cancel() {
        queue.sync {
            self.cancelled = true
            mp4File?.cancel()
        }
    }

    // MARK: AppleScript

    @objc func name() -> String {
        return destURL.lastPathComponent
    }

    @objc func sourcePath() -> String {
        return fileURL.path
    }

    @objc func destinationPath() -> String {
        return destURL.path
    }

    override var objectSpecifier: NSScriptObjectSpecifier? {
        get {
            let appDescription = NSApp.classDescription
            return NSUniqueIDSpecifier(containerClassDescription: appDescription as! NSScriptClassDescription, containerSpecifier: nil, key: "items", uniqueID: uniqueID)
        }
    }

    // MARK: Secure coding

    static var supportsSecureCoding: Bool { return true }

    func encode(with aCoder: NSCoder) {
        aCoder.encode(5, forKey: "SBQueueItemTagEncodeVersion")

        aCoder.encode(uniqueID, forKey: "SBQueueItemID")
        aCoder.encode(mp4File, forKey: "SBQueueItemMp4File")

        #if SB_SANDBOX

        if let bookmark = fileURLBookmark {
            aCoder.encode(bookmark, forKey: "SBQueueItemFileURLBookmark")
        } else {
            do {
                let bookmark = try fileURL.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
                aCoder.encode(bookmark, forKey: "SBQueueItemFileURLBookmark")
            } catch {
                print(error)
            }
        }

        if let bookmark = destURLInternalBookmark {
            aCoder.encode(bookmark, forKey: "SBQueueItemDestURLBookmark")
        } else if let bookmark = try? MP42SecurityAccessToken.bookmark(from: destURLInternal) {
            aCoder.encode(bookmark, forKey: "SBQueueItemDestURLBookmark")
        }


        #endif
        aCoder.encode(fileURL, forKey: "SBQueueItemFileURL")
        aCoder.encode(destURL, forKey: "SBQueueItemDestURL")
        aCoder.encode(attributes, forKey: "SBQueueItemAttributes")
        aCoder.encode(actionsInternal, forKey: "SBQueueItemActions")

        aCoder.encode(statusInternal.rawValue, forKey: "SBQueueItemStatus")
    }

    required init?(coder aDecoder: NSCoder) {
        cancelled = false
        queue = DispatchQueue(label: "org.moover.itemQueue")

        statusInternal = QueueItem.Status(rawValue: Int(aDecoder.decodeInt32(forKey: "SBQueueItemStatus"))) ?? .failed
        mp4File = aDecoder.decodeObject(of: [MP42File.classForCoder()], forKey: "SBQueueItemMp4File") as? MP42File
        uniqueID = aDecoder.decodeObject(of: [NSString.classForCoder()], forKey: "SBQueueItemID") as? String ?? UUID().uuidString
        attributes = aDecoder.decodeObject(of: [NSDictionary.classForCoder(), NSString.classForCoder(), NSNumber.classForCoder()], forKey: "SBQueueItemAttributes") as? [String : Any] ?? [:]

        #if SB_SANDBOX
        if var bookmark = aDecoder.decodeObject(of: [NSData.classForCoder()], forKey: "SBQueueItemFileURLBookmark") as? Data {
            do {
                var isStale: ObjCBool = false
                fileURL = try MP42SecurityAccessToken.url(fromBookmark: bookmark, bookmarkDataIsStale: &isStale)
                if isStale.boolValue == true {
                    bookmark = try MP42SecurityAccessToken.bookmark(from: fileURL)
                }
            } catch {
                return nil
            }
            fileURLBookmark = bookmark
        } else {
            return nil
        }

        if var bookmark = aDecoder.decodeObject(of: [NSData.classForCoder()], forKey: "SBQueueItemDestURLBookmark") as? Data {
            do {
                var isStale: ObjCBool = false
                destURLInternal = try MP42SecurityAccessToken.url(fromBookmark: bookmark, bookmarkDataIsStale: &isStale)
                if isStale.boolValue == true {
                    bookmark = try MP42SecurityAccessToken.bookmark(from: destURLInternal)
                }
            } catch {
                return nil
            }
            destURLInternalBookmark = bookmark
        } else {
            return nil
        }
        #else
        if let fileURL = aDecoder.decodeObject(of: [NSURL.classForCoder()], forKey: "SBQueueItemFileURL") as? URL,
           let destURLInternal = aDecoder.decodeObject(of: [NSURL.classForCoder()], forKey: "SBQueueItemDestURL") as? URL {
            self.fileURL = fileURL
            self.destURLInternal = destURLInternal
        } else {
            return nil
        }

        #endif

        actionsInternal = aDecoder.decodeObject(of: [NSArray.classForCoder(), QueueSetAction.classForCoder(),
                                                     QueueMetadataAction.classForCoder(), QueueSubtitlesAction.classForCoder(),
                                                     QueueSetLanguageAction.classForCoder(), QueueFixFallbacksAction.classForCoder(),
                                                     QueueClearTrackNameAction.classForCoder(), QueuePrettifyAudioTrackNameAction.classForCoder(),
                                                     QueueRenameChaptersAction.classForCoder(),
                                                     QueueOrganizeGroupsAction.classForCoder(), QueueColorSpaceAction.classForCoder(),
                                                     QueueSetOutputFilenameAction.classForCoder(), QueueClearExistingMetadataAction.classForCoder(),
                                                     QueueOptimizeAction.classForCoder(), QueueSendToiTunesAction.classForCoder(),
                                                     QueueChangeAudioLanguageAction.classForCoder(), QueueChangeSubtitleLanguageAction.classForCoder()], forKey: "SBQueueItemActions") as? [QueueActionProtocol] ?? []
    }
}

extension QueueItem.ProcessError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return NSLocalizedString("File not found.", comment: "QueueItem Error")
        case .fileExists:
            return NSLocalizedString("A file already exists at the destination.", comment: "QueueItem Error")
        case .outOfDiskSpace:
            return NSLocalizedString("Not enough disk space.", comment: "QueueItem Error")
        case .optimizationFailure:
            return NSLocalizedString("The file couldn't be optimized.", comment: "QueueItem Error")
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .fileNotFound:
            return NSLocalizedString("The source file couldn't be found.", comment: "My error")
        case .fileExists:
            return NSLocalizedString("Try to use another name for the destination file.", comment: "QueueItem Error")
        case .outOfDiskSpace:
            return NSLocalizedString("Please free some space on the destination disk.", comment: "QueueItem Error")
        case .optimizationFailure:
            return NSLocalizedString("An error occurred while optimizing the file.", comment: "QueueItem Error")
        }
    }
}
