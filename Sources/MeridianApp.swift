import SwiftUI

@main
struct MeridianApp: App {
    @State private var store: PlannerStore
    @AppStorage(SettingsKey.showInMenuBar) private var showInMenuBar = true

    init() {
        let store = PlannerStore()
        _store = State(initialValue: store)
        // Lives as long as the app, whichever scenes are open, so lookups
        // that failed (e.g. offline) are retried later in the session.
        Task {
            for await _ in NotificationCenter.default.notifications(named: NSApplication.didBecomeActiveNotification) {
                await store.fillMissingCoordinates()
            }
        }
    }

    var body: some Scene {
        Window("Meridian", id: PlannerView.windowID) {
            PlannerView()
                .frame(minWidth: 900, maxWidth: .infinity)
                .environment(store)
                .task { await store.fillMissingCoordinates() }
        }
        // The width is the user's; the height always fits the content.
        .windowResizability(.contentSize)
        .defaultSize(width: 1180, height: 420)
        .commands { PlannerCommands(store: store) }

        // The fastest way in: one click from anywhere.
        MenuBarExtra("Meridian", systemImage: "globe.americas", isInserted: $showInMenuBar) {
            PlannerView(inMenuBar: true)
                .frame(width: 980)
                .environment(store)
                .task { await store.fillMissingCoordinates() }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
        }
    }
}

enum SettingsKey {
    static let use24Hour = "use24Hour"
    static let lookaheadDays = "lookaheadDays"
    static let showInMenuBar = "showInMenuBar"
    static let showDaylight = "showDaylight"
}

struct PlannerCommands: Commands {
    let store: PlannerStore

    var body: some Commands {
        CommandMenu("Go") {
            Button("Previous Day") { store.shift(days: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Next Day") { store.shift(days: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Previous Week") { store.shift(days: -7) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option, .shift])
            Button("Next Week") { store.shift(days: 7) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option, .shift])
            Divider()
            Button("Today") { store.showToday() }
                .keyboardShortcut("t", modifiers: .command)
        }
    }
}
