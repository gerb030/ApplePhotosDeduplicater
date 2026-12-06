import SwiftUI

/// Large view of one photo, to check sharpness up close. Arrow keys step through the group.
struct PreviewView: View {
    @Environment(DedupeSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State var photoID: String
    @State private var image: NSImage?

    private var group: PhotoGroup? {
        (session.groups + session.dismissed).first { $0.photos.contains { $0.id == photoID } }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let image = image ?? session.images[photoID] {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                }
                if image == nil {
                    ProgressView().controlSize(.small).tint(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(12)
                }
            }
            HStack {
                if let group, let index = group.photos.firstIndex(where: { $0.id == photoID }) {
                    Text("Photo \(index + 1) of \(group.photos.count) · sharpness \(group.relativeSharpness[photoID] ?? 0)")
                        .foregroundStyle(.secondary)
                    Text(group.photos[index].creationDate.formatted(date: .abbreviated, time: .standard))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Previous") { step(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Next") { step(1) }.keyboardShortcut(.rightArrow, modifiers: [])
                if let group {
                    let isKeeper = group.keeperIDs.contains(photoID)
                    Button(isKeeper ? "Don’t Keep" : "Also Keep") { session.toggleKeep(photoID, in: group) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Keep several photos of this group (⌘Return)")
                    Button("Keep Only This One") {
                        group.decision = .keep([photoID])
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .frame(minWidth: 900, idealWidth: 1200, minHeight: 650, idealHeight: 860)
        .task(id: photoID) {
            image = nil
            let id = photoID
            if let cgImage = await session.library.image(for: id, maxPixel: 2400) {
                image = NSImage(cgImage: cgImage, size: .zero)
            }
        }
    }

    private func step(_ delta: Int) {
        guard let group, let index = group.photos.firstIndex(where: { $0.id == photoID }) else { return }
        let next = index + delta
        guard group.photos.indices.contains(next) else { return }
        photoID = group.photos[next].id
        session.focusedPhotoID = photoID
    }
}
