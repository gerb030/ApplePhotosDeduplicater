import SwiftUI

struct PhotoTile: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DedupeSession.self) private var session
    let group: PhotoGroup
    let photo: PhotoItem
    @State private var hovering = false

    static let height: CGFloat = 190

    private var isKeeper: Bool { group.keeperIDs.contains(photo.id) }
    private var isMarked: Bool { group.markedForDeletion.contains(photo.id) }
    private var isFocused: Bool { session.focusedPhotoID == photo.id && session.focusedGroupID == group.id }
    private var index: Int { (group.photos.firstIndex(of: photo) ?? 0) + 1 }
    private var sharpness: Int { group.relativeSharpness[photo.id] ?? 0 }

    /// Models that picked this photo.
    private var pickedBy: [JudgeKind] {
        settings.activeJudges.filter { group.verdicts[$0]?.verdict?.bestID == photo.id }
    }

    private var flaggedBlurry: Bool {
        settings.activeJudges.contains { group.verdicts[$0]?.verdict?.blurryIDs.contains(photo.id) == true }
    }

    var body: some View {
        let width = Self.height * min(max(photo.aspectRatio, 0.56), 1.8)
        ZStack {
            if let image = session.images[photo.id] {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: Self.height)
                    .clipped()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        .frame(width: width, height: Self.height)
        .saturation(isMarked ? 0.3 : 1)
        .opacity(isMarked ? 0.55 : 1)
        .overlay(alignment: .topLeading) { topBadges }
        .overlay(alignment: .bottom) { bottomBar }
        .overlay(alignment: .center) { stateBadge }
        .clipShape(.rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(borderColor, lineWidth: isKeeper || isFocused ? 3 : 1)
        }
        .shadow(color: .black.opacity(hovering ? 0.25 : 0.1), radius: hovering ? 6 : 2, y: 1)
        .scaleEffect(hovering ? 1.015 : 1)
        .animation(.snappy(duration: 0.15), value: hovering)
        .animation(.snappy(duration: 0.2), value: group.decision)
        .contentShape(.rect)
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { session.previewPhotoID = photo.id }
        .onTapGesture {
            session.focusedGroupID = group.id
            session.focusedPhotoID = photo.id
            if NSEvent.modifierFlags.contains(.command) {
                session.toggleKeep(photo.id, in: group)
            } else {
                session.keep(photo.id, in: group)
            }
        }
        .contextMenu {
            Button("Keep Only This One") { session.keep(photo.id, in: group) }
            Button(isKeeper ? "Don’t Keep This One" : "Also Keep This One") { session.toggleKeep(photo.id, in: group) }
            Divider()
            Button("Preview") { session.previewPhotoID = photo.id }
        }
        .help("Click to keep only this photo. ⌘-click to keep several. Double-click to preview.")
    }

    private var borderColor: Color {
        if isKeeper { return .green }
        if isFocused { return .accentColor }
        return .primary.opacity(0.08)
    }

    private var topBadges: some View {
        HStack(spacing: 4) {
            Text("\(index)")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .frame(minWidth: 18, minHeight: 18)
                .background(.black.opacity(0.55), in: .circle)
                .foregroundStyle(.white)
            ForEach(pickedBy) { judge in
                Label(judge.shortName, systemImage: "star.fill")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.yellow, in: .capsule)
                    .foregroundStyle(.black)
            }
        }
        .padding(6)
    }

    private var bottomBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "camera.aperture")
            Gauge(value: Double(sharpness), in: 0...100) {}
                .gaugeStyle(.accessoryLinearCapacity)
                .tint(sharpness >= 80 ? .green : sharpness >= 50 ? .yellow : .red)
                .frame(width: 46)
            Text("\(sharpness)")
                .monospacedDigit()
            if flaggedBlurry {
                Text("blurry")
                    .fontWeight(.semibold)
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            if photo.isFavorite {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
            }
        }
        .font(.caption2)
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.linearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
        .help("Measured sharpness, relative to the sharpest photo in this group")
    }

    @ViewBuilder
    private var stateBadge: some View {
        if isKeeper {
            Label("Keep", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.green, in: .capsule)
                .foregroundStyle(.white)
                .transition(.scale.combined(with: .opacity))
        } else if isMarked {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 30))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .transition(.scale.combined(with: .opacity))
        }
    }
}
