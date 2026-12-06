import AppKit
import Foundation
import Observation
import Photos

/// Runs a batch: fetch photos, analyse them on-device, group near-duplicates, ask the models, and apply your choices.
@MainActor
@Observable
final class DedupeSession {
    enum Phase: Equatable {
        case idle
        case fetching
        case analysing(done: Int, total: Int)
        case ready
    }

    enum Filter: Hashable {
        case all, toReview, marked, dismissed, ignored
    }

    struct Progress: Equatable {
        var done: Int
        var total: Int
    }

    // MARK: State shown in the UI

    private(set) var phase: Phase = .idle
    /// Model progress for the current batch; nil when no model is working.
    private(set) var judging: Progress?
    private(set) var groups: [PhotoGroup] = []
    /// Groups marked "Not duplicates" in this batch.
    private(set) var dismissed: [PhotoGroup] = []
    /// Groups you chose to ignore (keep every photo) in this batch.
    private(set) var ignored: [PhotoGroup] = []
    /// Every group of this batch, including the ones set aside.
    var allGroups: [PhotoGroup] { groups + dismissed + ignored }
    private(set) var history: [BatchRecord] = []
    private(set) var currentBatchID: UUID?
    /// Thumbnails of grouped photos, by photo id.
    private(set) var images: [String: NSImage] = [:]
    var filter: Filter = .all
    var focusedGroupID: String?
    /// Set when keyboard navigation should bring a group into view. Clicks never scroll the list.
    private(set) var scrollRequest: ScrollRequest?
    struct ScrollRequest: Equatable {
        let groupID: String
        let token = UUID()
    }
    var focusedPhotoID: String?
    var previewPhotoID: String?
    var errorMessage: String?
    /// Non-blocking information, shown as a banner.
    var notice: String?

    // MARK: Dependencies

    let settings: AppSettings
    let library = PhotoLibraryService()
    @ObservationIgnored private let store: ReviewStore
    @ObservationIgnored private var items: [PhotoItem] = []
    @ObservationIgnored private var measurements: [String: PhotoMeasurement] = [:]
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var judgingTask: Task<Void, Never>?
    @ObservationIgnored private var regroupTask: Task<Void, Never>?

    /// Photos shared between consecutive batches, so a run of shots at a batch boundary isn't split.
    static let batchOverlap = 20

    init(settings: AppSettings, store: ReviewStore = ReviewStore()) {
        self.settings = settings
        self.store = store
        self.history = store.state.batches
    }

    // MARK: Derived values

    var isAnalysing: Bool {
        switch phase {
        case .fetching, .analysing: true
        default: false
        }
    }

    var isBusy: Bool { isAnalysing || judging != nil }

    var visibleGroups: [PhotoGroup] {
        switch filter {
        case .all: groups
        case .toReview: groups.filter { !$0.isDecided }
        case .marked: groups.filter { $0.isDecided }
        case .dismissed: dismissed
        case .ignored: ignored
        }
    }

    /// Groups with at least one photo marked for deletion.
    var markedGroups: [PhotoGroup] { groups.filter { !$0.markedForDeletion.isEmpty } }
    /// Marked photos that are favourites; shown as a warning before deleting.
    var markedFavouriteCount: Int {
        markedGroups.reduce(0) { total, group in
            let marked = Set(group.markedForDeletion)
            return total + group.photos.filter { marked.contains($0.id) && $0.isFavorite }.count
        }
    }
    var markedCount: Int { groups.reduce(0) { $0 + $1.markedForDeletion.count } }
    var reachedEnd: Bool { store.state.reachedEnd }
    var nextBatchStartsBefore: Date? { store.state.cursor }

    /// The photo the models (or, failing that, sharpness) suggest keeping.
    func suggestedKeeper(for group: PhotoGroup) -> String {
        for judge in settings.activeJudges {
            if let verdict = group.verdicts[judge]?.verdict { return verdict.bestID }
        }
        return group.sharpestID
    }

    /// How often the two compared models picked the same photo.
    var agreement: (agree: Int, total: Int)? {
        let judges = settings.activeJudges
        guard judges.count == 2 else { return nil }
        var agree = 0, total = 0
        for group in allGroups {
            guard let a = group.verdicts[judges[0]]?.verdict, let b = group.verdicts[judges[1]]?.verdict else { continue }
            total += 1
            if a.bestID == b.bestID { agree += 1 }
        }
        return (agree, total)
    }

    // MARK: Batch

    func analyseNextBatch() {
        guard !isAnalysing else { return }
        cancelAll()
        clearBatch()
        analysisTask = Task { await runBatch() }
    }

    func cancelAll() {
        analysisTask?.cancel()
        judgingTask?.cancel()
        regroupTask?.cancel()
        judging = nil
        if isAnalysing { phase = groups.isEmpty ? .idle : .ready }
    }

    func resetProgress() {
        store.update {
            $0.cursor = nil
            $0.reachedEnd = false
        }
        notice = "The next batch starts again at your newest photo."
    }

    private func clearBatch() {
        groups = []
        dismissed = []
        ignored = []
        images = [:]
        items = []
        measurements = [:]
        focusedGroupID = nil
        focusedPhotoID = nil
        filter = .all
        errorMessage = nil
        notice = nil
        currentBatchID = nil
    }

    private func runBatch() async {
        do {
            phase = .fetching
            try await library.requestAccess()

            let scope = settings.albumID ?? "library"
            if store.state.cursorScope != scope {
                store.update {
                    $0.cursor = nil
                    $0.cursorScope = scope
                    $0.reachedEnd = false
                }
            }
            if store.state.reachedEnd {
                phase = .idle
                notice = "You've reached your oldest photo. Use “Start again from newest” in Settings to go round again."
                return
            }

            let query = PhotoLibraryService.BatchQuery(
                limit: max(2, settings.batchSize),
                before: store.state.cursor,
                albumID: settings.albumID,
                includeScreenshots: settings.includeScreenshots
            )
            let library = self.library
            let batch = await Task.detached { library.fetchBatch(query) }.value
            try Task.checkCancellation()
            guard !batch.isEmpty else {
                store.update { $0.reachedEnd = true }
                phase = .idle
                notice = "No more photos to analyse."
                return
            }

            items = batch
            phase = .analysing(done: 0, total: batch.count)
            measurements = try await measure(batch)

            // Move the cursor so the next batch overlaps this one's oldest photos.
            let isLast = batch.count < query.limit
            let cursorIndex = isLast || batch.count <= 2 * Self.batchOverlap
                ? batch.count - 1
                : batch.count - 1 - Self.batchOverlap
            let record = BatchRecord(
                number: (store.state.batches.last?.number ?? 0) + 1,
                analysedAt: .now,
                newest: batch.first?.creationDate,
                oldest: batch.last?.creationDate,
                photoCount: batch.count,
                groupCount: 0,
                deletedCount: 0
            )
            store.update {
                $0.cursor = batch[cursorIndex].creationDate
                $0.reachedEnd = isLast
                $0.batches.append(record)
            }
            currentBatchID = record.id
            history = store.state.batches

            phase = .ready
            regroup()
        } catch is CancellationError {
            phase = groups.isEmpty ? .idle : .ready
        } catch {
            errorMessage = error.localizedDescription
            phase = .idle
        }
    }

    /// Fetches and analyses every photo, a few at a time.
    private func measure(_ batch: [PhotoItem]) async throws -> [String: PhotoMeasurement] {
        let library = self.library
        let size = ImageAnalyzer.workingSize
        var results: [String: PhotoMeasurement] = [:]
        var done = 0
        var failed = 0
        try await withThrowingTaskGroup(of: (String, PhotoMeasurement?).self) { group in
            var iterator = batch.makeIterator()
            func addNext() {
                guard let item = iterator.next() else { return }
                group.addTask {
                    guard let image = await library.image(for: item.id, maxPixel: size) else { return (item.id, nil) }
                    return (item.id, try? await ImageAnalyzer.measure(image))
                }
            }
            for _ in 0..<6 { addNext() }
            while let (id, measurement) = try await group.next() {
                try Task.checkCancellation()
                if let measurement { results[id] = measurement } else { failed += 1 }
                done += 1
                phase = .analysing(done: done, total: batch.count)
                addNext()
            }
        }
        if failed > 0 {
            notice = "\(failed) photo\(failed == 1 ? "" : "s") could not be loaded (for example, not downloaded from iCloud) and \(failed == 1 ? "was" : "were") skipped."
        }
        return results
    }

    // MARK: Grouping

    /// Debounced regroup, for when the time window or similarity changes.
    func scheduleRegroup() {
        guard phase == .ready else { return }
        regroupTask?.cancel()
        regroupTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            regroup()
        }
    }

    /// Builds the groups from the measured photos, keeping decisions for groups that didn't change.
    func regroup() {
        guard !measurements.isEmpty else { return }
        let measurements = self.measurements
        let candidates = items.filter { measurements[$0.id] != nil }
            .map { Grouper.Candidate(id: $0.id, date: $0.creationDate, burstID: $0.burstIdentifier) }
        let idGroups = Grouper.groups(
            candidates, timeWindow: settings.timeWindow, threshold: settings.similarityThreshold
        ) { a, b in
            guard let ma = measurements[a], let mb = measurements[b] else { return nil }
            return ma.featurePrint.distance(to: mb.featurePrint)
        }

        let itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let existing = Dictionary(allGroups.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        var newGroups: [PhotoGroup] = []
        var newDismissed: [PhotoGroup] = []
        var newIgnored: [PhotoGroup] = []
        for ids in idGroups {
            let key = Grouper.key(for: ids)
            let group = existing[key] ?? PhotoGroup(
                photos: ids.compactMap { itemsByID[$0] },
                sharpness: Dictionary(ids.map { ($0, measurements[$0]?.sharpness ?? 0) }, uniquingKeysWith: { a, _ in a })
            )
            for judge in JudgeKind.allCases where group.verdicts[judge]?.verdict == nil {
                if let cached = store.state.verdicts[ReviewStore.verdictKey(judge, key)] {
                    group.verdicts[judge] = .done(cached)
                }
            }
            if store.state.dismissedGroups.contains(key) {
                newDismissed.append(group)
            } else if store.state.ignoredGroups.contains(key) {
                newIgnored.append(group)
            } else {
                newGroups.append(group)
            }
        }
        for (index, group) in (newGroups + newDismissed + newIgnored).enumerated() { group.number = index + 1 }
        groups = newGroups
        dismissed = newDismissed
        ignored = newIgnored

        for group in allGroups {
            for photo in group.photos where images[photo.id] == nil {
                if let jpeg = measurements[photo.id]?.jpeg { images[photo.id] = NSImage(data: jpeg) }
            }
        }
        if let focusedGroupID, !groups.contains(where: { $0.id == focusedGroupID }) {
            self.focusedGroupID = nil
            focusedPhotoID = nil
        }
        updateCurrentBatch { $0.groupCount = newGroups.count + newDismissed.count + newIgnored.count }
        startJudging()
    }

    // MARK: Models

    /// Asks the active models about every group that has no answer yet. Restart after changing models.
    func startJudging() {
        judgingTask?.cancel()
        judging = nil
        let kinds = settings.activeJudges
        let pending = groups.filter { group in kinds.contains { group.verdicts[$0]?.verdict == nil } }
        guard !pending.isEmpty else { return }

        var judges: [JudgeKind: any PhotoJudge] = [:]
        for kind in kinds {
            do {
                judges[kind] = try makeJudge(kind)
            } catch {
                for group in pending where group.verdicts[kind]?.verdict == nil {
                    group.verdicts[kind] = .failed(error.localizedDescription)
                }
                notice = "\(kind.displayName): \(error.localizedDescription)"
            }
        }
        guard !judges.isEmpty else { return }

        // Count the whole batch, so groups answered earlier (cached) show as already processed.
        let total = groups.count
        let alreadyDone = total - pending.count
        judging = Progress(done: alreadyDone, total: total)
        judgingTask = Task {
            var failuresInARow: [JudgeKind: Int] = [:]
            for (index, group) in pending.enumerated() {
                if Task.isCancelled { break }
                let photos = group.photosForModels
                let input = JudgeInput(
                    images: photos.compactMap { measurements[$0.id]?.jpeg },
                    relativeSharpness: photos.map { group.relativeSharpness[$0.id] ?? 0 }
                )
                guard input.images.count == photos.count else {
                    judging = Progress(done: alreadyDone + index + 1, total: total)
                    continue
                }

                await withTaskGroup(of: (JudgeKind, Result<Verdict, any Error>).self) { taskGroup in
                    for (kind, judge) in judges
                    where group.verdicts[kind]?.verdict == nil && failuresInARow[kind, default: 0] < 3 {
                        group.verdicts[kind] = .running
                        taskGroup.addTask {
                            do { return (kind, .success(try await judge.judge(input))) }
                            catch { return (kind, .failure(error)) }
                        }
                    }
                    for await (kind, result) in taskGroup {
                        switch result {
                        case .success(let verdict):
                            let resolved = Self.resolve(verdict, photos: photos)
                            group.verdicts[kind] = .done(resolved)
                            store.update { $0.verdicts[ReviewStore.verdictKey(kind, group.key)] = resolved }
                            failuresInARow[kind] = 0
                        case .failure(let error):
                            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                                group.verdicts[kind] = .pending
                                continue
                            }
                            group.verdicts[kind] = .failed(error.localizedDescription)
                            failuresInARow[kind, default: 0] += 1
                            if failuresInARow[kind] == 3 {
                                notice = "\(kind.displayName) failed three times in a row, so it was stopped for this batch. "
                                    + "Suggestions fall back to measured sharpness. Last error: \(error.localizedDescription)"
                            }
                        }
                    }
                }
                judging = Progress(done: alreadyDone + index + 1, total: total)
            }
            if !Task.isCancelled { judging = nil }
        }
    }

    private func makeJudge(_ kind: JudgeKind) throws -> any PhotoJudge {
        switch kind {
        case .qwen:
            return try QwenJudge(baseURL: settings.qwenBaseURL)
        case .claudeSonnet5, .claudeSonnet55:
            return try ClaudeJudge(model: kind.claudeModelID!, apiKey: Keychain.read(Keychain.claudeAccount))
        case .appleSharpness:
            return AppleSharpnessJudge()
        }
    }

    static func resolve(_ verdict: Verdict, photos: [PhotoItem]) -> ResolvedVerdict {
        ResolvedVerdict(
            sameScene: verdict.sameScene,
            bestID: photos[verdict.best - 1].id,
            blurryIDs: verdict.blurry.map { photos[$0 - 1].id },
            reason: verdict.reason
        )
    }

    // MARK: Decisions

    /// Click: keep only this photo and mark the rest. Clicking the only keeper again undoes the decision.
    func keep(_ photoID: String, in group: PhotoGroup) {
        group.decision = group.decision == .keep([photoID]) ? .undecided : .keep([photoID])
    }

    /// ⌘-click: add this photo to the photos you keep, or take it out again. Removing the last keeper undoes the
    /// decision.
    func toggleKeep(_ photoID: String, in group: PhotoGroup) {
        var keep = group.keeperIDs
        if keep.contains(photoID) { keep.remove(photoID) } else { keep.insert(photoID) }
        group.decision = keep.isEmpty ? .undecided : .keep(keep)
    }

    /// "Delete Both" / "Delete All": mark every photo of the group. Choosing it again undoes it.
    func deleteAll(_ group: PhotoGroup) {
        group.decision = group.decision == .deleteAll ? .undecided : .deleteAll
    }

    func clearDecision(_ group: PhotoGroup) {
        group.decision = .undecided
    }

    /// "Not duplicates": hide the group, now and in later batches.
    func dismiss(_ group: PhotoGroup) {
        setAside(group) {
            dismissed.append(group)
            store.update { $0.dismissedGroups.insert(group.key) }
        }
    }

    /// "Ignore": these are near-duplicates, but keep every photo. Hides the group, now and in later batches.
    func ignore(_ group: PhotoGroup) {
        setAside(group) {
            ignored.append(group)
            store.update { $0.ignoredGroups.insert(group.key) }
        }
    }

    private func setAside(_ group: PhotoGroup, into list: () -> Void) {
        guard groups.contains(where: { $0.id == group.id }) else { return }
        let index = visibleGroups.firstIndex { $0.id == group.id }
        group.decision = .undecided
        groups.removeAll { $0.id == group.id }
        list()
        // Hand focus to the group that slides into its place, so the list stays where it was.
        if focusedGroupID == group.id {
            let remaining = visibleGroups
            if let index, !remaining.isEmpty {
                let next = remaining[min(index, remaining.count - 1)]
                focusedGroupID = next.id
                focusedPhotoID = next.orderedKeeperIDs.first ?? suggestedKeeper(for: next)
            } else {
                focusedGroupID = nil
            }
        }
    }

    /// Brings a group marked "Not duplicates" or ignored back for review.
    func restore(_ group: PhotoGroup) {
        dismissed.removeAll { $0.id == group.id }
        ignored.removeAll { $0.id == group.id }
        groups.append(group)
        groups.sort { $0.number < $1.number }
        store.update {
            $0.dismissedGroups.remove(group.key)
            $0.ignoredGroups.remove(group.key)
        }
    }

    /// Discards every mark in this batch.
    func discardMarks() {
        for group in groups { group.decision = .undecided }
    }

    /// Moves all marked photos to Recently Deleted (or, in dry-run mode, only pretends to). Returns a summary.
    func applyMarked() async -> String {
        let resolved = markedGroups
        let resolutions = resolved.map { group in
            PhotoLibraryService.Resolution(keeperIDs: group.orderedKeeperIDs, deleteIDs: group.markedForDeletion)
        }
        let count = resolutions.reduce(0) { $0 + $1.deleteIDs.count }
        guard count > 0 else { return "Nothing is marked." }
        let dryRun = settings.dryRun

        if !dryRun {
            do {
                try await library.apply(resolutions, transferMetadata: settings.transferMetadata)
            } catch let error as PHPhotosError where error.code == .userCancelled {
                return "Nothing was deleted: the request was cancelled."
            } catch {
                return "Nothing was deleted: \(error.localizedDescription)"
            }
        }

        store.update { state in
            for resolution in resolutions {
                state.deletions.append(DeletionRecord(
                    date: .now, keeperIDs: resolution.keeperIDs, deletedIDs: resolution.deleteIDs, dryRun: dryRun
                ))
            }
        }
        if !dryRun { updateCurrentBatch { $0.deletedCount += count } }
        let resolvedIDs = Set(resolved.map(\.id))
        groups.removeAll { resolvedIDs.contains($0.id) }
        if let focusedGroupID, resolvedIDs.contains(focusedGroupID) { self.focusedGroupID = groups.first?.id }

        let photos = count == 1 ? "1 photo" : "\(count) photos"
        return dryRun
            ? "Dry run: \(photos) would have been moved to Recently Deleted. Nothing was deleted."
            : "Moved \(photos) to Recently Deleted. You can restore them in Photos for 30 days."
    }

    private func updateCurrentBatch(_ change: @escaping (inout BatchRecord) -> Void) {
        guard let currentBatchID else { return }
        store.update { state in
            if let index = state.batches.firstIndex(where: { $0.id == currentBatchID }) { change(&state.batches[index]) }
        }
        history = store.state.batches
    }

    // MARK: Keyboard focus

    func moveGroupFocus(by delta: Int) {
        let list = visibleGroups
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == focusedGroupID } ?? (delta > 0 ? -1 : list.count)
        let next = list[min(max(current + delta, 0), list.count - 1)]
        focusGroup(next)
    }

    private func focusGroup(_ group: PhotoGroup) {
        focusedGroupID = group.id
        focusedPhotoID = group.orderedKeeperIDs.first ?? suggestedKeeper(for: group)
        scrollRequest = ScrollRequest(groupID: group.id)
    }

    func movePhotoFocus(by delta: Int) {
        guard let group = focusedGroup else { return moveGroupFocus(by: 1) }
        let ids = group.photos.map(\.id)
        let current = ids.firstIndex { $0 == focusedPhotoID } ?? 0
        focusedPhotoID = ids[min(max(current + delta, 0), ids.count - 1)]
    }

    var focusedGroup: PhotoGroup? {
        allGroups.first { $0.id == focusedGroupID }
    }

    /// Return: keep only the focused photo and move on to the next group.
    func keepFocused() {
        guard let group = focusedGroup, let photoID = focusedPhotoID else { return moveGroupFocus(by: 1) }
        group.decision = .keep([photoID])
        moveGroupFocus(by: 1)
    }

    /// ⌘Return: add the focused photo to the photos you keep (or take it out), staying on this group.
    func toggleKeepFocused() {
        guard let group = focusedGroup, let photoID = focusedPhotoID else { return }
        toggleKeep(photoID, in: group)
    }

    /// D: mark every photo of the focused group and move on.
    func deleteAllFocused() {
        guard let group = focusedGroup, groups.contains(where: { $0.id == group.id }) else { return }
        group.decision = .deleteAll
        moveGroupFocus(by: 1)
    }

    func dismissFocused() {
        guard let group = focusedGroup, groups.contains(where: { $0.id == group.id }) else { return }
        dismiss(group)
        if let next = focusedGroup { focusGroup(next) }
    }

    func ignoreFocused() {
        guard let group = focusedGroup, groups.contains(where: { $0.id == group.id }) else { return }
        ignore(group)
        if let next = focusedGroup { focusGroup(next) }
    }
}
