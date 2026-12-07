// Run from the repository root after building Moover in Debug:
// xcrun swiftc -module-cache-path /private/tmp/moover-validation-module-cache \
//   -I MP42Foundation/contrib/mp4v2 -F DerivedData/Moover/Build/Products/Debug \
//   -framework MP42Foundation Tests/Manual/ValidateExternalMedia.swift -o /private/tmp/moover-validate
// DYLD_FRAMEWORK_PATH=DerivedData/Moover/Build/Products/Debug /private/tmp/moover-validate /path/to/media ...
// Optional MOOVER_VALIDATION_REPORT sets the JSON report path. Source files are
// opened read-only; all media outputs live in a temporary directory removed at exit.
// Decoder failures are recorded separately from remux/preservation mismatches.
// The synchronous AVAssetReader calls support the project's older macOS baseline.

import Foundation
import AVFoundation
import CryptoKit
import MP42Foundation
import CMP42

func digestFile(_ url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var digest = SHA256()
    while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty { digest.update(data: bytes) }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
}
func videoDigest(_ url: URL) throws -> String? {
    guard let handle = MP4Read(url.path) else { return nil }
    defer { MP4Close(handle, 0) }
    let id = MP4FindTrackId(handle, 0, "vide", 0)
    guard id != 0 else { return nil }
    var digest = SHA256()
    let count = MP4GetTrackNumberOfSamples(handle, id)
    if count > 0 {
        for index in 1...count {
            var bytes: UnsafeMutablePointer<UInt8>?
            var size: UInt32 = 0
            guard MP4ReadSample(handle, id, index, &bytes, &size, nil, nil, nil, nil) != 0, let bytes else { throw NSError(domain: "Validation", code: 1) }
            digest.update(data: Data(bytes: bytes, count: Int(size)))
            MP4Free(bytes)
        }
    }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
}
func snapshot(_ track: MP42Track) -> [String: String] {
    var values = ["type": String(track.mediaType), "format": String(track.format), "language": track.language,
                  "enabled": String(track.isEnabled), "tags": track.mediaCharacteristicTags.sorted().joined(separator: ",")]
    if let audio = track as? MP42AudioTrack {
        values["channels"] = String(audio.channels)
        values["channelLayout"] = String(audio.channelLayoutTag)
        values["audioTimescale"] = String(audio.timescale)
    }
    if track.mediaType == kMP42MediaType_Video, let video = track as? MP42VideoTrack {
        values["dimensions"] = "\(video.width)x\(video.height)"
        values["color"] = "\(video.colorPrimaries)/\(video.transferCharacteristics)/\(video.matrixCoefficients)/\(video.colorRange)"
        values["mastering"] = String(video.mastering.has_luminance)
        values["pixelAspect"] = "\(video.hSpacing)/\(video.vSpacing)"
        values["displayDimensions"] = "\(video.trackWidth)x\(video.trackHeight)"
    }
    if let subtitle = track as? MP42SubtitleTrack { values["forced"] = String(subtitle.allSamplesAreForced) }
    return values
}
func decodeStart(_ url: URL, mediaType: AVMediaType) throws -> Int {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: mediaType).first else { return 0 }
    let reader = try AVAssetReader(asset: asset)
    let settings: [String: Any] = mediaType == .video ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA] : [AVFormatIDKey: kAudioFormatLinearPCM]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? NSError(domain: "Validation", code: 2) }
    var count = 0
    while count < 3, output.copyNextSampleBuffer() != nil { count += 1 }
    reader.cancelReading()
    guard count > 0 else { throw reader.error ?? NSError(domain: "Validation", code: 3) }
    return count
}
func decodeResult(_ url: URL, type: AVMediaType) -> [String: Any] {
    do { return ["buffers": try decodeStart(url, mediaType: type)] }
    catch {
        let error = error as NSError
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        return ["error": error.localizedDescription, "domain": error.domain, "code": error.code,
                "underlyingCode": underlying?.code ?? 0]
    }
}
guard CommandLine.arguments.count > 1 else {
    print("Usage: moover-validate /path/to/media ...")
    exit(64)
}
let root = FileManager.default.temporaryDirectory.appendingPathComponent("MooverExternal-" + UUID().uuidString)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
var results: [[String: Any]] = []
for (index, path) in CommandLine.arguments.dropFirst().enumerated() {
    let source = URL(fileURLWithPath: path)
    do {
        let originalDigest = try digestFile(source)
        let originalVideoDigest = source.pathExtension.lowercased() == "mkv" ? nil : try videoDigest(source)
        let importer = try MP42FileImporter(url: source)
        let file = MP42File()
        file.metadata.merge(importer.metadata, overwrite: true)
        var expected: [[String: String]] = [], skipped: [String] = []
        for track in importer.tracks {
            guard isTrackMuxable(track.format) || trackNeedConversion(track.format) else { skipped.append(String(track.format)); continue }
            if trackNeedConversion(track.format) && !(track is MP42ChapterTrack) {
                guard let subtitle = track as? MP42SubtitleTrack else {
                    throw NSError(domain: "MooverValidation", code: 4,
                        userInfo: [NSLocalizedDescriptionKey: "This driver verifies remuxing and text subtitle conversion; audio/video recoding requires a separate check."])
                }
                subtitle.conversionSettings = MP42ConversionSettings.subtitlesConversion()
            }
            var properties = snapshot(track)
            properties["format"] = String(track.conversionSettings?.format ?? track.format)
            expected.append(properties)
            file.addTrack(track)
        }
        let destination = root.appendingPathComponent("output-\(index).mp4")
        try file.write(to: destination, options: [:])
        let saved = try MP42File(url: destination)
        let actual = saved.tracks.map(snapshot)
        var mismatches: [String] = []
        if actual.count != expected.count { mismatches.append("track count") }
        for (position, pair) in zip(expected, actual).enumerated() {
            for (key, value) in pair.0 {
                if pair.1[key] != value { mismatches.append("track \(position) \(key): \(value) -> \(pair.1[key] ?? "absent")") }
            }
        }
        let videoUnchanged = originalVideoDigest.map { $0 == (try? videoDigest(destination)) } ?? true
        var result: [String: Any] = ["file": source.lastPathComponent, "expected": expected, "actual": actual]
        result["mismatches"] = mismatches
        result["skippedFormats"] = skipped
        result["sourceUnchanged"] = originalDigest == (try digestFile(source))
        if originalVideoDigest != nil { result["videoSamplesUnchanged"] = videoUnchanged }
        result["videoCompared"] = originalVideoDigest != nil
        result["outputVideoDecode"] = decodeResult(destination, type: .video)
        result["outputAudioDecode"] = decodeResult(destination, type: .audio)
        if source.pathExtension.lowercased() != "mkv" {
            result["sourceVideoDecode"] = decodeResult(source, type: .video)
            result["sourceAudioDecode"] = decodeResult(source, type: .audio)
        }
        result["preservationPassed"] = mismatches.isEmpty && (result["sourceUnchanged"] as? Bool == true) && videoUnchanged && skipped.isEmpty
        results.append(result)
        print("PRESERVATION", source.lastPathComponent, "mismatches", mismatches)
    } catch {
        results.append(["file": source.lastPathComponent, "error": String(describing: error)])
        print("FAILED", source.lastPathComponent, error)
    }
}
let report = ProcessInfo.processInfo.environment["MOOVER_VALIDATION_REPORT"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathExtension("json")
try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]).write(to: report)
print("REPORT", report.path)

if results.contains(where: { $0["preservationPassed"] as? Bool != true }) { exit(1) }
