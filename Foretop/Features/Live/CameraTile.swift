import SwiftUI

struct CameraTile: View {
    let camera: CameraConfig
    @Environment(ServerSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @State private var stream: LiveStream?
    @State private var lingering = false
    @State private var isVisible = false
    @State private var showsStreamSettings = false
    private let preferences = LivePreferences.shared

    private var state: CameraState { session.socket.camera(camera.name) }
    private var mode: StreamingMode { preferences.mode(for: camera.name, server: session.id) }
    private var streamName: String { preferences.stream(for: camera, server: session.id, dashboard: true) }
    private var wantsStream: Bool {
        guard isVisible, phase == .active, state.isEnabled else { return false }
        switch mode {
        case .continuous: return true
        case .smart: return state.isActive || lingering
        case .stills: return false
        }
    }

    var body: some View {
        Color.tile
            .overlay {
                if state.isEnabled {
                    TileStill(camera: camera.name, interval: mode == .stills ? 5 : 30)
                    if let stream, stream.phase == .playing { LiveVideoView(stream: stream).transition(.opacity) }
                } else {
                    VideoMessage(symbol: "power", text: String(localized: "Camera is off")).foregroundStyle(.secondary)
                }
            }
            .overlay(alignment: .bottom) { caption }
            .overlay(alignment: .topTrailing) {
                if preferences.showsStatistics, let stream, stream.phase == .playing { StatisticsBadge(statistics: stream.statistics).padding(8) }
            }
            .clipShape(.rect(cornerRadius: 18))
            .overlay {
                // A thin running light: red while an alert-worthy object is in view.
                RoundedRectangle(cornerRadius: 18).strokeBorder(state.objects.contains { !$0.stationary } ? Color.port : .clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 18))
            .contextMenu { menu }
            .animation(.easeOut(duration: 0.25), value: stream?.phase)
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .onChange(of: "\(wantsStream)\(streamName)", initial: true) {
                stream?.stop()
                stream = nil
                guard wantsStream else { return }
                let next = LiveStream(session, camera: camera, stream: streamName)
                next.layer.videoGravity = .resizeAspectFill
                next.start()
                stream = next
            }
            .task(id: state.isActive) {
                // Keep playing briefly after motion stops, so the tile doesn't flicker on and off.
                if state.isActive { lingering = true } else {
                    try? await Task.sleep(for: .seconds(12))
                    if !Task.isCancelled { lingering = false }
                }
            }
            .sheet(isPresented: $showsStreamSettings) { TileStreamSheet(camera: camera) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("camera-\(camera.name)")
    }

    private var caption: some View {
        HStack(spacing: 8) {
            Circle().fill(stream?.phase == .playing ? Color.starboard : .white.opacity(0.4)).frame(width: 7, height: 7)
            Text(camera.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                ForEach(Array(Set(state.objects.map { $0.subLabel == nil ? $0.label : $0.label })).sorted().prefix(4), id: \.self) { Image(systemName: LabelSymbol.name(for: $0)) }
                if !state.audioLabels.isEmpty { Image(systemName: "waveform") }
                if state.toggles[.recordings] == false, camera.recordsInConfig { Image(systemName: "record.circle").symbolVariant(.slash) }
                if state.toggles[.detect] == false { Image(systemName: "eye.slash") }
            }
            .font(.footnote)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .padding(.top, 28)
        .background(.linearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
    }

    private var accessibilityText: String {
        var parts = [camera.title]
        if !state.isEnabled { parts.append(String(localized: "off")) } else if stream?.phase == .playing { parts.append(String(localized: "live")) }
        let labels = Set(state.objects.map(\.label.labelName)).sorted()
        if !labels.isEmpty { parts.append(String(localized: "sees \(labels.formatted(.list(type: .and)))")) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var menu: some View {
        if session.isAdmin {
            ForEach([CameraToggle.enabled, .detect, .recordings, .snapshots], id: \.self) { toggle in
                Toggle(toggle.title, systemImage: toggle.symbol, isOn: Binding { state.toggles[toggle] ?? false } set: { session.socket.set(toggle, $0, camera: camera.name) })
            }
        }
        if session.config.notificationsConfigured, session.isAdmin { SnoozeMenu(camera: camera.name) }
        Button("Live Video Settings", systemImage: "slider.horizontal.3") { showsStreamSettings = true }
    }
}

/// The most recent frame, refreshed slowly while no live stream is running.
struct TileStill: View {
    let camera: String
    let interval: Double
    @Environment(ServerSession.self) private var session
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay { if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) } }
            .clipped()
            .task(id: "\(camera)\(interval)") {
                while !Task.isCancelled {
                    if let next = try? await ImageLoader.shared.image(session.client, "api/\(camera)/latest.webp", query: ["height": "480", "cache": "\(Int(Date.now.timeIntervalSince1970))"], maxPixels: 960, cache: false) { image = next }
                    try? await Task.sleep(for: .seconds(image == nil ? 5 : interval))
                }
            }
    }
}

extension LiveStream {
    /// Uses go2rtc when it knows the stream, and Frigate's own MPEG-1 stream otherwise.
    convenience init(_ session: ServerSession, camera: CameraConfig, stream: String) {
        let isKnown = session.config.go2rtcStreams.contains(stream)
        self.init(client: session.client, name: isKnown ? stream : camera.name, isMPEG1: !isKnown)
    }
}

struct BirdseyeTile: View {
    @Environment(ServerSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @State private var stream: LiveStream?
    @State private var isVisible = false

    var body: some View {
        Color.tile
            .overlay { if let stream { LiveVideoView(stream: stream).opacity(stream.phase == .playing ? 1 : 0) } }
            .animation(.easeOut(duration: 0.25), value: stream?.phase)
            .onAppear { isVisible = true }
            .onDisappear { isVisible = false }
            .onChange(of: isVisible && phase == .active, initial: true) { _, isActive in
                stream?.stop()
                stream = nil
                guard isActive else { return }
                let next = LiveStream(client: session.client, name: "birdseye", isMPEG1: !session.config.birdseyeRestream)
                next.start()
                stream = next
            }
            .overlay(alignment: .bottomLeading) {
                Label("Birdseye", systemImage: "square.grid.3x3.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.linearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            }
            .clipShape(.rect(cornerRadius: 18))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Birdseye, all cameras in one view")
            .accessibilityAddTraits(.isButton)
    }
}

struct StatisticsBadge: View {
    let statistics: LiveStream.Statistics
    var body: some View {
        VStack(alignment: .trailing) {
            Text("\(Int(statistics.size.width))×\(Int(statistics.size.height))")
            Text("\(statistics.framesPerSecond, format: .number.precision(.fractionLength(0))) fps")
            Text("\(statistics.kilobytesPerSecond, format: .number.precision(.fractionLength(0))) kB/s")
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.white)
        .padding(6)
        .background(.black.opacity(0.55), in: .rect(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}

struct SnoozeMenu: View {
    let camera: String
    @Environment(ServerSession.self) private var session

    var body: some View {
        let state = session.socket.camera(camera)
        if state.notificationsSuspendedUntil != nil {
            Button("Resume Notifications", systemImage: "bell") { session.socket.send("\(camera)/notifications/suspend", 0) }
        } else if state.toggles[.notifications] == true {
            Menu("Snooze Notifications", systemImage: "bell.slash") {
                ForEach([5, 10, 30, 60, 840, 1440], id: \.self) { minutes in
                    Button(durationText(Double(minutes) * 60)) { session.socket.send("\(camera)/notifications/suspend", .number(Double(minutes))) }
                }
                Button("Until Restart") { session.socket.set(.notifications, false, camera: camera) }
            }
        }
    }
}

struct TileStreamSheet: View {
    let camera: CameraConfig
    @Environment(ServerSession.self) private var session
    private let preferences = LivePreferences.shared

    var body: some View {
        let key = LivePreferences.key(session.id, camera.name)
        SheetScaffold(title: camera.title) {
            Form {
                Section {
                    Picker("Live video", selection: Binding { preferences.cameraModes[key]?.rawValue ?? "" } set: { preferences.cameraModes[key] = StreamingMode(rawValue: $0) }) {
                        Text("Same as dashboard").tag("")
                        ForEach(StreamingMode.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    if camera.streams.count > 1 {
                        Picker("Stream", selection: Binding { preferences.stream(for: camera, server: session.id, dashboard: true) } set: { preferences.setStream($0, for: camera.name, server: session.id, dashboard: true) }) {
                            ForEach(camera.streams, id: \.name) { Text($0.label).tag($0.name) }
                        }
                    }
                } footer: { Text("Applies to this camera's dashboard tile on this device. Smaller streams use less data.") }
            }
        }
        .presentationDetents([.medium])
    }
}

struct ArrangeSheet: View {
    let cameras: [CameraConfig]
    let group: String
    @Environment(ServerSession.self) private var session
    @State private var tiles: [TileLayout] = []

    var body: some View {
        SheetScaffold(title: String(localized: "Arrange Cameras"), confirm: String(localized: "Save"), onConfirm: {
            LivePreferences.shared.layouts[LivePreferences.key(session.id, group)] = tiles
            return true
        }) {
            List {
                Section {
                    ForEach($tiles) { $tile in
                        Toggle(isOn: $tile.isWide) { Text(session.title(tile.camera)) }
                    }
                    .onMove { tiles.move(fromOffsets: $0, toOffset: $1) }
                } header: { HStack { Text("Camera"); Spacer(); Text("Large on iPad") } } footer: { Text("Saved on this device.") }
                Button("Reset Order") {
                    LivePreferences.shared.layouts[LivePreferences.key(session.id, group)] = nil
                    tiles = cameras.map { TileLayout(camera: $0.name) }
                }
            }
            .environment(\.editMode, .constant(.active))
        }
        .onAppear {
            tiles = LivePreferences.shared.arrange(cameras, group: group, server: session.id).map { TileLayout(camera: $0.camera.name, isWide: $0.isWide) }
        }
    }
}

struct GroupsSheet: View {
    @Environment(ServerSession.self) private var session
    @Environment(AppModel.self) private var model
    @State private var draft: CameraGroup?

    var body: some View {
        SheetScaffold(title: String(localized: "Camera Groups")) {
            List {
                ForEach(session.config.groups) { group in
                    Button { draft = group } label: {
                        LabeledContent { Text("\(group.cameras.count)") } label: { Label(group.name.plainName, systemImage: group.symbol) }
                    }
                    .tint(.primary)
                }
                .onDelete { offsets in
                    let names = offsets.map { session.config.groups[$0].name }
                    Task { for name in names { await model.perform(String(localized: "Group deleted")) { try await session.removeConfig(["camera_groups", name]) } } }
                }
                Button("Add Group", systemImage: "plus") {
                    draft = CameraGroup(name: "", cameras: [], icon: "LuVideo", order: (session.config.groups.map(\.order).max() ?? 0) + 1)
                }
            }
            .navigationDestination(item: $draft) { GroupEditor(group: $0) }
        }
    }
}

private struct GroupEditor: View {
    @State var group: CameraGroup
    private let isNew: Bool
    @Environment(ServerSession.self) private var session
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private static let icons = ["LuVideo", "LuHouse", "LuCar", "LuTrees", "LuDoorOpen", "LuWarehouse", "LuBuilding", "LuStore", "LuBaby", "LuBed", "LuSofa", "LuCookingPot", "LuDog", "LuCat", "LuBird", "LuPackage", "LuSun", "LuMoon", "LuShield", "LuStar"]

    init(group: CameraGroup) {
        _group = State(initialValue: group)
        isNew = group.name.isEmpty
    }

    var body: some View {
        Form {
            if isNew { TextField("Name", text: $group.name) }
            Section("Icon") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 8) {
                    ForEach(Self.icons, id: \.self) { icon in
                        let symbol = CameraGroup(name: "", cameras: [], icon: icon, order: 0).symbol
                        Button { group.icon = icon } label: {
                            Image(systemName: symbol).frame(width: 44, height: 44)
                                .background(group.icon == icon ? Color.starboard.opacity(0.25) : .clear, in: .circle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(icon.dropFirst(2).description)
                    }
                }
            }
            Section("Cameras") {
                if session.config.birdseyeEnabled { row("birdseye", "Birdseye") }
                ForEach(session.cameras) { row($0.name, $0.title) }
            }
        }
        .navigationTitle(isNew ? String(localized: "New Group") : group.name.plainName)
        .toolbar {
            Button("Save") {
                Task {
                    let key = group.name.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: ".", with: "_")
                    let saved = await model.perform(String(localized: "Group saved")) {
                        try await session.save(["camera_groups": .object([key: ["cameras": .array(group.cameras.map { .string($0) }), "icon": .string(group.icon), "order": .number(Double(group.order))]])])
                    }
                    if saved { dismiss() }
                }
            }
            .disabled(group.name.trimmingCharacters(in: .whitespaces).isEmpty || group.cameras.isEmpty)
        }
    }

    private func row(_ name: String, _ title: String) -> some View {
        Toggle(title, isOn: Binding { group.cameras.contains(name) } set: { on in
            if on { group.cameras.append(name) } else { group.cameras.removeAll { $0 == name } }
        })
    }
}
