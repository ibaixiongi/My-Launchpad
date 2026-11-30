import Foundation

public enum SearchVisibilityScope: Equatable, Sendable {
    case ordinary
    case hiddenOnly
}

public struct ApplicationSearchResult: Equatable, Identifiable, Sendable {
    public let appID: UUID
    public let displayName: String
    public let organizationState: AppOrganizationState

    public var id: UUID { appID }

    public init(
        appID: UUID,
        displayName: String,
        organizationState: AppOrganizationState
    ) {
        self.appID = appID
        self.displayName = displayName
        self.organizationState = organizationState
    }
}

public struct ApplicationSearchIndex: Sendable {
    private struct Document: Sendable {
        let appID: UUID
        let displayName: String
        let organizationState: AppOrganizationState
        let availability: AppAvailability
        let isHidden: Bool
        let candidates: [String]
    }

    private struct RankedResult: Sendable {
        let score: Int
        let result: ApplicationSearchResult
    }

    private let documents: [Document]

    public static let empty = ApplicationSearchIndex(documents: [])

    private init(documents: [Document]) {
        self.documents = documents
    }

    public static func build(from state: LaunchpadState) async throws -> ApplicationSearchIndex {
        let aliasesByApp = Dictionary(grouping: state.aliases, by: \SearchAlias.appID)
        let userTagsByID = Dictionary(
            uniqueKeysWithValues: state.tags
                .filter { $0.kind == .user }
                .map { ($0.id, $0) }
        )
        let tagIDsByApp = Dictionary(grouping: state.appTagLinks, by: \AppTagLink.appID)
        let hiddenTagIDs = Set(state.tags.lazy.filter { $0.kind == .hiddenSystem }.map(\.id))
        let hiddenAppIDs = Set(state.appTagLinks.lazy.compactMap { link in
            hiddenTagIDs.contains(link.tagID) ? link.appID : nil
        })

        var documents: [Document] = []
        documents.reserveCapacity(state.apps.count)

        for (index, app) in state.apps.enumerated() {
            if index.isMultiple(of: 16) {
                try Task.checkCancellation()
                await Task.yield()
            }

            let displayName = Self.displayName(for: app)
            var sourceValues = [
                app.localizedName,
                app.bundleFilename,
                app.customDisplayName,
            ].compactMap { value in
                value?.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            sourceValues.append(contentsOf: aliasesByApp[app.id, default: []].map(\.value))
            sourceValues.append(contentsOf: tagIDsByApp[app.id, default: []].compactMap {
                userTagsByID[$0.tagID]?.name
            })

            var candidates = Set<String>()
            for sourceValue in sourceValues where !sourceValue.isEmpty {
                candidates.formUnion(SearchTextNormalizer.candidates(for: sourceValue))
            }

            documents.append(Document(
                appID: app.id,
                displayName: displayName,
                organizationState: app.organizationState,
                availability: app.availability,
                isHidden: app.organizationState == .hidden || hiddenAppIDs.contains(app.id),
                candidates: candidates.sorted()
            ))
        }

        return ApplicationSearchIndex(documents: documents)
    }

    public func search(
        query: String,
        visibility: SearchVisibilityScope = .ordinary
    ) async throws -> [ApplicationSearchResult] {
        let normalizedQuery = SearchTextNormalizer.normalize(query)
        let compactQuery = SearchTextNormalizer.compact(normalizedQuery)
        guard !compactQuery.isEmpty else { return [] }

        let queryTerms = SearchTextNormalizer.words(in: normalizedQuery)
        var rankedResults: [RankedResult] = []
        rankedResults.reserveCapacity(documents.count)

        for (index, document) in documents.enumerated() {
            if index.isMultiple(of: 16) {
                try Task.checkCancellation()
                await Task.yield()
            }
            guard document.availability == .available else { continue }
            switch visibility {
            case .ordinary:
                guard !document.isHidden else { continue }
            case .hiddenOnly:
                guard document.isHidden else { continue }
            }

            guard let score = Self.matchScore(
                normalizedQuery: normalizedQuery,
                compactQuery: compactQuery,
                queryTerms: queryTerms,
                candidates: document.candidates
            ) else { continue }

            rankedResults.append(RankedResult(
                score: score,
                result: ApplicationSearchResult(
                    appID: document.appID,
                    displayName: document.displayName,
                    organizationState: document.organizationState
                )
            ))
        }

        rankedResults.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score < rhs.score }
            let nameComparison = lhs.result.displayName.localizedCaseInsensitiveCompare(
                rhs.result.displayName
            )
            if nameComparison != .orderedSame { return nameComparison == .orderedAscending }
            return lhs.result.appID.uuidString < rhs.result.appID.uuidString
        }
        return rankedResults.map(\.result)
    }

    private static func displayName(for app: AppRecord) -> String {
        for candidate in [app.customDisplayName, app.localizedName, app.bundleFilename] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return "未命名应用"
    }

    private static func matchScore(
        normalizedQuery: String,
        compactQuery: String,
        queryTerms: [String],
        candidates: [String]
    ) -> Int? {
        var bestScore: Int?
        for candidate in candidates {
            let score: Int?
            if candidate == normalizedQuery || candidate == compactQuery {
                score = 0
            } else if candidate.hasPrefix(normalizedQuery) || candidate.hasPrefix(compactQuery) {
                score = 10
            } else if candidate.contains(normalizedQuery) || candidate.contains(compactQuery) {
                score = 20
            } else {
                score = nil
            }
            if let score, score < (bestScore ?? .max) {
                bestScore = score
            }
        }

        if bestScore == nil,
           !queryTerms.isEmpty,
           queryTerms.allSatisfy({ term in candidates.contains(where: { $0.contains(term) }) }) {
            bestScore = 30
        }
        return bestScore
    }
}

public actor ApplicationSearchIndexStore {
    private var revision = 0
    private var index = ApplicationSearchIndex.empty

    public init() {}

    @discardableResult
    public func replaceState(_ state: LaunchpadState) async throws -> Bool {
        revision += 1
        let requestedRevision = revision
        index = .empty
        let replacement = try await ApplicationSearchIndex.build(from: state)
        guard requestedRevision == revision, !Task.isCancelled else { return false }
        index = replacement
        return true
    }

    public func search(
        query: String,
        visibility: SearchVisibilityScope
    ) async throws -> [ApplicationSearchResult] {
        try await index.search(query: query, visibility: visibility)
    }
}

public struct ApplicationSearchState: Equatable, Sendable {
    public let query: String
    public let visibility: SearchVisibilityScope
    public let results: [ApplicationSearchResult]
    public let isSearching: Bool

    public init(
        query: String,
        visibility: SearchVisibilityScope,
        results: [ApplicationSearchResult],
        isSearching: Bool
    ) {
        self.query = query
        self.visibility = visibility
        self.results = results
        self.isSearching = isSearching
    }
}

@MainActor
public final class ApplicationSearchCoordinator {
    public typealias SearchOperation = @Sendable (
        _ query: String,
        _ visibility: SearchVisibilityScope
    ) async throws -> [ApplicationSearchResult]

    public var onStateChange: ((ApplicationSearchState) -> Void)?

    public private(set) var state = ApplicationSearchState(
        query: "",
        visibility: .ordinary,
        results: [],
        isSearching: false
    )

    private let search: SearchOperation
    private var searchTask: Task<Void, Never>?
    private var requestGeneration = 0

    public init(search: @escaping SearchOperation) {
        self.search = search
    }

    deinit {
        searchTask?.cancel()
    }

    public func submit(
        query: String,
        visibility: SearchVisibilityScope = .ordinary
    ) {
        requestGeneration += 1
        let generation = requestGeneration
        searchTask?.cancel()

        guard !SearchTextNormalizer.compact(query).isEmpty else {
            publish(ApplicationSearchState(
                query: "",
                visibility: visibility,
                results: [],
                isSearching: false
            ))
            return
        }

        publish(ApplicationSearchState(
            query: query,
            visibility: visibility,
            results: [],
            isSearching: true
        ))
        let search = self.search
        searchTask = Task { [weak self] in
            do {
                let results = try await search(query, visibility)
                guard !Task.isCancelled,
                      let self,
                      generation == self.requestGeneration else { return }
                self.publish(ApplicationSearchState(
                    query: query,
                    visibility: visibility,
                    results: results,
                    isSearching: false
                ))
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled,
                      let self,
                      generation == self.requestGeneration else { return }
                self.publish(ApplicationSearchState(
                    query: query,
                    visibility: visibility,
                    results: [],
                    isSearching: false
                ))
            }
        }
    }

    public func refresh() {
        submit(query: state.query, visibility: state.visibility)
    }

    public func cancel() {
        requestGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        publish(ApplicationSearchState(
            query: "",
            visibility: .ordinary,
            results: [],
            isSearching: false
        ))
    }

    private func publish(_ state: ApplicationSearchState) {
        self.state = state
        onStateChange?(state)
    }
}

private enum SearchTextNormalizer {
    static let locale = Locale(identifier: "zh_Hans_CN")

    static func candidates(for value: String) -> Set<String> {
        let normalizedValue = normalize(value)
        let transliterated = normalize(
            value.applyingTransform(.toLatin, reverse: false) ?? value
        )
        var result = Set<String>()
        for candidate in [
            normalizedValue,
            compact(normalizedValue),
            transliterated,
            compact(transliterated),
            initials(from: transliterated),
        ] where !candidate.isEmpty {
            result.insert(candidate)
        }
        return result
    }

    static func normalize(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .lowercased(with: locale)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func compact(_ value: String) -> String {
        let normalizedValue = normalize(value)
        return String(normalizedValue.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0)
        })
    }

    static func words(in value: String) -> [String] {
        normalize(value)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    static func initials(from transliteratedValue: String) -> String {
        String(words(in: transliteratedValue).compactMap(\.first))
    }
}
