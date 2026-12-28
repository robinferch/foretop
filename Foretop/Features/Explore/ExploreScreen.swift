import SwiftUI

struct ExploreScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var text = ""
    /// The text of the search on screen, which only changes on submit.
    @State private var submitted = ""
    @State private var filter = ObjectFilter()
    @State private var overview = Loadable<[TrackedObject]>.loading
    @State private var results = Loadable<[TrackedObject]>.loading
    @State private var reachedEnd = false
    @State private var isLoadingMore = false
    @State private var saved: [SavedSearch] = []
    @State private var showsFilter = false
    @State private var naming = false
    @State private var newName = ""
    @State private var isSelecting = false
    @State private var selected: Set<String> = []
    @State private var confirmsDelete = false

    private var isBrowsing: Bool { submitted.isEmpty && !filter.isActive && filter.sort == .newest }
    private var isSemantic: Bool { !submitted.isEmpty && session.config.semanticSearch }
    /// On iPhone, iOS 26 turns the tab bar into the search field. iOS 27 doesn't, and would hide the field above the title.
    private var placement: SearchFieldPlacement {
        if #available(iOS 27, *), UIDevice.current.userInterfaceIdiom == .phone { .navigationBarDrawer(displayMode: .always) } else { .automatic }
    }
    private var rows: [(label: String, items: [TrackedObject])] {
        let groups = Dictionary(grouping: overview.value ?? []) { $0.label }
        return groups.map { ($0.key, $0.value.sorted { $0.start_time > $1.start_time }) }.sorted { ($0.items.first?.start_time ?? 0) > ($1.items.first?.start_time ?? 0) }
    }

    var body: some View {
        ScrollView {
            if isBrowsing { browse } else { grid }
        }
        .refreshable { await load() }
        .navigationTitle(isSelecting ? "\(selected.count) selected" : "Explore")
        .searchable(text: $text, placement: placement, prompt: session.config.semanticSearch ? "Describe what you're looking for" : "Name, plate or object")
        .searchSuggestions {
            if text.isEmpty {
                ForEach(saved) { item in
                    Button { apply(item) } label: { Label(item.name, systemImage: "bookmark") }
                }
            }
        }
        .onSubmit(of: .search) { submitted = text.trimmingCharacters(in: .whitespaces) }
        .onChange(of: text) { _, new in if new.isEmpty { submitted = "" } }
        .toolbar { toolbar }
        .sheet(isPresented: $showsFilter) { ObjectFilterSheet(filter: $filter, hasText: !submitted.isEmpty) }
        .alert("Save this search", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                saved.append(SavedSearch(name: newName.isEmpty ? submitted : newName, text: submitted, filter: filter))
                SavedSearch.save(saved, session.id)
                model.show(.success, String(localized: "Search saved"))
            }
        }
        .confirmationDialog("Delete \(selected.count) objects?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await delete() } }
        } message: { Text("Their snapshots, tracking details and descriptions are deleted. Recordings stay.") }
        .onAppear { saved = SavedSearch.load(session.id) }
        .task(id: Request(text: submitted, filter: filter)) { await load() }
        .task(id: session.socket.eventRevision) {
            guard session.socket.eventRevision > 0, isBrowsing else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { await loadOverview() }
        }
    }

    private struct Request: Equatable { let text: String; let filter: ObjectFilter }

    // MARK: Overview

    private var browse: some View {
        LoadView(state: overview, empty: (String(localized: "Nothing tracked yet"), "viewfinder", String(localized: "Objects appear here as soon as Frigate detects them.")), isEmpty: \.isEmpty, retry: loadOverview) { _ in
            LazyVStack(alignment: .leading, spacing: 22) {
                if !saved.isEmpty {
                    ScrollView(.horizontal) {
                        HStack { ForEach(saved) { item in savedChip(item) } }.padding(.horizontal)
                    }
                    .scrollIndicators(.hidden)
                }
                ForEach(rows, id: \.label) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        Button { filter.labels = [row.label] } label: {
                            HStack(spacing: 8) {
                                Image(systemName: LabelSymbol.name(for: row.label)).foregroundStyle(Color.starboard)
                                Text(row.label.labelName).font(.headline)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal)
                        .accessibilityHint("Shows all of them")
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 10) { ForEach(row.items) { item in cell(item).frame(width: 128, height: 128) } }.padding(.horizontal)
                        }
                        .scrollIndicators(.hidden)
                        .frame(height: 128)
                    }
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func savedChip(_ item: SavedSearch) -> some View {
        Chip(title: item.name, symbol: "bookmark", isOn: false) { apply(item) }
            .contextMenu {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    saved.removeAll { $0.id == item.id }
                    SavedSearch.save(saved, session.id)
                }
            }
    }

    // MARK: Results

    private var grid: some View {
        LoadView(state: results, empty: (String(localized: "Nothing found"), "magnifyingglass", String(localized: "Try other words, or remove part of the filter.")), isEmpty: \.isEmpty, retry: load) { items in
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 6)], spacing: 6) {
                ForEach(items) { item in
                    cell(item).aspectRatio(1, contentMode: .fit)
                        .onAppear { if item.id == items.last?.id { Task { await loadMore() } } }
                }
            }
            .padding(.horizontal, 10)
            if isLoadingMore { ProgressView().padding() }
        }
    }

    @ViewBuilder private func cell(_ item: TrackedObject) -> some View {
        if isSelecting {
            Button { if selected.contains(item.id) { selected.remove(item.id) } else { selected.insert(item.id) } } label: {
                ObjectThumbnail(item: item).overlay(alignment: .topTrailing) {
                    Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(selected.contains(item.id) ? Color.starboard : .white).padding(6)
                }
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink(value: Route.object(item.id)) { ObjectThumbnail(item: item) }
                .buttonStyle(.plain)
                .contextMenu { ObjectMenu(item: item, changed: load) }
                .accessibilityIdentifier("object")
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarTrailing) { Button("Done", role: .confirm) { isSelecting = false; selected = [] } }
            ToolbarItem(placement: .bottomBar) { Button("Delete", systemImage: "trash", role: .destructive) { confirmsDelete = true }.disabled(selected.isEmpty) }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Filter", systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease") { showsFilter = true }
                    .badge(filter.count)
                    .accessibilityIdentifier("explore-filter")
            }
            if !isBrowsing {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("More", systemImage: "ellipsis") {
                        Button("Save Search", systemImage: "bookmark") { newName = submitted; naming = true }
                        if session.isAdmin { Button("Select", systemImage: "checkmark.circle") { isSelecting = true } }
                        Button("Reset", systemImage: "arrow.counterclockwise") { text = ""; submitted = ""; filter = ObjectFilter() }
                    }
                }
            }
        }
    }

    // MARK: Loading

    private func apply(_ item: SavedSearch) {
        text = item.text
        submitted = item.text
        filter = item.filter
    }

    private func load() async { isBrowsing ? await loadOverview() : await search() }

    private func loadOverview() async { await $overview.load { try await session.client.get("events/explore", ["limit": "12"], as: [TrackedObject].self) } }

    private func search() async {
        results = .loading
        reachedEnd = false
        await $results.load { try await page(0) }
    }

    private func page(_ offset: Int) async throws -> [TrackedObject] {
        var query = filter.query
        if isSemantic {
            query["query"] = submitted
            query["search_type"] = [filter.searchesThumbnails ? "thumbnail" : nil, filter.searchesDescriptions ? "description" : nil].compactMap(\.self).joined(separator: ",")
            query["limit"] = "100"
            if filter.sort != .newest { query["sort"] = filter.sort.rawValue }
            // The search route reads these as booleans and doesn't know the others.
            for key in ["favorites", "in_progress"] { query[key] = String?.none }
            reachedEnd = true
            return try await session.client.get("events/search", query, as: [TrackedObject].self)
        }
        if !submitted.isEmpty { return try await plainSearch(query) }
        query["limit"] = "60"
        query["offset"] = "\(offset)"
        query["sort"] = filter.sort == .relevance ? nil : filter.sort.rawValue
        let items = try await session.client.get("events", query, as: [TrackedObject].self)
        if items.count < 60 { reachedEnd = true }
        return items
    }

    /// Without semantic search, match labels, names and plates.
    private func plainSearch(_ base: [String: String?]) async throws -> [TrackedObject] {
        reachedEnd = true
        async let names = session.client.get("sub_labels", ["split_joined": "1"], as: [String?].self)
        async let plates = session.client.get("recognized_license_plates", as: [String?].self)
        func match(_ values: [String?]?) -> String { (values ?? []).compactMap(\.self).filter { $0.localizedCaseInsensitiveContains(submitted) }.joined(separator: ",") }
        let found = ["labels": match(session.config.trackedLabels), "sub_labels": match(try? await names), "recognized_license_plate": match(try? await plates)]
        var items: [String: TrackedObject] = [:]
        for (key, value) in found where !value.isEmpty {
            var query = base
            query[key] = value
            query["limit"] = "100"
            for item in try await session.client.get("events", query, as: [TrackedObject].self) { items[item.id] = item }
        }
        return items.values.sorted { $0.start_time > $1.start_time }
    }

    private func loadMore() async {
        guard !reachedEnd, !isLoadingMore, let items = results.value else { return }
        isLoadingMore = true
        if let next = try? await page(items.count) {
            let known = Set(items.map(\.id))
            results = .loaded(items + next.filter { !known.contains($0.id) })
        }
        isLoadingMore = false
    }

    private func delete() async {
        await model.perform(String(localized: "Deleted")) { try await session.client.call(.delete, "events/", body: ["event_ids": .array(selected.map(JSONValue.string))]) }
        isSelecting = false
        selected = []
        await load()
    }
}

struct ObjectThumbnail: View {
    let item: TrackedObject
    @Environment(ServerSession.self) private var session
    var body: some View {
        RemoteImage(path: item.thumbnailPath, maxPixels: 360, placeholder: item.isAudio ? "waveform" : "photo")
            .overlay(alignment: .bottomLeading) {
                if item.sub_label != nil || item.plate != nil || item.end_time == nil {
                    Text(item.end_time == nil ? String(localized: "Now") : item.title).font(.caption2.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(item.end_time == nil ? Color.port : .black.opacity(0.6), in: .capsule).padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                if item.retain_indefinitely == true { Image(systemName: "star.fill").font(.caption).foregroundStyle(Color.amber).shadow(radius: 2).padding(7) }
            }
            .clipShape(.rect(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.title), \(session.title(item.camera)), \(item.start.formatted(date: .abbreviated, time: .shortened))")
    }
}

struct ObjectMenu: View {
    let item: TrackedObject
    let changed: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session

    var body: some View {
        NavigationLink(value: Route.recording(camera: item.camera, time: item.start_time - 3)) { Label("Show in Recording", systemImage: "clock.arrow.circlepath") }
        if session.config.semanticSearch, !item.isAudio { NavigationLink(value: Route.similar(item.id)) { Label("Find Similar", systemImage: "sparkle.magnifyingglass") } }
        if session.isAdmin {
            let kept = item.retain_indefinitely == true
            Button(kept ? "Remove from Favourites" : "Add to Favourites", systemImage: kept ? "star.slash" : "star") {
                run(kept ? String(localized: "Removed from favourites") : String(localized: "Added to favourites")) { try await session.client.call(kept ? .delete : .post, "events/\(item.id)/retain") }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { run(String(localized: "Deleted")) { try await session.client.call(.delete, "events/\(item.id)") } }
        }
    }

    private func run(_ success: String, _ work: @escaping () async throws -> Void) {
        Task { if await model.perform(success, work) { await changed() } }
    }
}

struct SimilarScreen: View {
    let id: String
    @Environment(ServerSession.self) private var session
    @State private var state = Loadable<[TrackedObject]>.loading

    var body: some View {
        ScrollView {
            LoadView(state: state, empty: (String(localized: "Nothing similar"), "sparkle.magnifyingglass", String(localized: "Frigate hasn't seen anything that looks like this.")), isEmpty: \.isEmpty, retry: load) { items in
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 14) {
                    ForEach(items) { item in
                        NavigationLink(value: Route.object(item.id)) {
                            VStack(alignment: .leading, spacing: 4) {
                                ObjectThumbnail(item: item).aspectRatio(1, contentMode: .fit)
                                Text(item.start, format: .dateTime.day().month().hour().minute()).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
        .navigationTitle("Similar objects")
        .task { await load() }
    }

    private func load() async {
        await $state.load { try await session.client.get("events/search", ["event_id": id, "search_type": "similarity", "limit": "100", "timezone": TimeZone.current.identifier], as: [TrackedObject].self).filter { $0.id != id } }
    }
}
