import MapKit
import SwiftUI

struct AddPlaceView: View {
    @Binding var isPresented: Bool

    @Environment(PlannerStore.self) private var store
    @State private var search = PlaceSearch()
    @State private var query = ""
    @State private var highlighted: SearchItem?
    @State private var hovered: SearchItem?
    @State private var showEmptyMessage = false
    @State private var emptyMessageTask: Task<Void, Never>?
    @State private var resolving: MKLocalSearchCompletion?
    @State private var resolveTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @FocusState private var fieldFocused: Bool

    /// Identifies a selectable row by value rather than list position, so late
    /// MapKit completions arriving above time zones can't shift what Return adds.
    private enum SearchItem: Hashable {
        case completion(MKLocalSearchCompletion)
        case zone(Place.ID)
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    private var items: [SearchItem] {
        search.completions.map { .completion($0) } + search.zoneMatches.map { .zone($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("City, town, or time zone", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onChange(of: query) { _, newValue in
                    // The lookup's row may be gone now, and the user has moved on.
                    cancelResolve()
                    errorMessage = nil
                    highlighted = nil
                    hovered = nil
                    showEmptyMessage = false
                    emptyMessageTask?.cancel()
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

            ScrollViewReader { proxy in
                List {
                    if !search.completions.isEmpty {
                        Section("Places") {
                            ForEach(search.completions, id: \.self) { completion in
                                let item = SearchItem.completion(completion)
                                Button { add(completion) } label: {
                                    row(
                                        title: completion.title,
                                        detail: completion.subtitle,
                                        busy: resolving == completion,
                                        item: item
                                    )
                                }
                                .id(item)
                                .buttonStyle(.plain)
                                .disabled(resolving != nil)
                                .onHover { inside in
                                    if inside { hovered = item } else if hovered == item { hovered = nil }
                                }
                            }
                        }
                    }
                    if !search.zoneMatches.isEmpty {
                        Section("Time zones") {
                            ForEach(search.zoneMatches) { place in
                                let item = SearchItem.zone(place.id)
                                Button { finish(place) } label: {
                                    row(
                                        title: place.name,
                                        detail: place.detail,
                                        busy: false,
                                        item: item
                                    )
                                }
                                .id(item)
                                .buttonStyle(.plain)
                                .disabled(resolving != nil)
                                .onHover { inside in
                                    if inside { hovered = item } else if hovered == item { hovered = nil }
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .onChange(of: query) {
                    if let first = items.first { proxy.scrollTo(first, anchor: .top) }
                }
                .onChange(of: highlighted) { _, item in
                    if let item { proxy.scrollTo(item) }
                }
                .onChange(of: items) { _, current in
                    if let highlighted, !current.contains(highlighted) {
                        self.highlighted = nil
                    }
                    if let hovered, !current.contains(hovered) {
                        self.hovered = nil
                    }
                }
                .onChange(of: search.hasSearched) { _, hasSearched in
                    emptyMessageTask?.cancel()
                    if hasSearched && items.isEmpty && !search.failed {
                        // Brief settle delay avoids flashing "No matches." on a
                        // stale empty callback from an earlier query.
                        emptyMessageTask = Task {
                            try? await Task.sleep(for: .milliseconds(250))
                            guard !Task.isCancelled else { return }
                            showEmptyMessage = true
                        }
                    } else {
                        showEmptyMessage = false
                    }
                }
                .overlay {
                    if trimmedQuery.isEmpty {
                        Text("Type any city or town — it keeps its own name\neven when its time zone is named after another city.")
                            .multilineTextAlignment(.center)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding()
                    } else if items.isEmpty {
                        if search.failed {
                            Text("No matches. City search needs a network connection.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else if search.isSearching {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Searching…")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        } else if showEmptyMessage {
                            Text("No matches.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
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
        .onDisappear {
            emptyMessageTask?.cancel()
            cancelResolve()
        }
    }

    private func row(title: String, detail: String, busy: Bool, item: SearchItem) -> some View {
        let isHighlighted = highlighted == item
        let isHovered = hovered == item && !isHighlighted
        return HStack {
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
        .background(
            isHighlighted ? Color.accentColor.opacity(0.18) : isHovered ? Color.primary.opacity(0.06) : Color.clear,
            in: .rect(cornerRadius: 5)
        )
        .contentShape(.rect)
    }

    private func moveHighlight(by delta: Int) {
        let currentItems = items
        guard !currentItems.isEmpty else {
            highlighted = nil
            return
        }
        hovered = nil
        if let current = highlighted, let index = currentItems.firstIndex(of: current) {
            highlighted = currentItems[(index + delta + currentItems.count) % currentItems.count]
        } else {
            highlighted = delta > 0 ? currentItems.first : currentItems.last
        }
    }

    private func addSelected() {
        guard resolving == nil else { return }
        let target = highlighted.flatMap { items.contains($0) ? $0 : nil } ?? items.first
        switch target {
        case .completion(let completion):
            add(completion)
        case .zone(let id):
            if let place = search.zoneMatches.first(where: { $0.id == id }) {
                finish(place)
            }
        case nil:
            break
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
