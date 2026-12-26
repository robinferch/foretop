import SwiftUI

struct ObjectFilter: Codable, Equatable {
    enum Sort: String, Codable, CaseIterable, Identifiable {
        case relevance
        case newest = "date_desc", oldest = "date_asc"
        case bestScore = "score_desc", worstScore = "score_asc"
        case fastest = "speed_desc", slowest = "speed_asc"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .relevance: String(localized: "Best match")
            case .newest: String(localized: "Newest first")
            case .oldest: String(localized: "Oldest first")
            case .bestScore: String(localized: "Highest score")
            case .worstScore: String(localized: "Lowest score")
            case .fastest: String(localized: "Fastest")
            case .slowest: String(localized: "Slowest")
            }
        }
    }
    enum Choice: String, Codable, CaseIterable, Identifiable {
        case any, yes, no
        var id: String { rawValue }
        var query: String? { self == .any ? nil : self == .yes ? "1" : "0" }
    }

    var cameras: Set<String> = []
    var labels: Set<String> = []
    var subLabels: Set<String> = []
    var attributes: Set<String> = []
    var plates: Set<String> = []
    var zones: Set<String> = []
    var from: Date?
    var to: Date?
    /// Minutes since midnight.
    var dayStart = 0
    var dayEnd = 1440
    var minScore = 0.0
    var maxScore = 1.0
    var minSpeed = 0.0
    var maxSpeed = 0.0
    var snapshot = Choice.any
    var clip = Choice.any
    var submitted = Choice.any
    var favourites = false
    var inProgress = false
    var searchesThumbnails = true
    var searchesDescriptions = true
    var sort = Sort.newest

    var isActive: Bool {
        var plain = ObjectFilter()
        plain.searchesThumbnails = searchesThumbnails
        plain.searchesDescriptions = searchesDescriptions
        plain.sort = sort
        return self != plain
    }
    var count: Int {
        [!cameras.isEmpty, !labels.isEmpty, !subLabels.isEmpty, !attributes.isEmpty, !plates.isEmpty, !zones.isEmpty, from != nil || to != nil, dayStart > 0 || dayEnd < 1440,
         minScore > 0 || maxScore < 1, minSpeed > 0 || maxSpeed > 0, snapshot != .any, clip != .any, submitted != .any, favourites, inProgress].count { $0 }
    }

    private static func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
    private static func list(_ values: Set<String>) -> String? { values.isEmpty ? nil : values.sorted().joined(separator: ",") }

    var query: [String: String?] {
        [
            "cameras": Self.list(cameras), "labels": Self.list(labels), "sub_labels": Self.list(subLabels), "attributes": Self.list(attributes),
            "recognized_license_plate": Self.list(plates), "zones": Self.list(zones),
            "after": from.map { "\($0.timeIntervalSince1970)" }, "before": to.map { "\($0.timeIntervalSince1970)" },
            "time_range": dayStart > 0 || dayEnd < 1440 ? "\(Self.clock(dayStart)),\(Self.clock(dayEnd))" : nil,
            "min_score": minScore > 0 ? "\(minScore)" : nil, "max_score": maxScore < 1 ? "\(maxScore)" : nil,
            "min_speed": minSpeed > 0 ? "\(minSpeed)" : nil, "max_speed": maxSpeed > 0 ? "\(maxSpeed)" : nil,
            "has_snapshot": snapshot.query, "has_clip": clip.query, "is_submitted": submitted.query,
            "favorites": favourites ? "1" : nil, "in_progress": inProgress ? "1" : nil, "timezone": TimeZone.current.identifier,
        ]
    }
}

struct SavedSearch: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var text: String
    var filter: ObjectFilter

    private static func key(_ server: UUID) -> String { "savedSearches.\(server)" }
    static func load(_ server: UUID) -> [SavedSearch] {
        UserDefaults.standard.data(forKey: key(server)).flatMap { try? JSONDecoder().decode([SavedSearch].self, from: $0) } ?? []
    }
    static func save(_ items: [SavedSearch], _ server: UUID) { UserDefaults.standard.set(try? JSONEncoder().encode(items), forKey: key(server)) }
}

struct ObjectFilterSheet: View {
    @Binding var filter: ObjectFilter
    let hasText: Bool
    @Environment(ServerSession.self) private var session
    @State private var labels: [String] = []
    @State private var subLabels: [String] = []
    @State private var attributes: [String] = []
    @State private var plates: [String] = []

    var body: some View {
        SheetScaffold(title: String(localized: "Filter")) {
            Form {
                Section {
                    Picker("Sort by", selection: $filter.sort) {
                        ForEach(ObjectFilter.Sort.allCases.filter { $0 != .relevance || hasText }) { Text($0.title).tag($0) }
                    }
                    if session.config.semanticSearch {
                        Toggle("Search by picture", isOn: $filter.searchesThumbnails).disabled(!filter.searchesDescriptions)
                        Toggle("Search in descriptions", isOn: $filter.searchesDescriptions).disabled(!filter.searchesThumbnails)
                    }
                }
                Section("When") {
                    OptionalDate(title: String(localized: "From"), date: $filter.from)
                    OptionalDate(title: String(localized: "To"), date: $filter.to)
                    MinutePicker(title: String(localized: "Time of day, from"), minutes: $filter.dayStart)
                    MinutePicker(title: String(localized: "Time of day, to"), minutes: $filter.dayEnd)
                }
                Section("Score") {
                    LabeledContent("At least", value: percentText(filter.minScore))
                    Slider(value: $filter.minScore, in: 0...1, step: 0.01) { Text("Lowest score") }
                    LabeledContent("At most", value: percentText(filter.maxScore))
                    Slider(value: $filter.maxScore, in: 0...1, step: 0.01) { Text("Highest score") }
                }
                Section("Speed") {
                    LabeledContent("At least") { TextField("Any", value: $filter.minSpeed, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    LabeledContent("At most") { TextField("Any", value: $filter.maxSpeed, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                }
                Section("Media") {
                    Toggle("Favourites only", isOn: $filter.favourites)
                    Toggle("Still in view", isOn: $filter.inProgress)
                    choice(String(localized: "Has snapshot"), $filter.snapshot)
                    choice(String(localized: "Has video"), $filter.clip)
                    if session.config.plus { choice(String(localized: "Sent to Frigate+"), $filter.submitted) }
                }
                SelectionSection(title: String(localized: "Cameras"), options: session.cameras.map(\.name), selection: $filter.cameras, name: session.title)
                SelectionSection(title: String(localized: "Objects"), options: labels, selection: $filter.labels, symbol: LabelSymbol.name)
                SelectionSection(title: String(localized: "Names and carriers"), options: subLabels, selection: $filter.subLabels)
                SelectionSection(title: String(localized: "Attributes"), options: attributes, selection: $filter.attributes)
                SelectionSection(title: String(localized: "Number plates"), options: plates, selection: $filter.plates, name: { $0 })
                SelectionSection(title: String(localized: "Zones"), options: session.config.zones, selection: $filter.zones)
                Button("Reset Filter", role: .destructive) { filter = ObjectFilter() }.disabled(!filter.isActive)
            }
        }
        .task {
            async let labels = session.client.get("labels", as: [String].self)
            async let names = session.client.get("sub_labels", ["split_joined": "1"], as: [String?].self)
            async let attributes = session.client.get("classification/attributes", as: [String].self)
            async let plates = session.client.get("recognized_license_plates", as: [String?].self)
            self.labels = (try? await labels) ?? session.config.trackedLabels
            subLabels = ((try? await names) ?? []).compactMap(\.self)
            self.attributes = (try? await attributes) ?? []
            self.plates = ((try? await plates) ?? []).compactMap(\.self)
        }
    }

    private func choice(_ title: String, _ selection: Binding<ObjectFilter.Choice>) -> some View {
        Picker(title, selection: selection) {
            Text("Any").tag(ObjectFilter.Choice.any)
            Text("Yes").tag(ObjectFilter.Choice.yes)
            Text("No").tag(ObjectFilter.Choice.no)
        }
    }
}

struct OptionalDate: View {
    let title: String
    @Binding var date: Date?
    var body: some View {
        if let value = date {
            HStack {
                DatePicker(title, selection: Binding { value } set: { date = $0 })
                Button("Clear \(title)", systemImage: "xmark.circle.fill") { date = nil }.labelStyle(.iconOnly).foregroundStyle(.tertiary).buttonStyle(.borderless)
            }
        } else {
            LabeledContent(title) { Button("Any time") { date = .now } }
        }
    }
}

private struct MinutePicker: View {
    let title: String
    @Binding var minutes: Int
    var body: some View {
        Picker(title, selection: $minutes) {
            ForEach(0...48, id: \.self) { step in
                Text(step == 48 ? String(localized: "Midnight") : (Calendar.current.date(bySettingHour: step / 2, minute: step % 2 * 30, second: 0, of: .now) ?? .now).formatted(date: .omitted, time: .shortened)).tag(step * 30)
            }
        }
    }
}
