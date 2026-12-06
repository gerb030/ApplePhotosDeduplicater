import SwiftUI

@main
struct ApplePhotosDeduplicaterApp: App {
    @State private var settings: AppSettings
    @State private var session: DedupeSession

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _session = State(initialValue: DedupeSession(settings: settings))
    }

    var body: some Scene {
        Window("Photo Deduplicater", id: "main") {
            ContentView()
                .environment(settings)
                .environment(session)
                .frame(minWidth: 1180, minHeight: 680)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Batch") {
                Button("Analyse Next Batch") { session.analyseNextBatch() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(session.isAnalysing)
                Button("Stop") { session.cancelAll() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!session.isBusy)
            }
        }

        Settings {
            SettingsView()
                .environment(settings)
                .environment(session)
        }
    }
}
