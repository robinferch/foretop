import SwiftUI

struct CameraScreen: View {
    let name: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.scenePhase) private var phase
    @State private var stream: LiveStream?
    @State private var talk: TalkSession?
    @State private var mode = ViewMode.live
    @State private var debug = DebugOptions()
    @State private var ptz: PTZInfo?
    @State private var tapToCenter = false
    @State private var recordingEvent: String?
    @State private var isFullscreen = false
    @State private var shared: SharedFile?
    @State private var recent: [ReviewItem] = []
    private let preferences = LivePreferences.shared

    enum ViewMode: Hashable { case live, webRTC, lowBandwidth, debug }

    private var camera: CameraConfig? { session.config.camera(name) }
    private var state: CameraState { session.socket.camera(name) }
    private var isImmersive: Bool { isFullscreen || heightClass == .compact }

    var body: some View {
        if let camera {
            content(camera)
                .navigationTitle(camera.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(isImmersive ? .hidden : .automatic, for: .navigationBar, .tabBar)
                .statusBarHidden(isImmersive)
                .persistentSystemOverlays(isImmersive ? .hidden : .automatic)
                .sheet(item: $shared) { ShareSheet(items: [$0.url]) }
                .task { await prepare(camera) }
                .task(id: session.socket.reviewRevision) { await loadRecent() }
                .onChange(of: phase) { _, phase in
                    guard mode == .live else { return }
                    if phase == .active { stream?.start() }
                    if phase == .background, stream?.isPictureInPictureActive != true, !preferences.playsInBackground { stream?.stop() }
                }
                .onDisappear(perform: tearDown)
        } else {
            ContentUnavailableView("Camera not found", systemImage: "video.slash", description: Text("\(name) isn't in this server's configuration."))
        }
    }

    @ViewBuilder private func content(_ camera: CameraConfig) -> some View {
        if isImmersive {
            ZStack {
                Color.black.ignoresSafeArea()
                video(camera)
                VStack {
                    HStack {
                        if isFullscreen { GlassCircleButton(title: String(localized: "Exit Full Screen"), symbol: "arrow.down.right.and.arrow.up.left") { isFullscreen = false } }
                        Spacer()
                    }
                    Spacer()
                    HStack(alignment: .bottom) {
                        if let ptz, ptz.isAvailable, session.isAdmin { PTZPad(camera: name, info: ptz) }
                        Spacer()
                        controls(camera)
                    }
                }
                .padding()
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    video(camera)
                        .aspectRatio(stream?.aspect ?? camera.aspect, contentMode: .fit)
                        .background(.black, ignoresSafeAreaEdges: .vertical)
                    controls(camera).frame(maxWidth: .infinity).padding(.horizontal)
                    if mode == .debug { DebugPanel(options: $debug, state: state).padding(.horizontal) }
                    if let ptz, ptz.isAvailable, session.isAdmin { ptzSection(ptz) }
                    if !state.transcription.isEmpty, state.toggles[.transcription] == true {
                        Label(state.transcription, systemImage: "captions.bubble").padding(.horizontal)
                    }
                    recentSection
                    CameraSettingsPanel(camera: camera).padding(.horizontal)
                }
                .padding(.bottom, 32)
            }
            .toolbar { toolbar(camera) }
        }
    }

    // MARK: Video

    private func video(_ camera: CameraConfig) -> some View {
        ZoomableView(isEnabled: !tapToCenter) {
            ZStack {
                if !state.isEnabled {
                    VideoMessage(symbol: "power", text: String(localized: "This camera is off"))
                } else if let talk {
                    TalkVideoView(session: talk)
                    if case .failed(let text) = talk.phase { VideoMessage(symbol: "phone.down", text: text) } else if talk.phase == .connecting { ProgressView().tint(.white) }
                } else if mode == .debug {
                    StillsView(camera: name, query: debug.query, interval: 0.2)
                } else if mode == .lowBandwidth {
                    StillsView(camera: name, interval: 1, height: 480)
                } else if let stream {
                    if stream.phase != .playing { TileStill(camera: name, interval: 30).opacity(0.5) }
                    LiveVideoView(stream: stream)
                    switch stream.phase {
                    case .connecting: ProgressView().tint(.white).controlSize(.large)
                    case .failed(let text):
                        VStack {
                            VideoMessage(symbol: "video.slash", text: text)
                            Button("Use Pictures Instead") { select(.lowBandwidth, camera) }.buttonStyle(.glass)
                        }
                    default: EmptyView()
                    }
                }
            }
        }
        .overlay {
            if tapToCenter { CenterOnTapLayer { session.socket.send("\(name)/ptz", .string($0)) } }
        }
        .overlay(alignment: .topTrailing) {
            if preferences.showsStatistics, let stream, mode == .live { StatisticsBadge(statistics: stream.statistics).padding(10) }
        }
        .overlay(alignment: .topLeading) {
            if recordingEvent != nil {
                Label("Recording", systemImage: "record.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6).background(Color.port, in: .capsule).padding(10)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Live video from \(camera.title)")
    }

    // MARK: Controls

    private func controls(_ camera: CameraConfig) -> some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                if stream?.hasAudio == true, mode == .live, talk == nil {
                    let isMuted = stream?.isMuted ?? true
                    GlassCircleButton(title: isMuted ? String(localized: "Turn Sound On") : String(localized: "Turn Sound Off"), symbol: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", isOn: !isMuted) {
                        stream?.isMuted.toggle()
                        PlaybackActivity.isActive = preferences.playsInBackground && stream?.isMuted == false
                    }
                }
                if session.config.go2rtcStreams.contains(streamName(camera)) {
                    GlassCircleButton(title: talk == nil ? String(localized: "Talk") : String(localized: "Stop Talking"), symbol: talk == nil ? "mic.fill" : "mic.slash.fill", isOn: talk != nil) { Task { await toggleTalk(camera) } }
                }
                GlassCircleButton(title: String(localized: "Take Snapshot"), symbol: "camera.fill") { Task { await snapshot() } }
                if session.isAdmin, camera.recordsInConfig {
                    GlassCircleButton(title: recordingEvent == nil ? String(localized: "Record Now") : String(localized: "Stop Recording"), symbol: recordingEvent == nil ? "record.circle" : "stop.fill", isOn: recordingEvent != nil, tint: .port) { Task { await toggleRecording() } }
                }
                if stream?.canUsePictureInPicture == true, mode == .live, talk == nil {
                    GlassCircleButton(title: String(localized: "Picture in Picture"), symbol: "pip.enter") {
                        PlaybackActivity.isActive = true
                        stream?.togglePictureInPicture()
                    }
                }
                if !isImmersive { GlassCircleButton(title: String(localized: "Full Screen"), symbol: "arrow.up.left.and.arrow.down.right") { isFullscreen = true } }
            }
        }
    }

    @ToolbarContentBuilder private func toolbar(_ camera: CameraConfig) -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            NavigationLink(value: Route.recording(camera: name, time: Date.now.timeIntervalSince1970 - 30)) { Label("History", systemImage: "clock.arrow.circlepath") }
                .accessibilityIdentifier("history")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("View Options", systemImage: "ellipsis") {
                if camera.streams.count > 1 {
                    Picker("Stream", systemImage: "square.stack", selection: Binding { streamName(camera) } set: { preferences.setStream($0, for: name, server: session.id, dashboard: false); select(.live, camera) }) {
                        ForEach(camera.streams, id: \.name) { Text($0.label).tag($0.name) }
                    }
                    .pickerStyle(.menu)
                }
                Picker("View", systemImage: "eye", selection: Binding { mode } set: { select($0, camera) }) {
                    Text("Live video").tag(ViewMode.live)
                    Text("Low latency (WebRTC)").tag(ViewMode.webRTC)
                    Text("Low bandwidth pictures").tag(ViewMode.lowBandwidth)
                    Text("Detection overlay").tag(ViewMode.debug)
                }
                .pickerStyle(.menu)
                @Bindable var preferences = preferences
                Toggle("Stream statistics", isOn: $preferences.showsStatistics)
                Toggle("Keep playing in background", isOn: $preferences.playsInBackground)
                if session.config.notificationsConfigured, session.isAdmin { SnoozeMenu(camera: name) }
                if session.isAdmin {
                    Divider()
                    Button("Camera Settings", systemImage: "gearshape") { model.navigate(.setting(.camera(name)), in: .more) }
                }
            }
            .accessibilityIdentifier("view-options")
        }
    }

    private func ptzSection(_ info: PTZInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Move camera").font(.headline)
            HStack { Spacer(); PTZPad(camera: name, info: info); Spacer() }
            if info.has("pt-r") {
                Toggle("Tap the picture to centre", systemImage: "scope", isOn: $tapToCenter)
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder private var recentSection: some View {
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Last 24 hours").font(.headline).padding(.horizontal)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(recent) { item in
                            NavigationLink(value: Route.recording(camera: item.camera, time: item.start_time)) { FilmstripCard(item: item) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .frame(height: 104)
            }
        }
    }

    // MARK: Actions

    private func streamName(_ camera: CameraConfig) -> String { preferences.stream(for: camera, server: session.id, dashboard: false) }

    private func prepare(_ camera: CameraConfig) async {
        if stream == nil { select(session.config.go2rtcStreams.contains(streamName(camera)) ? .live : .lowBandwidth, camera) }
        if camera.hasPTZ, ptz == nil { ptz = try? await session.client.get("\(name)/ptz/info", as: PTZInfo.self) }
    }

    private func loadRecent() async {
        let after = Date.now.timeIntervalSince1970 - 86_400
        if let items = try? await session.client.get("review", ["cameras": name, "after": "\(after)", "limit": "20"], as: [ReviewItem].self) {
            recent = items.filter { $0.severity != .motion }
        }
    }

    private func select(_ next: ViewMode, _ camera: CameraConfig) {
        stream?.stop()
        stream = nil
        talk?.stop()
        talk = nil
        mode = next
        if next == .live {
            let player = LiveStream(session, camera: camera, stream: streamName(camera))
            player.preparePictureInPicture()
            player.start()
            stream = player
        } else if next == .webRTC {
            startTalk(camera, microphone: false)
        }
    }

    private func startTalk(_ camera: CameraConfig, microphone: Bool) {
        let session = TalkSession(client: session.client, stream: streamName(camera), microphone: microphone)
        session.start()
        talk = session
    }

    private func toggleTalk(_ camera: CameraConfig) async {
        if talk != nil { return select(.live, camera) }
        guard await TalkSession.requestMicrophone() else {
            return model.show(.failure, String(localized: "Allow microphone access for Foretop in Settings to talk through cameras."))
        }
        stream?.stop()
        startTalk(camera, microphone: true)
    }

    private func snapshot() async {
        await model.perform {
            let file = try await session.client.download("api/\(name)/latest.jpg?quality=95", filename: "\(name) \(Date.now.formatted(.iso8601)).jpg")
            shared = SharedFile(url: file)
        }
    }

    private func toggleRecording() async {
        if let event = recordingEvent {
            await model.perform(String(localized: "Recording saved. Find it in Explore.")) {
                try await session.client.call(.put, "events/\(event)/end", body: ["end_time": .number(Date.now.timeIntervalSince1970)])
                recordingEvent = nil
            }
        } else {
            await model.perform {
                let result = try await session.client.call(.post, "events/\(name)/on_demand/create", body: ["include_recording": true, "duration": .null])
                recordingEvent = result["event_id"].string
            }
        }
    }

    private func tearDown() {
        // Picture in Picture keeps its own reference to the stream while the user browses elsewhere.
        if stream?.isPictureInPictureActive != true {
            stream?.stop()
            PlaybackActivity.isActive = false
        }
        talk?.stop()
        if let event = recordingEvent {
            let client = session.client
            Task { try? await client.call(.put, "events/\(event)/end", body: ["end_time": .number(Date.now.timeIntervalSince1970)]) }
            recordingEvent = nil
        }
    }
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct GlassCircleButton: View {
    let title: String
    let symbol: String
    var isOn = false
    var tint: Color = .starboard
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 46, height: 46)
                .contentShape(.circle)
                .foregroundStyle(isOn ? .white : .primary)
        }
        .buttonStyle(.plain)
        .glassEffect(isOn ? .regular.tint(tint).interactive() : .regular.interactive(), in: .circle)
        .accessibilityLabel(title)
    }
}

/// Pinch to zoom, drag to pan, double tap to toggle.
struct ZoomableView<Content: View>: View {
    var isEnabled = true
    @ViewBuilder let content: Content
    @State private var scale = 1.0
    @State private var offset = CGSize.zero
    @GestureState private var pinch = 1.0
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let current = min(max(scale * pinch, 1), 8)
            content
                .frame(width: proxy.size.width, height: proxy.size.height)
                .scaleEffect(current)
                .offset(clamp(CGSize(width: offset.width + drag.width, height: offset.height + drag.height), current, proxy.size))
                .contentShape(.rect)
                .gesture(magnify(proxy.size), including: isEnabled ? .all : .subviews)
                // Only claim drags while zoomed in, so the page still scrolls.
                .gesture(pan(proxy.size), including: isEnabled && scale > 1 ? .all : .subviews)
                .onTapGesture(count: 2) {
                    guard isEnabled else { return }
                    withAnimation(.snappy) {
                        scale = scale > 1 ? 1 : 2.5
                        offset = .zero
                    }
                }
        }
        .clipped()
        .accessibilityZoomAction { action in
            scale = min(max(scale * (action.direction == .zoomIn ? 1.5 : 1 / 1.5), 1), 8)
            if scale == 1 { offset = .zero }
        }
    }

    private func magnify(_ size: CGSize) -> some Gesture {
        MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in
                scale = min(max(scale * value.magnification, 1), 8)
                offset = clamp(offset, scale, size)
            }
    }

    private func pan(_ size: CGSize) -> some Gesture {
        DragGesture().updating($drag) { value, state, _ in state = value.translation }
            .onEnded { value in
                offset = clamp(CGSize(width: offset.width + value.translation.width, height: offset.height + value.translation.height), scale, size)
            }
    }

    private func clamp(_ offset: CGSize, _ scale: Double, _ size: CGSize) -> CGSize {
        let x = size.width * (scale - 1) / 2, y = size.height * (scale - 1) / 2
        return CGSize(width: min(max(offset.width, -x), x), height: min(max(offset.height, -y), y))
    }
}

/// Sends relative PTZ moves: tap to centre a point, drag a box to zoom into it.
struct CenterOnTapLayer: View {
    let send: (String) -> Void
    @State private var box: CGRect?

    var body: some View {
        GeometryReader { proxy in
            Color.clear.contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard hypot(value.translation.width, value.translation.height) > 15 else { return }
                        box = CGRect(x: min(value.startLocation.x, value.location.x), y: min(value.startLocation.y, value.location.y), width: abs(value.translation.width), height: abs(value.translation.height))
                    }
                    .onEnded { value in
                        let size = proxy.size
                        if let box {
                            let extent = max(box.width / size.width, box.height / size.height)
                            var zoom = min(max(extent, 0.01), 1)
                            if value.translation.width < 0 || value.translation.height < 0 { zoom = -zoom }
                            send("move_relative_\((box.midX / size.width - 0.5) * 2)_\((0.5 - box.midY / size.height) * 2)_\(zoom)")
                        } else {
                            send("move_relative_\((value.location.x / size.width - 0.5) * 2)_\((0.5 - value.location.y / size.height) * 2)")
                        }
                        box = nil
                    })
                .overlay(alignment: .topLeading) {
                    if let box { Rectangle().strokeBorder(Color.starboard, lineWidth: 2).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY) }
                }
        }
        .accessibilityHidden(true)
    }
}

struct PTZPad: View {
    let camera: String
    let info: PTZInfo
    @Environment(ServerSession.self) private var session

    private func send(_ command: String) { session.socket.send("\(camera)/ptz", .string(command)) }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 24) {
                if info.has("pt") {
                    Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                        GridRow { Color.clear.frame(width: 48, height: 48); hold(String(localized: "Up"), "chevron.up", "MOVE_UP"); Color.clear.frame(width: 48, height: 48) }
                        GridRow {
                            hold(String(localized: "Left"), "chevron.left", "MOVE_LEFT")
                            presets
                            hold(String(localized: "Right"), "chevron.right", "MOVE_RIGHT")
                        }
                        GridRow { Color.clear.frame(width: 48, height: 48); hold(String(localized: "Down"), "chevron.down", "MOVE_DOWN"); Color.clear.frame(width: 48, height: 48) }
                    }
                } else { presets }
                VStack(spacing: 8) {
                    if info.has("zoom") {
                        hold(String(localized: "Zoom In"), "plus.magnifyingglass", "ZOOM_IN")
                        hold(String(localized: "Zoom Out"), "minus.magnifyingglass", "ZOOM_OUT")
                    }
                }
                if info.has("focus") {
                    VStack(spacing: 8) {
                        hold(String(localized: "Focus Nearer"), "camera.macro", "FOCUS_IN")
                        hold(String(localized: "Focus Farther"), "mountain.2", "FOCUS_OUT")
                    }
                }
            }
        }
    }

    @ViewBuilder private var presets: some View {
        if let presets = info.presets, !presets.isEmpty {
            Menu {
                ForEach(presets, id: \.self) { preset in Button(preset.plainName) { send("preset_\(preset)") } }
            } label: { Image(systemName: "star.fill").frame(width: 48, height: 48).contentShape(.circle) }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Presets")
        } else { Color.clear.frame(width: 48, height: 48) }
    }

    private func hold(_ title: String, _ symbol: String, _ command: String) -> some View {
        HoldButton(symbol: symbol) { send(command) } release: { send("STOP") }.accessibilityLabel(title)
    }
}

/// Moves while pressed and always sends a stop, even if the gesture is cancelled.
private struct HoldButton: View {
    let symbol: String
    let press: () -> Void
    let release: () -> Void
    @GestureState private var isPressed = false

    var body: some View {
        Image(systemName: symbol)
            .font(.title3.weight(.semibold))
            .frame(width: 48, height: 48)
            .contentShape(.circle)
            .glassEffect(isPressed ? .regular.tint(.starboard).interactive() : .regular.interactive(), in: .circle)
            .gesture(DragGesture(minimumDistance: 0).updating($isPressed) { _, state, _ in state = true })
            .onChange(of: isPressed) { _, pressed in pressed ? press() : release() }
            .sensoryFeedback(.impact(weight: .light), trigger: isPressed) { _, new in new }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                press()
                Task { try? await Task.sleep(for: .milliseconds(400)); release() }
            }
    }
}

struct DebugOptions: Equatable {
    var boxes = true, timestamp = false, zones = true, masks = false, motion = false, regions = false, paths = false
    var query: [String: String?] {
        ["bbox": flag(boxes), "timestamp": flag(timestamp), "zones": flag(zones), "mask": flag(masks), "motion": flag(motion), "regions": flag(regions), "paths": flag(paths)]
    }
    private func flag(_ on: Bool) -> String { on ? "1" : "0" }
}

struct DebugPanel: View {
    @Binding var options: DebugOptions
    let state: CameraState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Detection overlay").font(.headline)
            ScrollView(.horizontal) {
                HStack {
                    Chip(title: String(localized: "Boxes"), isOn: options.boxes) { options.boxes.toggle() }
                    Chip(title: String(localized: "Zones"), isOn: options.zones) { options.zones.toggle() }
                    Chip(title: String(localized: "Masks"), isOn: options.masks) { options.masks.toggle() }
                    Chip(title: String(localized: "Motion"), isOn: options.motion) { options.motion.toggle() }
                    Chip(title: String(localized: "Regions"), isOn: options.regions) { options.regions.toggle() }
                    Chip(title: String(localized: "Paths"), isOn: options.paths) { options.paths.toggle() }
                    Chip(title: String(localized: "Timestamp"), isOn: options.timestamp) { options.timestamp.toggle() }
                }
            }
            .scrollIndicators(.hidden)
            if state.objects.isEmpty {
                Text("No objects in view.").foregroundStyle(.secondary)
            } else {
                ForEach(state.objects) { object in
                    HStack {
                        Label(object.subLabel ?? object.label.labelName, systemImage: LabelSymbol.name(for: object.label))
                        Spacer()
                        Text("\(percentText(object.score)) · area \(object.area, format: .number.precision(.fractionLength(0))) · ratio \(object.ratio, format: .number.precision(.fractionLength(2)))")
                            .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            if state.audioRMS > 0 { LabeledContent("Audio level") { Text(state.audioRMS, format: .number.precision(.fractionLength(0))) } }
        }
    }
}

struct CameraSettingsPanel: View {
    let camera: CameraConfig
    @Environment(ServerSession.self) private var session

    private var toggles: [CameraToggle] {
        CameraToggle.allCases.filter {
            switch $0 {
            case .audio: camera.hasAudioDetection
            case .transcription: camera.transcriptionInConfig
            case .autotracker: camera.autotrackingInConfig
            case .objectDescriptions: camera.objectDescriptionsInConfig
            case .reviewDescriptions: camera.reviewDescriptionsInConfig
            case .notifications: session.config.notificationsConfigured
            case .recordings: camera.recordsInConfig
            default: true
            }
        }
    }

    var body: some View {
        if session.isAdmin {
            let state = session.socket.camera(camera.name)
            VStack(alignment: .leading, spacing: 4) {
                Text("Camera controls").font(.headline).padding(.bottom, 4)
                ForEach(toggles) { toggle in
                    Toggle(isOn: Binding { state.toggles[toggle] ?? false } set: { session.socket.set(toggle, $0, camera: camera.name) }) {
                        Label(toggle.title, systemImage: toggle.symbol)
                    }
                    .padding(.vertical, 6)
                    .disabled(toggle != .enabled && !state.isEnabled)
                    if toggle != toggles.last { Divider() }
                }
                Text("These switches last until Frigate restarts. To change them for good, use Settings.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.top, 6)
            }
            .padding()
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 20))
        }
    }
}

struct BirdseyeScreen: View {
    @Environment(ServerSession.self) private var session
    @State private var stream: LiveStream?

    var body: some View {
        ZoomableView {
            if let stream {
                ZStack {
                    LiveVideoView(stream: stream)
                    if stream.phase == .connecting { ProgressView().tint(.white) }
                    if case .failed(let text) = stream.phase { VideoMessage(symbol: "video.slash", text: text) }
                }
            }
        }
        .background(.black, ignoresSafeAreaEdges: .vertical)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("Birdseye")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard stream == nil else { return }
            stream = LiveStream(client: session.client, name: "birdseye", isMPEG1: !session.config.birdseyeRestream)
            stream?.preparePictureInPicture()
            stream?.start()
        }
        .onDisappear { stream?.stop(); stream = nil }
    }
}
