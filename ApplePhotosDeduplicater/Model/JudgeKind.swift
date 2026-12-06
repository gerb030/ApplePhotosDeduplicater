import Foundation

/// The models that can pick the best photo of a group.
enum JudgeKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case qwen
    case claudeSonnet5
    case claudeSonnet55
    case appleSharpness

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .qwen: "Qwen4 (local)"
        case .claudeSonnet5: "Claude Sonnet 5"
        case .claudeSonnet55: "Claude Sonnet 5.5"
        case .appleSharpness: "Apple sharpness only"
        }
    }

    var shortName: String {
        switch self {
        case .qwen: "Qwen4"
        case .claudeSonnet5: "Sonnet 5"
        case .claudeSonnet55: "Sonnet 5.5"
        case .appleSharpness: "Apple"
        }
    }

    /// Claude API model id, for the Claude judges.
    var claudeModelID: String? {
        switch self {
        case .claudeSonnet5: "claude-sonnet-5"
        case .claudeSonnet55: "claude-sonnet-5-5"
        default: nil
        }
    }

    var isClaude: Bool { claudeModelID != nil }

    var symbol: String {
        switch self {
        case .qwen: "desktopcomputer"
        case .claudeSonnet5, .claudeSonnet55: "cloud"
        case .appleSharpness: "camera.aperture"
        }
    }
}

/// A model's answer for one group.
struct Verdict: Codable, Sendable, Equatable {
    /// True when the model thinks the photos are near-duplicates of the same moment.
    var sameScene: Bool
    /// 1-based index of the photo to keep, in the order the images were sent.
    var best: Int
    /// 1-based indexes of photos with motion blur, shake or missed focus.
    var blurry: [Int]
    var reason: String

    enum CodingKeys: String, CodingKey {
        case sameScene = "same_scene"
        case best, blurry, reason
    }
}

/// A verdict mapped back to photo ids, cached per group and model.
struct ResolvedVerdict: Codable, Sendable, Equatable {
    var sameScene: Bool
    var bestID: String
    var blurryIDs: [String]
    var reason: String
}

enum VerdictState: Equatable, Sendable {
    case pending
    case running
    case done(ResolvedVerdict)
    case failed(String)

    var verdict: ResolvedVerdict? {
        if case .done(let v) = self { return v }
        return nil
    }
}
