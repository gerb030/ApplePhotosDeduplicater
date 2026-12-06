import SwiftUI

struct GroupListView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DedupeSession.self) private var session
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let notice = session.notice {
                NoticeBanner(text: notice) { session.notice = nil }
            }
            content
        }
        .background(.background)
    }

    @ViewBuilder
    private var content: some View {
        let groups = session.visibleGroups
        if groups.isEmpty {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(groups) { group in
                            GroupCard(group: group)
                                .id(group.id)
                        }
                    }
                    .padding(20)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(.downArrow) { session.moveGroupFocus(by: 1); return .handled }
                .onKeyPress(.upArrow) { session.moveGroupFocus(by: -1); return .handled }
                .onKeyPress(.rightArrow) { session.movePhotoFocus(by: 1); return .handled }
                .onKeyPress(.leftArrow) { session.movePhotoFocus(by: -1); return .handled }
                .onKeyPress(keys: [.return]) { press in
                    if press.modifiers.contains(.command) { session.toggleKeepFocused() } else { session.keepFocused() }
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "dD")) { _ in
                    session.deleteAllFocused()
                    return .handled
                }
                .onKeyPress(.space) {
                    session.previewPhotoID = session.focusedPhotoID
                    return session.focusedPhotoID == nil ? .ignored : .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "nN")) { _ in
                    session.dismissFocused()
                    return .handled
                }
                .onKeyPress(characters: CharacterSet(charactersIn: "iI")) { _ in
                    session.ignoreFocused()
                    return .handled
                }
                .onChange(of: session.scrollRequest) { _, request in
                    guard let request else { return }
                    withAnimation(.snappy) { proxy.scrollTo(request.groupID, anchor: .center) }
                }
                .onAppear { listFocused = true }
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch session.phase {
        case .fetching:
            ProgressView("Reading your Photos library…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .analysing(let done, let total):
            VStack(spacing: 14) {
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .frame(width: 280)
                Text("Analysing \(done) of \(total) photos")
                    .font(.headline)
                Text("Comparing photos on this Mac. Groups appear when analysis is done.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready where session.filter == .all:
            ContentUnavailableView {
                Label("No Near-Duplicates Left", systemImage: "checkmark.seal")
            } description: {
                Text("Nothing in this batch is left to review. Analyse the next \(settings.batchSize) photos to continue.")
            } actions: {
                Button("Analyse Next Batch") { session.analyseNextBatch() }
                    .buttonStyle(.borderedProminent)
            }
        case .ready:
            ContentUnavailableView("No Groups Here", systemImage: "line.3.horizontal.decrease.circle",
                                   description: Text("No groups in this batch match this filter."))
        case .idle:
            ContentUnavailableView {
                Label("Find Near-Duplicate Photos", systemImage: "photo.stack")
            } description: {
                Text(idleDescription)
            } actions: {
                Button("Analyse \(settings.batchSize) Photos") { session.analyseNextBatch() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }

    private var idleDescription: String {
        var text = "Photos taken within \(BatchControls.format(settings.timeWindow)) of each other that look alike are grouped. "
            + "Click the one to keep; the others are marked, and nothing is deleted until you confirm."
        if let cursor = session.nextBatchStartsBefore {
            text += "\n\nThe next batch starts with photos taken before \(cursor.formatted(date: .abbreviated, time: .shortened))."
        }
        if settings.dryRun {
            text += "\n\nDry run is on: nothing will be deleted."
        }
        return text
    }
}

private struct NoticeBanner: View {
    let text: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.tint)
            Text(text)
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            Button(action: close) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.tint.opacity(0.08))
        .overlay(alignment: .bottom) { Divider() }
    }
}
