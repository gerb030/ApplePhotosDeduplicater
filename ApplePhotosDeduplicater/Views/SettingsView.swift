import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Models", systemImage: "sparkles") { ModelSettings() }
        }
        .frame(width: 560)
    }
}

private struct GeneralSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(DedupeSession.self) private var session
    @State private var albums: [PhotoLibraryService.Album] = []

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Photos to Scan") {
                Picker("Scan", selection: $settings.albumID) {
                    Text("Entire library").tag(String?.none)
                    if !albums.isEmpty { Divider() }
                    ForEach(albums) { album in
                        Text("\(album.title) (\(album.count))").tag(String?.some(album.id))
                    }
                }
                Toggle("Include screenshots", isOn: $settings.includeScreenshots)
                LabeledContent("Progress") {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(progressText)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                        Button("Start Again from Newest") { session.resetProgress() }
                    }
                }
            }

            Section {
                LabeledContent("Similarity") {
                    Slider(value: $settings.similarityThreshold, in: 0.1...1.0) {
                        Text("Similarity")
                    } minimumValueLabel: {
                        Text("Strict")
                    } maximumValueLabel: {
                        Text("Loose")
                    }
                }
            } header: {
                Text("Grouping")
            } footer: {
                Text("How alike photos must look to be grouped (feature-print distance \(settings.similarityThreshold, format: .number.precision(.fractionLength(2)))). Shots of the same moment are usually below 0.3; unrelated photos above 1.0.")
            }

            Section {
                Toggle("Dry run: never delete anything", isOn: $settings.dryRun)
                Toggle("Move favourites and albums to the photo you keep", isOn: $settings.transferMetadata)
            } header: {
                Text("Safety")
            } footer: {
                Text("Deleted photos go to Recently Deleted in Photos and can be restored for 30 days.")
            }
        }
        .formStyle(.grouped)
        .frame(height: 470)
        .task {
            if session.library.authorizationStatus() == .authorized {
                let library = session.library
                albums = await Task.detached { library.albums() }.value
            }
        }
    }

    private var progressText: String {
        if session.reachedEnd { return "All photos have been analysed." }
        if let date = session.nextBatchStartsBefore {
            return "Next batch: photos taken before \(date.formatted(date: .abbreviated, time: .shortened))"
        }
        return "Next batch starts at your newest photo."
    }
}

private struct ModelSettings: View {
    @Environment(AppSettings.self) private var settings
    @State private var apiKey = Keychain.read(Keychain.claudeAccount) ?? ""
    @State private var qwenStatus: Status = .unknown
    @State private var claudeStatus: Status = .unknown

    enum Status: Equatable {
        case unknown, checking, ok(String), failed(String)
    }

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Picker("Pick the best photo with", selection: $settings.primaryJudge) {
                    ForEach(JudgeKind.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Compare with", selection: $settings.compareJudge) {
                    Text("Nothing").tag(JudgeKind?.none)
                    ForEach(JudgeKind.allCases.filter { $0 != settings.primaryJudge }) {
                        Text($0.displayName).tag(JudgeKind?.some($0))
                    }
                }
            } footer: {
                Text("When comparing, every group goes to both models and both picks are shown.")
            }

            Section("Qwen4 (local)") {
                TextField("Server address", text: $settings.qwenBaseURL, prompt: Text(AppSettings.defaultQwenURL))
                HStack {
                    statusView(qwenStatus)
                    Spacer()
                    Button("Test Connection") { testQwen() }
                }
            }

            Section {
                SecureField("API key", text: $apiKey, prompt: Text("sk-ant-…"))
                    .onSubmit { Keychain.save(apiKey, account: Keychain.claudeAccount) }
                HStack {
                    statusView(claudeStatus)
                    Spacer()
                    Button("Save") {
                        Keychain.save(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), account: Keychain.claudeAccount)
                        claudeStatus = .ok("Saved in your keychain")
                    }
                    Button("Test") { testClaude() }
                }
            } header: {
                Text("Claude")
            } footer: {
                Text("Create a key at console.anthropic.com. The Claude API is billed per use, separately from a Claude subscription. Roughly 1–2 cents per group.")
            }
        }
        .formStyle(.grouped)
        .frame(height: 470)
    }

    @ViewBuilder
    private func statusView(_ status: Status) -> some View {
        switch status {
        case .unknown:
            EmptyView()
        case .checking:
            ProgressView().controlSize(.small)
        case .ok(let text):
            Label(text, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let text):
            Label(text, systemImage: "xmark.octagon.fill").foregroundStyle(.red).lineLimit(2)
        }
    }

    private func testQwen() {
        qwenStatus = .checking
        Task {
            do {
                let name = try await QwenJudge(baseURL: settings.qwenBaseURL).ping()
                qwenStatus = .ok(name)
            } catch {
                qwenStatus = .failed(error.localizedDescription)
            }
        }
    }

    private func testClaude() {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        Keychain.save(key, account: Keychain.claudeAccount)
        claudeStatus = .checking
        let model = (settings.activeJudges.first { $0.isClaude } ?? .claudeSonnet5).claudeModelID!
        Task {
            do {
                let name = try await ClaudeJudge(model: model, apiKey: key).ping()
                claudeStatus = .ok("Key works (\(name))")
            } catch {
                claudeStatus = .failed(error.localizedDescription)
            }
        }
    }
}
