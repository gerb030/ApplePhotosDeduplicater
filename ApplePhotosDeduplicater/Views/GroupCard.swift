import SwiftUI

struct GroupCard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DedupeSession.self) private var session
    let group: PhotoGroup

    private var isDismissed: Bool { session.dismissed.contains { $0.id == group.id } }
    private var isIgnored: Bool { session.ignored.contains { $0.id == group.id } }
    private var isFocused: Bool { session.focusedGroupID == group.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(group.photos) { photo in
                        PhotoTile(group: group, photo: photo)
                    }
                }
                .padding(2)
            }
            verdicts
        }
        .padding(16)
        .background(.background.secondary, in: .rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isFocused ? Color.accentColor : Color.primary.opacity(0.06), lineWidth: isFocused ? 2 : 1)
        }
        .opacity(isDismissed || isIgnored ? 0.75 : 1)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Group \(group.number)")
                .font(.headline)
            Text(details)
                .foregroundStyle(.secondary)
            if let badge = decisionBadge {
                Label(badge, systemImage: "trash")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.red.opacity(0.12), in: .capsule)
                    .foregroundStyle(.red)
            }
            Spacer()
            if isDismissed {
                Button("These Are Duplicates") { session.restore(group) }
            } else if isIgnored {
                Button("Review Again") { session.restore(group) }
                    .help("Bring this group back so you can choose photos to delete")
            } else {
                if group.isDecided {
                    Button("Clear") { session.clearDecision(group) }
                        .help("Undo your choice for this group")
                } else {
                    Button("Keep Suggested") {
                        session.keep(session.suggestedKeeper(for: group), in: group)
                    }
                    .help("Keep the photo marked with a star and mark the rest for deletion")
                }
                Button(group.photos.count == 2 ? "Delete Both" : "Delete All \(group.photos.count)") {
                    session.deleteAll(group)
                }
                .help("Mark every photo in this group for deletion (D)")
                .disabled(group.decision == .deleteAll)
                Button("Ignore") { session.ignore(group) }
                    .help("Keep every photo in this group and hide it, now and in later batches (I)")
                Button("Not Duplicates") { session.dismiss(group) }
                    .help("Hide this group, now and in later batches (N)")
            }
        }
        .controlSize(.small)
    }

    private var decisionBadge: String? {
        switch group.decision {
        case .undecided:
            return nil
        case .deleteAll:
            return group.photos.count == 2 ? "Both marked" : "All \(group.photos.count) marked"
        case .keep(let keep):
            let marked = group.markedForDeletion.count
            if marked == 0 { return nil }
            return keep.count > 1 ? "Keeping \(keep.count) · \(marked) marked" : "\(marked) marked"
        }
    }

    private var details: String {
        let span = group.timeSpan
        let spanText = span < 1 ? "within a second" : "\(Int(span.rounded())) s apart"
        let date = group.photos.first?.creationDate.formatted(date: .abbreviated, time: .shortened) ?? ""
        return "\(group.photos.count) photos · \(spanText) · \(date)"
    }

    @ViewBuilder
    private var verdicts: some View {
        let judges = settings.activeJudges
        VStack(alignment: .leading, spacing: 5) {
            ForEach(judges) { judge in
                VerdictLine(judge: judge, state: group.verdicts[judge] ?? .pending, group: group)
            }
            if judges.count == 2,
               let a = group.verdicts[judges[0]]?.verdict, let b = group.verdicts[judges[1]]?.verdict {
                Label(a.bestID == b.bestID ? "Both models agree" : "The models disagree",
                      systemImage: a.bestID == b.bestID ? "equal.circle" : "notequal.circle")
                    .font(.caption)
                    .foregroundStyle(a.bestID == b.bestID ? Color.green : Color.orange)
            }
        }
    }
}

private struct VerdictLine: View {
    let judge: JudgeKind
    let state: VerdictState
    let group: PhotoGroup

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: judge.symbol)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(judge.shortName)
                .fontWeight(.medium)
            switch state {
            case .pending:
                Text("Waiting…").foregroundStyle(.tertiary)
            case .running:
                ProgressView().controlSize(.mini)
                Text("Looking at the photos…").foregroundStyle(.secondary)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).foregroundStyle(.secondary).lineLimit(2)
            case .done(let verdict):
                let index = (group.photos.firstIndex { $0.id == verdict.bestID } ?? 0) + 1
                Text("keep #\(index)")
                    .monospacedDigit()
                    .foregroundStyle(.yellow)
                Text("— \(verdict.reason)")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                if !verdict.sameScene {
                    Text("Thinks these are different scenes")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(.orange.opacity(0.15), in: .capsule)
                        .foregroundStyle(.orange)
                }
            }
        }
        .font(.callout)
    }
}
