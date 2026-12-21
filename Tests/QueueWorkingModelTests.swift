import Foundation
import Testing
import MP42Foundation
import CMP42
@testable import Moover

@Suite("Queue working model")
struct QueueWorkingModelTests {
    @Test("Changing a prepared audio conversion survives archiving and supports undo")
    @MainActor
    func editPreparedAudioConversion() throws {
        let file = MP42File()
        let track = MP42AudioTrack()
        track.name = "Commentary"
        track.conversionSettings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 128,
            mixDown: kMP42AudioMixdown_Stereo, drc: 1
        )
        file.addTrack(track)
        let undo = UndoManager()
        file.undo = undo
        let changed = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 192,
            mixDown: kMP42AudioMixdown_Mono, drc: 2
        )
        SoundViewController.setConversion(changed, on: track)
        let saved = try #require(track.conversionSettings as? MP42AudioConversionSettings)
        #expect(saved.bitRate == 192)
        #expect(saved.mixDown == kMP42AudioMixdown_Mono)
        #expect(saved.drc == 2)
        #expect(track.name == "Commentary")
        let data = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: data)
        let restored = try #require(decoded?.tracks.first as? MP42AudioTrack)
        #expect((restored.conversionSettings as? MP42AudioConversionSettings)?.bitRate == 192)
        #expect((restored.conversionSettings as? MP42AudioConversionSettings)?.drc == 2)
        undo.undo()
        #expect((track.conversionSettings as? MP42AudioConversionSettings)?.bitRate == 128)
        #expect((track.conversionSettings as? MP42AudioConversionSettings)?.drc == 1)
    }

    @Test("Audio conversion settings retain their output format through archiving")
    func audioConversionSettingsArchive() throws {
        let settings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC,
            bitRate: 192,
            mixDown: kMP42AudioMixdown_Stereo,
            drc: 0.5
        )
        let data = try NSKeyedArchiver.archivedData(withRootObject: settings, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42AudioConversionSettings.self, from: data)
        let restored = try #require(decoded)
        #expect(restored.format == kMP42AudioCodecType_MPEG4AAC)
        #expect(restored.bitRate == settings.bitRate)
        #expect(restored.mixDown == settings.mixDown)
        #expect(restored.drc == settings.drc)
    }

    @Test("Adding and removing an audio conversion supports undo and redo")
    @MainActor
    func togglePreparedAudioConversion() throws {
        let track = MP42AudioTrack()
        let undo = UndoManager()
        track.undo = undo
        let settings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 160,
            mixDown: kMP42AudioMixdown_Stereo, drc: 0
        )
        SoundViewController.setConversion(settings, on: track)
        #expect((track.conversionSettings as? MP42AudioConversionSettings)?.bitRate == 160)
        undo.undo()
        #expect(track.conversionSettings == nil)
        undo.redo()
        #expect((track.conversionSettings as? MP42AudioConversionSettings)?.bitRate == 160)
    }

    @Test("A prepared AC-3 conversion survives queue archiving and undo")
    @MainActor
    func preparedAC3Conversion() throws {
        let file = MP42File()
        let track = MP42AudioTrack()
        file.addTrack(track)
        let undo = UndoManager()
        file.undo = undo
        let ac3 = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_AC3, bitRate: 640,
            mixDown: kMP42AudioMixdown_None, drc: 1
        )
        SoundViewController.setConversion(ac3, on: track)
        let data = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: data)
        let restored = try #require(decoded?.tracks.first as? MP42AudioTrack)
        let settings = try #require(restored.conversionSettings as? MP42AudioConversionSettings)
        #expect(settings.format == kMP42AudioCodecType_AC3)
        #expect(settings.bitRate == 640)
        #expect(settings.mixDown == kMP42AudioMixdown_None)
        undo.undo()
        #expect(track.conversionSettings == nil)
    }

    @Test("Audio readiness follows conversion changes in the working file")
    func audioReadinessFollowsWorkingTrack() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mkv")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: source) }
        let file = MP42File()
        let track = MP42AudioTrack()
        track.conversionSettings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 128,
            mixDown: kMP42AudioMixdown_Stereo, drc: 0
        )
        file.addTrack(track)
        let item = QueueItem(mp4: file, destURL: source)
        item.finishFileReadinessIndicatorCheck()
        #expect(item.audioFormatReadiness == .ready)
        #expect(item.audioFormatTooltip.contains("AAC"))
        track.conversionSettings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_AC3, bitRate: 640,
            mixDown: kMP42AudioMixdown_None, drc: 0
        )
        #expect(item.audioFormatTooltip.contains("AC3"))
    }

    @Test("Editing AAC conversion preserves audio fallback relationships")
    @MainActor
    func audioConversionPreservesFallback() throws {
        let file = MP42File()
        let original = MP42AudioTrack()
        let fallback = MP42AudioTrack()
        fallback.conversionSettings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 128,
            mixDown: kMP42AudioMixdown_Stereo, drc: 0
        )
        file.addTrack(original)
        file.addTrack(fallback)
        original.fallbackTrack = fallback
        let undo = UndoManager()
        file.undo = undo
        let settings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 192,
            mixDown: kMP42AudioMixdown_Stereo, drc: 0
        )
        SoundViewController.setConversion(settings, on: fallback)
        #expect(original.fallbackTrack === fallback)
        undo.undo()
        #expect(original.fallbackTrack === fallback)
        #expect((fallback.conversionSettings as? MP42AudioConversionSettings)?.bitRate == 128)
        undo.redo()
        #expect(original.fallbackTrack === fallback)
        #expect((fallback.conversionSettings as? MP42AudioConversionSettings)?.bitRate == 192)
    }

    @Test("Audio relationship popups apply and clear their selections")
    @MainActor
    func audioRelationshipPopups() {
        let file = MP42File()
        let track = MP42AudioTrack()
        let fallback = MP42AudioTrack()
        let subtitle = MP42SubtitleTrack()
        file.addTrack(track)
        file.addTrack(fallback)
        file.addTrack(subtitle)
        let controller = SoundViewController(mp4: file, track: track)
        _ = controller.view
        let popup = NSPopUpButton()
        popup.addItems(withTitles: ["None", "Track"])
        popup.item(at: 1)?.representedObject = fallback
        popup.selectItem(at: 1)
        controller.setTrackFallback(popup)
        #expect(track.fallbackTrack === fallback)
        popup.selectItem(at: 0)
        controller.setTrackFallback(popup)
        #expect(track.fallbackTrack == nil)
        popup.item(at: 1)?.representedObject = subtitle
        popup.selectItem(at: 1)
        controller.setTrackFollows(popup)
        #expect(track.followsTrack === subtitle)
        popup.selectItem(at: 0)
        controller.setTrackFollows(popup)
        #expect(track.followsTrack == nil)
    }

    @Test("Audio conversion marks the queue-backed document edited and survives Save")
    @MainActor
    func audioEditMarksQueueDocument() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mkv")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: source) }
        let file = MP42File()
        let track = MP42AudioTrack()
        track.conversionSettings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 128,
            mixDown: kMP42AudioMixdown_Stereo, drc: 0
        )
        file.addTrack(track)
        let item = QueueItem(mp4: file, destURL: source)
        let document = Document(mp4: file)
        document.makeWindowControllers()
        defer { document.close() }
        var archive: Data?
        document.setQueueBackedSave {
            archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        }
        SoundViewController.setConversion(MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 192,
            mixDown: kMP42AudioMixdown_Mono, drc: 0
        ), on: track)
        if document.undoManager?.groupingLevel == 1 { document.undoManager?.endUndoGrouping() }
        #expect(document.isDocumentEdited)
        document.save(nil)
        #expect(!document.isDocumentEdited)
        let data = try #require(archive)
        let restored = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data)
        let audio = try #require(restored?.mp4File?.tracks.first as? MP42AudioTrack)
        #expect((audio.conversionSettings as? MP42AudioConversionSettings)?.bitRate == 192)
    }

    @Test("Undo restores removed tracks in their original order")
    func undoRestoresTrackOrder() {
        let file = MP42File()
        let tracks = (0..<4).map { _ in MP42AudioTrack() }
        tracks.forEach { file.addTrack($0) }
        let undo = UndoManager()
        file.undo = undo
        undo.beginUndoGrouping()
        file.removeTracks([tracks[2], tracks[0]])
        undo.endUndoGrouping()
        #expect(file.tracks.elementsEqual([tracks[1], tracks[3]], by: { $0 === $1 }))
        undo.undo()
        #expect(file.tracks.elementsEqual(tracks, by: { $0 === $1 }))
        undo.redo()
        #expect(file.tracks.elementsEqual([tracks[1], tracks[3]], by: { $0 === $1 }))
    }

    @Test("Automatic audio preparation preserves existing fallbacks", arguments: [0, 1, 2])
    func automaticAudioKeepsExistingFallback(option: Int) {
        let file = MP42File()
        let original = MP42AudioTrack()
        original.setValue(NSNumber(value: option == 0 ? kMP42AudioCodecType_AC3 : kMP42AudioCodecType_DTS), forKey: "format")
        let fallback = MP42AudioTrack()
        fallback.setValue(NSNumber(value: kMP42AudioCodecType_MPEG4AAC), forKey: "format")
        file.addTrack(fallback)
        original.fallbackTrack = fallback
        let settings = QueueAudioPreferencesSnapshot(
            mixdown: UInt(kMP42AudioMixdown_Stereo), bitrate: 128, drc: 0,
            convertAC3: true, keepAC3: option == 0, convertDts: true, dtsOptions: UInt(option)
        )
        let plan = AudioFormatPolicy.plan(for: original, settings: settings)
        #expect(!plan.requiresConversion)
        #expect(plan.tooltip.contains("existing fallback"))
        AudioFormatPolicy.configure(track: original, in: file, settings: settings)
        file.addTrack(original)
        #expect(original.conversionSettings == nil)
        #expect(original.fallbackTrack === fallback)
        #expect(file.tracks.count == 2)
    }

    @Test("Saved per-item audio preferences survive queue restoration")
    func legacyAudioPreferencesSurviveRestore() throws {
        let item = QueueItem(mp4: MP42File(), destURL: URL(fileURLWithPath: "/tmp/audio-settings.mp4"))
        let settings = QueueAudioPreferencesSnapshot(
            mixdown: UInt(kMP42AudioMixdown_Stereo), bitrate: 192, drc: 1,
            convertAC3: true, keepAC3: false, convertDts: true, dtsOptions: 1
        )
        item.setAudioPreferencesSnapshot(settings)
        item.setAudioPreferencesOverridden(true)
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        #expect(restored.hasAudioPreferencesOverride)
        #expect(restored.audioPreferencesSnapshot == settings)

        let audio = MP42AudioTrack()
        audio.setValue(NSNumber(value: kMP42AudioCodecType_AC3), forKey: "format")
        let file = MP42File()
        restored.stageImportedTracks([audio], into: file)
        let conversion = try #require(audio.conversionSettings as? MP42AudioConversionSettings)
        #expect(conversion.format == kMP42AudioCodecType_MPEG4AAC)
        #expect(conversion.bitRate == 192)
        #expect(conversion.drc == 1)
        #expect(file.tracks.count == 1)
    }

    @Test("Imported fallback survives when its target is staged later")
    func importedFallbackStagingOrder() throws {
        let original = MP42AudioTrack()
        original.setValue(NSNumber(value: kMP42AudioCodecType_AC3), forKey: "format")
        let fallback = MP42AudioTrack()
        fallback.setValue(NSNumber(value: kMP42AudioCodecType_MPEG4AAC), forKey: "format")
        original.fallbackTrack = fallback

        let file = MP42File()
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/audio-check.mp4"))
        item.setAudioPreferencesSnapshot(QueueAudioPreferencesSnapshot(
            mixdown: UInt(kMP42AudioMixdown_Stereo), bitrate: 128, drc: 0,
            convertAC3: true, keepAC3: true, convertDts: true, dtsOptions: 1
        ))
        item.stageImportedTracks([original, fallback], into: file)
        #expect(file.tracks.count == 2)
        #expect(original.fallbackTrack === fallback)
        #expect(original.conversionSettings == nil)

        let archive = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: archive))
        let restoredOriginal = try #require(restored.tracks.first as? MP42AudioTrack)
        #expect(restoredOriginal.fallbackTrack === restored.tracks.last)
    }

    @Test("Automatic audio conversion preserves names and subtitle links", arguments: [0, 1, 2])
    func automaticAudioConversionPreservesTrackEdits(option: Int) throws {
        let file = MP42File()
        let subtitle = MP42SubtitleTrack()
        file.addTrack(subtitle)
        let track = MP42AudioTrack()
        track.setValue(NSNumber(value: option == 0 ? kMP42AudioCodecType_AC3 : kMP42AudioCodecType_DTS), forKey: "format")
        track.name = "Original Surround"
        track.followsTrack = subtitle
        let settings = QueueAudioPreferencesSnapshot(
            mixdown: UInt(kMP42AudioMixdown_Stereo), bitrate: 128, drc: 0,
            convertAC3: true, keepAC3: true, convertDts: true, dtsOptions: UInt(option)
        )
        AudioFormatPolicy.configure(track: track, in: file, settings: settings)
        file.addTrack(track)
        let fallback = try #require(track.fallbackTrack as? MP42AudioTrack)
        #expect(track.name == "Original Surround")
        #expect(fallback.name == "Original Surround")
        #expect(fallback.followsTrack === subtitle)
        #expect(fallback.conversionSettings?.format == kMP42AudioCodecType_MPEG4AAC)
        if option == 1 {
            #expect(track.conversionSettings?.format == kMP42AudioCodecType_AC3)
        }
        let data = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: data))
        let restoredSubtitle = try #require(restored.tracks.first as? MP42SubtitleTrack)
        let restoredAudio = try #require(restored.tracks.last as? MP42AudioTrack)
        let restoredFallback = try #require(restoredAudio.fallbackTrack as? MP42AudioTrack)
        #expect(restoredFallback.name == "Original Surround")
        #expect(restoredFallback.followsTrack === restoredSubtitle)
    }

    @Test("Audio fallback links survive archiving prepared tracks")
    func preparedFallbackArchive() throws {
        let file = MP42File()
        let original = MP42AudioTrack()
        let fallback = MP42AudioTrack()
        fallback.conversionSettings = MP42AudioConversionSettings(
            format: kMP42AudioCodecType_MPEG4AAC, bitRate: 128,
            mixDown: kMP42AudioMixdown_Stereo, drc: 0
        )
        file.addTrack(original)
        file.addTrack(fallback)
        original.fallbackTrack = fallback
        let data = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: data)
        let restored = try #require(decoded)
        let restoredOriginal = try #require(restored.tracks.first as? MP42AudioTrack)
        #expect(restoredOriginal.fallbackTrack === restored.tracks.last)
    }

    @Test("Audio-follow and forced-subtitle links survive queue archiving")
    func preparedSubtitleRelationshipsArchive() throws {
        let file = MP42File()
        let audio = MP42AudioTrack()
        let subtitle = MP42SubtitleTrack()
        let forced = MP42SubtitleTrack()
        file.addTrack(audio)
        file.addTrack(subtitle)
        file.addTrack(forced)
        audio.followsTrack = subtitle
        subtitle.forcedTrack = forced
        let data = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: data)
        let restored = try #require(decoded)
        let restoredAudio = try #require(restored.tracks[0] as? MP42AudioTrack)
        let restoredSubtitle = try #require(restored.tracks[1] as? MP42SubtitleTrack)
        #expect(restoredAudio.followsTrack === restoredSubtitle)
        #expect(restoredSubtitle.forcedTrack === restored.tracks[2])
    }

    @Test("Forced subtitle links survive staged export without changing the source on reopen")
    func forcedSubtitleRelationshipExport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let subtitleText = "1\n00:00:00,000 --> 00:00:01,000\nHello\n"
        let urls = ["regular.srt", "forced.srt"].map { directory.appendingPathComponent($0) }
        for url in urls {
            try subtitleText.write(to: url, atomically: true, encoding: .utf8)
        }

        let file = MP42File()
        let tracks = try urls.flatMap { try MP42FileImporter(url: $0).tracks.compactMap { $0 as? MP42SubtitleTrack } }
        #expect(tracks.count == 2)
        guard tracks.count == 2 else { return }
        tracks[0].language = "en"
        tracks[1].language = "fr"
        SubtitleFormatPolicy.addSourceTracks(tracks, to: file)
        tracks[0].forcedTrack = tracks[1]

        let archive = try NSKeyedArchiver.archivedData(withRootObject: file, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: archive))
        let output = directory.appendingPathComponent("output.mp4")
        let saved = try ProtectedMediaSave.save(restored, to: output, options: [:], confirmOverwrite: { true })
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: output.path)
        #expect((fileAttributes[.hfsTypeCode] as? NSNumber)?.uint32Value == NSHFSTypeCodeFromFileType("MooV"))
        #expect((fileAttributes[.hfsCreatorCode] as? NSNumber)?.uint32Value == NSHFSTypeCodeFromFileType("TVOD"))
        let savedSubtitles = saved.tracks.compactMap { $0 as? MP42SubtitleTrack }
        #expect(savedSubtitles.count == 2)
        if savedSubtitles.count == 2 {
            #expect(savedSubtitles[0].forcedTrack === savedSubtitles[1])
        }

        let bytes = try Data(contentsOf: output)
        let opened = try MP42File(url: output)
        let openedSubtitles = opened.tracks.compactMap { $0 as? MP42SubtitleTrack }
        #expect(openedSubtitles.count == 2)
        if let first = openedSubtitles.first {
            #expect((first.value(forKey: "edited") as? Bool) == false)
            let updates = first.value(forKey: "updatedProperty") as? [String: NSNumber]
            #expect(updates?["forced"] == nil)
        }
        let openedArchive = try NSKeyedArchiver.archivedData(withRootObject: opened, requiringSecureCoding: true)
        let reopened = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: MP42File.self, from: openedArchive))
        let reopenedSubtitles = reopened.tracks.compactMap { $0 as? MP42SubtitleTrack }
        #expect(reopenedSubtitles.count == 2)
        if reopenedSubtitles.count == 2 {
            #expect(reopenedSubtitles[0].forcedTrack === reopenedSubtitles[1])
        }
        #expect(try Data(contentsOf: output) == bytes)

        let queued = QueueItem(mp4: opened, destURL: directory.appendingPathComponent("reselected.mp4"))
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"],
                                        removeAll: false, removeUnselected: false, useVobSub: false)
        policy.keepOverrides["fr"] = false
        queued.configureSubtitleSavePolicy(policy)
        try opened.applyQueueSubtitles([], policy: policy)
        let queueArchive = try NSKeyedArchiver.archivedData(withRootObject: queued, requiringSecureCoding: true)
        let restoredItem = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: queueArchive))
        let working = try #require(restoredItem.mp4File)
        policy.keepOverrides["fr"] = true
        try working.applyQueueSubtitles([], policy: policy)
        let finalFile = try ProtectedMediaSave.save(working, to: queued.destURL, options: [:], confirmOverwrite: { true })
        let finalSubtitles = finalFile.tracks.compactMap { $0 as? MP42SubtitleTrack }
        let regular = try #require(finalSubtitles.first { $0.language == "en" })
        let forced = try #require(finalSubtitles.first { $0.language == "fr" })
        #expect(regular.forcedTrack === forced)
        #expect(try Data(contentsOf: output) == bytes)
    }

    @Test("Restoring a prepared item does not clear later metadata")
    func completedActionSurvivesArchive() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: source) }

        let item = QueueItem(mp4: MP42File(), destURL: source)
        item.addAction(QueueClearExistingMetadataAction())
        try item.prepare()
        let file = try #require(item.mp4File)
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName,
                                               value: "Edited title" as NSString,
                                               dataType: .string,
                                               extendedLanguageTag: nil))

        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let decoded = try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive)
        let restored = try #require(decoded)
        try restored.prepare()
        let title = restored.mp4File?.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.stringValue
        #expect(title == "Edited title")
        let sourceData = try Data(contentsOf: source)
        #expect(sourceData.isEmpty)
    }

    @Test("Discarding editor changes restores the prepared model")
    func restoreEditorSnapshot() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: source) }

        let item = QueueItem(mp4: MP42File(), destURL: source)
        item.addAction(QueueClearExistingMetadataAction())
        try item.prepare()
        let file = try #require(item.mp4File)
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName,
                                               value: "Queue title" as NSString,
                                               dataType: .string,
                                               extendedLanguageTag: nil))
        let snapshot = try item.editorWorkingFileSnapshot()
        for title in file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName) {
            file.metadata.removeItem(title)
        }
        try item.restoreEditorWorkingFile(from: snapshot)
        try item.prepare()
        let title = item.mp4File?.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.stringValue
        #expect(title == "Queue title")
    }

    @Test("An editor snapshot requires a prepared model")
    func snapshotRequiresWorkingFile() {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let item = QueueItem(fileURL: source, destination: source)
        #expect(throws: (any Error).self) {
            try item.editorWorkingFileSnapshot()
        }
    }

    @Test("Subtitle-only identification does not apply online metadata")
    func subtitleOnlyLookupDoesNotApplyMetadata() {
        let item = QueueItem(mp4: MP42File(), destURL: URL(fileURLWithPath: "/tmp/lookup-audit.mp4"))
        #expect(!item.shouldApplyFetchedMetadata(isManualLookup: false))
        #expect(item.shouldApplyFetchedMetadata(isManualLookup: true))
        item.addAction(QueueMetadataAction(movieLanguage: "en", tvShowLanguage: "en", movieProvider: "TMDB", tvShowProvider: "TVDB", preferredArtwork: 0, preferredArtworkSize: 0))
        #expect(item.shouldApplyFetchedMetadata(isManualLookup: false))
    }

    @Test("Finishing an active metadata field commits its value")
    @MainActor
    func commitActiveMetadataField() throws {
        let file = MP42File()
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName,
                                               value: "Original" as NSString,
                                               dataType: .string,
                                               extendedLanguageTag: nil))
        let editor = MovieViewController(mp4: file, metadata: file.metadata, metadataOnly: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 825, height: 675),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = editor
        window.makeKeyAndOrderFront(nil)
        let table = try #require(editor.metadataTableView)
        table.reloadData()
        #expect(editor.canApplyBackgroundMetadata)
        table.editColumn(1, row: 0, with: nil, select: true)
        let fieldEditor = try #require(window.fieldEditor(false, for: nil) as? NSTextView)
        #expect(!editor.canApplyBackgroundMetadata)
        fieldEditor.string = "bob"
        #expect(window.makeFirstResponder(nil))
        #expect(editor.hasMetadataChanges)
        #expect(!editor.canApplyBackgroundMetadata)
        #expect(file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.stringValue == "bob")
    }

    @Test("Edited Name stays above unknown metadata when the editor reopens")
    @MainActor
    func editedNameOrdering() throws {
        let file = MP42File()
        for (key, value) in [(MP42MetadataKeyName, "Original"),
                             ("Unknown Metadata A", "A"),
                             (MP42MetadataKeyDescription, "Description"),
                             ("Unknown Metadata B", "B")] {
            file.metadata.addItem(MP42MetadataItem(identifier: key, value: value as NSString,
                                                  dataType: .string, extendedLanguageTag: nil))
        }
        let original = try #require(file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first)
        file.metadata.removeItem(original)
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName, value: "bob" as NSString,
                                               dataType: .string, extendedLanguageTag: nil))

        let editor = MovieViewController(mp4: file, metadata: file.metadata, metadataOnly: true)
        _ = editor.view
        let table = try #require(editor.metadataTableView)
        table.reloadData()
        let keyCell = try #require(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
        let valueCell = try #require(table.view(atColumn: 1, row: 0, makeIfNecessary: true) as? NSTableCellView)
        #expect(keyCell.textField?.stringValue == localizedMetadataKeyName(MP42MetadataKeyName))
        #expect(valueCell.textField?.stringValue == "bob")
    }

    @Test("Manual episode edits update working-model status without changing series identity")
    func manualMetadataStatus() {
        let file = MP42File()
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/example.mp4"))
        let candidate = ParsedMediaMetadata(originalFilename: "example.mkv", title: "Example Series",
            mediaType: .tv, year: nil, season: 1, episode: 2,
            confidence: .high, collector: .rulesBasedFilename)
        item.setParsedMetadataResults([candidate])
        for (key, value) in [(MP42MetadataKeyName, "bob"), (MP42MetadataKeyTVShow, "Example Series")] {
            file.metadata.addItem(MP42MetadataItem(identifier: key, value: value as NSString,
                                                  dataType: .string, extendedLanguageTag: nil))
        }
        for (key, value) in [(MP42MetadataKeyTVSeason, 1), (MP42MetadataKeyTVEpisodeNumber, 2)] {
            file.metadata.addItem(MP42MetadataItem(identifier: key, value: NSNumber(value: value),
                                                  dataType: .integer, extendedLanguageTag: nil))
        }
        let image = MP42Image(data: Data([0xff, 0xd8, 0xff, 0xd9]), type: MP42_ART_JPEG)
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyCoverArt, value: image,
                                              dataType: .image, extendedLanguageTag: nil))
        item.finishMetadataReadinessIndicatorCheck()

        item.markMetadataAsManuallyEdited()
        #expect(item.detailsReadiness == .unchanged)
        #expect(item.artworkReadiness == .unchanged)
        #expect(item.detailsReadinessTooltip.contains("not been verified online"))
        #expect(item.artworkReadinessTooltip.contains("not been verified online"))
        #expect(item.metadataCandidateDisplayTitle(at: 0) == "Example Series — bob")
        #expect(item.mediaName == "Example Series")
        #expect(item.selectedParsedMetadataResult?.title == "Example Series")

        file.metadata.removeItems(file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyCoverArt))
        item.markMetadataAsManuallyEdited()
        #expect(item.artworkReadiness == .unknown)
        #expect(item.artworkReadinessTooltip == "No artwork is present in the queued item.")
    }

    @Test("Completed clear action does not warn about future metadata erasure")
    func completedClearActionTooltip() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: source) }
        let file = MP42File()
        let item = QueueItem(mp4: file, destURL: source)
        item.addAction(QueueClearExistingMetadataAction())
        item.finishMetadataReadinessIndicatorCheck()
        item.setRemoteMetadataValidation(QueueItem.RemoteMetadataValidation(
            detailsReadiness: .unchanged, detailsTooltip: "Double click to edit.",
            artworkReadiness: .unchanged, artworkTooltip: "Double click to edit.",
            detailsStatusColor: .systemBlue, onlineArtworkFound: false
        ))
        #expect(item.detailsReadinessTooltip.contains("will be erased"))
        try item.prepare()
        #expect(!item.detailsReadinessTooltip.contains("will be erased"))
        #expect(item.detailsReadinessTooltip.contains("already present"))
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        restored.finishMetadataReadinessIndicatorCheck()
        restored.setRemoteMetadataValidation(QueueItem.RemoteMetadataValidation(
            detailsReadiness: .unchanged, detailsTooltip: "Double click to edit.",
            artworkReadiness: .unchanged, artworkTooltip: "Double click to edit.",
            detailsStatusColor: .systemBlue, onlineArtworkFound: false
        ))
        #expect(!restored.detailsReadinessTooltip.contains("will be erased"))
    }

    @Test("Editor clears metadata and artwork immediately with undo")
    @MainActor
    func clearMetadataInEditor() {
        let file = MP42File()
        let undo = UndoManager()
        file.metadata.undo = undo
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName, value: "Example" as NSString,
                                              dataType: .string, extendedLanguageTag: nil))
        let image = MP42Image(data: Data([0xff, 0xd8, 0xff, 0xd9]), type: MP42_ART_JPEG)
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyCoverArt, value: image,
                                              dataType: .image, extendedLanguageTag: nil))
        file.metadata.setFreeformString("Example", name: "EDITION")
        undo.removeAllActions()

        let editor = MovieViewController(mp4: file, metadata: file.metadata, metadataOnly: true)
        _ = editor.view
        #expect(editor.setsPopUp.menu?.items.contains { $0.action == #selector(MovieViewController.clearMetadataAndArtwork(_:)) } == true)
        editor.clearMetadataAndArtwork(nil)
        #expect(editor.hasMetadataChanges)
        #expect(file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).isEmpty)
        #expect(file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyCoverArt).isEmpty)
        #expect(file.metadata.freeformStrings(name: "EDITION").isEmpty)
        undo.undo()
        #expect(file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName).first?.stringValue == "Example")
        #expect(!file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyCoverArt).isEmpty)
        #expect(file.metadata.freeformStrings(name: "EDITION") == ["Example"])
    }

    @Test("VobSub conversion keeps editor changes when retention settings change")
    func subtitleConversionRetainsEditorChanges() throws {
        let file = MP42File()
        let original = MP42SubtitleTrack()
        original.setValue(NSNumber(value: kMP42SubtitleCodecType_VobSub), forKey: "format")
        original.language = "en"
        file.addTrack(original)
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false,
                                        removeUnselected: false, useVobSub: true, keepVobSub: true)
        try file.applyQueueSubtitles([], policy: policy)
        let generated = try #require(file.queueSubtitleWorkingState?.vobSubGenerated.first as? MP42SubtitleTrack)
        generated.name = "Edited subtitle"
        generated.isEnabled = false
        policy.keepVobSub = false
        try file.applyQueueSubtitles([], policy: policy)
        let updated = try #require(file.queueSubtitleWorkingState?.vobSubGenerated.first as? MP42SubtitleTrack)
        #expect(updated === generated)
        #expect(updated.name == "Edited subtitle")
        #expect(!updated.isEnabled)
        #expect(!file.tracks.contains { $0 === original })

        policy.useVobSub = false
        policy.keepVobSub = true
        try file.applyQueueSubtitles([], policy: policy)
        #expect(!file.tracks.contains { $0 === generated })
        #expect(file.tracks.contains { $0 === original })

        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/subtitle-check.mp4"))
        item.configureSubtitleSavePolicy(policy)
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        let restoredFile = try #require(restored.mp4File)
        policy.useVobSub = true
        try restoredFile.applyQueueSubtitles([], policy: policy)
        let restoredGenerated = try #require(restoredFile.queueSubtitleWorkingState?.vobSubGenerated.first)
        #expect(restoredGenerated.name == "Edited subtitle")
        #expect(!restoredGenerated.isEnabled)
        #expect(restoredFile.tracks.contains { $0 === restoredGenerated })
    }

    @Test("VobSub removal restores subtitle links when the original returns", arguments: [true, false])
    func restoredVobSubRelationships(convert: Bool) throws {
        let file = MP42File()
        let audio = MP42AudioTrack()
        let bitmap = MP42SubtitleTrack()
        bitmap.setValue(NSNumber(value: kMP42SubtitleCodecType_VobSub), forKey: "format")
        bitmap.language = "en"
        file.addTrack(audio)
        file.addTrack(bitmap)
        audio.followsTrack = bitmap
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"],
                                        removeAll: false, removeUnselected: false,
                                        useVobSub: convert, keepVobSub: false, removeAllVobSub: !convert)
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/vobsub-links.mp4"))
        item.configureSubtitleSavePolicy(policy)
        try file.applyQueueSubtitles([], policy: policy)
        #expect(audio.followsTrack == nil)
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        let working = try #require(restored.mp4File)
        policy.keepVobSub = true
        policy.removeAllVobSub = false
        try working.applyQueueSubtitles([], policy: policy)
        let restoredAudio = try #require(working.tracks.first as? MP42AudioTrack)
        let restoredBitmap = try #require(working.tracks.first { $0.format == kMP42SubtitleCodecType_VobSub && $0.conversionSettings == nil })
        #expect(restoredAudio.followsTrack === restoredBitmap)
    }

    @Test("A link to generated subtitles returns when conversion is re-enabled")
    func generatedSubtitleLinkSurvivesToggle() throws {
        let file = MP42File()
        let audio = MP42AudioTrack()
        let bitmap = MP42SubtitleTrack()
        bitmap.setValue(NSNumber(value: kMP42SubtitleCodecType_VobSub), forKey: "format")
        bitmap.language = "en"
        file.addTrack(audio)
        file.addTrack(bitmap)
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"],
                                        removeAll: false, removeUnselected: false,
                                        useVobSub: true, keepVobSub: true)
        try file.applyQueueSubtitles([], policy: policy)
        let generated = try #require(file.queueSubtitleWorkingState?.vobSubGenerated.first)
        audio.followsTrack = generated
        policy.useVobSub = false
        try file.applyQueueSubtitles([], policy: policy)
        #expect(audio.followsTrack == nil)
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/generated-links.mp4"))
        item.configureSubtitleSavePolicy(policy)
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        let working = try #require(restored.mp4File)
        policy.useVobSub = true
        try working.applyQueueSubtitles([], policy: policy)
        let restoredAudio = try #require(working.tracks.first as? MP42AudioTrack)
        let restoredGenerated = try #require(working.queueSubtitleWorkingState?.vobSubGenerated.first)
        #expect(restoredAudio.followsTrack === restoredGenerated)
    }

    @Test("Deleted OCR track stays deleted through policy changes and queue restore")
    func deletedOCRTrackStaysDeleted() throws {
        let file = MP42File()
        let original = MP42SubtitleTrack()
        original.setValue(NSNumber(value: kMP42SubtitleCodecType_VobSub), forKey: "format")
        original.language = "en"
        file.addTrack(original)
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"], removeAll: false,
                                        removeUnselected: false, useVobSub: true, keepVobSub: true)
        try file.applyQueueSubtitles([], policy: policy)
        let generated = try #require(file.queueSubtitleWorkingState?.vobSubGenerated.first)
        file.removeTracks([generated])

        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/subtitle-delete.mp4"))
        item.configureSubtitleSavePolicy(policy)
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        let working = try #require(restored.mp4File)
        try working.applyQueueSubtitles([], policy: policy)
        #expect(working.tracks.count == 1)
        #expect(working.queueSubtitleWorkingState?.vobSubGenerated.isEmpty == true)
        policy.keepVobSub = false
        try working.applyQueueSubtitles([], policy: policy)
        #expect(working.tracks.isEmpty)
        restored.configureSubtitleSavePolicy(policy)
        let secondArchive = try NSKeyedArchiver.archivedData(withRootObject: restored, requiringSecureCoding: true)
        let reopened = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: secondArchive))
        let reopenedFile = try #require(reopened.mp4File)
        policy.keepVobSub = true
        try reopenedFile.applyQueueSubtitles([], policy: policy)
        #expect(reopenedFile.tracks.count == 1)
        #expect(reopenedFile.queueSubtitleWorkingState?.vobSubGenerated.isEmpty == true)
    }

    @Test("Chapter status follows the working file")
    func chapterStatusFollowsWorkingFile() throws {
        let file = MP42File()
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/chapter-status.mp4"))
        item.chapterNameQuality = .high
        #expect(item.chapterNameQuality == .none)

        let chapters = MP42ChapterTrack()
        chapters.addChapter("Chapter 1", timestamp: 0)
        file.addTrack(chapters)
        #expect(item.chapterNameQuality == .medium)
        chapters.setTitle("A meaningful opening", forChapter: chapters.chapters[0])
        #expect(item.chapterNameQuality == .high)
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        #expect(restored.chapterNameQuality == .high)
        file.removeTracks([chapters])
        #expect(item.chapterNameQuality == .none)
    }

    @Test("Subtitle status follows edits to the working tracks")
    func subtitleStatusFollowsWorkingFile() throws {
        let file = MP42File()
        let subtitle = MP42SubtitleTrack()
        subtitle.language = "en"
        file.addTrack(subtitle)
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/subtitle-status.mp4"))
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en", "fr"],
                                               removeAll: false, removeUnselected: false))
        item.recordSubtitleSources([subtitle])
        #expect(item.existingSubtitleLanguages.contains("en"))
        #expect(item.missingSubtitleLanguages == ["fr"])

        subtitle.language = "fr"
        #expect(item.missingSubtitleLanguages == ["en"])
        #expect(!item.existingSubtitleLanguages.contains("en"))
        #expect(item.existingSubtitleLanguages.contains("fr"))
        #expect(item.displayedSubtitleSources.map(\.language) == ["fr"])

        file.removeTracks([subtitle])
        #expect(item.existingSubtitleLanguages.isEmpty)
        #expect(item.displayedSubtitleSources.isEmpty)
        let replacement = PendingQueueSubtitle(
            id: UUID(), data: Data("1\n00:00:00,000 --> 00:00:01,000\nReplacement\n".utf8),
            format: "srt", language: "en", title: "Replacement"
        )
        item.addPendingSubtitle(replacement)
        #expect(item.pendingSubtitles.count == 1)
        item.discardRedundantSubtitleDownloads()
        #expect(item.pendingSubtitles.count == 1)
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: item.subtitleSavePolicy)
        item.discardRedundantSubtitleDownloads()
        #expect(item.pendingSubtitles.count == 1)
    }

    @Test("Subtitle picker exposes the queued VobSub choices")
    @MainActor
    func subtitlePickerConversionOptions() throws {
        var policy = QueueSubtitleSettings.load().savePolicy
        policy.useVobSub = false
        policy.keepVobSub = true
        policy.removeAllVobSub = false
        let settings = QueueSubtitleSettings.load().applying(policy)
        let model = SubtitleEditorModel(results: [], fileName: "example.mp4", settings: settings,
                                        existingLanguages: [], pending: [], policy: policy)
        let editor = SubtitleEditorView(model: model, policy: policy)
        #expect(!editor.useVobSub && editor.keepVobSub && !editor.removeAllVobSub)
        let buttons = editor.subviews.compactMap { $0 as? NSButton }
        let convert = try #require(buttons.first { $0.title == "Create text subtitles from VobSub when needed" })
        let keep = try #require(buttons.first { $0.title == "Keep VobSub originals used for conversion" })
        let remove = try #require(buttons.first { $0.title == "Remove all original VobSub subtitles" })
        #expect(!keep.isEnabled && editor.keepVobSub)
        convert.performClick(nil)
        #expect(editor.useVobSub && keep.isEnabled)
        remove.performClick(nil)
        #expect(editor.removeAllVobSub && !keep.isEnabled && editor.keepVobSub)
        remove.performClick(nil)
        #expect(keep.isEnabled && editor.keepVobSub)
    }

    @Test("Manually entered Name remains visible for an unspecified media type")
    @MainActor
    func manualNameRemainsVisibleInPopup() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/tmp/unknown-source.mkv"),
                             destination: URL(fileURLWithPath: "/tmp/unknown-output.mp4"))
        #expect(item.format == .video)
        item.beginMediaNameEditing()
        #expect(item.finishMediaNameEditing(with: "The Empire Strikes Back"))
        let popup = NSPopUpButton()
        QueueController.populateFilenameCandidatePopup(popup, item: item)
        #expect(popup.selectedItem?.title == "The Empire Strikes Back")
        item.beginMediaNameEditing()
        #expect(!item.finishMediaNameEditing(with: "The Empire Strikes Back"))
        QueueController.populateFilenameCandidatePopup(popup, item: item)
        #expect(popup.selectedItem?.title == "The Empire Strikes Back")
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        QueueController.populateFilenameCandidatePopup(popup, item: restored)
        #expect(popup.selectedItem?.title == "The Empire Strikes Back")
        #expect(restored.mediaName == "The Empire Strikes Back")
    }

    @Test("Restored movie identity is available for lookup without editing")
    func restoredMovieIdentityIsAvailableForLookup() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/tmp/unknown-source.mkv"),
                             destination: URL(fileURLWithPath: "/tmp/unknown-output.mp4"))
        item.setFormatManually(.movie)
        item.beginMediaNameEditing()
        #expect(item.finishMediaNameEditing(with: "The Empire Strikes Back"))
        item.yearNumber = 1980
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        #expect(restored.restoreSavedIdentificationForLookup(matching: []))
        #expect(restored.manualMetadataCandidate?.title == "The Empire Strikes Back")
        #expect(restored.manualMetadataCandidate?.mediaType == .movie)
        #expect(restored.manualMetadataCandidate?.year == 1980)
        #expect(restored.hasManualMetadataEdit)
        let unidentified = QueueItem(fileURL: URL(fileURLWithPath: "/tmp/unknown.mkv"),
                                     destination: URL(fileURLWithPath: "/tmp/unknown.mp4"))
        #expect(!unidentified.restoreSavedIdentificationForLookup(matching: []))
    }

    @Test("Restored chapter action retries when its lookup result is missing")
    func retriesUnrecordedChapterLookup() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: source) }
        let item = QueueItem(mp4: MP42File(), destURL: source)
        item.addAction(QueueOnlineChapterNamesAction(databaseIdentifier: ChapterDatabase.plex.rawValue, onlyIfCountsMatch: true))
        try item.prepareChapterLookups()
        #expect(!item.needsChapterLookupPreparation)
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        #expect(restored.chapterLookupOutcome == .notChecked)
        #expect(!restored.needsChapterLookupPreparation)
        restored.retryUnrecordedChapterLookupIfNeeded()
        #expect(restored.needsChapterLookupPreparation)
    }

    @Test("ChapterDB.net previews retain their total and cannot be applied")
    func chapterDBNetPreviewIsNotComplete() throws {
        let json = #"{"title":{"id":16456,"media_type":"movie","name":"Empire","year":1980},"releases":[{"duration_ms":7586125,"chapter_sets":[{"id":28216,"confirmations":1,"status":"pending","names":"named","chapters":[{"start_ms":0,"name":"Opening","kind":"chapter"},{"start_ms":21104,"name":"The Empire","kind":"chapter"}],"chapters_total":51,"chapters_preview":true}]}]}"#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let detail = try decoder.decode(ChapterDBNet.TitleDetail.self, from: Data(json.utf8))
        let result = try #require(ChapterDBNet.results(from: detail, fallbackTitle: "Empire").first)
        #expect(result.chapters.count == 2)
        #expect(result.totalChapterCount == 51)
        #expect(result.isPreview)
        #expect(ChapterResult.rankedMatches([result], title: "Empire", duration: 7586125, existingCount: 0).isEmpty)
    }

    @Test("ChapterDB archive index filters warnings and ranks all title matches")
    func chapterArchiveIndex() throws {
        let json = #"{"rows":[[281,"The Empire Strikes Back",2,7635263,1,21,3,1276097638],[27123,"The Empire Strikes Back",0,7641550,1,14,0,1316869883],[22182,"The Empire Strikes Back",2,7478491,1,1,2,1312052938],[10,"Other",0,1000,1,50,2,1]]}"#
        let entries = try ChapterDBPlex.matchingEntries(in: Data(json.utf8), title: "The Empire")
        #expect(entries.map(\.id) == [281, 22182])
        #expect(entries.first?.duration == 7635263)
        #expect(entries.first?.confirmations == 21)
    }

    @Test("Chapter matches exclude generic names and rank matching sets by votes")
    func chapterMatchesRankUsableSets() {
        func result(_ title: String, _ names: [String], _ score: Int, note: String? = nil) -> ChapterResult {
            ChapterResult(title: title, duration: 0, id: 0, confimations: 0,
                          chapters: names.enumerated().map { Chapter(name: $0.element, timestamp: UInt64($0.offset * 1000)) },
                          note: note, upvotes: score, downvotes: 0)
        }
        let results = [result("Star Wars", ["Chapter 1", "Chapter 2"], 100),
                       result("Star Wars", ["Opening", "Arrival"], 5, note: "No names detected"),
                       result("Other Wars", ["Opening", "Arrival"], 50),
                       result("Star Wars", ["Opening", "Arrival"], 2),
                       result("Star Wars", ["Prologue", "Battle"], 8),
                       result("Star Wars", ["Opening"], 99)]
        let matches = ChapterResult.rankedMatches(results, title: "Star Wars", duration: 10000, existingCount: 2)
        #expect(matches.count == 2)
        #expect(matches.map(\.voteScore) == [8, 2])
        let longer = result("Star Wars: Episode V - The Empire Strikes Back", ["Opening", "Arrival"], 1)
        #expect(ChapterResult.rankedMatches([longer], title: "The Empire Strikes Back", duration: 10000, existingCount: 0).count == 1)
        #expect(ChapterResult.rankedMatches([longer], title: "Empire Strike", duration: 10000, existingCount: 0).isEmpty)
        #expect(ChapterResult.rankedMatches(results, title: "Star Wars", duration: 1000, existingCount: 2).isEmpty)
    }

    @Test("Saved AI identification survives restart without another AI result")
    func savedAIIdentificationSurvivesRestart() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/tmp/4k77.mkv"),
                             destination: URL(fileURLWithPath: "/tmp/4k77.mp4"))
        #expect(!item.hasSavedIdentification)
        let candidate = ParsedMediaMetadata(originalFilename: "4k77.mkv", title: "Star Wars", mediaType: .movie,
                                            year: 2019, season: nil, episode: nil, confidence: .high, collector: .appleIntelligence)
        #expect(item.setParsedMetadataResults([candidate]))
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        #expect(restored.hasSavedIdentification)
        #expect(restored.restoreSavedIdentificationForLookup(matching: []))
        #expect(restored.selectedParsedMetadataResult?.collector == .appleIntelligence)
        #expect(restored.selectedParsedMetadataResult?.year == 2019)
        #expect(!restored.hasManualMetadataEdit)
    }

    @Test("Restored identity retains matching AI provenance and saved year")
    func restoredIdentityKeepsMatchingAIProvenance() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/tmp/4k77.mkv"),
                             destination: URL(fileURLWithPath: "/tmp/4k77.mp4"))
        item.mediaName = "Star Wars"
        item.format = .movie
        item.yearNumber = 2019
        let ai = ParsedMediaMetadata(originalFilename: "4k77.mkv", title: "Star Wars", mediaType: .movie,
                                     year: nil, season: nil, episode: nil, confidence: .high, collector: .appleIntelligence)
        let other = ParsedMediaMetadata(originalFilename: "4k77.mkv", title: "Other", mediaType: .movie,
                                        year: 2000, season: nil, episode: nil, confidence: .high, collector: .appleIntelligence)
        #expect(item.restoreSavedIdentificationForLookup(matching: [other, ai]))
        #expect(item.selectedParsedMetadataResult?.collector == .appleIntelligence)
        #expect(item.selectedParsedMetadataResult?.title == "Star Wars")
        #expect(item.selectedParsedMetadataResult?.year == 2019)
        #expect(!item.hasManualMetadataEdit)
    }

    @Test("Confirming an existing movie name retries an unavailable metadata lookup")
    func confirmingExistingNameRetriesLookup() throws {
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/tmp/unknown-source.mkv"),
                             destination: URL(fileURLWithPath: "/tmp/unknown-output.mp4"))
        item.setFormatManually(.movie)
        item.beginMediaNameEditing()
        #expect(item.finishMediaNameEditing(with: "The Empire Strikes Back"))
        item.yearNumber = 1980
        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        restored.beginMediaNameEditing()
        #expect(restored.finishMediaNameEditing(with: "The Empire Strikes Back"))
        #expect(restored.manualMetadataCandidate?.title == "The Empire Strikes Back")
        #expect(restored.manualMetadataCandidate?.mediaType == .movie)
        #expect(restored.manualMetadataCandidate?.year == 1980)
        restored.cacheFetchedMetadataForEditor(MP42Metadata())
        restored.beginMediaNameEditing()
        #expect(!restored.finishMediaNameEditing(with: "The Empire Strikes Back"))
    }

    @Test("Manual metadata edit preserves pending lookup indicators")
    func manualEditKeepsPendingLookupIndicators() {
        let file = MP42File()
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/example.mp4"))
        item.finishMetadataReadinessIndicatorCheck()
        item.setRemoteMetadataValidation(QueueItem.RemoteMetadataValidation(
            detailsReadiness: .ready, detailsTooltip: "Additional metadata was found.",
            artworkReadiness: .ready, artworkTooltip: "Artwork was found online.",
            detailsStatusColor: .systemBlue, onlineArtworkFound: true
        ))

        item.markMetadataAsManuallyEdited()
        #expect(item.detailsReadiness == .ready)
        #expect(item.detailsReadinessStatusColor == .systemBlue)
        #expect(item.artworkReadiness == .ready)
        #expect(item.detailsReadinessTooltip.contains("not been verified online"))
        #expect(item.artworkReadinessTooltip.contains("before the manual edit"))
        item.markMetadataAsManuallyEdited()
        #expect(item.artworkReadinessTooltip.components(separatedBy: "before the manual edit").count == 2)
    }

    @Test("Queue-backed Save persists the item instead of writing media")
    @MainActor
    func queueBackedDocumentSave() {
        let document = Document(mp4: MP42File())
        var saves = 0
        document.setQueueBackedSave { saves += 1 }
        document.save(nil)
        #expect(saves == 1)
    }

    @Test("Queue-backed save returns persistence errors and rejects Save As")
    @MainActor
    func queueBackedSaveErrors() {
        let document = Document(mp4: MP42File())
        document.setQueueBackedSave { throw CocoaError(.fileWriteNoPermission) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        var saveError: Error?
        document.save(to: url, ofType: "public.mpeg-4", for: .saveOperation) { saveError = $0 }
        #expect(saveError != nil)
        var saveAsError: Error?
        document.save(to: url, ofType: "public.mpeg-4", for: .saveAsOperation) { saveAsError = $0 }
        #expect(saveAsError != nil)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(throws: (any Error).self) {
            try document.saveWorkingFileSafely(to: url, options: [:])
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Output popup settings survive queue restoration")
    func outputPopupSettingsPersist() throws {
        let source = URL(fileURLWithPath: "/tmp/Movie.2020.mkv")
        let item = QueueItem(fileURL: source, destination: URL(fileURLWithPath: "/tmp/Movie.2020.mp4"))
        #expect(!item.outputFilenameEnabled)
        item.applyOutputOption(.rename(true))
        #expect(item.outputFilenameEnabled)
        #expect(item.actions.contains { $0 is QueueSetOutputFilenameAction })
        try item.setManualOutputFilename("My Movie")
        #expect(item.outputFilenameEnabled)
        #expect(item.hasManualOutputFilename)
        #expect(item.destURL.lastPathComponent == "My Movie.mp4")
        #expect(!item.actions.contains { $0 is QueueSetOutputFilenameAction })
        item.setOutputDirectory(URL(fileURLWithPath: "/tmp/exports"))
        item.applyOutputOption(.format("m4v"))
        item.applyOutputOption(.sendToAppleTV(true))
        item.applyOutputOption(.optimize(true))
        #expect(item.destURL.path == "/tmp/exports/My Movie.m4v")
        #expect(item.actions.count == 2)
        #expect(item.actions[0] is QueueOptimizeAction)
        #expect(item.actions[1] is QueueSendToiTunesAction)

        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        #expect(restored.outputFilenameEnabled)
        #expect(restored.destURL.path == "/tmp/exports/My Movie.m4v")
        #expect(restored.actions[0] is QueueOptimizeAction)
        #expect(restored.actions[1] is QueueSendToiTunesAction)
        restored.applyOutputOption(.rename(false))
        #expect(!restored.outputFilenameEnabled)
        #expect(restored.destURL.path == "/tmp/exports/Movie.2020.m4v")
        restored.applyOutputOption(.rename(true))
        #expect(restored.outputFilenameEnabled)
        #expect(restored.actions.contains { $0 is QueueSetOutputFilenameAction })
        #expect(throws: (any Error).self) { try restored.setManualOutputFilename("invalid.mp4") }
    }

    @Test("Output filename switch controls the popup field")
    @MainActor
    func outputPopupRenameControlsEditing() throws {
        final class Delegate: ItemViewDelegate {
            func edit(item: QueueItem) {}
            func setOutputName(_ name: String, for item: QueueItem) throws { try item.setManualOutputFilename(name) }
            func setOutputDirectory(_ directory: URL, for item: QueueItem) throws { item.setOutputDirectory(directory) }
            func setOutputOption(_ option: QueueOutputOption, for item: QueueItem) throws { item.applyOutputOption(option) }
        }
        let item = QueueItem(fileURL: URL(fileURLWithPath: "/tmp/source.mkv"),
                             destination: URL(fileURLWithPath: "/tmp/source.mp4"))
        let delegate = Delegate()
        let controller = ItemViewController(item: item, delegate: delegate)
        let view = controller.view
        view.layoutSubtreeIfNeeded()
        let checkbox = try #require(view.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Set output filename" })
        let field = try #require(view.subviews.compactMap { $0 as? NSTextField }.first { $0.isBezeled })
        #expect(!field.isEditable)
        checkbox.performClick(nil)
        #expect(field.isEditable)
        checkbox.performClick(nil)
        #expect(!field.isEditable)
    }

    @Test("Output filename follows metadata edited after preparation")
    func outputFilenameFollowsEdits() throws {
        let source = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString + ".mp4")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: source) }
        let item = QueueItem(mp4: MP42File(), destURL: source)
        let file = try #require(item.mp4File)
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyMediaKind,
                                              value: NSNumber(value: 9), dataType: .integer,
                                              extendedLanguageTag: nil))
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName,
                                              value: "Original" as NSString, dataType: .string,
                                              extendedLanguageTag: nil))
        let nameToken = Token(text: "{\(MP42MetadataKeyName)}")
        item.addAction(QueueSetOutputFilenameAction(movieFormatTokens: [nameToken],
                                                   tvShowFormatTokens: [nameToken]))
        try item.prepare()
        #expect(item.destURL.lastPathComponent == "Original.mp4")
        for name in file.metadata.metadataItemsFiltered(byIdentifier: MP42MetadataKeyName) {
            file.metadata.removeItem(name)
        }
        file.metadata.addItem(MP42MetadataItem(identifier: MP42MetadataKeyName,
                                              value: "Edited" as NSString, dataType: .string,
                                              extendedLanguageTag: nil))
        try item.prepare()
        #expect(item.destURL.lastPathComponent == "Edited.mp4")
        let sourceData = try Data(contentsOf: source)
        #expect(sourceData.isEmpty)
    }

    @Test("A cancelled item can write after it is reset to ready")
    func cancelledItemCanRetry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mp4")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        let item = QueueItem(mp4: MP42File(), destURL: source)
        item.cancel()
        item.status = .ready

        try item.process(confirmOverwrite: { _, _ in true })
        let output = try Data(contentsOf: source)
        #expect(!output.isEmpty)
    }

    @Test("Optimization retry reuses an unchanged written output")
    func optimizationRetryReusesOutput() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("output.mp4")
        #expect(FileManager.default.createFile(atPath: output.path, contents: Data()))
        let item = QueueItem(mp4: MP42File(), destURL: output)
        item.addAction(QueueOptimizeAction())

        #expect(throws: QueueItem.ProcessError.optimizationFailure) {
            try item.process(confirmOverwrite: { _, _ in true }, executePostAction: { _, _ in false })
        }
        let before = try FileManager.default.attributesOfItem(atPath: output.path)[.systemFileNumber] as? NSNumber
        try item.process(confirmOverwrite: { _, _ in true }, executePostAction: { _, _ in true })
        let after = try FileManager.default.attributesOfItem(atPath: output.path)[.systemFileNumber] as? NSNumber
        #expect(before != nil && before == after)
    }

    @Test("Changed output or settings prevent post-save-only retry", arguments: [true, false])
    func optimizationRetryInvalidation(changeOutput: Bool) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("output.mp4")
        #expect(FileManager.default.createFile(atPath: output.path, contents: Data()))
        let item = QueueItem(mp4: MP42File(), destURL: output)
        item.addAction(QueueOptimizeAction())
        #expect(throws: QueueItem.ProcessError.optimizationFailure) {
            try item.process(confirmOverwrite: { _, _ in true }, executePostAction: { _, _ in false })
        }

        if changeOutput {
            let handle = try FileHandle(forWritingTo: output)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data([0]))
            try handle.close()
        } else {
            item.setForceHvc1ForQueue(!item.forceHvc1ForQueue)
        }
        let before = try FileManager.default.attributesOfItem(atPath: output.path)[.systemFileNumber] as? NSNumber
        try item.process(confirmOverwrite: { _, _ in true }, executePostAction: { _, _ in true })
        let after = try FileManager.default.attributesOfItem(atPath: output.path)[.systemFileNumber] as? NSNumber
        #expect(before != nil && after != nil && before != after)
    }

    @Test("Unpreferred local sidecar is offered unchecked and imports when selected")
    func discoverUnpreferredLocalSubtitle() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let video = directory.appendingPathComponent("queue test.mp4")
        let subtitle = directory.appendingPathComponent("queue test.fr.srt")
        #expect(FileManager.default.createFile(atPath: video.path, contents: Data()))
        try "1\n00:00:01,000 --> 00:00:03,000\nQUEUE TEST\n".write(to: subtitle, atomically: true, encoding: .utf8)
        let file = MP42File()
        let item = QueueItem(mp4: file, destURL: video)
        item.setParsedMetadataResults([ParsedMediaMetadata(
            originalFilename: video.lastPathComponent, title: "The Hitchhiker's Guide to the Galaxy",
            mediaType: .tv, year: nil, season: 1, episode: 1,
            confidence: .high, collector: .rulesBasedFilename)])
        let initialPolicy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"],
                                                removeAll: false, removeUnselected: false)
        item.configureSubtitleSavePolicy(initialPolicy)
        item.addAction(QueueSubtitlesAction())

        let discovered = QueueSubtitlesAction.discoverSidecars(for: item)
        #expect(discovered.contains { $0.language == "fr" && $0.isAvailableOnly })
        #expect(file.tracks.isEmpty)
        let settings = QueueSubtitleSettings.load().applying(initialPolicy)
        var model = SubtitleEditorModel(results: [], fileName: video.lastPathComponent, settings: settings,
                                        existingLanguages: [], sources: discovered, pending: [], policy: initialPolicy)
        let index = try #require(model.rows.firstIndex { $0.code == "fr" })
        #expect(model.rows[index].local)
        #expect(!model.rows[index].checked)
        model.setChecked(true, row: index)
        var updatedPolicy = initialPolicy
        updatedPolicy.languages.append("fr")
        updatedPolicy.keepOverrides = model.retentionOverrides
        try item.refreshSubtitleSettings(updatedPolicy, cancellation: SubtitleWorkCancellation())
        #expect(file.tracks.filter { $0 is MP42SubtitleTrack && $0.language == "fr" }.count == 1)
        let imported = try #require(file.tracks.first { $0 is MP42SubtitleTrack && $0.language == "fr" })
        imported.name = "Edited French"

        var removedPolicy = updatedPolicy
        removedPolicy.keepOverrides["fr"] = false
        try file.applyQueueSubtitles([], policy: removedPolicy)
        item.configureSubtitleSavePolicy(removedPolicy)
        #expect(!file.tracks.contains { $0.language == "fr" })
        #expect(item.displayedSubtitleSources.contains { $0.language == "fr" && $0.isLocal })
        let removedArchive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let removedItem = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: removedArchive))
        #expect(removedItem.displayedSubtitleSources.contains { $0.language == "fr" && $0.isLocal })
        let removedFile = try #require(removedItem.mp4File)
        try removedFile.applyQueueSubtitles([], policy: updatedPolicy)
        let restoredAfterArchive = try #require(removedFile.tracks.first { $0.language == "fr" })
        #expect(restoredAfterArchive.name == "Edited French")
        #expect(removedFile.queueSubtitleWorkingState?.localTracks.contains { $0 === restoredAfterArchive } == true)

        try file.applyQueueSubtitles([], policy: updatedPolicy)
        item.configureSubtitleSavePolicy(updatedPolicy)
        let restoredSidecar = try #require(file.tracks.first { $0.language == "fr" })
        #expect(restoredSidecar.name == "Edited French")
        #expect(file.queueSubtitleWorkingState?.localTracks.contains { $0 === restoredSidecar } == true)
        #expect(item.displayedSubtitleSources.contains { $0.language == "fr" && $0.isLocal })

        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        try restored.prepare(runActions: false)
        let restoredFile = try #require(restored.mp4File)
        #expect(restoredFile.tracks.filter { $0 is MP42SubtitleTrack && $0.language == "fr" }.count == 1)
        #expect(restoredFile.tracks.first { $0.language == "fr" }?.name == "Edited French")
        let output = directory.appendingPathComponent("output.mp4")
        let saved = try ProtectedMediaSave.save(restoredFile, to: output, options: [:], confirmOverwrite: { true })
        #expect(saved.tracks.contains { $0 is MP42SubtitleTrack && $0.language == "fr" && $0.name == "Edited French" })
        let sourceData = try Data(contentsOf: video)
        #expect(sourceData.isEmpty)
    }

    @Test("Restoring a deselected subtitle restores its track relationships")
    func subtitleRelationshipsSurviveDeselection() throws {
        let file = MP42File()
        let audio = MP42AudioTrack()
        let regular = MP42SubtitleTrack()
        let forced = MP42SubtitleTrack()
        regular.language = "en"
        forced.language = "fr"
        file.addTrack(audio)
        file.addTrack(regular)
        file.addTrack(forced)
        audio.followsTrack = forced
        regular.forcedTrack = forced
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"],
                                        removeAll: false, removeUnselected: false, useVobSub: false)
        policy.keepOverrides["fr"] = false
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/subtitle-links.mp4"))
        item.configureSubtitleSavePolicy(policy)
        try file.applyQueueSubtitles([], policy: policy)
        #expect(audio.followsTrack == nil)
        #expect(regular.forcedTrack == nil)

        let data = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: data))
        let working = try #require(restored.mp4File)
        policy.keepOverrides["fr"] = true
        try working.applyQueueSubtitles([], policy: policy)
        let restoredAudio = try #require(working.tracks.first as? MP42AudioTrack)
        let restoredRegular = try #require(working.tracks.compactMap { $0 as? MP42SubtitleTrack }.first { $0.language == "en" })
        let restoredForced = try #require(working.tracks.compactMap { $0 as? MP42SubtitleTrack }.first { $0.language == "fr" })
        #expect(restoredAudio.followsTrack === restoredForced)
        #expect(restoredRegular.forcedTrack === restoredForced)
    }

    @Test("Restoring a subtitle does not overwrite a newer audio-follow choice")
    func subtitleRestorePreservesNewerLink() throws {
        let file = MP42File()
        let audio = MP42AudioTrack()
        let english = MP42SubtitleTrack()
        let french = MP42SubtitleTrack()
        english.language = "en"
        french.language = "fr"
        file.addTrack(audio)
        file.addTrack(english)
        file.addTrack(french)
        audio.followsTrack = french
        var policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"],
                                        removeAll: false, removeUnselected: false, useVobSub: false)
        policy.keepOverrides["fr"] = false
        try file.applyQueueSubtitles([], policy: policy)
        audio.followsTrack = english
        policy.keepOverrides["fr"] = true
        try file.applyQueueSubtitles([], policy: policy)
        #expect(audio.followsTrack === english)
    }

    @Test("A deleted downloaded subtitle no longer satisfies queue coverage")
    func deletedDownloadedSubtitleIsNotAvailable() throws {
        let file = MP42File()
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/deleted-download.mp4"))
        let policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en"],
                                        removeAll: false, removeUnselected: false, useVobSub: false)
        item.configureSubtitleSavePolicy(policy)
        let download = PendingQueueSubtitle(
            id: UUID(), data: Data("1\n00:00:00,000 --> 00:00:01,000\nHello\n".utf8),
            format: "srt", language: "en", title: "English"
        )
        item.addPendingSubtitle(download)
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: policy)
        #expect(item.availablePendingSubtitles.count == 1)
        let track = try #require(file.tracks.first as? MP42SubtitleTrack)
        file.removeTracks([track])
        #expect(item.pendingSubtitles.count == 1)
        #expect(item.availablePendingSubtitles.isEmpty)
        #expect(item.missingSubtitleLanguages == ["en"])
        let settings = QueueSubtitleSettings.load().applying(policy)
        var picker = SubtitleEditorModel(results: [], fileName: "example.mp4", settings: settings,
                                         existingLanguages: item.existingSubtitleLanguages,
                                         sources: item.displayedSubtitleSources, pending: item.pendingSubtitles,
                                         policy: policy, availablePending: item.availablePendingSubtitles)
        let row = try #require(picker.rows.firstIndex { $0.code == "en" })
        #expect(!picker.rows[row].checked)
        #expect(picker.selectedResults.isEmpty)
        picker.setChecked(true, row: row)
        #expect(picker.selectedResults.count == 1)

        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: policy, reactivating: [download.id])
        #expect(item.availablePendingSubtitles.count == 1)

        let directRestore = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        let directFile = try #require(directRestore.mp4File)
        try directFile.applyQueueSubtitles(directRestore.pendingSubtitles, policy: policy, reactivating: [download.id])
        #expect(directRestore.availablePendingSubtitles.count == 1)
        #expect(directFile.tracks.count == 1)

        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        #expect(restored.pendingSubtitles.count == 1)
        #expect(restored.availablePendingSubtitles.isEmpty)
        #expect(restored.missingSubtitleLanguages == ["en"])
        let working = try #require(restored.mp4File)
        try working.applyQueueSubtitles(restored.pendingSubtitles, policy: policy)
        #expect(working.tracks.isEmpty)
        #expect(restored.availablePendingSubtitles.isEmpty)
        let selected = restored.pendingSubtitles.filter { pending in
            picker.selectedResults.contains { SubtitleEditorModel.matches(pending, result: $0) }
        }
        let ids = Set(selected.map(\.id)).subtracting(restored.availablePendingSubtitles.map(\.id))
        try working.applyQueueSubtitles(selected, policy: policy, reactivating: ids)
        #expect(working.tracks.count == 1)
        #expect(restored.availablePendingSubtitles.count == 1)
    }

    @Test("Re-adding a deleted download keeps other subtitles and the source")
    func readdDownloadPreservesOtherSubtitles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let srt = Data("1\n00:00:00,000 --> 00:00:01,000\nHello\n".utf8)
        let sourceSubtitle = directory.appendingPathComponent("source.de.srt")
        try srt.write(to: sourceSubtitle)
        let importer = try MP42FileImporter(url: sourceSubtitle)
        let original = try #require(importer.tracks.first as? MP42SubtitleTrack)
        original.language = "de"
        original.name = "Original German"
        let initial = MP42File()
        SubtitleFormatPolicy.addSourceTracks([original], to: initial)
        let sourceURL = directory.appendingPathComponent("source.mp4")
        _ = try ProtectedMediaSave.save(initial, to: sourceURL, options: [:], confirmOverwrite: { true })
        let sourceBytes = try Data(contentsOf: sourceURL)

        let file = try MP42File(url: sourceURL)
        let item = QueueItem(mp4: file, destURL: directory.appendingPathComponent("output.mp4"))
        let policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"],
                                        removeAll: false, removeUnselected: false, useVobSub: false)
        item.configureSubtitleSavePolicy(policy)
        for language in ["en", "fr"] {
            item.addPendingSubtitle(PendingQueueSubtitle(id: UUID(), data: srt,
                                                         format: "srt", language: language, title: language))
        }
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: policy)
        let english = try #require(file.tracks.first { $0.language == "en" })
        let french = try #require(file.tracks.first { $0.language == "fr" })
        french.name = "Edited French"
        file.removeTracks([english])

        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        let working = try #require(restored.mp4File)
        let settings = QueueSubtitleSettings.load().applying(policy)
        var picker = SubtitleEditorModel(results: [], fileName: sourceURL.lastPathComponent, settings: settings,
                                         existingLanguages: restored.existingSubtitleLanguages,
                                         sources: restored.displayedSubtitleSources, pending: restored.pendingSubtitles,
                                         policy: policy, availablePending: restored.availablePendingSubtitles)
        let englishRow = try #require(picker.rows.firstIndex { $0.code == "en" })
        let frenchRow = try #require(picker.rows.firstIndex { $0.code == "fr" })
        #expect(!picker.rows[englishRow].checked)
        #expect(picker.rows[frenchRow].checked)
        picker.setChecked(true, row: englishRow)
        picker.setRemoveUnselected(true)
        picker.setRemoveUnselected(false)
        let updatedEnglishRow = try #require(picker.rows.firstIndex { $0.code == "en" })
        #expect(picker.rows[updatedEnglishRow].checked)
        picker.selectRelease(picker.selectedIndex)
        #expect(picker.rows[updatedEnglishRow].checked)
        let selected = restored.pendingSubtitles.filter { pending in
            picker.selectedResults.contains { SubtitleEditorModel.matches(pending, result: $0) }
        }
        #expect(selected.count == 2)
        let reactivated = Set(selected.map(\.id)).subtracting(restored.availablePendingSubtitles.map(\.id))
        try working.applyQueueSubtitles(selected, policy: policy, reactivating: reactivated)
        #expect(working.tracks.count == 3)
        #expect(working.tracks.first { $0.language == "fr" }?.name == "Edited French")
        let saved = try ProtectedMediaSave.save(working, to: item.destURL, options: [:], confirmOverwrite: { true })
        #expect(Set(saved.tracks.map(\.language)) == Set(["de", "en", "fr"]))
        #expect(saved.tracks.first { $0.language == "de" }?.name == "Original German")
        #expect(saved.tracks.first { $0.language == "fr" }?.name == "Edited French")
        #expect(try Data(contentsOf: sourceURL) == sourceBytes)
        withExtendedLifetime(importer) {}
    }

    @Test("Downloaded subtitle links survive re-import after queue restore")
    func downloadedSubtitleLinksSurviveReimport() throws {
        let file = MP42File()
        let audio = MP42AudioTrack()
        file.addTrack(audio)
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/downloaded-links.mp4"))
        let policy = SubtitleSavePolicy(mainLanguage: "en", languages: ["en", "fr"],
                                        removeAll: false, removeUnselected: false, useVobSub: false)
        item.configureSubtitleSavePolicy(policy)
        for language in ["en", "fr"] {
            item.addPendingSubtitle(PendingQueueSubtitle(
                id: UUID(), data: Data("1\n00:00:00,000 --> 00:00:01,000\nHello\n".utf8),
                format: "srt", language: language, title: language
            ))
        }
        try file.applyQueueSubtitles(item.pendingSubtitles, policy: policy)
        let english = try #require(file.tracks.compactMap { $0 as? MP42SubtitleTrack }.first { $0.language == "en" })
        let french = try #require(file.tracks.compactMap { $0 as? MP42SubtitleTrack }.first { $0.language == "fr" })
        english.name = "Edited English"
        audio.followsTrack = english
        english.forcedTrack = french

        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        let working = try #require(restored.mp4File)
        try working.applyQueueSubtitles(restored.pendingSubtitles, policy: policy)
        let restoredAudio = try #require(working.tracks.first as? MP42AudioTrack)
        let restoredEnglish = try #require(working.tracks.compactMap { $0 as? MP42SubtitleTrack }.first { $0.language == "en" })
        let restoredFrench = try #require(working.tracks.compactMap { $0 as? MP42SubtitleTrack }.first { $0.language == "fr" })
        #expect(restoredEnglish.name == "Edited English")
        #expect(restoredAudio.followsTrack === restoredEnglish)
        #expect(restoredEnglish.forcedTrack === restoredFrench)

        // The synthetic audio track has no media samples; export the real SRT tracks.
        working.removeTracks([restoredAudio])
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: output) }
        let saved = try ProtectedMediaSave.save(working, to: output, options: [:], confirmOverwrite: { true })
        let savedEnglish = try #require(saved.tracks.compactMap { $0 as? MP42SubtitleTrack }.first { $0.language == "en" })
        let savedFrench = try #require(saved.tracks.compactMap { $0 as? MP42SubtitleTrack }.first { $0.language == "fr" })
        #expect(savedEnglish.forcedTrack === savedFrench)
    }

    @Test("An embedded subtitle can be deselected and restored after queue restart")
    func restoreDeselectedEmbeddedSubtitle() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let subtitle = directory.appendingPathComponent("source.fr.srt")
        try "1\n00:00:00,000 --> 00:00:01,000\nBonjour\n".write(to: subtitle, atomically: true, encoding: .utf8)
        let resource = try MP42FileImporter(url: subtitle)
        let sourceFile = MP42File()
        let imported = try #require(resource.tracks.first as? MP42SubtitleTrack)
        imported.language = "fr"
        imported.name = "French original"
        SubtitleFormatPolicy.addSourceTracks([imported], to: sourceFile)
        let sourceURL = directory.appendingPathComponent("source.mp4")
        _ = try ProtectedMediaSave.save(sourceFile, to: sourceURL, options: [:], confirmOverwrite: { true })
        let sourceBytes = try Data(contentsOf: sourceURL)

        let working = try MP42File(url: sourceURL)
        let item = QueueItem(mp4: working, destURL: directory.appendingPathComponent("output.mp4"))
        var policy = SubtitleSavePolicy(mainLanguage: "fr", languages: ["fr"],
                                        removeAll: false, removeUnselected: false, useVobSub: false)
        policy.keepOverrides["fr"] = false
        item.configureSubtitleSavePolicy(policy)
        try working.applyQueueSubtitles([], policy: policy)
        #expect(working.tracks.isEmpty)
        #expect(item.displayedSubtitleSources.contains { $0.language == "fr" && !$0.isLocal })

        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        let restoredFile = try #require(restored.mp4File)
        #expect(restored.displayedSubtitleSources.contains { $0.language == "fr" && !$0.isLocal })
        let settings = QueueSubtitleSettings.load().applying(policy)
        var picker = SubtitleEditorModel(results: [], fileName: sourceURL.lastPathComponent, settings: settings,
                                         existingLanguages: restored.existingSubtitleLanguages,
                                         sources: restored.displayedSubtitleSources, pending: [], policy: policy)
        let row = try #require(picker.rows.firstIndex { $0.code == "fr" })
        #expect(!picker.rows[row].checked)
        picker.setChecked(true, row: row)
        policy.keepOverrides = picker.retentionOverrides
        try restoredFile.applyQueueSubtitles([], policy: policy)
        restored.configureSubtitleSavePolicy(policy)
        #expect(restoredFile.tracks.count == 1)
        #expect(restoredFile.tracks.first?.name == "French original")
        let output = directory.appendingPathComponent("output.mp4")
        let saved = try ProtectedMediaSave.save(restoredFile, to: output, options: [:], confirmOverwrite: { true })
        #expect(saved.tracks.count == 1)
        #expect(saved.tracks.first?.name == "French original")
        #expect(saved.tracks.first?.language == "fr")
        #expect(try Data(contentsOf: sourceURL) == sourceBytes)
        withExtendedLifetime(resource) {}
    }

    @Test("Opening an empty chapter editor leaves the working file unchanged")
    func emptyChapterEditorDoesNotAddTrackUntilEdited() throws {
        let file = MP42File()
        let item = QueueItem(mp4: file, destURL: URL(fileURLWithPath: "/tmp/chapter-editor-audit.mp4"))
        let track = try #require(item.chapterTrackForEditing())
        #expect(file.chapters == nil)
        item.attachChapterTrackIfNeeded(track)
        #expect(file.chapters == nil)
        track.addChapter("Opening", timestamp: 0)
        item.attachChapterTrackIfNeeded(track)
        item.attachChapterTrackIfNeeded(track)
        #expect(file.chapters === track)
        #expect(file.tracks.filter { $0 is MP42ChapterTrack }.count == 1)
        #expect(try #require(item.chapterTrackForEditing()) === track)
    }

    @Test("Audit bitmap subtitle policy during preparation", arguments: [true, false])
    func auditBitmapPreparation(convert: Bool) throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        #expect(FileManager.default.createFile(atPath: source.path, contents: Data()))
        defer { try? FileManager.default.removeItem(at: source) }
        let file = MP42File()
        let bitmap = MP42SubtitleTrack()
        bitmap.setValue(NSNumber(value: kMP42SubtitleCodecType_VobSub), forKey: "format")
        bitmap.language = "en"
        bitmap.isEnabled = true
        file.addTrack(bitmap)
        let item = QueueItem(mp4: file, destURL: source)
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"],
            removeAll: false, removeUnselected: false, searchLocalFiles: false,
            useVobSub: convert, keepVobSub: true))
        try item.prepare(runActions: false)
        #expect(file.tracks.count == (convert ? 2 : 1))
        #expect(file.tracks.filter { $0.conversionSettings != nil }.count == (convert ? 1 : 0))
        #expect(bitmap.isEnabled == !convert)
        try item.prepare(runActions: false)
        #expect(file.tracks.count == (convert ? 2 : 1))
        let sourceData = try Data(contentsOf: source)
        #expect(sourceData.isEmpty)
    }

    @Test("Audit neutral MP4 preparation with identity options disabled")
    func auditNeutralMP4Preparation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("Untitled.mp4")
        let output = directory.appendingPathComponent("output.mp4")
        let file = MP42File()
        let resource = try PendingQueueSubtitle(id: UUID(),
            data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8),
            format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        try file.write(to: source, options: [:])
        let originalBytes = try Data(contentsOf: source)
        let original = try MP42File(url: source)

        let item = QueueItem(fileURL: source, destination: output)
        let current = QueueMetadataPreferencesSnapshot.current
        item.setMetadataPreferencesSnapshot(.init(movieResultMap: current.movieResultMap,
            tvShowResultMap: current.tvShowResultMap, keepEmptyAnnotations: current.keepEmptyAnnotations,
            overwriteExistingAnnotations: current.overwriteExistingAnnotations,
            addOriginalHash: false, addOriginalFilename: false))
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"],
            removeAll: false, removeUnselected: false, searchLocalFiles: false, useVobSub: false))
        try item.prepare(runActions: false)
        let working = try #require(item.mp4File)
        #expect(working.metadata.freeformItems.isEmpty)
        #expect(working.metadata.items.map(\.identifier).sorted() == original.metadata.items.map(\.identifier).sorted())
        #expect(working.tracks.count == original.tracks.count)
        #expect(working.tracks.map(\.format) == original.tracks.map(\.format))
        #expect(working.tracks.map(\.name) == original.tracks.map(\.name))
        #expect(working.tracks.map(\.language) == original.tracks.map(\.language))
        #expect(working.tracks.map(\.isEnabled) == original.tracks.map(\.isEnabled))
        #expect(working.tracks.map { $0.conversionSettings != nil } ==
                original.tracks.map { $0.conversionSettings != nil })
        try item.prepare(runActions: false)
        #expect(item.mp4File === working)
        let archive = try NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
        let restored = try #require(try NSKeyedUnarchiver.unarchivedObject(ofClass: QueueItem.self, from: archive))
        try restored.prepare(runActions: false)
        let reopened = try #require(restored.mp4File)
        #expect(reopened.tracks.map(\.format) == original.tracks.map(\.format))
        #expect(reopened.tracks.map(\.name) == original.tracks.map(\.name))
        #expect(reopened.tracks.map(\.language) == original.tracks.map(\.language))
        #expect(reopened.tracks.map(\.isEnabled) == original.tracks.map(\.isEnabled))
        #expect(reopened.metadata.items.map(\.identifier).sorted() == original.metadata.items.map(\.identifier).sorted())
        #expect(reopened.metadata.freeformItems.isEmpty)
        let after = try Data(contentsOf: source)
        #expect(after == originalBytes)
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test("Audit filename-derived metadata during preparation without queue actions")
    func auditAutomaticReleaseMetadata() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("Movie.2000.BluRay.Extended.v2.REMUX.1080p.x264-GROUP.mp4")
        let output = directory.appendingPathComponent("output.mp4")
        let file = MP42File()
        let resource = try PendingQueueSubtitle(id: UUID(),
            data: Data("1\n00:00:01,000 --> 00:00:02,000\nHello\n\n".utf8),
            format: "srt", language: "en", title: "English").makeImportResource()
        defer { withExtendedLifetime(resource) {} }
        SubtitleFormatPolicy.addSourceTracks(resource.tracks, to: file)
        try file.write(to: source, options: [:])
        let originalBytes = try Data(contentsOf: source)
        let originalFile = try MP42File(url: source)
        #expect(originalFile.metadata.freeformStrings(name: "EDITION").isEmpty)
        #expect(originalFile.metadata.freeformStrings(name: "REMUX").isEmpty)

        let item = QueueItem(fileURL: source, destination: output)
        let current = QueueMetadataPreferencesSnapshot.current
        item.setMetadataPreferencesSnapshot(.init(movieResultMap: current.movieResultMap,
            tvShowResultMap: current.tvShowResultMap, keepEmptyAnnotations: current.keepEmptyAnnotations,
            overwriteExistingAnnotations: current.overwriteExistingAnnotations,
            addOriginalHash: false, addOriginalFilename: false))
        item.configureSubtitleSavePolicy(.init(mainLanguage: "en", languages: ["en"],
            removeAll: false, removeUnselected: false, searchLocalFiles: false, useVobSub: false))
        try item.prepare(runActions: false)
        let working = try #require(item.mp4File)
        #expect(working.metadata.freeformStrings(name: "ORIGINAL_FILENAME").isEmpty)
        #expect(working.metadata.freeformStrings(name: "ORIGINAL_HASH").isEmpty)
        #expect(working.metadata.freeformStrings(name: "EDITION").contains("Extended"))
        #expect(working.metadata.freeformStrings(name: "REMUX") == ["true"])
        #expect(working.tracks.count == originalFile.tracks.count)
        let after = try Data(contentsOf: source)
        #expect(after == originalBytes)
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test("AI identification requests run one at a time")
    func serialIdentificationScheduling() async {
        actor Probe {
            var active = 0
            var maxActive = 0
            var completed = 0
            func begin() {
                active += 1
                maxActive = max(maxActive, active)
            }
            func finish() { active -= 1; completed += 1 }
            func snapshot() -> (Int, Int) { (maxActive, completed) }
        }
        let gate = SerialIdentificationGate()
        let probe = Probe()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                group.addTask {
                    await gate.run {
                        await probe.begin()
                        try? await Task.sleep(for: .milliseconds(40))
                        await probe.finish()
                    }
                }
            }
        }
        let (maximum, completed) = await probe.snapshot()
        #expect(maximum == 1)
        #expect(completed == 3)
    }

    @Test("Other row work continues while AI identification is waiting")
    func independentWorkDuringIdentification() async {
        actor Latch {
            var continuation: CheckedContinuation<Void, Never>?
            func hold() async { await withCheckedContinuation { continuation = $0 } }
            func isWaiting() -> Bool { continuation != nil }
            func release() { continuation?.resume(); continuation = nil }
        }
        let gate = SerialIdentificationGate()
        let latch = Latch()
        let ai = Task { await gate.run { await latch.hold() } }
        while !(await latch.isWaiting()) { await Task.yield() }
        let otherRow = Task { "ready" }
        let result = await otherRow.value
        #expect(result == "ready")
        await latch.release()
        await ai.value
    }

    @Test("Queue archive write errors reach the caller")
    func archiveWriteFailure() throws {
        let missingDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let queue = Queue(url: missingDirectory.appendingPathComponent("queue.archive"))
        #expect(throws: (any Error).self) {
            try queue.saveToDisk()
        }
    }
}
