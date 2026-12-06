import Foundation

/// What the app remembers between sessions, saved as JSON in Application Support.
struct ReviewState: Codable {
    /// Where the next batch starts: photos taken before this date. nil = start at the newest photo.
    var cursor: Date?
    /// The scope (album id, or "library") the cursor belongs to; changing scope restarts from the newest photo.
    var cursorScope: String?
    /// True once a batch came back smaller than requested: there are no older photos.
    var reachedEnd = false
    /// Groups you marked "Not duplicates", by group key.
    var dismissedGroups: Set<String> = []
    /// Groups you chose to ignore: real near-duplicates you want to keep all of, by group key.
    var ignoredGroups: Set<String> = []
    /// Model answers, by "<judge>#<group key>", so re-analysing doesn't ask the model again.
    var verdicts: [String: ResolvedVerdict] = [:]
    var batches: [BatchRecord] = []
    var deletions: [DeletionRecord] = []

    init() {}

    /// Reads every field leniently, so state saved by an older version (missing newer fields) still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cursor = try c.decodeIfPresent(Date.self, forKey: .cursor)
        cursorScope = try c.decodeIfPresent(String.self, forKey: .cursorScope)
        reachedEnd = try c.decodeIfPresent(Bool.self, forKey: .reachedEnd) ?? false
        dismissedGroups = try c.decodeIfPresent(Set<String>.self, forKey: .dismissedGroups) ?? []
        ignoredGroups = try c.decodeIfPresent(Set<String>.self, forKey: .ignoredGroups) ?? []
        verdicts = try c.decodeIfPresent([String: ResolvedVerdict].self, forKey: .verdicts) ?? [:]
        batches = try c.decodeIfPresent([BatchRecord].self, forKey: .batches) ?? []
        deletions = try c.decodeIfPresent([DeletionRecord].self, forKey: .deletions) ?? []
    }
}

struct BatchRecord: Codable, Identifiable, Hashable {
    var id = UUID()
    var number: Int
    var analysedAt: Date
    var newest: Date?
    var oldest: Date?
    var photoCount: Int
    var groupCount: Int
    var deletedCount: Int
}

struct DeletionRecord: Codable {
    var date: Date
    /// Photos kept from the group; empty when the whole group was deleted.
    var keeperIDs: [String]
    var deletedIDs: [String]
    var dryRun: Bool

    init(date: Date, keeperIDs: [String], deletedIDs: [String], dryRun: Bool) {
        self.date = date
        self.keeperIDs = keeperIDs
        self.deletedIDs = deletedIDs
        self.dryRun = dryRun
    }

    private enum CodingKeys: String, CodingKey {
        case date, keeperIDs, deletedIDs, dryRun
        /// Version 0.1 stored a single keeper.
        case keeperID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        date = try container.decode(Date.self, forKey: .date)
        deletedIDs = try container.decode([String].self, forKey: .deletedIDs)
        dryRun = try container.decode(Bool.self, forKey: .dryRun)
        if let ids = try container.decodeIfPresent([String].self, forKey: .keeperIDs) {
            keeperIDs = ids
        } else {
            keeperIDs = try container.decodeIfPresent(String.self, forKey: .keeperID).map { [$0] } ?? []
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(date, forKey: .date)
        try container.encode(keeperIDs, forKey: .keeperIDs)
        try container.encode(deletedIDs, forKey: .deletedIDs)
        try container.encode(dryRun, forKey: .dryRun)
    }
}

@MainActor
final class ReviewStore {
    private(set) var state: ReviewState
    private let url: URL

    init(url: URL = ReviewStore.defaultURL) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let state = try? ReviewStore.decoder.decode(ReviewState.self, from: data) {
            self.state = state
        } else {
            self.state = ReviewState()
        }
    }

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ApplePhotosDeduplicater", isDirectory: true)
            .appendingPathComponent("state.json")
    }

    func update(_ change: (inout ReviewState) -> Void) {
        change(&state)
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ReviewStore.encoder.encode(state).write(to: url, options: .atomic)
        } catch {
            NSLog("ApplePhotosDeduplicater: could not save state: \(error)")
        }
    }

    static func verdictKey(_ judge: JudgeKind, _ groupKey: String) -> String { "\(judge.rawValue)#\(groupKey)" }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
