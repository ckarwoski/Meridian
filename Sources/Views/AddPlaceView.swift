import MapKit
import SwiftUI

struct AddPlaceView: View {
    @Binding var isPresented: Bool

    @Environment(PlannerStore.self) private var store
    @State private var search = PlaceSearch()
    @State private var query = ""
    @State private var highlightedIndex: Int?
    @State private var hoveredIndex: Int?
    @State private var resolving: MKLocalSearchCompletion?
    @State private var resolveTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @FocusState private var fieldFocused: Bool

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }
    private var totalCount: Int { search.completions.count + search.zoneMatches.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("City, town, or time zone", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onChange(of: query) { _, newValue in
                    // The lookup's row may be gone now, and the user has moved on.
                    cancelResolve()
                    errorMessage = nil
                    highlightedIndex = nil
                    search.update(query: newValue)
                }
                .onKeyPress(.downArrow) {
                    moveHighlight(by: 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    moveHighlight(by: -1)
                    return .handled
                }
                .onSubmit(addSelected)

            List {
                if !search.completions.isEmpty {
                    Section("Places") {
                        ForEach(Array(search.completions.enumerated()), id: \.element) { idx, completion in
                            Button { add(completion) } label: {
                                row(
                                    title: completion.title,
                                    detail: completion.subtitle,
                                    busy: resolving == completion,
                                    highlighted: idx == highlightedIndex || idx == hoveredIndex
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(resolving != nil)
                            .onHover { inside in
                                if inside { hoveredIndex = idx } else if hoveredIndex == idx { hoveredIndex = nil }
                            }
                        }
                    }
                }
                if !search.zoneMatches.isEmpty {
                    Section("Time zones") {
                        ForEach(Array(search.zoneMatches.enumerated()), id: \.element.id) { offset, place in
                            let idx = search.completions.count + offset
                            Button { finish(place) } label: {
                                row(
                                    title: place.name,
                                    detail: place.detail,
                                    busy: false,
                                    highlighted: idx == highlightedIndex || idx == hoveredIndex
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(resolving != nil)
                            .onHover { inside in
                                if inside { hoveredIndex = idx } else if hoveredIndex == idx { hoveredIndex = nil }
                            }
                        }
                    }
                }
            }
            .listStyle(.inset)
            .overlay {
                if trimmedQuery.isEmpty {
                    Text("Type any city or town — it keeps its own name\neven when its time zone is named after another city.")
                        .multilineTextAlignment(.center)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding()
                } else if search.completions.isEmpty && search.zoneMatches.isEmpty {
                    if search.isSearching {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Searching…")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    } else if search.failed {
                        Text("No matches. City search needs a network connection.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else if search.hasSearched {
                        Text("No matches.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let errorMessage {
                Text(errorMessage).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .frame(width: 380, height: 360)
        .onAppear { fieldFocused = true }
        .onDisappear(perform: cancelResolve)
        .onChange(of: totalCount) { _, count in
            if let current = highlightedIndex, current >= count {
                highlightedIndex = count > 0 ? count - 1 : nil
            }
        }
    }

    private func row(title: String, detail: String, busy: Bool, highlighted: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if busy { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(highlighted ? Color.accentColor.opacity(0.14) : Color.clear, in: .rect(cornerRadius: 5))
        .contentShape(.rect)
    }

    private func moveHighlight(by delta: Int) {
        guard totalCount > 0 else {
            highlightedIndex = nil
            return
        }
        if let current = highlightedIndex {
            highlightedIndex = (current + delta + totalCount) % totalCount
        } else {
            highlightedIndex = delta > 0 ? 0 : totalCount - 1
        }
    }

    private func addSelected() {
        guard resolving == nil, totalCount > 0 else { return }
        let index = min(highlightedIndex ?? 0, totalCount - 1)
        if index < search.completions.count {
            add(search.completions[index])
        } else {
            finish(search.zoneMatches[index - search.completions.count])
        }
    }

    private func add(_ completion: MKLocalSearchCompletion) {
        guard resolving == nil else { return }
        resolving = completion
        resolveTask = Task {
            do {
                let place = try await search.resolve(completion)
                // Dismissed or superseded while MapKit was busy: add nothing.
                guard !Task.isCancelled else { return }
                finish(place)
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
            resolving = nil
            resolveTask = nil
        }
    }

    /// Stops an in-flight city lookup so it can't add a place later.
    private func cancelResolve() {
        resolveTask?.cancel()
        resolveTask = nil
        resolving = nil
    }

    private func finish(_ place: Place) {
        store.add(place)
        isPresented = false
    }
}
