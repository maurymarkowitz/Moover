//
//  ChapterDB.swift
//  Moover
//
//  Created by Damiano Galassi on 31/07/2017.
//

import Foundation
import MP42Foundation

public struct ChapterDBPlex: ChapterService {

    private let basePath = "https://chapterdb.plex.tv/chapters/"

    public func search(query: ChapterLookupQuery) -> [ChapterResult] {
        guard case .results(let results) = searchDetailed(query: query) else { return [] }
        return results
    }

    public func searchDetailed(query: ChapterLookupQuery) -> ChapterServiceResponse {
        let title = query.title
        let duration = query.duration

        guard let url = URL(string: "\(basePath)search?title=\(title.urlEncoded())") else {
            return .failure(.invalidResponse)
        }
        let data: Data
        switch ChapterServiceHTTP.get(url, headers: ["ApiKey": "7WXY7WRDFBT33L1UX7OO"]) {
        case .success(let value): data = value
        case .failure(let error): return .failure(error)
        }

        let delta: Int64 = 20000

        let parsed: [ChapterResult]
        switch parse(data: data) {
        case .success(let results): parsed = results
        case .failure(let error): return .failure(error)
        }
        let almostMovieDuration = parsed.filter { $0.duration < (Int64(duration) + delta) && $0.duration > (Int64(duration) - delta) }
        let lessThanMovieDuration = parsed.filter { if let timestamp = $0.chapters.last?.timestamp, timestamp < duration { return true} else { return false} }

        let results: [ChapterResult]
        if duration > 0 && almostMovieDuration.count > 0 { results = almostMovieDuration }
        else if lessThanMovieDuration.count > 0 { results = lessThanMovieDuration }
        else { results = parsed }
        return results.isEmpty ? .noResults : .results(results)
    }

    private func fetchDetails(id: UInt64) -> Result<[Chapter], ChapterServiceFailure> {
        guard let url = URL(string: "\(basePath)\(id)") else { return .failure(.invalidResponse) }
        let data: Data
        switch ChapterServiceHTTP.get(url, headers: ["ApiKey": "7WXY7WRDFBT33L1UX7OO"]) {
        case .success(let value): data = value
        case .failure(let error): return .failure(error)
        }
        switch fullParse(data: data) {
        case .success(let parsed): return .success(parsed.first?.chapters ?? [])
        case .failure(let error): return .failure(error)
        }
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
