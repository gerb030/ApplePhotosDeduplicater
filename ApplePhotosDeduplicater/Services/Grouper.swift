import Foundation

/// Finds candidate near-duplicate groups. Pure logic, so it can be unit-tested without a photo library.
enum Grouper {
    struct Candidate: Sendable {
        let id: String
        let date: Date
        let burstID: String?
    }

    /// Two photos are linked when they were taken at most `timeWindow` seconds apart and either belong to the same
    /// burst or their feature-print distance is at most `threshold`. Groups are the connected sets of linked photos
    /// (so a run of shots can chain), with at least two photos. Groups are ordered newest first; photos inside a
    /// group oldest first, the order they were taken.
    static func groups(
        _ candidates: [Candidate],
        timeWindow: TimeInterval,
        threshold: Double,
        distance: (String, String) -> Double?
    ) -> [[String]] {
        let sorted = candidates.sorted { $0.date < $1.date }
        var parent = Array(sorted.indices)

        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }

        for i in sorted.indices {
            var j = i + 1
            while j < sorted.count, sorted[j].date.timeIntervalSince(sorted[i].date) <= timeWindow {
                let a = sorted[i], b = sorted[j]
                let sameBurst = a.burstID != nil && a.burstID == b.burstID
                if sameBurst || (distance(a.id, b.id).map { $0 <= threshold } ?? false) {
                    let ra = root(i), rb = root(j)
                    if ra != rb { parent[rb] = ra }
                }
                j += 1
            }
        }

        var members: [Int: [Int]] = [:]
        for i in sorted.indices { members[root(i), default: []].append(i) }
        return members.values
            .filter { $0.count > 1 }
            .map { $0.sorted() }
            .sorted { sorted[$0.last!].date > sorted[$1.last!].date }
            .map { $0.map { sorted[$0].id } }
    }

    /// Stable key for a group: its photo ids, sorted.
    static func key(for ids: [String]) -> String {
        ids.sorted().joined(separator: "|")
    }
}
