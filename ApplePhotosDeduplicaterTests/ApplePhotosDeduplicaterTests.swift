import CoreGraphics
import Foundation
import Testing
@testable import ApplePhotosDeduplicater

private final class BundleToken {}

private func fixture(_ name: String) throws -> CGImage {
    let bundle = Bundle(for: BundleToken.self)
    let url = try #require(
        bundle.url(forResource: name, withExtension: "jpg")
            ?? bundle.url(forResource: name, withExtension: "jpg", subdirectory: "Fixtures")
    )
    return try #require(ImageAnalyzer.cgImage(from: Data(contentsOf: url)))
}

// MARK: - Grouping

struct GrouperTests {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    private func candidate(_ id: String, _ seconds: Double, burst: String? = nil) -> Grouper.Candidate {
        Grouper.Candidate(id: id, date: t0.addingTimeInterval(seconds), burstID: burst)
    }

    @Test func groupsSimilarPhotosWithinTheTimeWindow() {
        let candidates = [candidate("a", 0), candidate("b", 5), candidate("c", 100), candidate("d", 104)]
        let groups = Grouper.groups(candidates, timeWindow: 30, threshold: 0.5) { _, _ in 0.1 }
        // Newest group first; photos oldest first inside a group.
        #expect(groups == [["c", "d"], ["a", "b"]])
    }

    @Test func keepsDissimilarPhotosApart() {
        let candidates = [candidate("a", 0), candidate("b", 5)]
        let groups = Grouper.groups(candidates, timeWindow: 30, threshold: 0.5) { _, _ in 1.2 }
        #expect(groups.isEmpty)
    }

    @Test func respectsTheTimeWindow() {
        let candidates = [candidate("a", 0), candidate("b", 31)]
        #expect(Grouper.groups(candidates, timeWindow: 30, threshold: 0.5) { _, _ in 0 }.isEmpty)
        #expect(Grouper.groups(candidates, timeWindow: 60, threshold: 0.5) { _, _ in 0 } == [["a", "b"]])
    }

    @Test func chainsARunOfShots() {
        // a-b and b-c are similar, a-c is not: still one group.
        let candidates = [candidate("a", 0), candidate("b", 10), candidate("c", 20)]
        let groups = Grouper.groups(candidates, timeWindow: 30, threshold: 0.5) { x, y in
            Set([x, y]) == ["a", "c"] ? 0.9 : 0.2
        }
        #expect(groups == [["a", "b", "c"]])
    }

    @Test func groupsBurstsEvenWhenTheyLookDifferent() {
        let candidates = [candidate("a", 0, burst: "B1"), candidate("b", 1, burst: "B1")]
        #expect(Grouper.groups(candidates, timeWindow: 30, threshold: 0.5) { _, _ in 1.5 } == [["a", "b"]])
    }

    @Test func groupKeyIgnoresOrder() {
        #expect(Grouper.key(for: ["b", "a"]) == Grouper.key(for: ["a", "b"]))
    }
}

// MARK: - On-device analysis

struct ImageAnalyzerTests {
    @Test func boatPhotosAreNearDuplicates() async throws {
        let a = try await ImageAnalyzer.measure(fixture("boatA"))
        let b = try await ImageAnalyzer.measure(fixture("boatB"))
        let distance = try #require(a.featurePrint.distance(to: b.featurePrint))
        #expect(distance < 0.3)
    }

    @Test func motionBlurLowersSharpness() throws {
        let sharp = ImageAnalyzer.sharpness(try fixture("boatB"))
        let blurred = ImageAnalyzer.sharpness(try fixture("boatB_blur"))
        #expect(sharp > blurred * 1.5)
    }

    @Test func producesJPEGWithinWorkingSize() async throws {
        let measurement = try await ImageAnalyzer.measure(fixture("boatA"))
        let image = try #require(ImageAnalyzer.cgImage(from: measurement.jpeg))
        #expect(max(image.width, image.height) <= Int(ImageAnalyzer.workingSize))
    }
}

// MARK: - Model answers

struct JudgePromptTests {
    @Test func parsesAVerdict() throws {
        let verdict = try JudgePrompt.parse(
            #"{"same_scene": true, "best": 2, "blurry": [1, 7], "reason": "Sharpest."}"#, imageCount: 3
        )
        #expect(verdict == Verdict(sameScene: true, best: 2, blurry: [1], reason: "Sharpest."))
    }

    @Test func toleratesACodeFence() throws {
        let text = "```json\n{\"same_scene\": false, \"best\": 1, \"blurry\": [], \"reason\": \"x\"}\n```"
        #expect(try JudgePrompt.parse(text, imageCount: 2).best == 1)
    }

    @Test func rejectsAnOutOfRangeChoice() {
        #expect(throws: JudgeError.self) {
            try JudgePrompt.parse(#"{"same_scene": true, "best": 4, "blurry": [], "reason": ""}"#, imageCount: 3)
        }
    }

    @Test func appleJudgePicksTheSharpest() async throws {
        let verdict = try await AppleSharpnessJudge().judge(JudgeInput(images: [], relativeSharpness: [40, 100, 85]))
        #expect(verdict.best == 2)
        #expect(verdict.blurry == [1])
    }
}

// MARK: - Live check against the local Qwen server (skipped when it isn't running)

struct QwenLiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["QWEN_LIVE"] == "1"))
    func qwenAvoidsTheBlurredBoat() async throws {
        let judge = try QwenJudge(baseURL: AppSettings.defaultQwenURL)
        let images = try ["boatB_blur", "boatA", "boatB"].map { name -> Data in
            try #require(ImageAnalyzer.jpegData(try fixture(name), maxSide: 1024, quality: 0.82))
        }
        let sharpness = try ["boatB_blur", "boatA", "boatB"].map { ImageAnalyzer.sharpness(try fixture($0)) }
        let top = sharpness.max()!
        let verdict = try await judge.judge(JudgeInput(images: images, relativeSharpness: sharpness.map { Int($0 / top * 100) }))
        #expect(verdict.sameScene)
        #expect(verdict.best != 1)
        #expect(verdict.blurry.contains(1))
    }
}

// MARK: - Decisions

@MainActor
struct DecisionTests {
    let session: DedupeSession
    let group: PhotoGroup

    init() {
        let suite = "DecisionTests-\(UUID().uuidString)"
        let storeURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).json")
        session = DedupeSession(settings: AppSettings(defaults: UserDefaults(suiteName: suite)!), store: ReviewStore(url: storeURL))
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let photos = ["a", "b", "c"].enumerated().map { index, id in
            PhotoItem(id: id, creationDate: date.addingTimeInterval(Double(index)), burstIdentifier: nil,
                      isFavorite: id == "c", pixelWidth: 4, pixelHeight: 3)
        }
        group = PhotoGroup(photos: photos, sharpness: ["a": 1, "b": 2, "c": 3])
    }

    @Test func clickKeepsOnlyThatPhoto() {
        session.keep("b", in: group)
        #expect(group.keeperIDs == ["b"])
        #expect(group.markedForDeletion == ["a", "c"])
        session.keep("a", in: group)
        #expect(group.markedForDeletion == ["b", "c"])
        session.keep("a", in: group)
        #expect(group.decision == .undecided)
    }

    @Test func commandClickKeepsSeveral() {
        session.keep("a", in: group)
        session.toggleKeep("c", in: group)
        #expect(group.orderedKeeperIDs == ["a", "c"])
        #expect(group.markedForDeletion == ["b"])
        session.toggleKeep("a", in: group)
        session.toggleKeep("c", in: group)
        #expect(group.decision == .undecided)
    }

    @Test func deleteAllMarksEveryPhoto() {
        session.keep("a", in: group)
        session.deleteAll(group)
        #expect(group.keeperIDs.isEmpty)
        #expect(group.markedForDeletion == ["a", "b", "c"])
        session.deleteAll(group)
        #expect(group.decision == .undecided)
    }
}

struct DeletionRecordTests {
    @Test func readsTheSingleKeeperFormatOfVersion01() throws {
        let json = #"{"date": "2026-12-06T12:00:00Z", "keeperID": "k", "deletedIDs": ["x"], "dryRun": false}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let record = try decoder.decode(DeletionRecord.self, from: Data(json.utf8))
        #expect(record.keeperIDs == ["k"])
        let roundTrip = try decoder.decode(DeletionRecord.self, from: JSONEncoder.iso8601.encode(record))
        #expect(roundTrip.keeperIDs == ["k"])
    }

    @Test func stateSavedBeforeIgnoreExistedStillLoads() throws {
        let json = #"{"cursor": "2026-12-01T08:00:00Z", "reachedEnd": false, "dismissedGroups": ["g1"], "verdicts": {}, "batches": [], "deletions": []}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let state = try decoder.decode(ReviewState.self, from: Data(json.utf8))
        #expect(state.cursor != nil)
        #expect(state.dismissedGroups == ["g1"])
        #expect(state.ignoredGroups.isEmpty)
    }
}

private extension JSONEncoder {
    static var iso8601: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}
