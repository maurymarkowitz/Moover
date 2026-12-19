//
//  SoundViewController.swift
//  Moover
//
//  Created by Damiano Galassi on 11/11/2017.
//

import Cocoa
import MP42Foundation

private final class AudioConversionControlState: NSObject {
    private let output: NSPopUpButton
    private let options: [NSControl]

    init(output: NSPopUpButton, options: [NSControl]) {
        self.output = output
        self.options = options
        super.init()
        output.target = self
        output.action = #selector(update)
        update()
    }

    @objc func update() {
        let isAAC = output.selectedItem?.tag == 1 || output.selectedItem?.tag == 4
        options.forEach { $0.isEnabled = isAAC }
    }
}

final class SoundViewController : PropertyView {

    let file: MP42File
    var track: MP42AudioTrack {
        didSet {
            mediaTagsController.track = track
            reloadUI()
        }
    }

    let mediaTagsController: MediaTagsController
    var onConversionChanged: (() -> Void)?
    private let conversionButton = NSButton(title: NSLocalizedString("Conversion…", comment: "Audio conversion settings"), target: nil, action: nil)

    @IBOutlet var mediaTagsView: NSView!
    @IBOutlet var volume: NSSlider!
    @IBOutlet var alternateGroup: NSPopUpButton!
    @IBOutlet var fallbacksPopUp: NSPopUpButton!
    @IBOutlet var followsPopUp: NSPopUpButton!

    override var nibName: NSNib.Name? {
        return "SoundView"
    }

    init(mp4: MP42File, track: MP42AudioTrack) {
        self.file = mp4
        self.track = track
        self.mediaTagsController = MediaTagsController(track: track)

        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        // Media Tags controls
        mediaTagsController.view.frame = mediaTagsView.bounds
        mediaTagsController.view.autoresizingMask = [.width, .height]

        mediaTagsView.addSubview(mediaTagsController.view)

        if let container = followsPopUp.superview {
            conversionButton.target = self
            conversionButton.action = #selector(editConversion(_:))
            conversionButton.controlSize = .small
            conversionButton.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(conversionButton)
            NSLayoutConstraint.activate([
                conversionButton.leadingAnchor.constraint(equalTo: followsPopUp.leadingAnchor),
                conversionButton.topAnchor.constraint(equalTo: followsPopUp.bottomAnchor, constant: 8)
            ])
        }

        reloadUI()
    }

    private func reloadUI() {
        let supported = trackNeedConversion(track.format) ||
            track.format == kMP42AudioCodecType_AC3 ||
            track.format == kMP42AudioCodecType_EnhancedAC3 ||
            track.format == kMP42AudioCodecType_DTS
        conversionButton.isHidden = !supported || (track.isMuxed && track.format != kMP42AudioCodecType_AC3 &&
            track.format != kMP42AudioCodecType_EnhancedAC3 && track.format != kMP42AudioCodecType_DTS)
        // Standard audio controls
        volume.floatValue = track.volume * 100
        alternateGroup.selectItem(at: Int(track.alternateGroup))

        let langs = MP42Languages.defaultManager

        while fallbacksPopUp.numberOfItems > 1 {
            fallbacksPopUp.removeItem(at: 1)
        }
        fallbacksPopUp.selectItem(at: 0)

        if (track.format == kMP42AudioCodecType_AC3 || track.format == kMP42AudioCodecType_EnhancedAC3 ||
            track.format == kMP42AudioCodecType_DTS) &&
            track.conversionSettings?.format != kMP42AudioCodecType_MPEG4AAC,
            let audioTracks = file.tracks(withMediaType: kMP42MediaType_Audio) as? [MP42AudioTrack] {

            fallbacksPopUp.isEnabled = true

            for audioTrack in audioTracks where audioTrack !== track && isAAC(track: audioTrack) {
                let trackID = audioTrack.trackId > 0 ? String(audioTrack.trackId) : "na"
                let item = NSMenuItem(title: "\(trackID) - \(audioTrack.name) - \(langs.localizedLang(forExtendedTag: audioTrack.language))",
                                      action: #selector(setTrackFallback(_:)),
                                      keyEquivalent: "")
                item.target = self
                item.representedObject = audioTrack
                fallbacksPopUp.menu?.addItem(item)

                if track.fallbackTrack == audioTrack {
                    fallbacksPopUp.select(item)
                }
            }
        } else {
            fallbacksPopUp.isEnabled = false
        }

        while followsPopUp.numberOfItems > 1 {
            followsPopUp.removeItem(at: 1)
        }
        followsPopUp.selectItem(at: 0)

        if let subtitlesTracks = file.tracks(withMediaType: kMP42MediaType_Subtitle) as? [MP42SubtitleTrack] {
            for subTrack in subtitlesTracks {
                let trackID = subTrack.trackId > 0 ? String(subTrack.trackId) : "na"
                let item = NSMenuItem(title: "\(trackID) - \(subTrack.name) - \(langs.localizedLang(forExtendedTag: subTrack.language))",
                    action: #selector(setTrackFollows(_:)),
                    keyEquivalent: "")
                item.target = self
                item.representedObject = subTrack
                followsPopUp.menu?.addItem(item)

                if track.followsTrack == subTrack {
                    followsPopUp.select(item)
                }
            }
        }
    }

    private func isAAC(track: MP42AudioTrack) -> Bool {
        return track.format == kMP42AudioCodecType_MPEG4AAC ||
            track.format == kMP42AudioCodecType_MPEG4AAC_HE ||
            track.conversionSettings?.format == kMP42AudioCodecType_MPEG4AAC
    }
    
    // MARK: Actions

    @objc private func editConversion(_ sender: Any) {
        let current = track.conversionSettings as? MP42AudioConversionSettings
        let defaults = QueueAudioPreferencesSnapshot.current
        let currentRate = current?.bitRate ?? defaults.bitrate
        let currentMixdown = Int(current?.mixDown ?? MP42AudioMixdown(defaults.mixdown))
        let currentDRC = current?.drc ?? defaults.drc
        let output = NSPopUpButton()
        if track.isMuxed || isTrackMuxable(track.format) {
            output.addItem(withTitle: NSLocalizedString("Keep original", comment: "Audio conversion"))
            output.lastItem?.tag = 0
        }
        output.addItem(withTitle: NSLocalizedString("Convert to AAC", comment: "Audio conversion"))
        output.lastItem?.tag = 1
        if !track.isMuxed && track.format == kMP42AudioCodecType_DTS {
            output.addItem(withTitle: NSLocalizedString("Convert to AC-3", comment: "Audio conversion"))
            output.lastItem?.tag = 3
        }
        if let current, current.format == kMP42AudioCodecType_AC3, track.format == kMP42AudioCodecType_DTS {
            output.selectItem(withTag: 3)
        } else if let current, current.format != kMP42AudioCodecType_MPEG4AAC {
            output.addItem(withTitle: NSLocalizedString("Keep current conversion", comment: "Audio conversion"))
            output.lastItem?.tag = 2
            output.selectItem(withTag: 2)
        } else {
            output.selectItem(withTag: current == nil && (track.isMuxed || isTrackMuxable(track.format)) ? 0 : 1)
        }
        let audioTracks = file.tracks.compactMap { $0 as? MP42AudioTrack }
        let hasFallbackRelationship = track.fallbackTrack != nil ||
            audioTracks.contains { $0.fallbackTrack === track }
        let supportsFallback = track.format == kMP42AudioCodecType_AC3 ||
            track.format == kMP42AudioCodecType_EnhancedAC3 || track.format == kMP42AudioCodecType_DTS
        if supportsFallback && !hasFallbackRelationship &&
            (current == nil || current?.format == kMP42AudioCodecType_AC3) {
            output.addItem(withTitle: NSLocalizedString("Keep current track and add AAC fallback", comment: "Audio conversion"))
            output.lastItem?.tag = 4
        }
        if hasFallbackRelationship {
            output.isEnabled = false
            output.toolTip = NSLocalizedString("Change the fallback relationship before changing the output format.", comment: "Audio conversion")
        }

        let bitrate = NSPopUpButton()
        let rates = [64, 80, 96, 112, 128, 144, 160, 192, 224, 256, 320]
        for rate in rates {
            bitrate.addItem(withTitle: "\(rate) kbps")
            bitrate.lastItem?.tag = rate
        }
        if bitrate.menu?.item(withTag: Int(currentRate)) == nil {
            bitrate.addItem(withTitle: "\(currentRate) kbps")
            bitrate.lastItem?.tag = Int(currentRate)
        }
        bitrate.selectItem(withTag: Int(currentRate))

        let mixdown = NSPopUpButton()
        for (name, value) in [("Dolby Pro Logic II", 1), ("Dolby Pro Logic", 2), ("Stereo", 3), ("Mono", 4), ("Multi-Channel", 5)] {
            mixdown.addItem(withTitle: NSLocalizedString(name, comment: "Audio mixdown"))
            mixdown.lastItem?.tag = value
        }
        if mixdown.menu?.item(withTag: currentMixdown) == nil {
            mixdown.addItem(withTitle: NSLocalizedString("Current", comment: "Current audio mixdown"))
            mixdown.lastItem?.tag = currentMixdown
        }
        mixdown.selectItem(withTag: currentMixdown)

        let drc = NSPopUpButton()
        for value in 0...4 {
            drc.addItem(withTitle: value == 0 ? NSLocalizedString("Off", comment: "Audio compression") : String(value))
            drc.lastItem?.representedObject = NSNumber(value: value)
        }
        if let index = (0..<drc.numberOfItems).first(where: {
            (drc.item(at: $0)?.representedObject as? NSNumber)?.floatValue == currentDRC
        }) {
            drc.selectItem(at: index)
        } else {
            drc.addItem(withTitle: String(currentDRC))
            drc.lastItem?.representedObject = NSNumber(value: currentDRC)
            drc.selectItem(at: drc.numberOfItems - 1)
        }

        let controlState = AudioConversionControlState(output: output, options: [bitrate, mixdown, drc])
        let rows = NSGridView(views: [
            [NSTextField(labelWithString: NSLocalizedString("Output:", comment: "Audio conversion")), output],
            [NSTextField(labelWithString: NSLocalizedString("Bitrate per channel:", comment: "Audio conversion")), bitrate],
            [NSTextField(labelWithString: NSLocalizedString("Downmix audio to:", comment: "Audio conversion")), mixdown],
            [NSTextField(labelWithString: NSLocalizedString("Dynamic range compression:", comment: "Audio conversion")), drc]
        ])
        rows.rowSpacing = 8
        rows.columnSpacing = 12
        let alert = NSAlert()
        alert.messageText = NSLocalizedString("Audio conversion", comment: "Audio conversion")
        if hasFallbackRelationship {
            alert.informativeText = NSLocalizedString(
                "This track is part of an audio fallback relationship. Change the fallback in Sound Settings before changing its output format.",
                comment: "Audio conversion fallback relationship"
            )
        } else if track.isMuxed {
            alert.informativeText = NSLocalizedString(
                "A converted track or AAC fallback will be added at the end of the track list.",
                comment: "Audio conversion track order"
            )
        }
        alert.accessoryView = rows
        alert.addButton(withTitle: NSLocalizedString("Apply", comment: ""))
        alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
        let response = withExtendedLifetime(controlState) { alert.runModal() }
        guard response == .alertFirstButtonReturn,
              let selectedOutput = output.selectedItem?.tag,
              let rate = bitrate.selectedItem?.tag, let mix = mixdown.selectedItem?.tag,
              let compression = (drc.selectedItem?.representedObject as? NSNumber)?.floatValue else { return }

        let settings: MP42AudioConversionSettings?
        switch selectedOutput {
        case 0:
            guard isTrackMuxable(track.format), current != nil else { return }
            settings = nil
        case 1:
            guard current?.format != kMP42AudioCodecType_MPEG4AAC ||
                    rate != Int(currentRate) || mix != currentMixdown || compression != currentDRC else { return }
            settings = MP42AudioConversionSettings(format: kMP42AudioCodecType_MPEG4AAC,
                                                  bitRate: UInt32(rate), mixDown: MP42AudioMixdown(mix),
                                                  drc: compression)
        case 4:
            let fallbackSettings = MP42AudioConversionSettings(format: kMP42AudioCodecType_MPEG4AAC,
                                                               bitRate: UInt32(rate), mixDown: MP42AudioMixdown(mix),
                                                               drc: compression)
            guard Self.addAACFallback(to: track, in: file, settings: fallbackSettings) else { return }
            reloadUI()
            onConversionChanged?()
            return
        case 3:
            guard track.format == kMP42AudioCodecType_DTS,
                  current?.format != kMP42AudioCodecType_AC3 else { return }
            settings = MP42AudioConversionSettings(format: kMP42AudioCodecType_AC3,
                                                  bitRate: 640, mixDown: kMP42AudioMixdown_None,
                                                  drc: currentDRC)
        default:
            return
        }
        if track.isMuxed, let settings {
            guard let replacement = Self.replaceMuxedTrack(track, in: file, settings: settings) else { return }
            track = replacement
        } else {
            Self.setConversion(settings, on: track)
        }
        reloadUI()
        onConversionChanged?()
    }

    @discardableResult
    static func replaceMuxedTrack(_ track: MP42AudioTrack, in file: MP42File,
                                  settings: MP42AudioConversionSettings) -> MP42AudioTrack? {
        guard track.isMuxed, settings.format == kMP42AudioCodecType_MPEG4AAC,
              track.fallbackTrack == nil,
              !file.tracks.compactMap({ $0 as? MP42AudioTrack }).contains(where: { $0.fallbackTrack === track }),
              file.tracks.contains(where: { $0 === track }),
              let replacement = track.copy() as? MP42AudioTrack else { return nil }

        let name = track.name
        replacement.followsTrack = track.followsTrack
        replacement.conversionSettings = settings
        replacement.name = name
        file.undo?.beginUndoGrouping()
        file.addTrack(replacement)
        file.removeTracks([track])
        file.undo?.setActionName(NSLocalizedString("Convert Audio to AAC", comment: "Undo action"))
        file.undo?.endUndoGrouping()
        return replacement
    }

    @discardableResult
    static func addAACFallback(to track: MP42AudioTrack, in file: MP42File,
                               settings: MP42AudioConversionSettings) -> Bool {
        let compatibleSource = track.format == kMP42AudioCodecType_AC3 ||
            track.format == kMP42AudioCodecType_EnhancedAC3 || track.format == kMP42AudioCodecType_DTS
        let hasIncomingFallback = file.tracks.compactMap { $0 as? MP42AudioTrack }
            .contains { $0.fallbackTrack === track }
        guard compatibleSource, settings.format == kMP42AudioCodecType_MPEG4AAC,
              track.fallbackTrack == nil, !hasIncomingFallback,
              track.conversionSettings == nil || track.conversionSettings?.format == kMP42AudioCodecType_AC3,
              let copy = track.copy() as? MP42AudioTrack else { return false }

        let originalName = copy.name
        // A copied audio track retains source IDs, but not its object links.
        copy.followsTrack = track.followsTrack
        copy.conversionSettings = settings
        if copy.name != originalName { copy.name = originalName }
        copy.isEnabled = true
        file.undo?.beginUndoGrouping()
        file.addTrack(copy)
        track.fallbackTrack = copy
        track.isEnabled = false
        file.undo?.setActionName(NSLocalizedString("Add AAC Fallback", comment: "Undo action"))
        file.undo?.endUndoGrouping()
        return true
    }

    static func setConversion(_ settings: MP42AudioConversionSettings?, on track: MP42AudioTrack) {
        let old = track.conversionSettings as? MP42AudioConversionSettings
        track.undo?.registerUndo(withTarget: track) { target in
            setConversion(old, on: target)
        }
        track.undo?.setActionName(NSLocalizedString("Change Audio Conversion", comment: "Undo action"))
        let originalName = track.name
        track.conversionSettings = settings
        if track.name != originalName { track.name = originalName }
    }

    @IBAction func setTrackVolume(_ sender: NSSlider) {
        let value = sender.floatValue / 100
        if value != track.volume {
            track.volume = value
        }
    }

    @IBAction func setTrackFallback(_ sender: Any) {
        let selected = (sender as? NSPopUpButton)?.selectedItem ?? (sender as? NSMenuItem)
        if let newFallbackTrack = selected?.representedObject as? MP42AudioTrack, newFallbackTrack !== track {
            if newFallbackTrack != track.fallbackTrack {
                track.fallbackTrack = newFallbackTrack
            }
        }
        else {
            track.fallbackTrack = nil
        }
    }

    @IBAction func setTrackFollows(_ sender: Any) {
        let selected = (sender as? NSPopUpButton)?.selectedItem ?? (sender as? NSMenuItem)
        if let newFollowsTrack = selected?.representedObject as? MP42SubtitleTrack {
            if newFollowsTrack != track.followsTrack {
                track.followsTrack = newFollowsTrack
            }
        }
        else {
            track.followsTrack = nil
        }
    }

    @IBAction func setTrackAlternateGroup(_ sender: NSPopUpButton) {
        if let group = sender.selectedItem?.tag {
            if track.alternateGroup != group {
                track.alternateGroup = UInt64(group)
            }
        }
    }
}
