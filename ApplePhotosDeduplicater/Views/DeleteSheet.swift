import SwiftUI

/// Final review before photos are moved to Recently Deleted.
struct DeleteSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DedupeSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var result: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let result {
                ContentUnavailableView {
                    Label(result.hasPrefix("Nothing") ? "Nothing Deleted" : "Done",
                          systemImage: result.hasPrefix("Nothing") ? "exclamationmark.circle" : "checkmark.circle")
                } description: {
                    Text(result)
                }
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            } else {
                review
            }
        }
        .padding(24)
        .frame(width: 680, height: 560)
    }

    private var review: some View {
        let count = session.markedCount
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "trash.circle.fill")
                    .font(.system(size: 40))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .red)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Move \(count) photo\(count == 1 ? "" : "s") to Recently Deleted?")
                        .font(.title2.weight(.semibold))
                    Text(explanation)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                    ForEach(session.markedGroups) { group in
                        ForEach(group.markedForDeletion, id: \.self) { id in
                            thumbnail(id)
                        }
                    }
                }
            }
            .padding(10)
            .background(.background.secondary, in: .rect(cornerRadius: 10))

            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(settings.dryRun ? "Simulate (Dry Run)" : "Move to Recently Deleted", role: .destructive) {
                    working = true
                    Task {
                        result = await session.applyMarked()
                        working = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(settings.dryRun ? .orange : .red)
                .keyboardShortcut(.defaultAction)
                .disabled(working || count == 0)
            }
        }
    }

    private var explanation: String {
        if settings.dryRun {
            return "Dry run is on, so nothing will be deleted: the app only records what it would have done. "
                + "Turn dry run off in Settings to delete for real."
        }
        var text = "You can restore them from Recently Deleted in Photos for 30 days. macOS will ask you to confirm once more."
        if settings.transferMetadata {
            text += " The photos you keep become favourites and join albums where a deleted photo was a favourite or in an album."
        }
        let favourites = session.markedFavouriteCount
        let deletedEntirely = session.markedGroups.filter { $0.decision == .deleteAll }.count
        if deletedEntirely > 0 {
            text += "\n\n\(deletedEntirely) group\(deletedEntirely == 1 ? " is" : "s are") deleted entirely."
        }
        if favourites > 0 {
            text += " \(favourites) of the photos \(favourites == 1 ? "is a favourite" : "are favourites")."
        }
        return text
    }

    @ViewBuilder
    private func thumbnail(_ id: String) -> some View {
        if let image = session.images[id] {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 92, height: 70)
                .clipShape(.rect(cornerRadius: 6))
        } else {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary).frame(width: 92, height: 70)
        }
    }
}
