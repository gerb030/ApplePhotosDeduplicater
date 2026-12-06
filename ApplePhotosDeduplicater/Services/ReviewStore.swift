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
    /// Model answers, by "<judge>#<group key>", so re-analysing doesn't ask the model again.
    var verdicts: [String: ResolvedVerdict] = [:]
    var batches: [BatchRecord] = []
    var deletions: [DeletionRecord] = []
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
    var keeperID: String
    var deletedIDs: [String]
    var dryRun: Bool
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
