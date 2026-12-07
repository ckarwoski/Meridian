import SwiftUI

/// The left-hand label of a row. Clicking it opens the place's settings.
struct PlaceLabel: View {
    let place: Place
    let isReference: Bool
    let now: Date
    let use24Hour: Bool

    @Environment(PlannerStore.self) private var store
    @State private var isEditing = false

    var body: some View {
        Button { isEditing = true } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if store.order == .manual {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .help("Drag to reorder")
                    }
                    Text(place.name).font(.callout.weight(.semibold))
                    if isReference {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .help("Reference: the grid shows this place's hours")
                    }
                }
                if !place.note.isEmpty {
                    Text(place.note).font(.caption).foregroundStyle(.secondary)
                }
                Text(statusLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(place.name) — \(place.detail)\n\(place.timeZoneID)")
        .popover(isPresented: $isEditing, arrowEdge: .trailing) {
            PlaceEditor(placeID: place.id)
                .environment(store)
        }
    }

    /// "+6h · now 14:05", using the offset/gap on the shown day (which may
    /// differ from today's if the clocks change in between).
    private var statusLine: String {
        let zone = place.timeZone
        let current = "now " + Format.time(now, in: zone, use24Hour: use24Hour)
        let onShownDay = store.day.noon(in: store.referenceZone)
        if isReference { return "\(Format.utcOffset(zone.secondsFromGMT(for: onShownDay))) · \(current)" }
        let gap = zone.secondsFromGMT(for: onShownDay) - store.referenceZone.secondsFromGMT(for: onShownDay)
        return "\(Format.offset(gap)) · \(current)"
    }
}

private struct PlaceEditor: View {
    let placeID: Place.ID

    @Environment(PlannerStore.self) private var store
    @AppStorage(SettingsKey.use24Hour) private var use24Hour = Format.localePrefers24Hour
    @State private var fallbackName = ""

    var body: some View {
        if let place = store.place(id: placeID) {
            let binding = Binding(get: { store.place(id: placeID) ?? place }, set: { store.update($0) })
            let ordered = store.orderedPlaces
            let index = ordered.firstIndex { $0.id == placeID } ?? 0
            Form {
                Section {
                    TextField("Name", text: binding.name)
                        .onSubmit { sanitizeName() }
                    TextField("Note", text: binding.note, prompt: Text("Who's here, e.g. Priya and Tom"))
                    LabeledContent("Location", value: place.detail)
                    LabeledContent("Time zone", value: place.timeZoneID)
                }
                Section {
                    Picker("Start", selection: binding.workStart) { halfHourOptions }
                    Picker("End", selection: binding.workEnd) { halfHourOptions }
                } header: {
                    Text("Working hours")
                } footer: {
                    Text(workingHoursSummary(start: place.workStart, end: place.workEnd))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section {
                    HStack {
                        Button("Make Reference") { store.makeReference(id: placeID) }
                            .disabled(placeID == store.referenceID)
                            .help("Show the grid in this place's hours")
                        Spacer()
                        if store.order == .manual {
                            Button("Move Up", systemImage: "arrow.up") { store.move(id: placeID, by: -1) }
                                .labelStyle(.iconOnly)
                                .disabled(index == 0)
                                .help("Move up")
                            Button("Move Down", systemImage: "arrow.down") { store.move(id: placeID, by: 1) }
                                .labelStyle(.iconOnly)
                                .disabled(index == ordered.count - 1)
                                .help("Move down")
                        }
                        Button("Remove", role: .destructive) { store.remove(id: placeID) }
                            .disabled(store.places.count == 1)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(width: 360)
            .fixedSize(horizontal: false, vertical: true)
            .onAppear {
                if !place.name.trimmingCharacters(in: .whitespaces).isEmpty {
                    fallbackName = place.name
                }
            }
            .onDisappear { sanitizeName() }
        }
    }

    private func sanitizeName() {
        guard var current = store.place(id: placeID) else { return }
        let trimmed = current.name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            current.name = fallbackName.isEmpty ? Place.cityName(of: current.timeZoneID) : fallbackName
            store.update(current)
        } else if trimmed != current.name {
            current.name = trimmed
            fallbackName = trimmed
            store.update(current)
        } else {
            fallbackName = trimmed
        }
    }

    private func workingHoursSummary(start: Int, end: Int) -> String {
        if start == end { return "No working hours (always shown as outside)" }
        let minutes = end > start ? end - start : (1440 - start) + end
        let hours = minutes / 60
        let rest = minutes % 60
        let span: String
        if hours == 0 {
            span = "\(rest) minutes"
        } else if rest == 0 {
            span = hours == 1 ? "1 hour" : "\(hours) hours"
        } else {
            span = "\(hours)h \(rest)m"
        }
        return end < start ? "\(span) · overnight shift" : span
    }

    private var halfHourOptions: some View {
        ForEach(Array(stride(from: 0, to: 1440, by: 30)), id: \.self) { minute in
            Text(Format.time(minuteOfDay: minute, use24Hour: use24Hour)).tag(minute)
        }
    }
}
