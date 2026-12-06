import SwiftUI

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DedupeSession.self) private var session
    @State private var showDeleteSheet = false
    @State private var confirmNextBatch = false

    var body: some View {
        @Bindable var session = session
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 300)
        } detail: {
            GroupListView()
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    StatusBar(showDeleteSheet: $showDeleteSheet)
                }
        }
        .navigationTitle("Photo Deduplicater")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .sheet(isPresented: $showDeleteSheet) { DeleteSheet() }
        .sheet(item: previewBinding) { item in PreviewView(photoID: item.id) }
        .confirmationDialog(
            "You have \(session.markedCount) photos marked for deletion",
            isPresented: $confirmNextBatch
        ) {
            Button("Review and Move to Recently Deleted…") { showDeleteSheet = true }
            Button("Discard Marks and Continue", role: .destructive) {
                session.discardMarks()
                session.analyseNextBatch()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Starting the next batch clears the current one.")
        }
        .alert("Something went wrong", isPresented: errorBinding) {
            Button("OK") { session.errorMessage = nil }
        } message: {
            Text(session.errorMessage ?? "")
        }
        .onChange(of: settings.timeWindow) { session.scheduleRegroup() }
        .onChange(of: settings.similarityThreshold) { session.scheduleRegroup() }
        .onChange(of: settings.activeJudges) { session.startJudging() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        @Bindable var settings = settings
        ToolbarItem(placement: .principal) {
            BatchControls()
        }
        ToolbarItem(placement: .primaryAction) {
            ModelMenu()
        }
        ToolbarItem(placement: .primaryAction) {
            if session.isBusy {
                Button {
                    session.cancelAll()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                .help("Stop analysing (⌘.)")
            } else {
                Button {
                    if session.markedCount > 0 { confirmNextBatch = true } else { session.analyseNextBatch() }
                } label: {
                    Label(session.history.isEmpty ? "Analyse" : "Next Batch", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .help("Analyse the next \(settings.batchSize) photos (⌘R)")
            }
        }
    }

    private var subtitle: String {
        guard let batch = session.history.last(where: { $0.id == session.currentBatchID }) else {
            return session.reachedEnd ? "All photos analysed" : "Ready"
        }
        return "Batch \(batch.number) · \(session.groups.count) groups to review"
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { session.errorMessage != nil }, set: { if !$0 { session.errorMessage = nil } })
    }

    private var previewBinding: Binding<PreviewItem?> {
        Binding(
            get: { session.previewPhotoID.map(PreviewItem.init) },
            set: { session.previewPhotoID = $0?.id }
        )
    }
}

struct PreviewItem: Identifiable {
    let id: String
}

/// "Photos to analyse" and "Photos grouping based on time taken", in the toolbar.
struct BatchControls: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DedupeSession.self) private var session
    /// What's in the field. Only digits are accepted; any whole number above zero is used as typed.
    @State private var batchText = ""
    @FocusState private var batchFieldFocused: Bool

    var body: some View {
        @Bindable var settings = settings
        HStack(spacing: 22) {
            HStack(spacing: 6) {
                Text("Photos to analyse")
                    .foregroundStyle(.secondary)
                TextField("Photos", text: $batchText, prompt: Text("500"))
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 72)
                    .focused($batchFieldFocused)
                    .onAppear { batchText = String(settings.batchSize) }
                    .onChange(of: batchText) { _, text in
                        let digits = text.filter(\.isASCII).filter(\.isNumber)
                        if digits != text {
                            batchText = digits
                        } else if let value = Int(digits), value > 0 {
                            settings.batchSize = value
                        }
                    }
                    .onSubmit { showStoredBatchSize() }
                    .onChange(of: batchFieldFocused) { _, focused in
                        if !focused { showStoredBatchSize() }
                    }
            }
            .help("How many photos to analyse per batch, newest first")
            .disabled(session.isAnalysing)

            HStack(spacing: 6) {
                Text("Photos grouping based on time taken")
                    .foregroundStyle(.secondary)
                Slider(value: $settings.timeWindow, in: 2...300)
                    .controlSize(.small)
                    .frame(width: 130)
                Text(Self.format(settings.timeWindow))
                    .monospacedDigit()
                    .frame(width: 52, alignment: .leading)
            }
            .help("Photos taken at most this far apart can be grouped as near-duplicates")
        }
        .font(.callout)
        .padding(.horizontal, 8)
        .fixedSize()
    }

    /// When you leave the field empty (or 0), show the last number that was used.
    private func showStoredBatchSize() {
        if Int(batchText).map({ $0 > 0 }) != true { batchText = String(settings.batchSize) }
    }

    static func format(_ seconds: Double) -> String {
        let value = Int(seconds.rounded())
        return value < 60 ? "\(value) s" : String(format: "%d:%02d min", value / 60, value % 60)
    }
}

/// Picks the model, and optionally a second model to compare with.
struct ModelMenu: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Menu {
            Picker("Model", selection: $settings.primaryJudge) {
                ForEach(JudgeKind.allCases) { kind in
                    Label(kind.displayName, systemImage: kind.symbol).tag(kind)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Compare With", selection: $settings.compareJudge) {
                Text("Nothing").tag(JudgeKind?.none)
                Divider()
                ForEach(JudgeKind.allCases.filter { $0 != settings.primaryJudge }) { kind in
                    Text(kind.displayName).tag(JudgeKind?.some(kind))
                }
            }
            .pickerStyle(.menu)
        } label: {
            Label(settings.modelMenuTitle, systemImage: "sparkles")
                .labelStyle(.titleAndIcon)
        }
        .help("Which model picks the best photo")
    }
}
