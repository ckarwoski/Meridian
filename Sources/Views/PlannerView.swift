import AppKit
import SwiftUI

struct PlannerView: View {
    static let windowID = "planner"

    var inMenuBar = false

    @Environment(PlannerStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsKey.use24Hour) private var use24Hour = Format.localePrefers24Hour
    @AppStorage(SettingsKey.lookaheadDays) private var lookaheadDays = 14
    @State private var isAdding = false
    @State private var maxScrollHeight = Self.scrollHeightLimit()

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let slots = store.slots
            let changes = clockChanges(now: now)
            let hasClockChangeOnGrid = Timeline.hasClockChange(for: store.orderedPlaces, slots: slots)
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        PlannerGrid(slots: slots, now: now, use24Hour: use24Hour)
                        Legend(showClockChange: hasClockChangeOnGrid)
                        if !changes.isEmpty {
                            ClockChangeList(changes: changes, use24Hour: use24Hour)
                        }
                    }
                    .padding(16)
                }
                .scrollBounceBehavior(.basedOnSize)
                // As tall as its content, so the window (or menu bar panel)
                // is too; it scrolls only when the screen is too short.
                .frame(maxHeight: maxScrollHeight)
                .fixedSize(horizontal: false, vertical: true)
                if let slot = store.selectedSlot {
                    Divider()
                    SelectionSummary(slot: slot, use24Hour: use24Hour)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
            }
            // Covers midnight, waking from sleep, reopening the menu bar
            // panel, and a new reference place whose date differs.
            .onChange(of: CivilDay(now, in: store.referenceZone), initial: true) { store.followToday() }
        }
        .background(.background)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            maxScrollHeight = Self.scrollHeightLimit()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
            guard !inMenuBar, let window = note.object as? NSWindow,
                  window.identifier?.rawValue == Self.windowID else { return }
            Self.keepBottomOnScreen(window)
        }
    }

    /// The window grows downwards with its content. Moves it up if that took
    /// its bottom edge off the screen, where the selection summary would be.
    private static func keepBottomOnScreen(_ window: NSWindow) {
        guard !window.inLiveResize, let visible = window.screen?.visibleFrame,
              window.frame.minY < visible.minY else { return }
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: visible.minY))
    }

    /// The tallest the scrolling part can be with the title bar, header and
    /// selection summary still on screen. Uses the shortest display, so the
    /// window fits whichever one it is moved to.
    private static func scrollHeightLimit() -> CGFloat {
        let shortest = NSScreen.screens.map(\.visibleFrame.height).min() ?? 800
        return max(shortest - 200, 200)
    }

    /// Changes from today (or the shown day, if earlier) through the last
    /// day of the look-ahead window after the shown day. Changes between
    /// today and a future shown day matter too: they make that day's gaps
    /// differ from today's.
    private func clockChanges(now: Date) -> [ClockChange] {
        let zone = store.referenceZone
        let range = ClockChanges.lookahead(shown: store.day, today: CivilDay(now, in: zone), days: lookaheadDays, in: zone)
        return ClockChanges.find(places: store.orderedPlaces, referenceZone: zone, from: range.lowerBound, to: range.upperBound)
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                Button("Previous Day", systemImage: "chevron.left") { store.shift(days: -1) }
                    .labelStyle(.iconOnly)
                    .help("Previous day (⌥⌘←)")
                Button("Today") { store.showToday() }
                    .disabled(store.isShowingToday)
                    .help("Today (⌘T)")
                Button("Next Day", systemImage: "chevron.right") { store.shift(days: 1) }
                    .labelStyle(.iconOnly)
                    .help("Next day (⌥⌘→)")
            }
            .buttonStyle(.bordered)

            VStack(alignment: .leading, spacing: 1) {
                Text(Format.longDay(store.day.noon(in: store.referenceZone), in: store.referenceZone))
                    .font(.title3.weight(.semibold))
                Text("Hours shown in \(store.reference.name) time")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            DatePicker("Date", selection: dayBinding, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
                .fixedSize()

            Spacer()

            Button { isAdding = true } label: { Label("Add Place", systemImage: "plus") }
                .keyboardShortcut("n", modifiers: .command)
                .help("Add a city or time zone (⌘N)")
                .popover(isPresented: $isAdding, arrowEdge: .bottom) {
                    AddPlaceView(isPresented: $isAdding)
                        .environment(store)
                }

            if inMenuBar {
                Button("Open in a Window", systemImage: "macwindow") {
                    openWindow(id: Self.windowID)
                    NSApp.activate()
                }
                .labelStyle(.iconOnly)
                .help("Open in a window")

                Button("Settings", systemImage: "gearshape") {
                    NSApp.activate()
                    openSettings()
                }
                .labelStyle(.iconOnly)
                .help("Settings (⌘,)")
            }
        }
    }

    /// The date picker works in the Mac's own calendar; the planner's day is
    /// a civil date, so convert through noon to avoid landing on a neighbour.
    private var dayBinding: Binding<Date> {
        Binding(
            get: { store.day.noon(in: .current) },
            set: { store.show(CivilDay($0, in: .current)) }
        )
    }
}

private struct Legend: View {
    let showClockChange: Bool
    @AppStorage(SettingsKey.showDaylight) private var showDaylight = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                item(.working, "Working hours")
                item(.shoulder, "Within 2h of working hours")
                item(.night, "Outside")
                if showClockChange {
                    HStack(spacing: 4) {
                        Rectangle().fill(.orange).frame(width: 2.5, height: 12)
                        Text("Clocks change (dashed: an hour is skipped)")
                    }
                }
                if showDaylight {
                    HStack(spacing: 4) {
                        LinearGradient(colors: [Daylight.color.opacity(0), Daylight.color, Daylight.color], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 18, height: 3)
                        Text("Daylight")
                    }
                }
            }
            Text("Click a place to edit its working hours · click an hour to compare it")
                .foregroundStyle(.tertiary)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func item(_ availability: Availability, _ title: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 3)
                .fill(availability.fill)
                .frame(width: 14, height: 10)
            Text(title)
        }
    }
}
