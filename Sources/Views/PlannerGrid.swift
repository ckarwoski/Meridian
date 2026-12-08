import SwiftUI

extension Availability {
    var fill: Color {
        switch self {
        case .working: .green.opacity(0.55)
        case .shoulder: .yellow.opacity(0.4)
        case .night: .indigo.opacity(0.14)
        }
    }

    var title: String {
        switch self {
        case .working: "working hours"
        case .shoulder: "within 2 hours of working hours"
        case .night: "outside working hours"
        }
    }
}

/// One row per place, one column per hour of the shown day in the reference
/// zone. Hovering a column lines it up across every row; clicking selects it.
struct PlannerGrid: View {
    let slots: [Date]
    let now: Date
    let use24Hour: Bool

    @Environment(PlannerStore.self) private var store
    @State private var hovered: Int?
    @State private var draggingID: Place.ID?
    @State private var dropTarget: Place.ID?
    @AppStorage(SettingsKey.showDaylight) private var showDaylight = true

    static let labelWidth: CGFloat = 220
    static let rowHeight: CGFloat = 40

    private var dayEnd: Date {
        store.day.adding(days: 1).start(in: store.referenceZone)
    }

    var body: some View {
        let ordered = store.orderedPlaces
        VStack(alignment: .leading, spacing: 4) {
            nowMarkers
            ForEach(ordered) { place in
                row {
                    PlaceLabel(place: place, isReference: place.id == store.referenceID, now: now, use24Hour: use24Hour)
                        .modifier(DraggableLabel(place: place, enabled: store.order == .manual, draggingID: $draggingID))
                } cells: { i in
                    HourCell(place: place, slot: slots[i], isFirst: i == 0, use24Hour: use24Hour, showDaylight: showDaylight)
                }
                .modifier(DropTargetRow(
                    place: place,
                    ordered: ordered,
                    enabled: store.order == .manual,
                    draggingID: $draggingID,
                    dropTarget: $dropTarget
                ))
            }
            row {
                Text("Overlap")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            } cells: { i in
                OverlapCell(places: store.places, slot: slots[i], referenceZone: store.referenceZone, use24Hour: use24Hour)
            }
            .padding(.top, 4)
        }
        .onChange(of: store.order) {
            draggingID = nil
            dropTarget = nil
        }
        .onDisappear {
            draggingID = nil
            dropTarget = nil
        }
    }

    /// A row with a fixed-width label and a cell per slot. Every row uses
    /// the same layout, so column i lines up from top to bottom.
    private func row<Label: View, Cell: View>(
        @ViewBuilder label: () -> Label,
        @ViewBuilder cells: @escaping (Int) -> Cell
    ) -> some View {
        HStack(spacing: 8) {
            label().frame(width: Self.labelWidth, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(slots.indices, id: \.self) { i in
                    let isSelected = store.selectedSlot == slots[i]
                    Button { toggleSelection(slots[i]) } label: {
                        cells(i)
                            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, maxHeight: Self.rowHeight)
                            .overlay { columnHighlight(i) }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? [.isSelected] : [])
                    .onHover { inside in
                        if inside { hovered = i } else if hovered == i { hovered = nil }
                    }
                }
            }
        }
    }

    private func isCurrentSlot(_ slot: Date) -> Bool {
        slot <= now && now < min(slot.addingTimeInterval(3600), dayEnd)
    }

    private var nowMarkers: some View {
        HStack(spacing: 8) {
            Picker("Order", selection: Binding(get: { store.order }, set: { store.setOrder($0) })) {
                ForEach(PlaceOrder.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
            .help("West → East keeps the earliest local time at the top. Manual lets you drag places into your own order.")
            .frame(width: Self.labelWidth, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(slots.indices, id: \.self) { i in
                    ZStack {
                        if isCurrentSlot(slots[i]) {
                            Text("NOW")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .background(.red, in: .capsule)
                                .fixedSize()
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder
    private func columnHighlight(_ i: Int) -> some View {
        let isSelected = store.selectedSlot == slots[i]
        let isNow = isCurrentSlot(slots[i])
        if isSelected {
            RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor, lineWidth: 2.5)
        } else if hovered == i {
            RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.35), lineWidth: 1))
        } else if isNow {
            RoundedRectangle(cornerRadius: 5).strokeBorder(.red.opacity(0.6), lineWidth: 1)
        }
    }

    private func toggleSelection(_ slot: Date) {
        store.selectedSlot = store.selectedSlot == slot ? nil : slot
    }
}

/// Attaches drag initiation to the place label only, so clicking hour cells
/// in manual mode never accidentally starts a row drag.
private struct DraggableLabel: ViewModifier {
    let place: Place
    let enabled: Bool
    @Binding var draggingID: Place.ID?

    func body(content: Content) -> some View {
        if enabled {
            content
                .draggable(place.id.uuidString) {
                    Text(place.name)
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: .rect(cornerRadius: 6))
                        .onAppear { draggingID = place.id }
                }
        } else {
            content
        }
    }
}

/// In manual order, dropping a dragged place onto a row moves it into that
/// row's position, drawing the insertion indicator on the edge where it will land.
private struct DropTargetRow: ViewModifier {
    let place: Place
    let ordered: [Place]
    let enabled: Bool
    @Binding var draggingID: Place.ID?
    @Binding var dropTarget: Place.ID?

    @Environment(PlannerStore.self) private var store

    private var indicatorAlignment: Alignment? {
        guard dropTarget == place.id, draggingID != place.id else { return nil }
        if let draggingID,
           let from = ordered.firstIndex(where: { $0.id == draggingID }),
           let to = ordered.firstIndex(where: { $0.id == place.id }),
           from < to {
            return .bottom
        }
        return .top
    }

    func body(content: Content) -> some View {
        if enabled {
            content
                .dropDestination(for: String.self) { items, _ in
                    defer {
                        draggingID = nil
                        dropTarget = nil
                    }
                    guard let moved = items.first.flatMap(UUID.init(uuidString:)),
                          store.place(id: moved) != nil else { return false }
                    withAnimation(.snappy) { store.move(id: moved, onto: place.id) }
                    return true
                } isTargeted: { targeted in
                    if targeted { dropTarget = place.id } else if dropTarget == place.id { dropTarget = nil }
                }
                .overlay(alignment: indicatorAlignment ?? .top) {
                    if let alignment = indicatorAlignment {
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(height: 2)
                            .offset(y: alignment == .top ? -3 : 3)
                    }
                }
        } else {
            content
        }
    }
}

private struct HourCell: View {
    let place: Place
    let slot: Date
    let isFirst: Bool
    let use24Hour: Bool
    let showDaylight: Bool

    var body: some View {
        let zone = place.timeZone
        let label = Format.cellHour(slot, in: zone, use24Hour: use24Hour)
        let isNewDay = Timeline.isLocalDayStart(in: zone, at: slot)
        // A jump on this cell's left edge, or on its right edge.
        let jumpBefore = Timeline.jump(in: zone, at: slot)
        let jumpAfter = Timeline.jump(in: zone, at: slot.addingTimeInterval(3600))
        let clocksChangeInside = Timeline.clocksChange(in: zone, duringHourStarting: slot)
        let repeats = Timeline.wallTimeRepeats(in: zone, at: slot)
        // Same condition as Timeline.cellNeedsZone, reusing the checks above.
        let showZone = jumpBefore != nil || jumpAfter != nil || clocksChangeInside || repeats
        let availability = place.availability(at: slot)
        let daylight = showDaylight ? place.daylight(at: slot.addingTimeInterval(1800)) : nil
        let explanation = jumpExplanation(before: jumpBefore, after: jumpAfter, zone: zone)
        let tip = tooltip(zone: zone, clocksChangeInside: clocksChangeInside, repeats: repeats && explanation == nil, daylight: daylight, explanation: explanation)

        RoundedRectangle(cornerRadius: 5)
            .fill(availability.fill)
            .overlay {
                VStack(spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(label.hour)
                            .font(.system(.callout, design: .rounded).weight(availability == .working ? .semibold : .regular))
                        if let minute = label.minute {
                            Text(minute).font(.system(size: 8))
                        }
                    }
                    if let detail = detailLine(zone: zone, showDay: isNewDay || isFirst, showZone: showZone) {
                        // The day marks where each row's local date starts,
                        // since it may differ from the reference date.
                        Text(detail)
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(showZone ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(availability == .night ? .secondary : .primary)
                .padding(.bottom, daylight == nil ? 0 : 2)
            }
            .overlay(alignment: .bottom) {
                if daylight != nil {
                    DaylightStrip(place: place, slot: slot).frame(height: 3)
                }
            }
            .clipShape(.rect(cornerRadius: 5))
            .overlay(alignment: .leading) {
                if let jumpBefore {
                    // Solid: an hour is about to repeat. Dashed: an hour was
                    // skipped, so the wall clock has a gap here.
                    VerticalLine()
                        .stroke(.orange, style: StrokeStyle(lineWidth: 2.5, dash: jumpBefore.isForward ? [3, 2] : []))
                        .frame(width: 2.5)
                        .offset(x: -2.25)
                } else if isNewDay && !isFirst {
                    Rectangle()
                        .fill(.primary.opacity(0.45))
                        .frame(width: 1.5)
                        .offset(x: -1.75)
                }
            }
            .overlay(alignment: .topTrailing) {
                if clocksChangeInside {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                        .padding(2)
                }
            }
            .help(tip)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(tip), \(availability.title)")
    }

    /// "Sun 1", "MDT", or "Sun 1 · MDT".
    private func detailLine(zone: TimeZone, showDay: Bool, showZone: Bool) -> String? {
        var parts: [String] = []
        if showDay { parts.append(slot.formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated).day())) }
        if showZone { parts.append(Format.zoneAbbreviation(zone, at: slot)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// What a jump next to this cell does to the wall clock, in words.
    private func jumpExplanation(before: Timeline.Jump?, after: Timeline.Jump?, zone: TimeZone) -> String? {
        guard let jump = before ?? after else { return nil }
        let from = Format.time(minuteOfDay: jump.wallMinuteBefore, use24Hour: use24Hour)
        let to = Format.time(minuteOfDay: jump.wallMinuteAfter, use24Hour: use24Hour)
        if jump.isForward {
            let lastSkipped = Format.time(minuteOfDay: (jump.wallMinuteAfter + 1439) % 1440, use24Hour: use24Hour)
            return "Clocks jump from \(from) to \(to), so \(from)–\(lastSkipped) doesn't exist here."
        }
        let lastRepeated = Format.time(minuteOfDay: (jump.wallMinuteBefore + 1439) % 1440, use24Hour: use24Hour)
        let which = before != nil ? "second" : "first"
        let abbreviation = Format.zoneAbbreviation(zone, at: slot)
        return "Clocks go back from \(from) to \(to), so \(to)–\(lastRepeated) happens twice. This is the \(which) time (\(abbreviation))."
    }

    /// `repeats` adds a note when this wall time happens twice but no jump
    /// sits on the cell's edge to explain it.
    private func tooltip(zone: TimeZone, clocksChangeInside: Bool, repeats: Bool, daylight: Daylight?, explanation: String?) -> String {
        var text = "\(place.name): \(Format.shortDay(slot, in: zone)), \(Format.time(slot, in: zone, use24Hour: use24Hour)) (\(Format.utcOffset(zone.secondsFromGMT(for: slot))))"
        if let daylight { text += " — \(daylight.title)" }
        if let explanation { text += "\n" + explanation }
        if repeats { text += "\n\(Format.time(slot, in: zone, use24Hour: use24Hour)) happens twice here; this one is \(Format.zoneAbbreviation(zone, at: slot))." }
        if clocksChangeInside { text += "\nClocks change during this hour." }
        return text
    }
}

private struct VerticalLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}

extension Daylight {
    /// Sky blue, a little lighter in Dark Mode. Kept clear of the green and
    /// yellow availability fills and of orange, which marks clock changes.
    static let color = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0x6B / 255, green: 0xBA / 255, blue: 0xF5 / 255, alpha: 1)
            : NSColor(srgbRed: 0x58 / 255, green: 0xA6 / 255, blue: 0xE8 / 255, alpha: 1)
    })

    /// How strongly to draw daylight for a sun this high: none in the dark,
    /// about half through twilight, full once the sun is a little way up.
    static func strength(sunElevation degrees: Double) -> Double {
        switch degrees {
        case ..<(-8): 0
        case ..<(-3.5): (degrees + 8) / 4.5 * 0.45
        case ..<2: 0.45 + (degrees + 3.5) / 5.5 * 0.55
        default: 1
        }
    }

    var title: String {
        switch self {
        case .day: "daylight"
        case .twilight: "twilight"
        case .night: "dark"
        }
    }
}

/// A band along the bottom of an hour that follows the sun through that
/// hour, so sunrise and sunset land at their actual minute.
private struct DaylightStrip: View {
    let place: Place
    let slot: Date

    var body: some View {
        if let latitude = place.latitude, let longitude = place.longitude {
            let samples = 8
            let stops = (0...samples).map { i in
                let at = slot.addingTimeInterval(3600 * Double(i) / Double(samples))
                let strength = Daylight.strength(sunElevation: Solar.elevation(at: at, latitude: latitude, longitude: longitude))
                return Gradient.Stop(color: Daylight.color.opacity(strength), location: Double(i) / Double(samples))
            }
            LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
        }
    }
}

private struct OverlapCell: View {
    let places: [Place]
    let slot: Date
    let referenceZone: TimeZone
    let use24Hour: Bool

    var body: some View {
        let states = places.map { $0.availability(at: slot) }
        let working = states.filter { $0 == .working }.count
        let everyoneWorking = working == states.count
        let nobodyAsleep = !states.contains(.night)
        let summary = everyoneWorking
            ? "Everyone is in working hours"
            : "\(working) of \(states.count) in working hours" + (nobodyAsleep ? "; nobody is outside the shoulder hours" : "")
        let hourText = Format.time(slot, in: referenceZone, use24Hour: use24Hour)

        RoundedRectangle(cornerRadius: 5)
            .fill(everyoneWorking ? Color.green.opacity(0.75) : nobodyAsleep ? Color.yellow.opacity(0.45) : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.12)))
            .overlay {
                if everyoneWorking {
                    Image(systemName: "checkmark").font(.callout.weight(.bold))
                } else {
                    Text("\(working)/\(states.count)")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(nobodyAsleep ? .primary : .secondary)
                }
            }
            .help(summary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Overlap at \(hourText): \(summary)")
    }
}
