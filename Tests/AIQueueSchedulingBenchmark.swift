import Foundation
import Testing
@testable import Moover

/// Opt in with MOOVER_AI_BENCHMARK=1 in the test scheme. Reads the saved queue;
/// never prepares or writes its media. Start a fresh app/process for a cold run.
@Suite("Apple Intelligence queue scheduling benchmark", .serialized)
struct AIQueueSchedulingBenchmark {
    final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(Int, String, Double)] = []

        func add(_ index: Int, _ message: String, _ seconds: Double) {
            lock.lock()
            entries.append((index, message, seconds))
            lock.unlock()
        }

        func ordered() -> [(Int, String, Double)] {
            lock.lock()
            defer { lock.unlock() }
            return entries.sorted { $0.0 < $1.0 }
        }
    }

    @Test("Compare three AI scheduling patterns",
          .enabled(if: ProcessInfo.processInfo.environment["MOOVER_AI_BENCHMARK"] == "1"))
    @available(macOS 26.0, *)
    func compareScheduling() async throws {
        try #require(AppleIntelligenceParser.isAvailable, "Apple Intelligence is unavailable")
        let queueURL = try #require(QueuePreferences().queueURL)
        try #require(FileManager.default.fileExists(atPath: queueURL.path), "No saved queue at \(queueURL.path)")
        let queue = Queue(url: queueURL)
        try #require(queue.count == 3, "Expected exactly three queue items; found \(queue.count)")
        let urls = (0..<queue.count).map { queue.item(at: $0).fileURL }
        for url in urls {
            try #require(FileManager.default.fileExists(atPath: url.path), "Missing input: \(url.path)")
        }

        // Trigger folder and document access before starting any timer. The parser
        // reads sibling filenames and nearby text, not the media file contents.
        print("[AI benchmark] Checking folder and document access before timing; approve any access prompt now.")
        for directory in Set(urls.map { $0.deletingLastPathComponent() }) {
            _ = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            guard let entries = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
                throw CocoaError(.fileReadNoPermission)
            }
            var documentsRead = 0
            for case let document as URL in entries {
                guard ["nfo", "txt"].contains(document.pathExtension.lowercased()) else { continue }
                _ = try Data(contentsOf: document)
                documentsRead += 1
                if documentsRead == 20 { break }
            }
        }
        print("[AI benchmark] Folder access check complete; timing starts now.")
        print("[AI benchmark] Inputs: \(urls.map(\.lastPathComponent).joined(separator: ", "))")
        print("[AI benchmark] Each call creates a new model session; this measures caller scheduling, not model-internal threads.")
        let clock = ContinuousClock()

        func identify(_ url: URL, index: Int, results: Results) async {
            let start = clock.now
            do {
                let answer = try await AppleIntelligenceParser.identify(pathOrFilename: url.path)
                let titles = answer.candidates.map(\.title).joined(separator: " | ")
                results.add(index, titles, Double(start.duration(to: clock.now).components.seconds) +
                    Double(start.duration(to: clock.now).components.attoseconds) / 1e18)
            } catch {
                results.add(index, "ERROR: \(error)", Double(start.duration(to: clock.now).components.seconds) +
                    Double(start.duration(to: clock.now).components.attoseconds) / 1e18)
            }
        }

        func report(_ name: String, start: ContinuousClock.Instant, results: Results) {
            let duration = start.duration(to: clock.now)
            let total = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
            print("[AI benchmark] \(name): total \(String(format: "%.3f", total))s")
            for (index, result, seconds) in results.ordered() {
                print("[AI benchmark]   \(urls[index].lastPathComponent): \(String(format: "%.3f", seconds))s — \(result)")
            }
        }

        let serialResults = Results()
        var start = clock.now
        for (index, url) in urls.enumerated() {
            await Task.detached { await identify(url, index: index, results: serialResults) }.value
        }
        report("sequential separate tasks", start: start, results: serialResults)

        func runOnThreads(_ results: Results, singleWorker: Bool) async {
            let group = DispatchGroup()
            func run(_ index: Int, _ url: URL) {
                let finished = DispatchSemaphore(value: 0)
                Task.detached {
                    await identify(url, index: index, results: results)
                    finished.signal()
                }
                finished.wait()
            }
            if singleWorker {
                group.enter()
                Thread.detachNewThread {
                    for (index, url) in urls.enumerated() { run(index, url) }
                    group.leave()
                }
            } else {
                for (index, url) in urls.enumerated() {
                    group.enter()
                    Thread.detachNewThread {
                        run(index, url)
                        group.leave()
                    }
                }
            }
            await withCheckedContinuation { continuation in
                group.notify(queue: .global()) { continuation.resume() }
            }
        }

        let parallelResults = Results()
        start = clock.now
        await runOnThreads(parallelResults, singleWorker: false)
        report("three concurrent caller threads", start: start, results: parallelResults)

        let workerResults = Results()
        start = clock.now
        await runOnThreads(workerResults, singleWorker: true)
        report("one serial caller thread", start: start, results: workerResults)
        #expect(serialResults.ordered().count == 3 && parallelResults.ordered().count == 3 && workerResults.ordered().count == 3)
        #expect((serialResults.ordered() + parallelResults.ordered() + workerResults.ordered()).allSatisfy { !$0.1.hasPrefix("ERROR:") })
    }
}
