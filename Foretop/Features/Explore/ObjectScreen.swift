import AVKit
import SwiftUI

struct ObjectScreen: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var state = Loadable<TrackedObject>.loading
    @State private var lifecycle: [LifecycleEntry] = []
    @State private var media = Media.snapshot
    @State private var step: LifecycleEntry?
    @State private var showsPath = true
    @State private var showsBox = true
    @State private var player: AVPlayer?
    @State private var shared: SharedFile?
    @State private var isBusy = false
    @State private var editor: Editor?
    @State private var confirmsDelete = false
    @State private var trigger: TriggerDraft?
    @State private var offset = 0.0

    enum Media: Hashable { case snapshot, video, track }
    enum Editor: Identifiable { case name, plate, description, attributes, plus; var id: Self { self } }

    var body: some View {
        ScrollView {
            LoadView(state: state, retry: load) { item in
                VStack(alignment: .leading, spacing: 20) {
                    mediaView(item)
                    VStack(alignment: .leading, spacing: 20) {
                        header(item)
                        if !item.isAudio, session.isAdmin { suggestions(item) }
                        description(item)
                        details(item)
                        if !lifecycle.isEmpty { steps(item) }
                    }
                    .padding(.horizontal)
                }
                .padding(.bottom, 32)
            }
        }
        .navigationTitle(state.value?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let item = state.value { toolbar(item) } }
        .task { await load() }
        .task(id: session.socket.eventRevision) {
            if session.socket.lastObjectUpdate["id"].string == id { await load() }
        }
        .onDisappear { player?.pause() }
        .sheet(item: $shared) { ShareSheet(items: [$0.url]) }
        .sheet(item: $trigger) { TriggerEditor(draft: $0) {} }
        .sheet(item: $editor) { kind in
            if let item = state.value {
                switch kind {
                case .name: NameEditor(item: item) { name in state = .loaded(item.changed { $0.sub_label = name.isEmpty ? nil : name }) }
                case .plate: PlateEditor(item: item) { plate in state = .loaded(item.changed { $0.data["recognized_license_plate"] = plate.isEmpty ? .null : .string(plate) }) }
                case .description: DescriptionEditor(item: item, saved: load)
                case .attributes: AttributesEditor(item: item, saved: load)
                case .plus: PlusSheet(item: item, saved: load)
                }
            }
        }
        .confirmationDialog("Delete this object?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { if await model.perform(String(localized: "Deleted"), { try await session.client.call(.delete, "events/\(id)") }) { dismiss() } }
            }
        } message: { Text("Its snapshot, tracking details and description are deleted. The recording stays.") }
    }

    // MARK: Media

    private func mediaView(_ item: TrackedObject) -> some View {
        let camera = session.config.camera(item.camera)
        return VStack(spacing: 12) {
            Group {
                switch media {
                case .snapshot:
                    if item.has_snapshot {
                        ZoomableView { RemoteImage(path: "api/events/\(id)/snapshot.jpg", query: ["bbox": showsBox ? "1" : "0"], maxPixels: 1600, contentMode: .fit) }
                    } else { RemoteImage(path: item.thumbnailPath, maxPixels: 700, contentMode: .fit, placeholder: item.isAudio ? "waveform" : "photo") }
                case .video:
                    if let player { VideoPlayer(player: player) }
                case .track: trackView(item)
                }
            }
            .aspectRatio(camera?.aspect ?? 16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .background(.black, ignoresSafeAreaEdges: .vertical)
            Picker("Media", selection: $media) {
                Text("Snapshot").tag(Media.snapshot)
                if item.has_clip { Text("Video").tag(Media.video) }
                if !lifecycle.isEmpty, item.has_clip, !item.isAudio { Text("Tracking").tag(Media.track) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            if media == .track { trackOptions(item) }
        }
        .onChange(of: media) { _, new in
            if new == .video {
                AudioSession.activatePlayback()
                if player == nil {
                    let end = min((item.end_time ?? .infinity) + 5, Date.now.timeIntervalSince1970)
                    player = AVPlayer(url: session.mediaURL("vod/\(item.camera)/start/\(item.start_time - 5)/end/\(end)/index.m3u8"))
                }
                player?.play()
            } else { player?.pause() }
            if new == .track, step == nil { step = lifecycle.first }
        }
    }

    private func trackView(_ item: TrackedObject) -> some View {
        let entry = step ?? lifecycle.first
        return ZStack {
            if let entry { RemoteImage(path: "api/\(item.camera)/recordings/\(entry.timestamp + offset / 1000)/snapshot.jpg", maxPixels: 1400, contentMode: .fit) }
            Canvas { context, size in
                if showsPath {
                    let points = item.path.map { CGPoint(x: $0.point.x * size.width, y: $0.point.y * size.height) }
                    context.stroke(Path { $0.addLines(points) }, with: .color(.amber.opacity(0.9)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    for point in points { context.fill(Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)), with: .color(.white)) }
                }
                if showsBox, let box = entry?.box {
                    let rect = CGRect(x: box.minX * size.width, y: box.minY * size.height, width: box.width * size.width, height: box.height * size.height)
                    context.stroke(Path(roundedRect: rect, cornerRadius: 3), with: .color(.starboard), lineWidth: 2.5)
                    if let attribute = LifecycleEntry.rect(entry?.data["attribute_box"] ?? .null) {
                        context.stroke(Path(CGRect(x: attribute.minX * size.width, y: attribute.minY * size.height, width: attribute.width * size.width, height: attribute.height * size.height)), with: .color(.port), lineWidth: 2)
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func trackOptions(_ item: TrackedObject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Chip(title: String(localized: "Box"), isOn: showsBox) { showsBox.toggle() }
                Chip(title: String(localized: "Path"), isOn: showsPath) { showsPath.toggle() }
                Spacer()
            }
            if session.isAdmin {
                Stepper(value: $offset, in: -5000...5000, step: 50) {
                    VStack(alignment: .leading) {
                        Text("Shift overlay by \(Int(offset)) ms")
                        Text("Correct this if the box runs ahead of or behind the video.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if offset != savedOffset(item) {
                    Button("Save for \(session.title(item.camera))") {
                        Task {
                            await model.perform(String(localized: "Offset saved")) {
                                try await session.save(["cameras": [item.camera: ["detect": ["annotation_offset": .number(offset)]]]] as JSONValue, topic: "config/cameras/\(item.camera)/detect")
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(.horizontal)
    }

    private func savedOffset(_ item: TrackedObject) -> Double { session.config.raw["cameras"][item.camera]["detect"]["annotation_offset"].double ?? 0 }

    // MARK: Sections

    private func header(_ item: TrackedObject) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(item.title, systemImage: LabelSymbol.name(for: item.label)).font(.title2.weight(.semibold))
            Text("\(session.title(item.camera)) · \(item.start.formatted(date: .abbreviated, time: .standard))").foregroundStyle(.secondary)
        }
    }

    private func suggestions(_ item: TrackedObject) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                NavigationLink(value: Route.recording(camera: item.camera, time: item.start_time - 3)) { Label("Recording", systemImage: "clock.arrow.circlepath") }
                Button("Name", systemImage: "tag") { editor = .name }
                if item.label == "car" || item.label == "motorcycle" || item.plate != nil { Button("Plate", systemImage: "licenseplate") { editor = .plate } }
                if session.config.classificationModels.isEmpty == false { Button("Attributes", systemImage: "list.bullet") { editor = .attributes } }
                if session.config.semanticSearch {
                    NavigationLink(value: Route.similar(id)) { Label("Similar", systemImage: "sparkle.magnifyingglass") }
                }
                if session.config.plus, item.has_snapshot, item.plus_id == nil { Button("Frigate+", systemImage: "plus.viewfinder") { editor = .plus } }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
    }

    private func description(_ item: TrackedObject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(item.isAudio ? "Transcript" : "Description").font(.headline)
                Spacer()
                if session.isAdmin { Button("Edit") { editor = .description }.font(.subheadline) }
            }
            if item.description.isEmpty {
                Text(item.end_time == nil ? "Descriptions are written after the object leaves." : "No description yet.").foregroundStyle(.secondary)
            } else { Text(item.description).textSelection(.enabled) }
            if item.label == "speech", item.has_clip, session.config.audioTranscription, session.isAdmin {
                Button("Transcribe", systemImage: "captions.bubble") {
                    Task { await model.perform(String(localized: "Transcription started")) { try await session.client.call(.put, "audio/transcribe", body: ["event_id": .string(id)]) } }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func details(_ item: TrackedObject) -> some View {
        VStack(spacing: 10) {
            if let score = item.score { row(String(localized: "Best score"), percentText(score)) }
            if let name = item.sub_label, let score = item.data["sub_label_score"].double { row(String(localized: "\(name) score"), percentText(score)) }
            if let plate = item.plate { row(String(localized: "Number plate"), plate + (item.data["recognized_license_plate_score"].double.map { " (\(percentText($0)))" } ?? "")) }
            if let end = item.end_time { row(String(localized: "In view for"), durationText(end - item.start_time)) } else { row(String(localized: "In view"), String(localized: "Now")) }
            if !item.zones.isEmpty { row(String(localized: "Zones"), item.zones.map { session.config.zoneTitle($0, camera: item.camera) }.formatted(.list(type: .and))) }
            if let speed = item.data["average_estimated_speed"].double, speed > 0 {
                row(String(localized: "Average speed"), "\(speed.formatted(.number.precision(.fractionLength(1)))) \(session.config.raw["ui"]["unit_system"].string == "imperial" ? "mph" : "km/h")")
            }
            ForEach(classifications(item), id: \.0) { row($0.0.plainName, $0.1) }
            if item.plus_id?.isEmpty == false { row("Frigate+", String(localized: "Sent")) }
        }
        .padding()
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 18))
    }

    /// Results of custom classification models, stored under the model's name.
    private func classifications(_ item: TrackedObject) -> [(String, String)] {
        session.config.classificationModels.compactMap { name in item.data[name].string.map { ($0, name) } }.map { ($0.1, $0.0.labelName) }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }

    private func steps(_ item: TrackedObject) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("What happened").font(.headline).padding(.bottom, 8)
            ForEach(lifecycle) { entry in
                Button {
                    step = entry
                    if item.has_clip, !item.isAudio { withAnimation { media = .track } }
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: Self.symbol(entry.class_type)).font(.footnote.weight(.semibold))
                            .foregroundStyle(entry == step && media == .track ? Color(.systemBackground) : .primary)
                            .frame(width: 30, height: 30)
                            .background(entry == step && media == .track ? AnyShapeStyle(Color.starboard) : AnyShapeStyle(Color(.secondarySystemFill)), in: .circle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(text(entry, item))
                            Text(facts(entry, item)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 6)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    NavigationLink(value: Route.recording(camera: item.camera, time: entry.timestamp)) { Label("Show in Recording", systemImage: "clock.arrow.circlepath") }
                    if session.config.plus, session.isAdmin {
                        Button("Send Frame to Frigate+", systemImage: "plus.viewfinder") {
                            Task { await model.perform(String(localized: "Frame sent to Frigate+")) { try await session.client.call(.post, "\(item.camera)/plus/\(entry.timestamp + offset / 1000)") } }
                        }
                    }
                }
            }
        }
    }

    private static func symbol(_ type: String) -> String {
        switch type {
        case "visible": "eye"
        case "entered_zone": "square.dashed"
        case "active": "figure.walk"
        case "stationary": "pause"
        case "attribute": "tag"
        case "gone": "rectangle.portrait.and.arrow.right"
        case "heard": "waveform"
        default: "circle"
        }
    }

    private func text(_ entry: LifecycleEntry, _ item: TrackedObject) -> String {
        let name = item.sub_label ?? item.label.labelName
        switch entry.class_type {
        case "visible": return String(localized: "\(name) detected")
        case "entered_zone": return String(localized: "\(name) entered \(entry.data["zones"].strings.map { session.config.zoneTitle($0, camera: item.camera) }.formatted(.list(type: .and)))")
        case "active": return String(localized: "\(name) started moving")
        case "stationary": return String(localized: "\(name) stopped moving")
        case "attribute": return String(localized: "\((entry.data["attribute"].string ?? "").labelName) found")
        case "gone": return String(localized: "\(name) left")
        case "heard": return String(localized: "\(name) heard")
        default: return String(localized: "\(name) reported by another app")
        }
    }

    private func facts(_ entry: LifecycleEntry, _ item: TrackedObject) -> String {
        var parts = [Date(entry.timestamp).clock]
        if let score = entry.data["score"].double, score > 0 { parts.append(percentText(score)) }
        if let box = entry.box, let size = session.config.camera(item.camera)?.detectSize {
            let width = box.width * size.width, height = box.height * size.height
            if height > 0 { parts.append(String(localized: "ratio \(decimalText(width / height, 2))")) }
            parts.append(String(localized: "area \(Int(width * height)) px (\(decimalText(box.width * box.height * 100, 1)) %)"))
        }
        return parts.joined(separator: " · ")
    }

    @ToolbarContentBuilder private func toolbar(_ item: TrackedObject) -> some ToolbarContent {
        if session.isAdmin {
            ToolbarItem(placement: .topBarTrailing) {
                let kept = item.retain_indefinitely == true
                Button(kept ? "Remove from Favourites" : "Add to Favourites", systemImage: kept ? "star.fill" : "star") {
                    Task {
                        await model.perform(kept ? String(localized: "Removed from favourites") : String(localized: "Kept until you remove it")) { try await session.client.call(kept ? .delete : .post, "events/\(id)/retain") }
                        await load()
                    }
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            if isBusy { ProgressView() } else {
                Menu("More", systemImage: "ellipsis") {
                    if item.has_snapshot {
                        Button("Share Snapshot", systemImage: "photo") { share("api/events/\(id)/snapshot.jpg?bbox=1", "jpg", item) }
                        Button("Share Clean Snapshot", systemImage: "photo.badge.checkmark") { share("api/events/\(id)/snapshot-clean.webp", "webp", item) }
                    }
                    if item.has_clip { Button("Share Video", systemImage: "film") { share("api/events/\(id)/clip.mp4?padding=5", "mp4", item) } }
                    if session.isAdmin {
                        Divider()
                        if session.config.semanticSearch, !item.isAudio, item.end_time != nil { Button("Alert Me About Similar", systemImage: "bell.badge") { trigger = TriggerDraft(camera: item.camera, type: "thumbnail", data: id) } }
                        if session.config.faceRecognition, item.label == "person" { NavigationLink(value: Route.tool(.faces)) { Label("Faces", systemImage: "face.smiling") } }
                        if session.config.lpr, item.label == "car" || item.label == "motorcycle" {
                            Button("Read Plate Again", systemImage: "licenseplate") {
                                Task { await model.perform(String(localized: "Plate check started")) { try await session.client.call(.put, "lpr/reprocess", ["event_id": id]) } }
                            }
                        }
                        if item.has_clip {
                            Button("Debug Replay", systemImage: "ladybug") {
                                Task {
                                    let end = item.end_time ?? Date.now.timeIntervalSince1970
                                    if await model.perform(nil, { try await session.client.call(.post, "debug_replay/start", body: ["camera": .string(item.camera), "start_time": .number(item.start_time - 5), "end_time": .number(end + 5)]) }) { model.navigate(.tool(.debugReplay), in: .more) }
                                }
                            }
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmsDelete = true }
                    }
                }
                .accessibilityIdentifier("object-more")
            }
        }
    }

    // MARK: Actions

    private func load() async {
        await $state.load { try await session.client.get("events/\(id)", as: TrackedObject.self) }
        if let entries = try? await session.client.get("timeline", ["source_id": id, "limit": "1000"], as: [LifecycleEntry].self) { lifecycle = entries.sorted { $0.timestamp < $1.timestamp } }
        if let item = state.value { offset = savedOffset(item) }
    }

    private func share(_ path: String, _ kind: String, _ item: TrackedObject) {
        isBusy = true
        Task {
            await model.perform { shared = SharedFile(url: try await session.client.download(path, filename: "\(item.camera) \(item.label) \(item.start.fileStamp).\(kind)")) }
            isBusy = false
        }
    }
}

// MARK: Editors

private struct NameEditor: View {
    let item: TrackedObject
    /// Frigate stores this a moment after it answers, so the screen is told the new value.
    let saved: (String) -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var name = ""
    @State private var known: [String] = []

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        SheetScaffold(title: String(localized: "Name"), confirm: String(localized: "Save"), onConfirm: save) {
            Form {
                Section { TextField("Name", text: $name).autocorrectionDisabled() } footer: { Text("Who or what this is, such as a person's name or a delivery company. Leave it empty to remove the name.") }
                let matches = known.filter { name.isEmpty || $0.localizedCaseInsensitiveContains(name) }
                if !matches.isEmpty { Section("Used before") { ForEach(matches, id: \.self) { value in Button(value) { name = value } } } }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { name = item.sub_label ?? "" }
        .task { known = ((try? await session.client.get("sub_labels", as: [String?].self)) ?? []).compactMap(\.self) }
    }

    private func save() async -> Bool {
        let done = await model.perform(String(localized: "Name saved")) {
            try await session.client.call(.post, "events/\(item.id)/sub_label", body: ["subLabel": .string(trimmed), "subLabelScore": trimmed.isEmpty ? .null : 1, "camera": .string(item.camera)])
        }
        if done { saved(trimmed) }
        return done
    }
}

private struct PlateEditor: View {
    let item: TrackedObject
    /// Frigate stores this a moment after it answers, so the screen is told the new value.
    let saved: (String) -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var plate = ""

    private var trimmed: String { plate.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        SheetScaffold(title: String(localized: "Number plate"), confirm: String(localized: "Save"), onConfirm: save) {
            Form { TextField("Plate", text: $plate).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.title3.monospaced()) }
        }
        .presentationDetents([.height(220)])
        .onAppear { plate = item.plate ?? "" }
    }

    private func save() async -> Bool {
        let done = await model.perform(String(localized: "Plate saved")) { try await session.client.call(.post, "events/\(item.id)/recognized_license_plate", body: ["recognizedLicensePlate": .string(trimmed)]) }
        if done { saved(trimmed) }
        return done
    }
}

private struct DescriptionEditor: View {
    let item: TrackedObject
    let saved: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        SheetScaffold(title: String(localized: "Description"), confirm: String(localized: "Save"), onConfirm: save) {
            Form {
                TextField("Description", text: $text, axis: .vertical).lineLimit(6...16)
                if session.config.descriptionsEnabled, item.end_time != nil, !item.isAudio {
                    Section {
                        Button("Write from Snapshot", systemImage: "sparkles") { regenerate("snapshot") }.disabled(!item.has_snapshot)
                        Button("Write from Thumbnails", systemImage: "sparkles") { regenerate("thumbnails") }
                    } footer: { Text("Uses the AI provider set up in Frigate. The new text replaces this one when it's ready.") }
                }
            }
        }
        .onAppear { text = item.description }
    }

    private func regenerate(_ source: String) {
        Task {
            if await model.perform(String(localized: "Writing a new description"), { try await session.client.call(.put, "events/\(item.id)/description/regenerate", ["source": source, "force": "true"]) }) { dismiss() }
        }
    }

    private func save() async -> Bool {
        let done = await model.perform(String(localized: "Description saved")) { try await session.client.call(.post, "events/\(item.id)/description", body: ["description": .string(text)]) }
        if done { await saved() }
        return done
    }
}

private struct AttributesEditor: View {
    let item: TrackedObject
    let saved: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var groups: [String: [String]] = [:]
    @State private var chosen: Set<String> = []

    var body: some View {
        SheetScaffold(title: String(localized: "Attributes"), confirm: String(localized: "Save"), onConfirm: save) {
            Form {
                ForEach(groups.keys.sorted(), id: \.self) { name in SelectionSection(title: name.plainName, options: groups[name] ?? [], selection: $chosen) }
                if groups.isEmpty { Text("No model adds attributes to \(item.label.labelName.inSentence) objects.").foregroundStyle(.secondary) }
            }
        }
        .task {
            groups = (try? await session.client.get("classification/attributes", ["object_type": item.label, "group_by_model": "true"], as: [String: [String]].self)) ?? [:]
            chosen = Set(groups.keys.compactMap { item.data[$0].string })
        }
    }

    private func save() async -> Bool {
        let done = await model.perform(String(localized: "Attributes saved")) { try await session.client.call(.post, "events/\(item.id)/attributes", body: ["attributes": .array(chosen.sorted().map(JSONValue.string))]) }
        if done { await saved() }
        return done
    }
}

private struct PlusSheet: View {
    let item: TrackedObject
    let saved: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetScaffold(title: String(localized: "Send to Frigate+")) {
            VStack(spacing: 20) {
                RemoteImage(path: "api/events/\(item.id)/snapshot.jpg?bbox=1", maxPixels: 1400, contentMode: .fit)
                    .aspectRatio(session.config.camera(item.camera)?.aspect ?? 16 / 9, contentMode: .fit).clipShape(.rect(cornerRadius: 16))
                Text("Is this a \(item.label.labelName.inSentence)?").font(.title3.weight(.semibold))
                HStack(spacing: 12) {
                    Button { send(false) } label: { Text("No").frame(maxWidth: .infinity) }.buttonStyle(.glass)
                    Button { send(true) } label: { Text("Yes").frame(maxWidth: .infinity) }.buttonStyle(.glassProminent)
                }
                .controlSize(.large)
                Text("The snapshot is uploaded to your Frigate+ account to improve your model.").font(.footnote).foregroundStyle(.secondary)
                Spacer()
            }
            .padding()
        }
    }

    private func send(_ correct: Bool) {
        Task {
            let done = await model.perform(String(localized: "Sent to Frigate+")) {
                if correct { try await session.client.call(.post, "events/\(item.id)/plus", body: ["include_annotation": 1]) } else { try await session.client.call(.put, "events/\(item.id)/false_positive") }
            }
            if done { await saved(); dismiss() }
        }
    }
}
