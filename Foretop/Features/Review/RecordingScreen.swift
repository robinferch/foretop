import SwiftUI

/// Recorded video with the vertical timeline underneath, or beside it on wide screens.
struct RecordingScreen: View {
    @State private var camera: String
    @State private var time: Double
    private let start: Double
    private let item: ReviewItem?
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var player: RecordingPlayer?
    @State private var scrub: ScrubSource?
    @State private var data = TimelineData()
    @State private var isScrubbing = false
    @State private var resumes = true
    @State private var panel = Panel.timeline
    @State private var picksDay = false
    @State private var recorded: Set<String> = []
    @State private var selection: ClosedRange<Double>?
    @State private var export: ExportRequest?
    @State private var shared: SharedFile?
    @State private var showsSummary = false
    @State private var showsMotionSearch = false
    @State private var isBusy = false

    enum Panel: Hashable { case timeline, events }

    init(camera: String, time: Double, item: ReviewItem? = nil) {
        _camera = State(initialValue: camera)
        _time = State(initialValue: time)
        start = time
        self.item = item
    }

    private var config: CameraConfig? { session.config.camera(camera) }
    private var dayStart: Double { Calendar.current.startOfDay(for: Date(time)).timeIntervalSince1970 }
    private var range: ClosedRange<Double> { dayStart...min(dayStart + 86_400, max(Date.now.timeIntervalSince1970, dayStart + 1)) }

    var body: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width > proxy.size.height
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                VStack(spacing: 0) {
                    video
                        .aspectRatio(config?.aspect ?? 16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: isWide ? .infinity : proxy.size.height * 0.5)
                        .background(.black, ignoresSafeAreaEdges: .top)
                    transport
                }
                side.frame(width: isWide ? min(max(proxy.size.width * 0.32, 260), 400) : nil)
            }
        }
        .navigationTitle(session.title(camera))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar { toolbar }
        .task { await open() }
        .task(id: "\(camera)-\(dayStart)") { await loadDay() }
        .onChange(of: player?.time) { _, next in
            if let next, !isScrubbing { time = next }
        }
        .onDisappear {
            player?.close()
            scrub?.close()
        }
        .sheet(isPresented: $picksDay) {
            DayPicker(day: Binding { Date(time) } set: { jump(to: $0) }, recorded: recorded)
        }
        .sheet(item: $export) { ExportSheet(request: $0) }
        .sheet(item: $shared) { ShareSheet(items: [$0.url]) }
        .sheet(isPresented: $showsSummary) { if let item { ReviewSummarySheet(item: item) } }
        .sheet(isPresented: $showsMotionSearch) {
            MotionSearchSheet(camera: camera, time: time) { found in
                showsMotionSearch = false
                settle(found)
            }
        }
    }

    // MARK: Video

    private var video: some View {
        ZoomableView {
            ZStack {
                if let player {
                    PlayerLayerView(player: player.player)
                    if isScrubbing, let scrub { ScrubPreview(source: scrub) }
                    if let problem = player.problem, !isScrubbing { VideoMessage(symbol: "video.slash", text: problem) }
                    else if player.isLoading, !isScrubbing { ProgressView().tint(.white).controlSize(.large) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recording from \(session.title(camera))")
    }

    private var transport: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Date(time).clock).font(.title2.weight(.semibold)).monospacedDigit().contentTransition(.numericText()).accessibilityIdentifier("clock")
                Spacer()
                Button { picksDay = true } label: { Label(Date(time).dayTitle, systemImage: "calendar").font(.subheadline.weight(.medium)) }
                    .accessibilityIdentifier("choose-day")
            }
            HStack(spacing: 0) {
                speedMenu.frame(maxWidth: .infinity, alignment: .leading)
                GlassEffectContainer(spacing: 14) {
                    HStack(spacing: 14) {
                        GlassCircleButton(title: String(localized: "Back 10 Seconds"), symbol: "gobackward.10") { settle(time - 10) }
                        Button { player?.toggle() } label: {
                            Image(systemName: player?.isPlaying == true ? "pause.fill" : "play.fill")
                                .font(.title2)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 60, height: 60)
                                .contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .accessibilityLabel(player?.isPlaying == true ? "Pause" : "Play")
                        .accessibilityIdentifier("play-pause")
                        GlassCircleButton(title: String(localized: "Forward 10 Seconds"), symbol: "goforward.10") { settle(time + 10) }
                    }
                }
                Button { player?.isMuted.toggle() } label: {
                    Label(player?.isMuted == false ? "Turn Sound Off" : "Turn Sound On", systemImage: player?.isMuted == false ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(.rect)
                }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: Binding { player?.speed ?? 1 } set: { player?.speed = $0 }) {
                ForEach([0.5, 1, 2, 4, 8, 16] as [Float], id: \.self) { Text("\($0.formatted())×").tag($0) }
            }
        } label: {
            Text("\((player?.speed ?? 1).formatted())×").font(.subheadline.weight(.semibold)).monospacedDigit().frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Speed")
    }

    // MARK: Timeline side

    private var side: some View {
        VStack(spacing: 0) {
            Divider()
            if panel == .timeline {
                TimelineRail(time: $time, range: range, data: data, selection: selection) { scrubbing($0) } onSettle: { settle($0) }
            } else {
                DayEvents(items: data.items, time: time) { settle($0.start_time - 2) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let selection { selectionBar(selection) } else {
                Picker("Panel", selection: $panel) {
                    Text("Timeline").tag(Panel.timeline)
                    Text("Events").tag(Panel.events)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)
                .padding(.bottom, 8)
            }
        }
    }

    private func selectionBar(_ range: ClosedRange<Double>) -> some View {
        VStack(spacing: 12) {
            HStack {
                Button { set(start: time) } label: { edge(String(localized: "Start"), range.lowerBound) }
                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                Button { set(end: time) } label: { edge(String(localized: "End"), range.upperBound) }
            }
            HStack {
                Button("Cancel", role: .cancel) { selection = nil }.buttonStyle(.glass)
                Spacer()
                if isBusy { ProgressView() } else { Button("Share Clip", systemImage: "square.and.arrow.up") { Task { await shareClip(range) } }.buttonStyle(.glass) }
                if session.isAdmin { Button("Export") { export = ExportRequest(cameras: [camera], start: range.lowerBound, end: range.upperBound) }.buttonStyle(.glassProminent) }
            }
            .labelStyle(.titleAndIcon)
        }
        .padding()
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func edge(_ title: String, _ value: Double) -> some View {
        VStack(spacing: 2) {
            Text("Set \(title.inSentence) here").font(.caption).foregroundStyle(.secondary)
            Text(Date(value).clock).font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(.rect)
    }

    private func set(start: Double) { selection = start...max(selection?.upperBound ?? start, start + 2) }
    private func set(end: Double) { selection = min(selection?.lowerBound ?? end, end - 2)...end }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        // The system's own title stays black here, on top of the black video.
        ToolbarItem(placement: .principal) {
            Menu {
                Picker("Camera", selection: Binding { camera } set: { change(to: $0) }) {
                    ForEach(session.cameras) { Text($0.title).tag($0.name) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(session.title(camera)).font(.headline)
                    Image(systemName: "chevron.down.circle.fill").font(.footnote).symbolRenderingMode(.hierarchical)
                }
                .foregroundStyle(.white)
                .frame(minHeight: 44)
            }
            .accessibilityLabel("Camera")
            .accessibilityValue(session.title(camera))
        }
        if item?.data.metadata != nil {
            ToolbarItem(placement: .topBarTrailing) { Button("Summary", systemImage: "text.bubble") { showsSummary = true } }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Actions", systemImage: "square.and.arrow.up") {
                Button("Select a Clip", systemImage: "timeline.selection") {
                    panel = .timeline
                    selection = max(time - 15, range.lowerBound)...min(time + 15, range.upperBound)
                }
                Button("Share This Frame", systemImage: "photo") { Task { await shareFrame() } }
                ShareLink(item: webLink) { Label("Share Link", systemImage: "link") }
                Divider()
                NavigationLink(value: Route.camera(camera)) { Label("Live View", systemImage: "video") }
                if let item, let id = item.data.detections?.first { NavigationLink(value: Route.object(id)) { Label("Object Details", systemImage: "viewfinder") } }
                Button("Search for Motion", systemImage: "wind") { showsMotionSearch = true }
                if session.isAdmin {
                    Button("Debug Replay", systemImage: "ladybug") { Task { await replay() } }
                    if session.config.plus { Button("Send Frame to Frigate+", systemImage: "plus.viewfinder") { Task { await submit() } } }
                }
            }
            .accessibilityIdentifier("recording-actions")
        }
    }

    /// The same link the web app creates, so it opens for people without Foretop.
    private var webLink: URL {
        var parts = URLComponents(url: session.profile.url.appendingServerPath("review"), resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "timestamp", value: "\(camera)_\(Int(time))")]
        return parts?.url ?? session.profile.url
    }

    // MARK: Actions

    private func open() async {
        guard player == nil else { return }
        let next = RecordingPlayer(session: session, camera: camera, time: start)
        player = next
        await next.seek(to: start, play: true)
    }

    private func loadDay() async {
        let source = ScrubSource(session: session, camera: camera)
        scrub = source
        let start = range.lowerBound, end = range.upperBound
        async let previews: Void = source.load(from: start, to: end)
        async let days = session.client.get("recordings/summary", ["cameras": camera, "timezone": TimeZone.current.identifier], as: JSONValue.self)
        if let loaded = try? await TimelineData.load(session, cameras: [camera], from: start, to: end) { data = loaded }
        if let keys = try? await days { recorded = Set(keys.keys) }
        await previews
    }

    private func change(to next: String) {
        camera = next
        data = TimelineData()
        Task { await player?.change(camera: next) }
    }

    /// Keeps the time of day when moving to another day.
    private func jump(to day: Date) {
        let offset = time - dayStart
        settle(Calendar.current.startOfDay(for: day).timeIntervalSince1970 + offset)
    }

    private func scrubbing(_ target: Double) {
        if !isScrubbing {
            isScrubbing = true
            resumes = player?.isPlaying ?? false
            player?.pause()
        }
        scrub?.show(target)
    }

    private func settle(_ target: Double) {
        let play = isScrubbing ? resumes : player?.isPlaying ?? false
        time = target
        Task {
            await player?.seek(to: target, play: play)
            isScrubbing = false
            scrub?.reset()
        }
    }

    private func shareFrame() async {
        await model.perform {
            shared = SharedFile(url: try await session.client.download("api/\(camera)/recordings/\(time)/snapshot.jpg", filename: "\(camera) \(Date(time).fileStamp).jpg"))
        }
    }

    private func shareClip(_ range: ClosedRange<Double>) async {
        isBusy = true
        await model.perform {
            shared = SharedFile(url: try await session.client.download("api/\(camera)/start/\(range.lowerBound)/end/\(range.upperBound)/clip.mp4", filename: "\(camera) \(Date(range.lowerBound).fileStamp).mp4"))
        }
        isBusy = false
    }

    private func submit() async {
        await model.perform(String(localized: "Frame sent to Frigate+")) { try await session.client.call(.post, "\(camera)/plus/\(time)") }
    }

    private func replay() async {
        let done = await model.perform {
            try await session.client.call(.post, "debug_replay/start", body: ["camera": .string(camera), "start_time": .number(time - 15), "end_time": .number(time + 45)])
        }
        if done { model.navigate(.tool(.debugReplay), in: .more) }
    }
}

extension Date {
    /// Safe to use in a file name.
    var fileStamp: String { formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current)) }
}

private struct DayEvents: View {
    let items: [ReviewItem]
    let time: Double
    let open: (ReviewItem) -> Void

    private var shown: [ReviewItem] { items.filter { $0.severity != .motion }.sorted { $0.start_time > $1.start_time } }
    private var current: String? { shown.first { $0.start_time - 3 <= time && time <= ($0.end_time ?? .infinity) + 3 }?.id }

    var body: some View {
        if shown.isEmpty {
            ContentUnavailableView("No events on this day", systemImage: "checkmark.circle")
        } else {
            List(shown) { item in
                Button { open(item) } label: { ReviewRow(item: item, showsCamera: false) }
                    .buttonStyle(.plain)
                    .listRowBackground(item.id == current ? Color.starboard.opacity(0.14) : .clear)
                    .contextMenu {
                        ForEach(item.data.detections ?? [], id: \.self) { id in NavigationLink(value: Route.object(id)) { Label("Object Details", systemImage: "viewfinder") } }
                    }
            }
            .listStyle(.plain)
        }
    }
}

/// Opens a review item from a link or notification.
struct ReviewLinkScreen: View {
    let id: String
    @Environment(ServerSession.self) private var session
    @State private var state = Loadable<ReviewItem>.loading

    var body: some View {
        Group {
            if let item = state.value { RecordingScreen(camera: item.camera, time: item.start_time - 3, item: item) }
            else { LoadView(state: state, retry: load) { _ in EmptyView() } }
        }
        .task { await load() }
    }

    private func load() async {
        guard state.value == nil else { return }
        await $state.load { try await session.client.get("review/\(id)", as: ReviewItem.self) }
        guard let item = state.value, !item.has_been_reviewed else { return }
        _ = try? await session.client.call(.post, "reviews/viewed", body: ["ids": [.string(id)], "reviewed": true])
    }
}

struct ReviewSummarySheet: View {
    let item: ReviewItem
    var body: some View {
        SheetScaffold(title: String(localized: "Summary")) {
            List {
                if let data = item.data.metadata {
                    if let title = data.title { Text(title).font(.title3.weight(.semibold)) }
                    if let text = data.scene ?? data.shortSummary { Text(text) }
                    if let level = data.potential_threat_level {
                        LabeledContent("Assessment") {
                            Text(level == 0 ? "Normal" : level == 1 ? "Suspicious" : "Security risk").foregroundStyle(level == 0 ? Color.starboard : level == 1 ? .amber : .port)
                        }
                    }
                    if let confidence = data.confidence { DetailRow(title: String(localized: "Confidence"), value: percentText(confidence)) }
                    if let concerns = data.other_concerns, !concerns.isEmpty { Section("Other concerns") { ForEach(concerns, id: \.self) { Text($0) } } }
                    Section { } footer: { Text("Written by the AI provider set up in Frigate. Check the video before you act on it.") }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
