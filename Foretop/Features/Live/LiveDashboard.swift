import SwiftUI

struct LiveDashboard: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("live.group") private var group = ""
    @State private var alerts: [ReviewItem] = []
    @State private var isArranging = false
    @State private var isEditingGroups = false
    private let preferences = LivePreferences.shared

    private var cameras: [CameraConfig] {
        if let selected = session.config.groups.first(where: { $0.name == group }) {
            return session.cameras.filter { selected.cameras.contains($0.name) && $0.isEnabled }
        }
        return session.cameras.filter { $0.onDashboard && $0.isEnabled }
    }

    private var hasBirdseye: Bool { session.config.birdseyeEnabled && (session.role == "admin" || session.role == "viewer") }
    private var showsBirdseye: Bool {
        guard hasBirdseye, preferences.showsBirdseye else { return false }
        return session.config.groups.first { $0.name == group }?.cameras.contains("birdseye") ?? true
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if !session.config.groups.isEmpty { groupBar }
                if preferences.showsAlerts, !alerts.isEmpty { filmstrip }
                if cameras.isEmpty {
                    ContentUnavailableView {
                        Label("No cameras to show", systemImage: "video.slash")
                    } description: { Text("Cameras appear here once they're turned on and shown on the dashboard in Frigate.") } actions: {
                        if session.isAdmin { Button("Manage Cameras") { model.navigate(.setting(.cameraManagement), in: .more) } }
                    }
                } else { grid }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle(session.profile.name)
        .toolbar { toolbar }
        .refreshable {
            await session.reloadConfig()
            await loadAlerts()
        }
        .task(id: session.socket.reviewRevision) { await loadAlerts() }
        .sheet(isPresented: $isArranging) { ArrangeSheet(cameras: cameras, group: group) }
        .sheet(isPresented: $isEditingGroups) { GroupsSheet() }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if model.servers.count > 1 {
            ToolbarItem(placement: .topBarLeading) {
                Menu("Servers", systemImage: "server.rack") {
                    ForEach(model.servers) { server in
                        Button { model.open(server) } label: {
                            if server.id == session.id { Label(server.name, systemImage: "checkmark") } else { Text(server.name) }
                        }
                    }
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Dashboard Options", systemImage: "slider.horizontal.3") {
                @Bindable var options = preferences
                Picker("Live video", selection: $options.mode) {
                    ForEach(StreamingMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
                Toggle("Recent alerts", isOn: $options.showsAlerts)
                if hasBirdseye { Toggle("Birdseye", isOn: $options.showsBirdseye) }
                Toggle("Stream statistics", isOn: $options.showsStatistics)
                Divider()
                Button("Arrange Cameras", systemImage: "arrow.up.arrow.down") { isArranging = true }
                if session.isAdmin { Button("Camera Groups", systemImage: "square.grid.2x2") { isEditingGroups = true } }
            }
        }
    }

    private var groupBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Chip(title: String(localized: "All"), isOn: !session.config.groups.contains { $0.name == group }) { group = "" }
                ForEach(session.config.groups) { item in
                    Chip(title: item.name.plainName, symbol: item.symbol, isOn: group == item.name) { group = item.name }
                }
            }
            .padding(.horizontal)
        }
        .scrollIndicators(.hidden)
        .sensoryFeedback(.selection, trigger: group)
    }

    private var filmstrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent alerts").font(.headline)
                Spacer()
                Button { model.tab = .review } label: { Text("See all").font(.subheadline).padding(.leading, 12).frame(minHeight: 44).contentShape(.rect) }
            }
            .padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(alerts) { item in
                        NavigationLink(value: Route.recording(camera: item.camera, time: item.start_time)) { FilmstripCard(item: item) }
                            .buttonStyle(.plain)
                            .contextMenu { ReviewMenu(items: [item]) { await loadAlerts() } }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .frame(height: 104)
        }
    }

    private var grid: some View {
        let tiles = preferences.arrange(cameras, group: group, server: session.id)
        let columns = sizeClass == .regular ? 3 : 1
        return VStack(spacing: 12) {
            TileGrid(columns: columns, spacing: 12) {
                if showsBirdseye {
                    NavigationLink(value: Route.birdseye) { BirdseyeTile() }.buttonStyle(.plain).tileSpan(1, aspect: session.config.birdseyeAspect)
                }
                ForEach(tiles, id: \.camera.id) { tile in
                    NavigationLink(value: Route.camera(tile.camera.name)) { CameraTile(camera: tile.camera) }
                        .buttonStyle(.plain)
                        .tileSpan(tile.isWide ? 2 : 1, aspect: tile.camera.aspect)
                }
            }
        }
        .padding(.horizontal)
    }

    private func loadAlerts() async {
        let after = Date.now.addingTimeInterval(-86_400).timeIntervalSince1970
        if let items = try? await session.client.get("review", ["limit": "12", "severity": "alert", "reviewed": "0", "after": "\(after)"], as: [ReviewItem].self) {
            withAnimation(.snappy) { alerts = items }
        }
    }
}

/// Packs tiles into the shortest column, letting wide tiles span two.
struct TileGrid: Layout {
    var columns: Int
    var spacing: CGFloat

    struct Span: LayoutValueKey { static let defaultValue = (span: 1, aspect: 16.0 / 9.0) }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let columns = max(columns, 1)
        let unit = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var heights = [CGFloat](repeating: 0, count: columns)
        let frames = subviews.map { view -> CGRect in
            let value = view[Span.self]
            let span = min(value.span, columns)
            let starts = 0...(columns - span)
            let start = starts.min { heights[$0..<($0 + span)].max()! < heights[$1..<($1 + span)].max()! } ?? 0
            let y = heights[start..<(start + span)].max()!
            let tileWidth = unit * CGFloat(span) + spacing * CGFloat(span - 1)
            // Very tall or very wide cameras are cropped rather than breaking the grid.
            let height = tileWidth / min(max(value.aspect, 0.8), 2.4)
            for column in start..<(start + span) { heights[column] = y + height + spacing }
            return CGRect(x: CGFloat(start) * (unit + spacing), y: y, width: tileWidth, height: height)
        }
        return (frames, max((heights.max() ?? 0) - spacing, 0))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        return CGSize(width: width, height: arrange(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, arrange(bounds.width, subviews).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

extension View {
    func tileSpan(_ span: Int, aspect: Double) -> some View { layoutValue(key: TileGrid.Span.self, value: (span, aspect)) }
}

struct FilmstripCard: View {
    let item: ReviewItem
    var body: some View {
        RemoteImage(path: item.thumbnailPath, maxPixels: 480)
            .frame(width: 168, height: 104)
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    ForEach(item.labels.prefix(3), id: \.self) { Image(systemName: LabelSymbol.name(for: $0)) }
                    if item.end_time == nil { Text("Now") } else { Text(item.start, format: .relative(presentation: .numeric, unitsStyle: .abbreviated)) }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.linearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(.rect(cornerRadius: 14))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.title), \(item.start.formatted(.relative(presentation: .named)))")
    }
}
