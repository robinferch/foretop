import SwiftUI

struct ReviewScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @AppStorage("reviewSeverity") private var severity = Severity.alert
    @State private var filter = ReviewFilter()
    /// Nil shows the last 24 hours.
    @State private var day: Date?
    @State private var state = Loadable<[ReviewItem]>.loading
    @State private var summary: JSONValue = .null
    @State private var recorded: Set<String> = []
    @State private var selected: Set<String> = []
    @State private var isSelecting = false
    @State private var picksDay = false
    @State private var showsFilter = false
    @State private var report: ReviewReport?
    @State private var confirmsDelete = false
    @State private var export: ExportRequest?

    private var span: (start: Double, end: Double) {
        guard let day else { return (Date.now.timeIntervalSince1970 - 86_400, Date.now.timeIntervalSince1970) }
        let start = Calendar.current.startOfDay(for: day).timeIntervalSince1970
        return (start, start + 86_400)
    }

    private var items: [ReviewItem] { (state.value ?? []).filter { $0.severity == severity && (filter.showsReviewed || !$0.has_been_reviewed) } }
    private var hours: [(title: String, items: [ReviewItem])] {
        let groups = Dictionary(grouping: items) { (Calendar.current.dateInterval(of: .hour, for: $0.start)?.start ?? $0.start) }
        return groups.keys.sorted(by: >).map { hour in
            (day == nil && !Calendar.current.isDateInToday(hour) ? String(localized: "\(hour.shortClock) yesterday") : hour.shortClock, groups[hour]!.sorted { $0.start_time > $1.start_time })
        }
    }

    private func pending(_ severity: Severity) -> Int { (state.value ?? []).count { $0.severity == severity && !$0.has_been_reviewed } }

    var body: some View {
        Group {
            if severity == .motion {
                MotionReview(start: span.start, end: span.end, cameras: filter.cameras).id("\(span.start.rounded())-\(filter.cameras.hashValue)")
            } else {
                ScrollView {
                    LoadView(state: state, retry: load) { _ in list }
                }
                .refreshable { await load() }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Severity", selection: $severity) {
                Text(label(.alert)).tag(Severity.alert)
                Text(label(.detection)).tag(Severity.detection)
                Text("Motion").tag(Severity.motion)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .navigationTitle(isSelecting ? String(localized: "\(selected.count) selected") : day.map(\.dayTitle) ?? String(localized: "Last 24 hours"))
        .toolbar { toolbar }
        .task(id: "\(day?.dayKey ?? "")|\(filter.cameraQuery)|\(filter.labelQuery)|\(filter.zoneQuery)|\(filter.showsReviewed)") { await load() }
        .task(id: session.socket.reviewRevision) {
            // Several updates arrive per event; one refresh is enough.
            guard session.socket.reviewRevision > 0 else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { await load() }
        }
        .sheet(isPresented: $picksDay) {
            DayPicker(day: Binding { day ?? .now } set: { day = $0 }, marks: marks, recorded: recorded)
        }
        .sheet(isPresented: $showsFilter) { ReviewFilterSheet(filter: $filter) }
        .sheet(item: $report) { ReportSheet(report: $0) }
        .sheet(item: $export) { ExportSheet(request: $0) }
        .confirmationDialog("Delete \(selected.count) items?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: { Text("This also deletes their recordings from the server.") }
        .onChange(of: isSelecting) { _, on in if !on { selected = [] } }
    }

    private func label(_ severity: Severity) -> String {
        let count = pending(severity)
        return count > 0 ? "\(severity.title) \(count)" : severity.title
    }

    private var marks: [String: Int] {
        (summary.object ?? [:]).compactMapValues { value in (value["total_alert"].int ?? 0) - (value["reviewed_alert"].int ?? 0) }
    }

    @ViewBuilder private var list: some View {
        if items.isEmpty {
            ContentUnavailableView {
                Label(filter.isActive ? "Nothing matches your filter" : "All caught up", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle" : "checkmark.circle")
            } description: {
                Text(filter.isActive ? "Try fewer cameras, objects or zones." : "There are no \(severity.title.inSentence) left to review for this time.")
            } actions: {
                if filter.isActive { Button("Clear Filter") { filter = ReviewFilter(showsReviewed: filter.showsReviewed) } }
                else if !filter.showsReviewed { Button("Show Reviewed") { filter.showsReviewed = true } }
            }
            .frame(minHeight: 360)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 16)], alignment: .leading, spacing: 10, pinnedViews: []) {
                ForEach(hours, id: \.title) { hour in
                    Section {
                        ForEach(hour.items) { item in cell(item) }
                    } header: {
                        Text(hour.title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 14)
                    }
                }
            }
            .padding(.horizontal)
            if !isSelecting, pending(severity) > 0 {
                Button("Mark All as Reviewed", systemImage: "checkmark") {
                    Task { await mark(items.filter { !$0.has_been_reviewed }.map(\.id), true) }
                }
                .buttonStyle(.glass)
                .padding(.vertical, 28)
            }
        }
    }

    @ViewBuilder private func cell(_ item: ReviewItem) -> some View {
        if isSelecting {
            Button { if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) } } label: {
                HStack {
                    Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle").font(.title3)
                        .foregroundStyle(selected.contains(item.id) ? Color.starboard : .secondary)
                    ReviewRow(item: item)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected.contains(item.id) ? .isSelected : [])
        } else {
            NavigationLink(value: Route.review(item.id)) { ReviewRow(item: item) }
                .buttonStyle(.plain)
                .contextMenu { ReviewMenu(items: [item], changed: load) } preview: {
                    AnimatedRemoteImage(path: "api/review/\(item.id)/preview?format=gif", still: item.thumbnailPath).frame(width: 320, height: 180)
                }
                .accessibilityIdentifier("review-item")
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(selected.count == items.count ? "Deselect All" : "Select All") { selected = selected.count == items.count ? [] : Set(items.map(\.id)) }
            }
            ToolbarItem(placement: .topBarTrailing) { Button("Done", role: .confirm) { isSelecting = false } }
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Mark as Reviewed", systemImage: "checkmark") { Task { await mark(Array(selected), true); isSelecting = false } }
                Button("Mark as Unreviewed", systemImage: "circle.dashed") { Task { await mark(Array(selected), false); isSelecting = false } }
                if session.isAdmin {
                    Spacer()
                    Button("Export", systemImage: "square.and.arrow.down") {
                        let chosen = items.filter { selected.contains($0.id) }
                        export = ExportRequest(items: chosen)
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmsDelete = true }
                }
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Choose Day", systemImage: "calendar") { picksDay = true }.accessibilityIdentifier("review-day")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Filter", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") { showsFilter = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Select", systemImage: "checkmark.circle") { isSelecting = true }.disabled(items.isEmpty)
                    if day != nil { Button("Last 24 Hours", systemImage: "clock") { day = nil } }
                    Toggle("Show Reviewed", systemImage: "eye", isOn: $filter.showsReviewed)
                    if session.config.descriptionsEnabled {
                        Button("Summarise This Period", systemImage: "text.bubble") { report = ReviewReport(start: span.start, end: min(span.end, Date.now.timeIntervalSince1970)) }
                    }
                }
            }
        }
    }

    private func load() async {
        let span = span
        await $state.load {
            try await session.client.get("review", ["after": "\(span.start)", "before": "\(span.end)", "cameras": filter.cameraQuery, "labels": filter.labelQuery, "zones": filter.zoneQuery,
                                                    "reviewed": filter.showsReviewed ? nil : "0"], as: [ReviewItem].self)
        }
        let zone = TimeZone.current.identifier
        async let next = session.client.get("review/summary", ["timezone": zone], as: JSONValue.self)
        async let days = session.client.get("recordings/summary", ["timezone": zone], as: JSONValue.self)
        if let next = try? await next { summary = next }
        if let days = try? await days { recorded = Set(days.keys) }
    }

    private func mark(_ ids: [String], _ reviewed: Bool) async {
        await model.perform(reviewed ? String(localized: "Marked as reviewed") : String(localized: "Marked as unreviewed")) { try await ReviewMenu.mark(session, ids, reviewed) }
        await load()
    }

    private func delete() async {
        await model.perform(String(localized: "Deleted")) { try await session.client.call(.post, "reviews/delete", body: ["ids": .array(selected.map(JSONValue.string))]) }
        isSelecting = false
        await load()
    }
}

struct ReviewRow: View {
    let item: ReviewItem
    var showsCamera = true
    @Environment(ServerSession.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize

    private var detail: String {
        var parts = showsCamera ? [session.title(item.camera)] : []
        parts += (item.data.zones ?? []).map { session.config.zoneTitle($0, camera: item.camera) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 14) {
            RemoteImage(path: item.thumbnailPath, maxPixels: 480)
                .frame(width: 144, height: 84)
                .overlay(alignment: .bottomTrailing) {
                    Text(item.end_time.map { durationText(max(1, $0 - item.start_time)) } ?? String(localized: "Now"))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(item.end_time == nil ? Color.port : .black.opacity(0.6), in: .capsule)
                        .padding(6)
                }
                .clipShape(.rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    ForEach(item.labels.prefix(3), id: \.self) { Image(systemName: LabelSymbol.name(for: $0)).font(.footnote).foregroundStyle(item.severity.color) }
                    Text(item.start.clock).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(item.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? 5 : 2)
                if !detail.isEmpty { Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer(minLength: 0)
            if !item.has_been_reviewed { Circle().fill(item.severity.color).frame(width: 8, height: 8) }
        }
        .opacity(item.has_been_reviewed ? 0.65 : 1)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([item.title, session.title(item.camera), item.start.formatted(date: .abbreviated, time: .shortened), item.has_been_reviewed ? nil : String(localized: "not reviewed")].compactMap(\.self).joined(separator: ", "))
    }
}

/// Context menu for review items.
struct ReviewMenu: View {
    let items: [ReviewItem]
    let changed: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session

    static func mark(_ session: ServerSession, _ ids: [String], _ reviewed: Bool) async throws {
        try await session.client.call(.post, "reviews/viewed", body: ["ids": .array(ids.map(JSONValue.string)), "reviewed": .bool(reviewed)])
    }

    var body: some View {
        let reviewed = items.allSatisfy(\.has_been_reviewed)
        Button(reviewed ? "Mark as Unreviewed" : "Mark as Reviewed", systemImage: reviewed ? "circle.dashed" : "checkmark") {
            run(reviewed ? String(localized: "Marked as unreviewed") : String(localized: "Marked as reviewed")) { try await Self.mark(session, items.map(\.id), !reviewed) }
        }
        if let item = items.first, items.count == 1 {
            ForEach((item.data.detections ?? []).prefix(4), id: \.self) { id in NavigationLink(value: Route.object(id)) { Label("Object Details", systemImage: "viewfinder") } }
        }
        if session.isAdmin {
            Button("Export", systemImage: "square.and.arrow.down") {
                run(String(localized: "Export started. Find it in Exports.")) {
                    for item in items {
                        try await session.client.call(.post, "export/\(item.camera)/start/\(item.start_time - 5)/end/\((item.end_time ?? Date.now.timeIntervalSince1970) + 5)", body: ["source": "recordings", "name": .string(item.title), "image_path": .string(item.thumb_path)])
                    }
                }
            }
            Button("Delete with Recording", systemImage: "trash", role: .destructive) {
                run(String(localized: "Deleted")) { try await session.client.call(.post, "reviews/delete", body: ["ids": .array(items.map { .string($0.id) })]) }
            }
        }
    }

    private func run(_ success: String, _ work: @escaping () async throws -> Void) {
        Task {
            if await model.perform(success, work) { await changed() }
        }
    }
}

struct ReviewReport: Identifiable {
    let start: Double
    let end: Double
    var id: Double { start }
}

struct ReportSheet: View {
    let report: ReviewReport
    @Environment(ServerSession.self) private var session
    @State private var state = Loadable<String>.loading

    var body: some View {
        SheetScaffold(title: String(localized: "Summary")) {
            ScrollView {
                LoadView(state: state, retry: load) { MarkdownText(text: $0).frame(maxWidth: .infinity, alignment: .leading).padding() }
                if case .loading = state { Text("The AI provider is reading this period. This can take a few minutes.").font(.footnote).foregroundStyle(.secondary) }
            }
            .task { await load() }
        }
    }

    private func load() async {
        await $state.load {
            try await session.client.call(.post, "review/summarize/start/\(report.start)/end/\(report.end)", timeout: 600)["summary"].string ?? ""
        }
    }
}

/// Renders the small Markdown subset language models write.
struct MarkdownText: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#") {
                    Text(inline(trimmed.drop { $0 == "#" || $0 == " " }.description)).font(.headline).padding(.top, 6)
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline) { Text("•"); Text(inline(String(trimmed.dropFirst(2)))) }
                } else if !trimmed.isEmpty {
                    Text(inline(trimmed))
                }
            }
        }
        .textSelection(.enabled)
    }

    /// Joins lines that were wrapped at a fixed width, as in licence texts.
    private var lines: [String] {
        text.components(separatedBy: "\n").reduce(into: []) { result, line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let startsBlock = trimmed.isEmpty || ["#", "- ", "* ", "|"].contains { trimmed.hasPrefix($0) }
            if !startsBlock, let last = result.last, last.count > 55, !last.hasPrefix("#") { result[result.count - 1] += " " + trimmed } else { result.append(trimmed) }
        }
    }

    private func inline(_ line: String) -> AttributedString {
        (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(line)
    }
}
