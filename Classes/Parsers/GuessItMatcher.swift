import Foundation

struct GuessItMatchInitiator {
    let id: UUID
    let name: String
    let range: NSRange
    let raw: String
}

enum GuessItConflictDecision {
    case keepBoth
    case removeCurrent
    case removeOther
    case useDefault
}

typealias GuessItConflictResolver = (GuessItMatch, GuessItMatch) -> GuessItConflictDecision

struct GuessItMatchParent {
    let id: UUID
    let name: String
    let range: NSRange
    let value: AnyHashable?
    let raw: String
    let initiator: GuessItMatchInitiator
}

enum GuessItCaptureOutput: Equatable {
    // Compatibility mode for Moover's original flat capture collection.
    case flat
    // Rebulk's default: emit the parent and retain captures as children.
    case parent
    case children
    case every
}

struct GuessItMatch {
    let id: UUID
    var name: String
    var value: AnyHashable?
    var range: NSRange
    var raw: String
    var tags: Set<String>
    var isMarker: Bool
    var isPrivate: Bool
    var initiator: GuessItMatchInitiator
    var parent: GuessItMatchParent?
    var children: [GuessItMatch]
    var conflictResolver: GuessItConflictResolver?

    init(
        id: UUID = UUID(),
        name: String,
        value: AnyHashable?,
        range: NSRange,
        raw: String,
        tags: Set<String> = [],
        isMarker: Bool = false,
        isPrivate: Bool = false,
        initiator: GuessItMatchInitiator,
        parent: GuessItMatchParent? = nil,
        children: [GuessItMatch] = [],
        conflictResolver: GuessItConflictResolver? = nil
    ) {
        self.id = id
        self.name = name
        self.value = value
        self.range = range
        self.raw = raw
        self.tags = tags
        self.isMarker = isMarker
        self.isPrivate = isPrivate
        self.initiator = initiator
        self.parent = parent
        self.children = children
        self.conflictResolver = conflictResolver
    }

    var end: Int {
        NSMaxRange(range)
    }

    func overlaps(_ other: GuessItMatch) -> Bool {
        range.location < other.end && other.range.location < end
    }
}

struct GuessItCapture {
    let groupName: String?
    let groupIndex: Int?
    let propertyName: String
    let transform: (String) -> AnyHashable?

    init(
        groupName: String,
        propertyName: String,
        transform: @escaping (String) -> AnyHashable? = { $0 }
    ) {
        self.groupName = groupName
        self.groupIndex = nil
        self.propertyName = propertyName
        self.transform = transform
    }

    init(
        groupIndex: Int,
        propertyName: String,
        transform: @escaping (String) -> AnyHashable? = { $0 }
    ) {
        self.groupName = nil
        self.groupIndex = groupIndex
        self.propertyName = propertyName
        self.transform = transform
    }
}

typealias GuessItMatchValidator = (GuessItMatch) -> Bool

struct GuessItPattern {
    let name: String
    let expression: NSRegularExpression
    let captures: [GuessItCapture]
    let tags: Set<String>
    let priority: Int
    let isMarker: Bool
    let isPrivate: Bool
    let privateParent: Bool
    let privateChildren: Bool
    let privateNames: Set<String>
    let ignoreNames: Set<String>
    let captureOutput: GuessItCaptureOutput
    let validateAll: Bool
    let validatorsByName: [String: GuessItMatchValidator]
    let defaultValidator: GuessItMatchValidator
    let conflictResolver: GuessItConflictResolver?

    init(
        name: String,
        regex: String,
        options: NSRegularExpression.Options = [],
        captures: [GuessItCapture] = [],
        tags: Set<String> = [],
        priority: Int = 0,
        isMarker: Bool = false,
        isPrivate: Bool = false,
        privateParent: Bool = false,
        privateChildren: Bool = false,
        privateNames: Set<String> = [],
        ignoreNames: Set<String> = [],
        captureOutput: GuessItCaptureOutput = .parent,
        validateAll: Bool = false,
        validatorsByName: [String: GuessItMatchValidator] = [:],
        defaultValidator: @escaping GuessItMatchValidator = { _ in true },
        conflictResolver: GuessItConflictResolver? = nil
    ) throws {
        self.name = name
        self.expression = try NSRegularExpression(pattern: regex, options: options)
        self.captures = captures
        self.tags = tags
        self.priority = priority
        self.isMarker = isMarker
        self.isPrivate = isPrivate
        self.privateParent = privateParent
        self.privateChildren = privateChildren
        self.privateNames = privateNames
        self.ignoreNames = ignoreNames
        self.captureOutput = captureOutput
        self.validateAll = validateAll
        self.validatorsByName = validatorsByName
        self.defaultValidator = defaultValidator
        self.conflictResolver = conflictResolver
    }

    fileprivate func matches(in input: String) -> [GuessItMatch] {
        let inputRange = NSRange(input.startIndex..., in: input)
        return expression.matches(in: input, range: inputRange).flatMap { result -> [GuessItMatch] in
            guard let fullRange = Range(result.range, in: input) else { return [] }
            let rawInitiator = String(input[fullRange])
            let initiator = GuessItMatchInitiator(
                id: UUID(),
                name: name,
                range: result.range,
                raw: rawInitiator
            )

            if isMarker || captures.isEmpty {
                return [GuessItMatch(
                    name: name,
                    value: rawInitiator,
                    range: result.range,
                    raw: rawInitiator,
                    tags: tags,
                    isMarker: isMarker,
                    isPrivate: isPrivate,
                    initiator: initiator,
                    conflictResolver: conflictResolver
                )]
            }

            let parent = GuessItMatchParent(
                id: initiator.id,
                name: name,
                range: result.range,
                value: rawInitiator,
                raw: rawInitiator,
                initiator: initiator
            )
            let parentIsIncluded = captureOutput == .parent
                || captureOutput == .every
                || (captureOutput == .children && privateParent)
            let childrenAreIncluded = captureOutput == .flat
                || captureOutput == .children
                || captureOutput == .every
                || privateChildren

            var captureMatches: [GuessItMatch] = []
            var validationFailed = false
            for capture in captures {
                let captureRange: NSRange
                if let groupName = capture.groupName {
                    captureRange = result.range(withName: groupName)
                } else if let groupIndex = capture.groupIndex, groupIndex < result.numberOfRanges {
                    captureRange = result.range(at: groupIndex)
                } else {
                    continue
                }
                guard captureRange.location != NSNotFound,
                      let swiftRange = Range(captureRange, in: input) else { continue }
                let rawValue = String(input[swiftRange])
                guard let value = capture.transform(rawValue) else { continue }
                let isCapturePrivate = isPrivate
                    || privateChildren
                    || privateNames.contains(capture.propertyName)
                let captureMatch = GuessItMatch(
                    name: capture.propertyName,
                    value: value,
                    range: captureRange,
                    raw: rawValue,
                    tags: tags,
                    isPrivate: isCapturePrivate,
                    initiator: initiator,
                    parent: captureOutput == .flat ? nil : parent,
                    conflictResolver: conflictResolver
                )
                if (childrenAreIncluded || validateAll),
                   !(validatorsByName[capture.propertyName] ?? defaultValidator)(captureMatch) {
                    validationFailed = true
                    break
                }
                captureMatches.append(captureMatch)
            }
            guard !validationFailed else { return [] }

            let parentMatch = GuessItMatch(
                id: initiator.id,
                name: name,
                value: rawInitiator,
                range: result.range,
                raw: rawInitiator,
                tags: tags,
                isPrivate: isPrivate || privateParent || privateNames.contains(name),
                initiator: initiator,
                children: captureMatches,
                conflictResolver: conflictResolver
            )
            if (parentIsIncluded || validateAll),
               !(validatorsByName[name] ?? defaultValidator)(parentMatch) {
                return []
            }

            switch captureOutput {
            case .flat:
                return captureMatches.filter { !ignoreNames.contains($0.name) }
            case .parent:
                let parent = ignoreNames.contains(name) ? [] : [parentMatch]
                let children = privateChildren ? captureMatches.filter { !ignoreNames.contains($0.name) } : []
                return parent + children
            case .children:
                let parent = privateParent && !ignoreNames.contains(name) ? [parentMatch] : []
                return parent + captureMatches.filter { !ignoreNames.contains($0.name) }
            case .every:
                let parent = ignoreNames.contains(name) ? [] : [parentMatch]
                return parent + captureMatches.filter { !ignoreNames.contains($0.name) }
            }
        }
    }
}

final class GuessItMatchCollection {
    let input: String
    private(set) var all: [GuessItMatch] = []
    private(set) var markerMatches: [GuessItMatch] = []
    private var insertionOrder: [UUID] = []

    private var orderedMatches: [GuessItMatch] {
        let matchesByID = Dictionary(uniqueKeysWithValues: (all + markerMatches).map { ($0.id, $0) })
        return insertionOrder.compactMap { matchesByID[$0] }
    }

    init(input: String) {
        self.input = input
    }

    func append(_ match: GuessItMatch) {
        insertionOrder.append(match.id)
        if match.isMarker {
            markerMatches.append(match)
        } else {
            all.append(match)
        }
    }

    func append(contentsOf matches: [GuessItMatch]) {
        for match in matches {
            append(match)
        }
    }

    func named(_ name: String) -> [GuessItMatch] {
        orderedMatches.filter { $0.name == name }
    }

    func named(
        _ name: String,
        where predicate: (GuessItMatch) -> Bool,
        index: Int? = nil
    ) -> [GuessItMatch] {
        select(orderedMatches.filter { $0.name == name && predicate($0) }, index: index)
    }

    func named(_ name: String, index: Int) -> GuessItMatch? {
        select(orderedMatches.filter { $0.name == name }, index: index).first
    }

    func tagged(_ tag: String) -> [GuessItMatch] {
        orderedMatches.filter { $0.tags.contains(tag) }
    }

    func tagged(
        _ tag: String,
        where predicate: (GuessItMatch) -> Bool,
        index: Int? = nil
    ) -> [GuessItMatch] {
        select(orderedMatches.filter { $0.tags.contains(tag) && predicate($0) }, index: index)
    }

    func tagged(_ tag: String, index: Int) -> GuessItMatch? {
        select(orderedMatches.filter { $0.tags.contains(tag) }, index: index).first
    }

    func markers(named name: String? = nil) -> [GuessItMatch] {
        markerMatches.filter { name == nil || $0.name == name }
    }

    func inRange(_ range: NSRange, named name: String? = nil) -> [GuessItMatch] {
        orderedMatches.filter { match in
            let overlaps = match.range.location < NSMaxRange(range) && range.location < match.end
            return overlaps && (name == nil || match.name == name)
        }.sorted {
            if $0.range.location == $1.range.location {
                return $0.end < $1.end
            }
            return $0.range.location < $1.range.location
        }
    }

    func starting(
        at location: Int,
        where predicate: (GuessItMatch) -> Bool = { _ in true },
        index: Int? = nil
    ) -> [GuessItMatch] {
        select(orderedMatches.filter {
            $0.range.location == location && predicate($0)
        }, index: index)
    }

    func ending(
        at location: Int,
        where predicate: (GuessItMatch) -> Bool = { _ in true },
        index: Int? = nil
    ) -> [GuessItMatch] {
        select(orderedMatches.filter {
            $0.end == location && predicate($0)
        }, index: index)
    }

    func atSpan(
        _ range: NSRange,
        where predicate: (GuessItMatch) -> Bool = { _ in true },
        index: Int? = nil
    ) -> [GuessItMatch] {
        guard range.length > 0 else { return [] }
        let startMatches = atIndex(range.location)
        let endMatches = atIndex(NSMaxRange(range) - 1)
        var candidates = startMatches
        for match in endMatches where !candidates.contains(where: { $0.id == match.id }) {
            candidates.append(match)
        }
        return select(candidates.filter(predicate), index: index)
    }

    func atIndex(
        _ location: Int,
        named name: String? = nil,
        where predicate: (GuessItMatch) -> Bool = { _ in true },
        index: Int? = nil
    ) -> [GuessItMatch] {
        select(orderedMatches.filter { match in
            match.range.location <= location
                && location < match.end
                && (name == nil || match.name == name)
                && predicate(match)
        }, index: index)
    }

    func atMatch(_ match: GuessItMatch, named name: String? = nil) -> [GuessItMatch] {
        atSpan(match.range) { name == nil || $0.name == name }
    }

    func previous(
        _ match: GuessItMatch,
        named name: String? = nil,
        where predicate: (GuessItMatch) -> Bool = { _ in true },
        index: Int? = nil
    ) -> [GuessItMatch] {
        var location = match.range.location
        while location >= 0 {
            let candidates = orderedMatches.filter {
                $0.end == location
            }
            if !candidates.isEmpty {
                return select(candidates.filter {
                    (name == nil || $0.name == name) && predicate($0)
                }, index: index)
            }
            location -= 1
        }
        return []
    }

    func next(
        _ match: GuessItMatch,
        named name: String? = nil,
        where predicate: (GuessItMatch) -> Bool = { _ in true },
        index: Int? = nil
    ) -> [GuessItMatch] {
        var location = match.range.location + 1
        while location <= input.utf16.count {
            let candidates = orderedMatches.filter {
                $0.range.location == location
            }
            if !candidates.isEmpty {
                return select(candidates.filter {
                    (name == nil || $0.name == name) && predicate($0)
                }, index: index)
            }
            location += 1
        }
        return []
    }

    func marker(containing location: Int, named name: String? = nil) -> GuessItMatch? {
        markers(named: name)
            .filter { $0.range.location <= location && location < $0.end }
            .min { $0.range.length < $1.range.length }
    }

    func conflicting(with match: GuessItMatch) -> [GuessItMatch] {
        guard !match.isMarker else { return [] }
        return all.filter {
            !$0.isMarker
                && $0.id != match.id
                && $0.initiator.id != match.initiator.id
                && $0.overlaps(match)
        }
    }

    private func select(
        _ candidates: [GuessItMatch],
        index: Int?
    ) -> [GuessItMatch] {
        guard let index else { return candidates }
        let resolvedIndex = index < 0 ? candidates.count + index : index
        guard candidates.indices.contains(resolvedIndex) else { return [] }
        return [candidates[resolvedIndex]]
    }

    private func sortStorageByInsertionOrder() {
        let positions = Dictionary(uniqueKeysWithValues: insertionOrder.enumerated().map { ($1, $0) })
        all.sort { positions[$0.id, default: .max] < positions[$1.id, default: .max] }
        markerMatches.sort { positions[$0.id, default: .max] < positions[$1.id, default: .max] }
    }

    func appendMarker(named name: String, range: NSRange) {
        guard range.location >= 0, NSMaxRange(range) <= input.utf16.count,
              let swiftRange = Range(range, in: input) else { return }
        let raw = String(input[swiftRange])
        let initiator = GuessItMatchInitiator(
            id: UUID(),
            name: name,
            range: range,
            raw: raw
        )
        append(GuessItMatch(
            name: name,
            value: raw,
            range: range,
            raw: raw,
            isMarker: true,
            initiator: initiator
        ))
    }

    func remove(ids: Set<UUID>) {
        all.removeAll { ids.contains($0.id) }
        markerMatches.removeAll { ids.contains($0.id) }
        insertionOrder.removeAll { ids.contains($0) }
    }

    func removePrivateMatches() {
        let privateIDs = Set((all + markerMatches).filter(\.isPrivate).map(\.id))
        remove(ids: privateIDs)
    }

    func rename(_ matchID: UUID, to name: String) {
        if let index = all.firstIndex(where: { $0.id == matchID }) {
            all[index].name = name
        } else if let index = markerMatches.firstIndex(where: { $0.id == matchID }) {
            markerMatches[index].name = name
        }
    }

    func replace(_ matchID: UUID, with replacements: [GuessItMatch]) {
        guard let orderIndex = insertionOrder.firstIndex(of: matchID) else { return }
        all.removeAll { $0.id == matchID }
        markerMatches.removeAll { $0.id == matchID }
        all.append(contentsOf: replacements.filter { !$0.isMarker })
        markerMatches.append(contentsOf: replacements.filter(\.isMarker))
        insertionOrder.replaceSubrange(orderIndex...orderIndex, with: replacements.map(\.id))
        sortStorageByInsertionOrder()
    }

    func resolveConflicts() {
        // Rebulk resolves public matches in ascending match-length order. Stable
        // registration order breaks ties, matching Python and rebulk-js behavior.
        let publicMatches = all.enumerated()
            .filter { !$0.element.isMarker && !$0.element.isPrivate }
            .sorted {
                if $0.element.range.length == $1.element.range.length {
                    return $0.offset < $1.offset
                }
                return $0.element.range.length < $1.element.range.length
            }
            .map(\.element)
        var removed = Set<UUID>()

        for current in publicMatches where !removed.contains(current.id) {
            let conflicts = publicMatches.enumerated()
                .filter { _, other in
                    other.id != current.id && current.overlaps(other) && !removed.contains(other.id)
                }
                .sorted {
                    if $0.element.range.length == $1.element.range.length {
                        return $0.offset < $1.offset
                    }
                    return $0.element.range.length < $1.element.range.length
                }
                .map(\.element)

            for other in conflicts where !removed.contains(other.id) {
                // Rebulk tries the conflicting match's solver first, then the
                // current match's solver, then the default solver.
                var decision: GuessItConflictDecision = .useDefault
                if let resolver = other.conflictResolver {
                    let reversedDecision = resolver(other, current)
                    switch reversedDecision {
                    case .removeCurrent: decision = .removeOther
                    case .removeOther: decision = .removeCurrent
                    case .keepBoth: decision = .keepBoth
                    case .useDefault: decision = .useDefault
                    }
                }
                if decision == .useDefault, let resolver = current.conflictResolver {
                    decision = resolver(current, other)
                }

                if decision == .useDefault {
                    if current.initiator.range.length < other.initiator.range.length {
                        decision = .removeCurrent
                    } else if other.initiator.range.length < current.initiator.range.length {
                        decision = .removeOther
                    } else {
                        decision = .keepBoth
                    }
                }

                switch decision {
                case .keepBoth:
                    break
                case .removeCurrent:
                    if !removed.contains(other.id) {
                        removed.insert(current.id)
                    }
                case .removeOther:
                    if !removed.contains(current.id) {
                        removed.insert(other.id)
                    }
                case .useDefault:
                    break
                }
                if removed.contains(current.id) { break }
            }
        }

        remove(ids: removed)
    }
}

enum GuessItRuleStage: Int {
    case beforeMatching = 4096
    case preProcess = 2048
    case postProcess = -2048
}

struct GuessItRule {
    let name: String
    let stage: GuessItRuleStage
    let priority: Int
    let dependencies: Set<String>
    let apply: (GuessItMatchCollection) -> Void

    init(
        name: String,
        stage: GuessItRuleStage,
        priority: Int = 0,
        dependencies: Set<String> = [],
        apply: @escaping (GuessItMatchCollection) -> Void
    ) {
        self.name = name
        self.stage = stage
        self.priority = priority
        self.dependencies = dependencies
        self.apply = apply
    }
}

enum GuessItMatcherError: Error {
    case mismatchedGroupDelimiters
}

final class GuessItMatcher {
    private var patterns: [(order: Int, pattern: GuessItPattern)] = []
    private var rules: [(order: Int, rule: GuessItRule)] = []

    func register(_ pattern: GuessItPattern) {
        patterns.append((patterns.count, pattern))
    }

    func register(_ rule: GuessItRule) {
        rules.append((rules.count, rule))
    }

    func registerPathMarkers(nameOnly: Bool = false) {
        register(GuessItRule(name: "path markers", stage: .beforeMatching, priority: 0) { collection in
            let length = collection.input.utf16.count
            guard !nameOnly else {
                collection.appendMarker(named: "path", range: NSRange(location: 0, length: length))
                return
            }

            let units = Array(collection.input.utf16)
            let separators = units.enumerated().compactMap { index, unit -> Int? in
                unit == 47 || unit == 92 ? index : nil
            }
            let boundaries = [-1] + separators + [length]
            for index in 0..<(boundaries.count - 1) {
                let start = boundaries[index] + 1
                let end = boundaries[index + 1]
                collection.appendMarker(named: "path", range: NSRange(location: start, length: end - start))
            }
        })
    }

    func registerGroupMarkers(starting: String = "([{", ending: String = ")]}") throws {
        let startUnits = Array(starting.utf16)
        let endUnits = Array(ending.utf16)
        guard startUnits.count == endUnits.count else {
            throw GuessItMatcherError.mismatchedGroupDelimiters
        }

        register(GuessItRule(name: "group markers", stage: .beforeMatching, priority: 0) { collection in
            let units = Array(collection.input.utf16)
            // GuessIt 4.5.5's Python implementation repeats one list for all
            // bracket types, so openings share a single stack. Preserve that
            // behavior for parity with the Python source; rebulk-js uses one
            // stack per bracket type and therefore differs on malformed nesting.
            var openingPositions: [Int] = []

            for (position, unit) in units.enumerated() {
                if startUnits.contains(unit) {
                    openingPositions.append(position)
                }
                if endUnits.contains(unit), let opening = openingPositions.popLast() {
                    collection.appendMarker(
                        named: "group",
                        range: NSRange(location: opening, length: position - opening + 1)
                    )
                }
            }
        })
    }

    func matches(in input: String) -> GuessItMatchCollection {
        let collection = GuessItMatchCollection(input: input)
        applyRules(stage: .beforeMatching, to: collection)

        let orderedPatterns = patterns.sorted {
            if $0.pattern.priority == $1.pattern.priority {
                return $0.order < $1.order
            }
            return $0.pattern.priority > $1.pattern.priority
        }
        for item in orderedPatterns {
            collection.append(contentsOf: item.pattern.matches(in: input))
        }

        // Rebulk's ConflictSolver is itself a rule at PRE_PROCESS priority
        // (2048). Rules above that priority run before it; lower-priority rules
        // run after it. Preserve that boundary instead of treating every
        // pre-process rule as a single batch.
        applyRules(stage: .preProcess, to: collection) { $0 > GuessItRuleStage.preProcess.rawValue }
        collection.resolveConflicts()
        applyRules(stage: .preProcess, to: collection) { $0 <= GuessItRuleStage.preProcess.rawValue }

        // Rebulk installs PrivateRemover as a default rule at POST_PROCESS
        // priority (-2048). Same-priority registered rules follow it.
        applyRules(stage: .postProcess, to: collection) { $0 > GuessItRuleStage.postProcess.rawValue }
        collection.removePrivateMatches()
        applyRules(stage: .postProcess, to: collection) { $0 <= GuessItRuleStage.postProcess.rawValue }
        return collection
    }

    private func applyRules(
        stage: GuessItRuleStage,
        to collection: GuessItMatchCollection,
        priorityFilter: (Int) -> Bool = { _ in true }
    ) {
        let candidates = rules
            .filter { $0.rule.stage == stage && priorityFilter($0.rule.priority) }
            .sorted {
                if $0.rule.priority == $1.rule.priority {
                    return $0.order < $1.order
                }
                return $0.rule.priority > $1.rule.priority
            }

        // Rebulk topologically orders rules with the same priority and honors
        // registration order among independent rules. Rule names are used as
        // this Swift core's stable dependency keys.
        var ordered: [(order: Int, rule: GuessItRule)] = []
        for priority in Set(candidates.map(\.rule.priority)).sorted(by: >) {
            let group = candidates.filter { $0.rule.priority == priority }
            var pending = group
            var completed = Set<String>()
            while !pending.isEmpty {
                let readyIndex = pending.firstIndex { item in
                    item.rule.dependencies.allSatisfy { dependency in
                        !group.contains(where: { $0.rule.name == dependency }) || completed.contains(dependency)
                    }
                }
                guard let readyIndex else {
                    // Keep deterministic behavior if a malformed dependency
                    // cycle is registered; upstream Rebulk reports this as an error.
                    ordered.append(contentsOf: pending)
                    break
                }
                let item = pending.remove(at: readyIndex)
                ordered.append(item)
                completed.insert(item.rule.name)
            }
        }
        ordered.forEach { $0.rule.apply(collection) }
    }
}
