import Foundation
import Observation

/// A set of photos that look like near-duplicates, plus what you and the models decided about it.
@MainActor
@Observable
final class PhotoGroup: Identifiable {
    /// Sorted photo ids; stable across re-analysis.
    let key: String
    nonisolated var id: String { key }
    /// Oldest first, the order they were taken.
    let photos: [PhotoItem]
    /// Measured sharpness, scaled so the sharpest photo in the group is 100.
    let relativeSharpness: [String: Int]
    /// Position in the batch list, starting at 1.
    var number = 0
    /// What you decided for this group.
    var decision: Decision = .undecided
    var verdicts: [JudgeKind: VerdictState] = [:]

    enum Decision: Equatable {
        case undecided
        /// Keep these photos; the rest of the group is marked for deletion.
        case keep(Set<String>)
        /// Delete every photo in the group.
        case deleteAll
    }

    init(photos: [PhotoItem], sharpness: [String: Double]) {
        self.photos = photos
        self.key = Grouper.key(for: photos.map(\.id))
        let maxSharpness = photos.compactMap { sharpness[$0.id] }.max() ?? 0
        var relative: [String: Int] = [:]
        for photo in photos {
            let value = sharpness[photo.id] ?? 0
            relative[photo.id] = maxSharpness > 0 ? Int((value / maxSharpness * 100).rounded()) : 0
        }
        self.relativeSharpness = relative
    }

    var sharpestID: String {
        photos.max { (relativeSharpness[$0.id] ?? 0) < (relativeSharpness[$1.id] ?? 0) }?.id ?? photos[0].id
    }

    var isDecided: Bool { decision != .undecided }

    var keeperIDs: Set<String> {
        if case .keep(let ids) = decision { return ids }
        return []
    }

    /// Photos that will move to Recently Deleted, in group order.
    var markedForDeletion: [String] {
        switch decision {
        case .undecided: []
        case .keep(let keep): photos.map(\.id).filter { !keep.contains($0) }
        case .deleteAll: photos.map(\.id)
        }
    }

    /// Kept photos, in group order.
    var orderedKeeperIDs: [String] {
        let keep = keeperIDs
        return photos.map(\.id).filter { keep.contains($0) }
    }

    /// Seconds between the first and last shot.
    var timeSpan: TimeInterval {
        guard let first = photos.first, let last = photos.last else { return 0 }
        return last.creationDate.timeIntervalSince(first.creationDate)
    }

    /// The models get at most this many photos per group: the sharpest ones, in the order they were taken.
    static let maxPhotosForModels = 8

    var photosForModels: [PhotoItem] {
        guard photos.count > Self.maxPhotosForModels else { return photos }
        let keep = Set(photos.sorted { (relativeSharpness[$0.id] ?? 0) > (relativeSharpness[$1.id] ?? 0) }
            .prefix(Self.maxPhotosForModels).map(\.id))
        return photos.filter { keep.contains($0.id) }
    }
}
