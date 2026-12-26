import SwiftUI

enum SettingsPage: Hashable {
    case index, cameraManagement, camera(String), section(String), cameraSection(String, String)
    case masks(String), motionTuner(String), regionGrid(String)
    case password, notifications, users, roles, triggers, plus, profiles, mediaSync, streams
}

struct SettingsPageView: View {
    let page: SettingsPage
    var body: some View {
        switch page {
        case .index: SettingsIndex()
        case .cameraManagement: CameraManagement()
        case .camera(let name): CameraSettingsScreen(name: name)
        case .section(let name): SectionScreen(section: name, camera: nil)
        case .cameraSection(let camera, let name): SectionScreen(section: name, camera: camera)
        case .masks(let camera): MasksScreen(camera: camera)
        case .motionTuner(let camera): MotionTunerScreen(camera: camera)
        case .regionGrid(let camera): RegionGridScreen(camera: camera)
        case .password: PasswordScreen()
        case .notifications: NotificationsScreen()
        case .users: UsersScreen()
        case .roles: RolesScreen()
        case .triggers: TriggersScreen()
        case .plus: PlusScreen()
        case .profiles: ProfilesScreen()
        case .mediaSync: MediaSyncScreen()
        case .streams: StreamsScreen()
        }
    }
}

struct SettingsSection: Identifiable, Hashable {
    let key: String
    let title: String
    let symbol: String
    var id: String { key }

    static let shared: [SettingsSection] = [
        .init(key: "detect", title: String(localized: "Object detection"), symbol: "viewfinder"), .init(key: "objects", title: String(localized: "Objects"), symbol: "figure.walk"),
        .init(key: "motion", title: String(localized: "Motion"), symbol: "wind"), .init(key: "record", title: String(localized: "Recording"), symbol: "record.circle"),
        .init(key: "snapshots", title: String(localized: "Snapshots"), symbol: "photo"), .init(key: "review", title: String(localized: "Alerts and detections"), symbol: "exclamationmark.triangle"),
        .init(key: "audio", title: String(localized: "Audio detection"), symbol: "waveform"), .init(key: "live", title: String(localized: "Live view"), symbol: "video"),
        .init(key: "ffmpeg", title: "FFmpeg", symbol: "film"), .init(key: "timestamp_style", title: String(localized: "Timestamps"), symbol: "textformat"),
    ]
    static let cameraOnly: [SettingsSection] = [
        .init(key: "notifications", title: String(localized: "Notifications"), symbol: "bell"), .init(key: "birdseye", title: "Birdseye", symbol: "square.grid.2x2"),
        .init(key: "audio_transcription", title: String(localized: "Audio transcription"), symbol: "captions.bubble"), .init(key: "face_recognition", title: String(localized: "Face recognition"), symbol: "face.smiling"),
        .init(key: "lpr", title: String(localized: "Number plates"), symbol: "licenseplate"), .init(key: "onvif", title: String(localized: "Pan, tilt and zoom"), symbol: "arrow.up.and.down.and.arrow.left.and.right"),
        .init(key: "mqtt", title: String(localized: "MQTT pictures"), symbol: "antenna.radiowaves.left.and.right"), .init(key: "ui", title: String(localized: "Appearance in apps"), symbol: "rectangle.on.rectangle"),
    ]
    static let enrichments: [SettingsSection] = [
        .init(key: "genai", title: String(localized: "AI providers"), symbol: "sparkles"), .init(key: "semantic_search", title: String(localized: "Semantic search"), symbol: "sparkle.magnifyingglass"),
        .init(key: "face_recognition", title: String(localized: "Face recognition"), symbol: "face.smiling"), .init(key: "lpr", title: String(localized: "Number plates"), symbol: "licenseplate"),
        .init(key: "classification", title: String(localized: "Bird classification"), symbol: "bird"), .init(key: "audio_transcription", title: String(localized: "Audio transcription"), symbol: "captions.bubble"),
    ]
    static let system: [SettingsSection] = [
        .init(key: "detectors", title: String(localized: "Detectors"), symbol: "cpu"), .init(key: "model", title: String(localized: "Detection model"), symbol: "brain"),
        .init(key: "birdseye", title: "Birdseye", symbol: "square.grid.2x2"), .init(key: "mqtt", title: "MQTT", symbol: "antenna.radiowaves.left.and.right"),
        .init(key: "database", title: String(localized: "Database"), symbol: "cylinder.split.1x2"), .init(key: "auth", title: String(localized: "Sign-in"), symbol: "lock"),
        .init(key: "proxy", title: "Proxy", symbol: "arrow.left.arrow.right"), .init(key: "tls", title: "TLS", symbol: "lock.shield"),
        .init(key: "networking", title: String(localized: "Networking"), symbol: "network"), .init(key: "telemetry", title: String(localized: "Telemetry"), symbol: "chart.line.uptrend.xyaxis"),
        .init(key: "logger", title: String(localized: "Logging"), symbol: "text.alignleft"), .init(key: "environment_vars", title: String(localized: "Environment variables"), symbol: "terminal"),
        .init(key: "ui", title: String(localized: "Time and units"), symbol: "clock"),
    ]
    static func title(_ key: String, camera: Bool) -> String {
        (camera ? shared + cameraOnly : shared + enrichments + system).first { $0.key == key }?.title ?? key.labelName
    }
}

private struct SettingsIndex: View {
    @State private var query = ""

    private struct Entry: Identifiable { let title: String; let symbol: String; let page: SettingsPage; var id: String { title + "\(page)" } }
    private var groups: [(title: String, note: String?, entries: [Entry])] {
        func entries(_ sections: [SettingsSection]) -> [Entry] { sections.map { Entry(title: $0.title, symbol: $0.symbol, page: .section($0.key)) } }
        return [
            (String(localized: "Cameras"), nil, [Entry(title: String(localized: "Manage cameras"), symbol: "video", page: .cameraManagement), Entry(title: String(localized: "Profiles"), symbol: "square.stack", page: .profiles)]),
            (String(localized: "For all cameras"), String(localized: "Each camera can override these on its own page."), entries(SettingsSection.shared)),
            (String(localized: "Recognition and AI"), nil, entries(SettingsSection.enrichments) + [Entry(title: String(localized: "Triggers"), symbol: "bolt", page: .triggers), Entry(title: "Frigate+", symbol: "plus.viewfinder", page: .plus)]),
            (String(localized: "People"), nil, [Entry(title: String(localized: "Users"), symbol: "person.2", page: .users), Entry(title: String(localized: "Roles"), symbol: "person.badge.key", page: .roles)]),
            (String(localized: "System"), nil, [Entry(title: String(localized: "Streams (go2rtc)"), symbol: "dot.radiowaves.left.and.right", page: .streams)] + entries(SettingsSection.system)),
            (String(localized: "Maintenance"), nil, [Entry(title: String(localized: "Clean up media"), symbol: "externaldrive.badge.checkmark", page: .mediaSync)]),
        ]
    }

    var body: some View {
        List {
            ForEach(groups, id: \.title) { group in
                let shown = group.entries.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
                if !shown.isEmpty {
                    Section { ForEach(shown) { entry in NavigationLink(value: Route.setting(entry.page)) { Label(entry.title, systemImage: entry.symbol) } } } header: { Text(group.title) } footer: { if let note = group.note, query.isEmpty { Text(note) } }
                }
            }
        }
        .searchable(text: $query, prompt: "Search settings")
        .navigationTitle("Frigate settings")
    }
}

/// Settings for one camera.
struct CameraSettingsScreen: View {
    let name: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var title = ""
    @State private var isRenaming = false
    @State private var isCloning = false
    @State private var isDeleting = false
    @State private var probe: ProbeRequest?

    var body: some View {
        if let camera = session.config.camera(name) {
            List {
                Section {
                    RemoteImage(path: "api/\(name)/latest.jpg", query: ["height": "540"], maxPixels: 960).aspectRatio(camera.aspect, contentMode: .fit).listRowInsets(EdgeInsets())
                    Button { title = camera.title; isRenaming = true } label: { LabeledContent("Name", value: camera.title) }.foregroundStyle(.primary)
                    Toggle("Use this camera", isOn: Binding { camera.isEnabled } set: { on in
                        Task { await model.perform(on ? String(localized: "Camera turned on") : String(localized: "Camera turned off")) { 
                            // Turning a camera on again only works after a restart; turning it off is immediate.
                            try await session.save(.nested(["cameras", name, "enabled"], .bool(on)), restart: on)
                            if !on { session.socket.set(.enabled, false, camera: name) } } }
                    })
                }
                Section("Areas") {
                    link(String(localized: "Masks and zones"), "square.dashed", .masks(name))
                    link(String(localized: "Motion tuner"), "slider.horizontal.3", .motionTuner(name))
                }
                Section("Settings") {
                    ForEach(SettingsSection.shared + SettingsSection.cameraOnly) { section in link(section.title, section.symbol, .cameraSection(name, section.key)) }
                }
                Section("Maintenance") {
                    Button("Stream Details", systemImage: "info.circle") { probe = ProbeRequest(camera: name) }
                    link(String(localized: "Region grid"), "grid", .regionGrid(name))
                    Button("Copy Settings to Another Camera", systemImage: "doc.on.doc") { isCloning = true }
                    Button("Delete Camera", systemImage: "trash", role: .destructive) { isDeleting = true }.foregroundStyle(Color.port)
                }
            }
            .navigationTitle(camera.title)
            .navigationBarTitleDisplayMode(.inline)
            .alert("Rename camera", isPresented: $isRenaming) {
                TextField("Name", text: $title)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { Task { await model.perform(String(localized: "Renamed")) { try await session.save(.nested(["cameras", name, "friendly_name"], .string(title)), topic: "config/cameras/\(name)/ui") } } }
            }
            .sheet(isPresented: $isCloning) { CloneSheet(source: name) }
            .sheet(isPresented: $isDeleting) { DeleteCameraSheet(name: name) }
            .sheet(item: $probe) { ProbeSheet(request: $0) }
        } else { ContentUnavailableView("Camera not found", systemImage: "video.slash") }
    }

    private func link(_ title: String, _ symbol: String, _ page: SettingsPage) -> some View { NavigationLink(value: Route.setting(page)) { Label(title, systemImage: symbol) } }
}

/// Loads the server's schema once per server version.
@Observable final class SchemaStore {
    static let shared = SchemaStore()
    private var cache: [String: ConfigSchema] = [:]

    func schema(_ session: ServerSession) async throws -> ConfigSchema {
        let key = "\(session.id)|\(session.version)"
        if let hit = cache[key] { return hit }
        let schema = ConfigSchema(try await session.client.get("config/schema.json", as: JSONValue.self))
        cache[key] = schema
        return schema
    }
}

/// A settings form drawn from the server's schema, so it matches the installed Frigate version.
struct SectionScreen: View {
    let section: String
    let camera: String?
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var node = Loadable<SchemaNode>.loading
    @State private var draft: JSONValue = .null
    @State private var original: JSONValue = .null
    @State private var audioLabels: [String] = []
    @State private var profile = ""
    @State private var rawInputs: [JSONValue] = []
    @State private var isSaving = false
    @State private var confirmsReset = false
    @State private var asksToLeave = false

    private var layout: SettingsLayout { SettingsLayout(section: section, scope: camera == nil ? .global : .camera) }
    private var root: [String] { (camera.map { ["cameras", $0] } ?? []) + (profile.isEmpty ? [] : ["profiles", profile]) + [section] }
    private var topic: String? { profile.isEmpty ? camera.map { "config/cameras/\($0)/\(section)" } ?? (SettingsSection.shared.contains { $0.key == section } ? "config/cameras/*/\(section)" : "config/\(section)") : nil }
    private var change: JSONValue? { draft.changes(from: original) }
    private var profiles: [String] { session.config.raw["profiles"].keys }
    private var restarts: Bool { ["detectors", "model"].contains(section) || (change.map { layout.restarts(for: $0) } ?? false) }

    var body: some View {
        Form {
            if let node = node.value {
                if camera != nil, !profiles.isEmpty {
                    Picker("Editing", selection: $profile) {
                        Text("Normal settings").tag("")
                        ForEach(profiles, id: \.self) { Text(session.config.raw["profiles"][$0]["friendly_name"].string ?? $0).tag($0) }
                    }
                    .disabled(change != nil)
                }
                if !node.detail.isEmpty { Text(node.detail).foregroundStyle(.secondary) }
                switch node.kind {
                case .object(let fields): SchemaFields(fields: fields, value: $draft, path: [], context: context)
                case .map, .list, .variant: SchemaMapRoot(node: node, value: $draft, context: context)
                default: Text("This setting can only be changed in the configuration file.")
                }
                extras
                if camera != nil, session.config.raw[path: root].object != nil {
                    Section {
                        Button("Reset to Global Settings", systemImage: "arrow.uturn.backward", role: .destructive) { confirmsReset = true }
                    } footer: { Text("An amber dot marks settings that differ from the global ones.") }
                }
            } else { LoadView(state: node, retry: load) { _ in EmptyView() } }
        }
        .navigationTitle(SettingsSection.title(section, camera: camera != nil))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(change != nil)
        .toolbar {
            if change != nil { ToolbarItem(placement: .topBarLeading) { Button("Back", systemImage: "chevron.left") { asksToLeave = true } } }
            if let page = layout.documentation, let url = URL(string: "https://docs.frigate.video\(page)") {
                ToolbarItem(placement: .topBarTrailing) { Link(destination: url) { Label("Documentation", systemImage: "book") } }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if isSaving { ProgressView() } else { Button("Save") { Task { await save() } }.disabled(change == nil).accessibilityIdentifier("save-settings") }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if change != nil, restarts {
                Label("This change needs a restart to take effect.", systemImage: "arrow.triangle.2.circlepath").font(.footnote.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10).glassEffect(.regular, in: .capsule).padding(.bottom, 6)
            }
        }
        .confirmationDialog("Discard your changes?", isPresented: $asksToLeave, titleVisibility: .visible) { Button("Discard Changes", role: .destructive) { draft = original; dismiss() } }
        .confirmationDialog("Reset to global settings?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { Task { await model.perform("Reset") { try await session.removeConfig(root, topic: topic) }; reload() } }
        } message: { Text("Everything set here for \(camera.map(session.title) ?? "") is removed.") }
        .onChange(of: profile) { reload() }
        .task { await load() }
    }

    @ViewBuilder private var extras: some View {
        if section == "semantic_search", camera == nil, session.config.semanticSearch { ReindexSection() }
        if section == "classification", camera == nil { Section { NavigationLink(value: Route.tool(.classification)) { Label("Your own models", systemImage: "square.grid.3x3.square") } } }
        if section == "auth", camera == nil { Section { NavigationLink(value: Route.setting(.roles)) { Label("Roles", systemImage: "person.badge.key") } } }
        if section == "model", camera == nil { Section { NavigationLink(value: Route.setting(.plus)) { Label("Use a Frigate+ model", systemImage: "plus.viewfinder") } } }
    }

    private var context: FormContext {
        let config = camera.flatMap(session.config.camera)
        var labels = Set((session.config.raw["model"]["labelmap"].object ?? [:]).values.compactMap(\.string)).union(session.config.raw["model"]["all_attributes"].strings).union(session.config.trackedLabels)
        labels.remove("unknown")
        if section == "review", let config { labels = Set(config.raw["objects"]["track"].strings + config.raw["audio"]["listen"].strings) }
        let zones = camera == nil ? session.config.zones.map { ($0, $0.plainName) } : (config?.raw["zones"].keys ?? []).map { ($0, session.config.zoneTitle($0, camera: camera ?? "")) }
        let shares = camera != nil && SettingsSection.shared.contains { $0.key == section } && !session.config.raw[section].isNull
        return FormContext(section: section, camera: camera, layout: layout, labels: labels.sorted(), audioLabels: audioLabels, zones: zones, inherited: shares ? session.config.raw[section] : nil)
    }

    private func load() async {
        await $node.load {
            let schema = try await SchemaStore.shared.schema(session)
            guard let found = camera == nil ? schema.section(section) : schema.cameraSection(section) else { throw APIError.unexpected(String(localized: "This version of Frigate doesn't have these settings.")) }
            return found
        }
        // `/api/config` masks camera passwords; admins can read the real addresses here.
        if section == "ffmpeg", let camera, let inputs = try? await session.client.get("config/raw_paths", as: JSONValue.self)["cameras"][camera]["ffmpeg"]["inputs"].array { rawInputs = inputs }
        if section == "audio" || section == "review", let labels = try? await session.client.get("audio_labels", as: JSONValue.self) { audioLabels = Array(Set((labels.object ?? [:]).values.compactMap(\.string) + labels.strings)).sorted() }
        if original.isNull { reload() }
    }

    private func reload() {
        let base = session.config.raw[path: (camera.map { ["cameras", $0] } ?? []) + [section]]
        original = profile.isEmpty ? base : base.merging(session.config.raw[path: root])
        if original.isNull { original = [:] }
        if !rawInputs.isEmpty, var inputs = original["inputs"].array, inputs.count == rawInputs.count {
            for index in inputs.indices { inputs[index]["path"] = rawInputs[index]["path"] }
            original["inputs"] = .array(inputs)
        }
        draft = original
    }

    private func save() async {
        guard let change else { return }
        isSaving = true
        let restart = restarts
        if await model.perform(restart ? String(localized: "Saved. Restart Frigate to apply it.") : String(localized: "Saved"), { try await session.save(.nested(root, change), topic: topic, restart: restart) }) { reload() }
        isSaving = false
    }
}

/// Lets a section that is itself a map (AI providers, detectors) use the shared editors.
private struct SchemaMapRoot: View {
    let node: SchemaNode
    @Binding var value: JSONValue
    let context: FormContext
    var body: some View { SchemaPageContent(node: node, value: $value, path: [], context: context) }
}

private struct ReindexSection: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var confirms = false
    var body: some View {
        let progress = session.socket.reindex
        Section {
            if progress["status"].string == "indexing" {
                let total = progress["total_objects"].double ?? 0, done = progress["processed_objects"].double ?? 0
                ProgressView(value: total > 0 ? min(done / total, 1) : 0) { Text("Indexed \(Int(done)) of \(Int(total)) objects") }
            } else { Button("Rebuild Search Index", systemImage: "arrow.clockwise") { confirms = true } }
        } footer: { Text("Needed after you change the search model. It can take hours and uses a lot of CPU or GPU.") }
        .confirmationDialog("Rebuild the search index?", isPresented: $confirms, titleVisibility: .visible) {
            Button("Rebuild") { Task { await model.perform(String(localized: "Rebuilding started")) { try await session.client.call(.put, "reindex") } } }
        }
    }
}
