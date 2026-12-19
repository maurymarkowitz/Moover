import Foundation

/// Reads supported ZIP members through a pipe; archive paths are never extracted to disk.
enum SubtitleZIP {
    struct File {
        let name: String
        let data: Data
        let format: String
    }

    static func files(in data: Data) throws -> [File] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MooverSubtitleZIP-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = directory.appendingPathComponent("subtitles.zip")
        try data.write(to: archive, options: .atomic)
        let listing = try run(["-Z1", archive.path], limit: 1024 * 1024)
        guard let text = String(data: listing, encoding: .utf8) else {
            throw SubtitleServiceFailure.requestFailed("The subtitle archive has unreadable filenames.")
        }
        let names = text.split(whereSeparator: \.isNewline).map(String.init).filter {
            !$0.hasPrefix("-") && !$0.contains("\\") &&
                ["srt", "ass", "ssa"].contains(($0 as NSString).pathExtension.lowercased()) &&
                !$0.split(separator: "/").contains("__MACOSX")
        }
        guard !names.isEmpty, names.count <= 100 else {
            throw SubtitleServiceFailure.requestFailed("The archive contains no supported subtitle files, or too many files.")
        }
        var files: [File] = []
        var remaining = 10 * 1024 * 1024
        for name in names {
            // unzip treats member arguments as glob patterns, even without a shell.
            let pattern = name.reduce(into: "") { value, character in
                if "*?[]".contains(character) { value.append("\\") }
                value.append(character)
            }
            let contents = try run(["-p", archive.path, pattern], limit: remaining)
            remaining -= contents.count
            files.append(File(name: name, data: contents, format: (name as NSString).pathExtension.lowercased()))
        }
        return files
    }

    private static func run(_ arguments: [String], limit: Int) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        defer { try? output.fileHandleForReading.close() }
        var data = Data()
        do {
            while let chunk = try output.fileHandleForReading.read(upToCount: 65536), !chunk.isEmpty {
                guard data.count + chunk.count <= limit else {
                    process.terminate()
                    process.waitUntilExit()
                    throw SubtitleServiceFailure.requestFailed("The unpacked subtitles are too large.")
                }
                data.append(chunk)
            }
        } catch {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            throw error
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw SubtitleServiceFailure.requestFailed("The subtitle ZIP archive could not be read.")
        }
        return data
    }
}
