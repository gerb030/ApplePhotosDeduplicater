import Foundation
import Observation

/// User-adjustable settings, stored in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    nonisolated static let defaultQwenURL = "http://localhost:9931/v1"

    @ObservationIgnored private let defaults: UserDefaults

    /// "Photos to analyse": batch size.
    var batchSize: Int { didSet { defaults.set(batchSize, forKey: Keys.batchSize) } }
    /// "Photos grouping based on time taken": max seconds between shots in one group.
    var timeWindow: Double { didSet { defaults.set(timeWindow, forKey: Keys.timeWindow) } }
    /// Max Vision feature-print distance for two photos to count as near-duplicates.
    var similarityThreshold: Double { didSet { defaults.set(similarityThreshold, forKey: Keys.similarity) } }
    var includeScreenshots: Bool { didSet { defaults.set(includeScreenshots, forKey: Keys.screenshots) } }
    /// When on, nothing is ever deleted; the app only reports what it would do.
    var dryRun: Bool { didSet { defaults.set(dryRun, forKey: Keys.dryRun) } }
    /// Give the kept photo the favourite flag and albums of the photos being deleted.
    var transferMetadata: Bool { didSet { defaults.set(transferMetadata, forKey: Keys.transfer) } }
    /// nil = whole library, otherwise a `PHAssetCollection.localIdentifier`.
    var albumID: String? { didSet { defaults.set(albumID, forKey: Keys.album) } }
    var primaryJudge: JudgeKind { didSet { defaults.set(primaryJudge.rawValue, forKey: Keys.primary) } }
    /// Second model to compare against, or nil.
    var compareJudge: JudgeKind? { didSet { defaults.set(compareJudge?.rawValue, forKey: Keys.compare) } }
    var qwenBaseURL: String { didSet { defaults.set(qwenBaseURL, forKey: Keys.qwenURL) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.batchSize: 500,
            Keys.timeWindow: 30.0,
            Keys.similarity: 0.5,
            Keys.screenshots: false,
            Keys.dryRun: true,
            Keys.transfer: true,
            Keys.primary: JudgeKind.qwen.rawValue,
            Keys.qwenURL: AppSettings.defaultQwenURL,
        ])
        batchSize = defaults.integer(forKey: Keys.batchSize)
        timeWindow = defaults.double(forKey: Keys.timeWindow)
        similarityThreshold = defaults.double(forKey: Keys.similarity)
        includeScreenshots = defaults.bool(forKey: Keys.screenshots)
        dryRun = defaults.bool(forKey: Keys.dryRun)
        transferMetadata = defaults.bool(forKey: Keys.transfer)
        albumID = defaults.string(forKey: Keys.album)
        primaryJudge = JudgeKind(rawValue: defaults.string(forKey: Keys.primary) ?? "") ?? .qwen
        compareJudge = defaults.string(forKey: Keys.compare).flatMap(JudgeKind.init(rawValue:))
        qwenBaseURL = defaults.string(forKey: Keys.qwenURL) ?? AppSettings.defaultQwenURL
    }

    /// Models in use, primary first.
    var activeJudges: [JudgeKind] {
        var judges = [primaryJudge]
        if let compareJudge, compareJudge != primaryJudge { judges.append(compareJudge) }
        return judges
    }

    var modelMenuTitle: String {
        if let compareJudge, compareJudge != primaryJudge {
            return "\(primaryJudge.shortName) vs \(compareJudge.shortName)"
        }
        return primaryJudge.shortName
    }

    private enum Keys {
        static let batchSize = "batchSize"
        static let timeWindow = "timeWindow"
        static let similarity = "similarityThreshold"
        static let screenshots = "includeScreenshots"
        static let dryRun = "dryRun"
        static let transfer = "transferMetadata"
        static let album = "albumID"
        static let primary = "primaryJudge"
        static let compare = "compareJudge"
        static let qwenURL = "qwenBaseURL"
    }
}
