import SwiftUI

/// Daylight-saving changes near the shown day, one line per date and jump.
/// Stays hidden when no changes fall within the look-ahead window.
struct ClockChangeList: View {
    let changes: [ClockChange]
    let use24Hour: Bool

    @Environment(PlannerStore.self) private var store
    @State private var hoveredGroupID: ClockChangeGroup.ID?

    var body: some View {
        let groups = ClockChangeGroup.grouping(changes)
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label(groups.count == 1 ? "1 clock change nearby" : "\(groups.count) clock changes nearby", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                ForEach(groups) { group in
                    row(group)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.4)))
        }
    }

    private func row(_ group: ClockChangeGroup) -> some View {
        let timing = group.timing(for: store.day, in: store.referenceZone)
        let targetDay = group.jumpDay(in: store.referenceZone)
        let isHovered = hoveredGroupID == group.id
        return Button {
            store.show(targetDay)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(badgeText(for: timing))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(badgeColor(for: timing).opacity(0.18), in: .capsule)
                    .foregroundStyle(badgeColor(for: timing))
                    .frame(width: 96, alignment: .leading)

                Text(summary(group))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)

                if targetDay != store.day {
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .opacity(isHovered ? 1 : 0.4)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(isHovered ? Color.orange.opacity(0.12) : Color.clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredGroupID = group.id } else if hoveredGroupID == group.id { hoveredGroupID = nil }
        }
        .help(group.changes.map(detail).joined(separator: "\n") + (targetDay == store.day ? "" : "\nClick to jump to this day"))
    }

    /// "Sun, Nov 1 — New York, Denver: clocks go back 1 hour at 2:00 am local".
    /// A single zone also gets its offsets; a time is shown only when every
    /// zone in the group changes at the same local time.
    private func summary(_ group: ClockChangeGroup) -> String {
        let first = group.first
        var text = "\(Format.shortDay(first.date, in: first.timeZone)) — \(group.placeNames.formatted()): clocks go \(group.delta > 0 ? "forward" : "back") \(Format.duration(group.delta))"
        if let minute = group.localMinuteBefore {
            text += " at \(Format.time(minuteOfDay: minute, use24Hour: use24Hour)) local"
        }
        if group.changes.count == 1 {
            text += " (\(Format.utcOffset(first.offsetBefore)) → \(Format.utcOffset(first.offsetAfter)))"
        }
        return text
    }

    /// "Stockholm: 3:00 am local, UTC+2 → UTC+1".
    private func detail(_ change: ClockChange) -> String {
        "\(change.placeNames.formatted()): \(Format.time(minuteOfDay: change.localMinuteBefore, use24Hour: use24Hour)) local, \(Format.utcOffset(change.offsetBefore)) → \(Format.utcOffset(change.offsetAfter))"
    }

    private func badgeText(for timing: ClockChangeGroup.Timing) -> String {
        switch timing {
        case .before: "Before this day"
        case .onDay: "On this day"
        case .upcoming(let days): days <= 1 ? "Next day" : "In \(days) days"
        }
    }

    private func badgeColor(for timing: ClockChangeGroup.Timing) -> Color {
        switch timing {
        case .before: .secondary
        case .onDay: .red
        case .upcoming: .orange
        }
    }
}
