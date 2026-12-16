//
//  ChapterDB.swift
//  Moover
//
//  Created by Damiano Galassi on 31/07/2017.
//

import Foundation
import MP42Foundation

public struct ChapterDBPlex: ChapterService {

    private let basePath = "https://chapterdb.plex.tv/"
    private static let indexLock = NSLock()
    private static var cachedIndex: Data?

    struct ArchiveEntry {
        let id: UInt64
        let title: String
        let duration: UInt64
        let confirmations: UInt
    }

    static func matchingEntries(in data: Data, title: String) throws -> [ArchiveEntry] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = object["rows"] as? [[Any]] else { throw ChapterServiceFailure.malformedResponse }
        let search = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return [] }
        return rows.compactMap { row in
            guard row.count > 6, let id = row[0] as? UInt64, let name = row[1] as? String,
                  let duration = row[3] as? UInt64, let confirmations = row[5] as? UInt,
                  let flags = row[6] as? Int, flags & 3 != 0,
                  name.range(of: search, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil else { return nil }
            return ArchiveEntry(id: id, title: name, duration: duration, confirmations: confirmations)
        }.sorted { $0.confirmations > $1.confirmations }
    }

    private func archiveIndex() -> Result<Data, ChapterServiceFailure> {
        Self.indexLock.lock()
        defer { Self.indexLock.unlock() }
        if let cached = Self.cachedIndex { return .success(cached) }
        guard let url = URL(string: "\(basePath)data/browse.json") else { return .failure(.invalidResponse) }
        let result = ChapterServiceHTTP.get(url)
        if case .success(let data) = result { Self.cachedIndex = data }
        return result
    }

    public func search(query: ChapterLookupQuery) -> [ChapterResult] {
        guard case .results(let results) = searchDetailed(query: query) else { return [] }
        return results
    }

    public func searchDetailed(query: ChapterLookupQuery) -> ChapterServiceResponse {
        let data: Data
        switch archiveIndex() {
        case .success(let value): data = value
        case .failure(let error): return .failure(error)
        }
        let entries: [ArchiveEntry]
        do { entries = try Self.matchingEntries(in: data, title: query.title) }
        catch { return .failure(.malformedResponse) }
        var results: [ChapterResult] = []
        var firstFailure: ChapterServiceFailure?
        for entry in entries {
            switch fetchDetails(id: entry.id) {
            case .success(let chapters) where !chapters.isEmpty:
                results.append(ChapterResult(title: entry.title, duration: entry.duration, id: entry.id,
                                             confimations: entry.confirmations, chapters: chapters))
            case .failure(let error): firstFailure = firstFailure ?? error
            default: break
            }
        }
        if !results.isEmpty { return .results(results) }
        if let firstFailure { return .failure(firstFailure) }
        return .noResults
    }

    private func fetchDetails(id: UInt64) -> Result<[Chapter], ChapterServiceFailure> {
        guard let url = URL(string: "\(basePath)browse/\(id).xml") else { return .failure(.invalidResponse) }
        let data: Data
        switch ChapterServiceHTTP.get(url) {
        case .success(let value): data = value
        case .failure(let error): return .failure(error)
        }
        guard let document = try? XMLDocument(data: data, options: []),
              let nodes = try? document.nodes(forXPath: "//*:chapters/*:chapter") else {
            return .failure(.malformedResponse)
        }
        let chapters: [Chapter] = nodes.compactMap { node in
            guard let element = node as? XMLElement,
                  let time = element.attribute(forName: "time")?.stringValue,
                  let name = element.attribute(forName: "name")?.stringValue else { return nil }
            return Chapter(name: name, timestamp: TimeFromString(time, 1000))
        }
        return .success(chapters.sorted { $0.timestamp < $1.timestamp })
    }

    private func title(node: XMLNode) -> String? {
        guard let nodes = try? node.nodes(forXPath: "./*:title") else { return nil }
        return nodes.first?.stringValue
    }

    private func confirmations(node: XMLNode) -> UInt? {
        guard let nodes = try? node.nodes(forXPath: "./@confirmations"),
            let confirmations = nodes.first?.stringValue else { return nil }
        return UInt(confirmations)
    }

    private func duration(node: XMLNode) -> UInt64? {
        guard let nodes = try? node.nodes(forXPath: "./*:source/*:duration"),
            let duration = nodes.first?.stringValue else { return nil }
        return TimeFromString(duration, 1000)
    }

    private func setID(node: XMLNode) -> UInt64? {
        guard let nodes = try? node.nodes(forXPath: "./*:ref/*:chapterSetId"),
            let setID = nodes.first?.stringValue else { return nil }
        return UInt64(setID)
    }

    private func parse(node: XMLNode) -> Result<ChapterResult?, ChapterServiceFailure> {
        guard let title = title(node: node),
            let confirmations = confirmations(node: node),
            let duration = duration(node: node),
            let setID = setID(node: node) else { return .success(nil) }

        switch fetchDetails(id: setID) {
        case .failure(let error): return .failure(error)
        case .success(let chapters):
            guard !chapters.isEmpty else { return .success(nil) }
            return .success(ChapterResult(title: title, duration: duration, id: setID, confimations: confirmations, chapters: chapters))
        }
    }

    private func parse(data: Data) -> Result<[ChapterResult], ChapterServiceFailure> {
        guard let document = try? XMLDocument(data: data, options: []),
            let children = try? document.nodes(forXPath: "//*:chapterInfo") else { return .failure(.malformedResponse) }

        var results: [ChapterResult] = []
        var firstFailure: ChapterServiceFailure?
        for node in children {
            switch parse(node: node) {
            case .success(let result):
                if let result { results.append(result) }
            case .failure(let error): firstFailure = firstFailure ?? error
            }
        }
        if !results.isEmpty { return .success(results) }
        if let firstFailure { return .failure(firstFailure) }
        return .success([])
    }

    private func fullParse(node: XMLNode) -> ChapterResult? {
        guard let title = title(node: node),
            let confirmations = confirmations(node: node),
            let duration = duration(node: node),
            let setID = setID(node: node),
            let times = try? node.nodes(forXPath: "./*:chapters/*:chapter/@time"),
            let names = try? node.nodes(forXPath: "./*:chapters/*:chapter/@name") else { return nil }

        var currentTime: UInt64 = 0
        var chapters: [Chapter] = []

        for (time, name) in zip(times.compactMap { $0.stringValue }, names.compactMap { $0.stringValue }) {
            let timestamp = TimeFromString(time, 1000)

            if timestamp < currentTime {
                break;
            }
            else {
                currentTime = timestamp
            }

            let chapter = Chapter(name: name, timestamp: timestamp)
            chapters.append(chapter)
        }

        if chapters.isEmpty == false {
            let result = ChapterResult(title: title, duration: duration, id: setID, confimations: confirmations, chapters: chapters)
            return result
        }

        return nil
    }

    private func fullParse(data: Data) -> Result<[ChapterResult], ChapterServiceFailure> {
        guard let document = try? XMLDocument(data: data, options: []),
            let children = try? document.nodes(forXPath: "//*:chapterInfo") else { return .failure(.malformedResponse) }

        return .success(children.compactMap { fullParse(node: $0) })
    }

}
