import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsKey.use24Hour) private var use24Hour = Format.localePrefers24Hour
    @AppStorage(SettingsKey.showInMenuBar) private var showInMenuBar = true
    @AppStorage(SettingsKey.showDaylight) private var showDaylight = true
    @AppStorage(SettingsKey.lookaheadDays) private var lookaheadDays = 14

    var body: some View {
        Form {
            Toggle("Use 24-hour time", isOn: $use24Hour)
            Toggle("Show daylight under each hour", isOn: $showDaylight)
            Toggle("Show in menu bar", isOn: $showInMenuBar)
            Picker("Warn about clock changes", selection: $lookaheadDays) {
                Text("1 week ahead").tag(7)
                Text("2 weeks ahead").tag(14)
                Text("1 month ahead").tag(31)
                Text("3 months ahead").tag(92)
            }
        }
        .formStyle(.grouped)
        .frame(width: 390)
        .fixedSize()
    }
}
