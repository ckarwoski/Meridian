import Foundation
import MapKit
import Observation

/// Finds places by name. Cities and towns come from MapKit, so "Slough" is
/// Slough (in Europe/London), not London. Time zone identifiers and names are
/// matched locally too, for "UTC", "Pacific Time" and offline use.
@MainActor @Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var completions: [MKLocalSearchCompletion] = []
    private(set) var zoneMatches: [Place] = []
    private(set) var isSearching = false
    private(set) var hasSearched = false
    private(set) var failed = false

    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    /// The trimmed query that `completions` must belong to.
    @ObservationIgnored private var currentQuery = ""
    /// Cached time-zone search index so per-keystroke filtering stays instant.
    private static let zoneIndexData: (entries: [ZoneEntry], canonicalByAbbreviation: [String: String]) = buildZoneIndex()

    private struct ZoneEntry: Sendable {
        let identifier: String
        let cityName: String
        let genericName: String
        let abbreviations: Set<String>
        let isCanonical: Bool
    }

    private static func buildZoneIndex() -> (entries: [ZoneEntry], canonicalByAbbreviation: [String: String]) {
        // Sample both January and July so standard and daylight abbreviations
        // (e.g. EST/EDT, CET/CEST, GMT/BST) match year-round, and include
        // en_GB short names so European abbreviations work on US-locale Macs.
        let utc = TimeZone(identifier: "UTC")!
        let winter = CivilDay(year: 2026, month: 1, day: 15).noon(in: utc)
        let summer = CivilDay(year: 2026, month: 7, day: 15).noon(in: utc)
        let extraLocales = [Locale.current, Locale(identifier: "en_GB")]
        let enUS = Locale(identifier: "en_US")

        func isNamedAbbreviation(_ text: String) -> Bool {
            !text.hasPrefix("GMT+") && !text.hasPrefix("GMT-") && !text.hasPrefix("GMT−")
        }

        // Fingerprint to map legacy aliases in TimeZone.abbreviationDictionary
        // (e.g. "Asia/Calcutta" for IST) to their modern known identifier ("Asia/Kolkata").
        struct ZoneKey: Hashable {
            let genericName: String
            let winterOffset: Int
            let summerOffset: Int
        }
        func key(for zone: TimeZone) -> ZoneKey? {
            guard let name = zone.localizedName(for: .generic, locale: enUS) else { return nil }
            return ZoneKey(
                genericName: name,
                winterOffset: zone.secondsFromGMT(for: winter),
                summerOffset: zone.secondsFromGMT(for: summer)
            )
        }

        let knownIDs = TimeZone.knownTimeZoneIdentifiers
        let knownSet = Set(knownIDs)
        var knownIDsByKey: [ZoneKey: [String]] = [:]
        for id in knownIDs {
            if let zone = TimeZone(identifier: id), let zoneKey = key(for: zone) {
                knownIDsByKey[zoneKey, default: []].append(id)
            }
        }

        var canonicalByAbbreviation: [String: String] = [:]
        var dictAbbreviationsByID: [String: Set<String>] = [:]
        for (abbr, rawID) in TimeZone.abbreviationDictionary {
            let upper = abbr.uppercased()
            let resolvedID: String
            if knownSet.contains(rawID) {
                resolvedID = rawID
            } else if rawID.contains("/"),
                      let zone = TimeZone(identifier: rawID),
                      let zoneKey = key(for: zone),
                      let modern = knownIDsByKey[zoneKey]?.first {
                // Only map Continent/City legacy aliases (e.g. IST → Asia/Kolkata → Asia/Calcutta),
                // never bare UTC/GMT identifiers which would match unrelated GMT zones like Africa/Abidjan.
                resolvedID = modern
            } else {
                continue
            }
            canonicalByAbbreviation[upper] = resolvedID
            dictAbbreviationsByID[resolvedID, default: []].insert(upper)
        }
        let canonicalIDs = Set(canonicalByAbbreviation.values)

        let entries = knownIDs.map { identifier in
            let zone = TimeZone(identifier: identifier)
            let generic = zone?.localizedName(for: .generic, locale: .current) ?? identifier
            var abbreviations = dictAbbreviationsByID[identifier] ?? []
            if let zone {
                for sample in [winter, summer] {
                    if let abbr = zone.abbreviation(for: sample), isNamedAbbreviation(abbr) {
                        abbreviations.insert(abbr.uppercased())
                    }
                }
                for locale in extraLocales {
                    for style: TimeZone.NameStyle in [.shortStandard, .shortDaylightSaving] {
                        if let name = zone.localizedName(for: style, locale: locale), isNamedAbbreviation(name) {
                            abbreviations.insert(name.uppercased())
                        }
                    }
                }
            }
            return ZoneEntry(
                identifier: identifier,
                cityName: Place.cityName(of: identifier),
                genericName: generic,
                abbreviations: abbreviations,
                isCanonical: canonicalIDs.contains(identifier)
            )
        }
        return (entries, canonicalByAbbreviation)
    }

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address
        // Towns and cities only: street names aren't useful here.
        completer.addressFilter = MKAddressFilter(including: [.locality, .subLocality, .subAdministrativeArea])
    }

    func update(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        failed = false
        zoneMatches = Self.zones(matching: trimmed)
        // Drop the old query's places now rather than when MapKit replies, so
        // Return can't add London after the field changes to "UTC".
        let changed = trimmed != currentQuery
        if changed {
            completions = []
            hasSearched = false
        }
        currentQuery = trimmed
        if trimmed.isEmpty {
            isSearching = false
            hasSearched = false
            // Don't blank queryFragment here: that fails later with an error
            // that would land on the next query.
            completer.cancel()
        } else {
            if changed { isSearching = true }
            // cancel() keeps the old fragment, and setting the same fragment
            // again starts no search, so clearing and retyping "London" would
            // leave Places empty. Nudge it so a new search runs.
            if changed && completer.queryFragment == trimmed { completer.queryFragment = "" }
            completer.queryFragment = trimmed
        }
    }

    /// Looks up the completion's time zone and returns it as a place.
    func resolve(_ completion: MKLocalSearchCompletion) async throws -> Place {
        let request = MKLocalSearch.Request(completion: completion)
        request.resultTypes = .address
        let response = try await MKLocalSearch(request: request).start()
        guard let item = response.mapItems.first(where: { $0.timeZone != nil }), let zone = item.timeZone else {
            throw SearchError.noTimeZone
        }
        let name = item.name ?? completion.title
        let coordinate = item.location.coordinate
        return Place(
            name: name,
            detail: completion.subtitle,
            timeZoneID: zone.identifier,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
    }

    /// Finds coordinates for a place saved without them, by searching its
    /// name. Only accepts a match in the place's own time zone, so a
    /// same-named town elsewhere can't paint the wrong daylight.
    static func coordinates(for place: Place) async -> (latitude: Double, longitude: Double)? {
        let request = MKLocalSearch.Request()
        let hasRegion = !place.detail.isEmpty && place.detail != Place.current().detail
        request.naturalLanguageQuery = hasRegion ? "\(place.name), \(place.detail)" : place.name
        request.resultTypes = .address
        guard let response = try? await MKLocalSearch(request: request).start(),
              let item = response.mapItems.first(where: { $0.timeZone?.identifier == place.timeZoneID }) else {
            return nil
        }
        let coordinate = item.location.coordinate
        return (coordinate.latitude, coordinate.longitude)
    }

    enum SearchError: LocalizedError {
        case noTimeZone
        var errorDescription: String? { "MapKit didn't return a time zone for that place." }
    }

    /// Takes completer results unless the field is empty, so a late reply
    /// can't repopulate a cleared field. The completer can't say which query
    /// a reply answers, so one for an earlier non-empty query still gets in.
    func accept(_ results: [MKLocalSearchCompletion]) {
        guard !currentQuery.isEmpty else { return }
        isSearching = false
        hasSearched = true
        failed = false
        completions = Array(results.prefix(8))
    }

    func fail() {
        guard !currentQuery.isEmpty else { return }
        isSearching = false
        hasSearched = true
        completions = []
        failed = true
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            accept(self.completer.results)
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        MainActor.assumeIsolated {
            fail()
        }
    }

    static func zones(matching query: String) -> [Place] {
        guard query.count >= 2 else { return [] }
        let underscored = query.replacing(" ", with: "_")
        let upper = query.uppercased()
        let canonicalID = zoneIndexData.canonicalByAbbreviation[upper]

        var matched = zoneIndexData.entries.filter { entry in
            entry.identifier.localizedCaseInsensitiveContains(underscored)
                || entry.genericName.localizedCaseInsensitiveContains(query)
                || entry.abbreviations.contains(upper)
        }

        // Rank canonical / exact matches ahead of alphabetical minor zones so
        // "EST" or "Eastern" surfaces America/New_York instead of Atikokan.
        func rank(_ entry: ZoneEntry) -> Int {
            if entry.identifier.caseInsensitiveCompare(query) == .orderedSame { return 0 }
            if let canonicalID, entry.identifier == canonicalID { return 1 }
            if entry.cityName.caseInsensitiveCompare(query) == .orderedSame { return 2 }
            if entry.abbreviations.contains(upper) { return 3 }
            if entry.cityName.range(of: query, options: [.anchored, .caseInsensitive]) != nil { return 4 }
            if entry.isCanonical { return 5 }
            return 6
        }
        matched.sort { rank($0) < rank($1) }

        var places = matched.prefix(6).map { entry in
            Place(name: entry.cityName, detail: "\(entry.genericName) · \(entry.identifier)", timeZoneID: entry.identifier)
        }

        // Offer UTC only for a prefix of its abbreviation or full name, so
        // "time" or "in" don't pin it to the top. Three letters for the full
        // name, so "co" stays a city search.
        func starts(_ name: String) -> Bool {
            name.range(of: query, options: [.anchored, .caseInsensitive]) != nil
        }
        let meansUTC = starts("UTC") || (query.count >= 3 && (starts("Coordinated Universal Time") || starts("Universal Time")))
        if meansUTC {
            places.removeAll { $0.timeZoneID == "UTC" }
            let utcGeneric = TimeZone(identifier: "UTC")?.localizedName(for: .generic, locale: .current) ?? "UTC"
            places.insert(Place(name: "UTC", detail: "\(utcGeneric) · UTC", timeZoneID: "UTC"), at: 0)
            if places.count > 6 { places.removeLast() }
        }
        return places
    }
}
