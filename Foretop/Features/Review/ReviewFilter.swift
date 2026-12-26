import SwiftUI

struct ReviewFilter: Equatable {
    var cameras: Set<String> = []
    var labels: Set<String> = []
    var zones: Set<String> = []
    var showsReviewed = false

    var isActive: Bool { !cameras.isEmpty || !labels.isEmpty || !zones.isEmpty }
    var cameraQuery: String { Self.query(cameras) }
    var labelQuery: String { Self.query(labels) }
    var zoneQuery: String { Self.query(zones) }
    static func query(_ values: Set<String>) -> String { values.isEmpty ? "all" : values.sorted().joined(separator: ",") }
}

/// Multi-select list used by every filter sheet.
struct SelectionSection: View {
    let title: String
    let options: [String]
    @Binding var selection: Set<String>
    var name: (String) -> String = { $0.labelName }
    var symbol: ((String) -> String)?

    var body: some View {
        if !options.isEmpty {
            Section {
                ForEach(options, id: \.self) { option in
                    Button {
                        if selection.contains(option) { selection.remove(option) } else { selection.insert(option) }
                    } label: {
                        HStack {
                            if let symbol { Label(name(option), systemImage: symbol(option)) } else { Text(name(option)) }
                            Spacer()
                            if selection.contains(option) { Image(systemName: "checkmark").foregroundStyle(Color.starboard).fontWeight(.semibold) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection.contains(option) ? .isSelected : [])
                }
            } header: {
                HStack {
                    Text(title)
                    Spacer()
                    if !selection.isEmpty { Button("Clear") { selection = [] }.font(.footnote) }
                }
            }
        }
    }
}

struct ReviewFilterSheet: View {
    @Binding var filter: ReviewFilter
    @Environment(ServerSession.self) private var session

    var body: some View {
        SheetScaffold(title: String(localized: "Filter")) {
            Form {
                Toggle("Show reviewed items", isOn: $filter.showsReviewed)
                SelectionSection(title: String(localized: "Cameras"), options: session.cameras.filter(\.inReview).map(\.name), selection: $filter.cameras, name: session.title)
                SelectionSection(title: String(localized: "Objects and sounds"), options: session.config.trackedLabels, selection: $filter.labels, symbol: LabelSymbol.name)
                SelectionSection(title: String(localized: "Zones"), options: session.config.zones, selection: $filter.zones)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Month view that marks days with recordings and with unreviewed items.
struct DayPicker: View {
    @Binding var day: Date
    /// Unreviewed alerts per day key.
    var marks: [String: Int] = [:]
    var recorded: Set<String> = []
    @Environment(\.dismiss) private var dismiss
    @State private var month: Date

    init(day: Binding<Date>, marks: [String: Int] = [:], recorded: Set<String> = []) {
        _day = day
        self.marks = marks
        self.recorded = recorded
        _month = State(initialValue: day.wrappedValue)
    }

    private var calendar: Calendar { .current }
    private var weeks: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let lead = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        return Array(repeating: nil, count: lead) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }
    private var weekdays: [String] {
        let names = calendar.veryShortStandaloneWeekdaySymbols
        return Array(names[(calendar.firstWeekday - 1)...] + names[..<(calendar.firstWeekday - 1)])
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.headline)
                Spacer()
                Button("Previous Month", systemImage: "chevron.left") { shift(-1) }
                Button("Next Month", systemImage: "chevron.right") { shift(1) }
                    .disabled(calendar.isDate(month, equalTo: .now, toGranularity: .month))
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 6) {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { Text($1).font(.caption.weight(.medium)).foregroundStyle(.secondary) }
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, date in cell(date) }
            }
            Button("Today") { pick(.now) }.buttonStyle(.bordered)
        }
        .padding(20)
        .frame(idealWidth: 340)
        .presentationDetents([.height(470)])
        .presentationCompactAdaptation(.sheet)
    }

    @ViewBuilder private func cell(_ date: Date?) -> some View {
        if let date {
            let selected = calendar.isDate(date, inSameDayAs: day)
            let key = date.dayKey
            Button { pick(date) } label: {
                VStack(spacing: 2) {
                    Text(date, format: .dateTime.day())
                        .fontWeight(recorded.contains(key) ? .semibold : .regular)
                        .foregroundStyle(selected ? AnyShapeStyle(Color(.systemBackground)) : recorded.contains(key) || recorded.isEmpty ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    Circle().fill((marks[key] ?? 0) > 0 ? Color.port : .clear).frame(width: 5, height: 5)
                }
                .frame(width: 42, height: 42)
                .background(selected ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(date > .now)
            .accessibilityLabel(date.formatted(date: .complete, time: .omitted) + ((marks[key] ?? 0) > 0 ? ", " + String(localized: "\(marks[key]!) to review") : ""))
            .accessibilityAddTraits(selected ? .isSelected : [])
        } else { Color.clear.frame(height: 42) }
    }

    private func shift(_ months: Int) { month = calendar.date(byAdding: .month, value: months, to: month) ?? month }
    private func pick(_ date: Date) {
        day = date
        dismiss()
    }
}
