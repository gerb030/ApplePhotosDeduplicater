import SwiftUI

struct SidebarView: View {
    @Environment(DedupeSession.self) private var session

    var body: some View {
        @Bindable var session = session
        List(selection: $session.filter) {
            Section("Current Batch") {
                row("All Groups", "square.stack.3d.up", session.groups.count, .all)
                row("To Review", "circle.dashed", session.groups.filter { !$0.isDecided }.count, .toReview)
                row("Decided", "checkmark.circle", session.groups.filter(\.isDecided).count, .marked)
                row("Not Duplicates", "xmark.circle", session.dismissed.count, .dismissed)
                row("Ignored", "eye.slash", session.ignored.count, .ignored)
            }
            Section("History") {
                if session.history.isEmpty {
                    Text("No batches yet")
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(session.history.reversed()) { batch in
                        BatchRow(batch: batch, isCurrent: batch.id == session.currentBatchID)
                            .selectionDisabled()
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ title: String, _ symbol: String, _ count: Int, _ filter: DedupeSession.Filter) -> some View {
        Label(title, systemImage: symbol)
            .badge(count)
            .tag(filter)
    }
}

private struct BatchRow: View {
    let batch: BatchRecord
    let isCurrent: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Batch \(batch.number)")
                    .fontWeight(isCurrent ? .semibold : .regular)
                if isCurrent {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 6))
                        .foregroundStyle(.tint)
                }
            }
            Text(dateRange)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(batch.photoCount) photos · \(batch.groupCount) groups · \(batch.deletedCount) deleted")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }

    private var dateRange: String {
        guard let newest = batch.newest, let oldest = batch.oldest else { return "" }
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        let a = oldest.formatted(style), b = newest.formatted(style)
        return a == b ? a : "\(a) – \(b)"
    }
}
