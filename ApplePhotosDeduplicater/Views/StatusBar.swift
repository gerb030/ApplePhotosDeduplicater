import SwiftUI

struct StatusBar: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DedupeSession.self) private var session
    @Binding var showDeleteSheet: Bool

    var body: some View {
        VStack(spacing: 0) {
            if let judging = session.judging {
                JudgingProgress(progress: judging, models: settings.modelMenuTitle)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            bar
        }
        .animation(.snappy, value: session.judging == nil)
    }

    private var bar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: session.markedCount > 0 ? "trash" : "trash.slash")
                    .foregroundStyle(.secondary)
                Text(markedText)
                    .monospacedDigit()
                if settings.dryRun {
                    Text("DRY RUN")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.orange.opacity(0.18), in: .capsule)
                        .foregroundStyle(.orange)
                        .help("Dry run is on: nothing will be deleted. Turn it off in Settings.")
                }
            }

            Spacer()

            progress

            if let agreement = session.agreement, agreement.total > 0 {
                Label("Agree on \(agreement.agree) of \(agreement.total)", systemImage: "equal.circle")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .help("How often \(settings.activeJudges.map(\.shortName).joined(separator: " and ")) picked the same photo")
            }

            Button {
                showDeleteSheet = true
            } label: {
                Text(session.markedCount == 0 ? "Move to Recently Deleted…" : "Move \(session.markedCount) to Recently Deleted…")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(session.markedCount == 0)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var markedText: String {
        let count = session.markedCount
        let groups = session.markedGroups.count
        guard count > 0 else { return "No photos marked" }
        return "\(count) photo\(count == 1 ? "" : "s") marked in \(groups) group\(groups == 1 ? "" : "s")"
    }

    @ViewBuilder
    private var progress: some View {
        switch session.phase {
        case .fetching:
            ProgressView().controlSize(.small)
            Text("Reading library…").foregroundStyle(.secondary)
        case .analysing(let done, let total):
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .frame(width: 120)
            Text("Analysing \(done)/\(total)").foregroundStyle(.secondary).monospacedDigit()
        default:
            EmptyView()
        }
    }
}

/// The model's progress through the batch, shown above the status bar while it works.
private struct JudgingProgress: View {
    let progress: DedupeSession.Progress
    let models: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("\(models) is checking groups", systemImage: "sparkles")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(progress.done) out of \(progress.total) groups processed")
                    .monospacedDigit()
            }
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                .progressViewStyle(.linear)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
