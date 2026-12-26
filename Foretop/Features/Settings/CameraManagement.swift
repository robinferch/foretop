import SwiftUI

struct CameraManagement: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var isAdding = false
    @State private var editMode = EditMode.inactive

    var body: some View {
        List {
            Section {
                ForEach(session.config.cameras) { camera in
                    NavigationLink(value: Route.setting(.camera(camera.name))) {
                        HStack(spacing: 14) {
                            Group { if camera.isEnabled { RemoteImage(path: "api/\(camera.name)/latest.jpg", query: ["height": "180"], maxPixels: 320) } else { Color.tile.overlay { Image(systemName: "power").foregroundStyle(.secondary) } } }
                                .frame(width: 84, height: 50).clipShape(.rect(cornerRadius: 9))
                            VStack(alignment: .leading) {
                                Text(camera.title).font(.headline)
                                Text(camera.isEnabled ? camera.name : String(localized: "Off")).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onMove { source, target in Task { await move(source, target) } }
            } footer: { Text("Use Edit to change the order in which apps show your cameras.") }
            Button("Add Camera", systemImage: "plus") { isAdding = true }
        }
        .environment(\.editMode, $editMode)
        .navigationTitle("Cameras")
        .toolbar { EditButton().environment(\.editMode, $editMode) }
        .sheet(isPresented: $isAdding) { CameraWizard() }
    }

    private func move(_ source: IndexSet, _ target: Int) async {
        var names = session.config.cameras.map(\.name)
        names.move(fromOffsets: source, toOffset: target)
        await model.perform {
            let change = names.enumerated().map { ($0.element, JSONValue.object(["ui": ["order": .number(Double($0.offset))]])) }
            try await session.save(["cameras": .object(Dictionary(change) { $1 })], topic: nil)
        }
    }
}

private struct WizardStream: Identifiable, Hashable {
    let id = UUID()
    var url: String
    var roles: Set<String>
    var restreams = true
    var usesFFmpeg = false
    var result: String?
    var size: CGSize?
    var isGood: Bool?
}

/// Name and find the camera → check its streams → save.
private struct CameraWizard: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @State private var name = ""
    @State private var method = "onvif"
    @State private var brand = "dahua"
    @State private var host = ""
    @State private var port = 80.0
    @State private var user = ""
    @State private var password = ""
    @State private var digest = false
    @State private var custom = ""
    @State private var candidates: [String] = []
    @State private var device: JSONValue = .null
    @State private var streams: [WizardStream] = []
    @State private var isWorking = false

    private static let brands: [(id: String, title: String, main: String, sub: String?)] = [
        ("dahua", "Dahua, Amcrest", "rtsp://{u}:{p}@{h}:554/cam/realmonitor?channel=1&subtype=0", "rtsp://{u}:{p}@{h}:554/cam/realmonitor?channel=1&subtype=1"),
        ("hikvision", "Hikvision, Annke, Uniview", "rtsp://{u}:{p}@{h}:554/Streaming/Channels/101", "rtsp://{u}:{p}@{h}:554/Streaming/Channels/102"),
        ("ubiquiti", "Ubiquiti", "rtsp://{u}:{p}@{h}:554/live/ch0", nil),
        ("reolink", "Reolink", "rtsp://{u}:{p}@{h}:554/Preview_01_main", "rtsp://{u}:{p}@{h}:554/Preview_01_sub"),
        ("axis", "Axis", "rtsp://{u}:{p}@{h}:554/axis-media/media.amp", nil),
        ("tplink", "TP-Link", "rtsp://{u}:{p}@{h}:554/stream1", "rtsp://{u}:{p}@{h}:554/stream2"),
        ("foscam", "Foscam", "rtsp://{u}:{p}@{h}:88/videoMain", "rtsp://{u}:{p}@{h}:88/videoSub"),
        ("other", String(localized: "Other"), "", nil),
    ]

    private var key: String { String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }).trimmingCharacters(in: ["_"]) }
    private var isManual: Bool { method == "manual" && brand == "other" }
    private var canContinue: Bool {
        if step == 0 { return !key.isEmpty && session.config.camera(key) == nil && (isManual ? custom.contains("://") : !host.isEmpty) }
        return !streams.isEmpty && streams.allSatisfy { $0.url.contains("://") } && streams.count { $0.roles.contains("detect") } == 1
    }

    var body: some View {
        NavigationStack {
            Form { if step == 0 { find } else { check } }
                .navigationTitle(step == 0 ? "Add camera" : "Streams")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { if step == 0 { Button(role: .close) { dismiss() } } else { Button("Back", systemImage: "chevron.left") { step = 0 } } }
                    ToolbarItem(placement: .confirmationAction) {
                        if isWorking { ProgressView() } else { Button(step == 0 ? "Next" : "Save") { Task { step == 0 ? await search() : await save() } }.disabled(!canContinue) }
                    }
                }
        }
        .showsToasts(inSheet: true)
    }

    @ViewBuilder private var find: some View {
        Section { TextField("Camera name", text: $name) } footer: { if session.config.camera(key) != nil, !key.isEmpty { Text("There is already a camera with this name.").foregroundStyle(Color.port) } }
        Section {
            Picker("Find streams", selection: $method) { Text("Ask the camera (ONVIF)").tag("onvif"); Text("Use a known address").tag("manual") }.pickerStyle(.inline).labelsHidden()
            if method == "manual" { Picker("Brand", selection: $brand) { ForEach(Self.brands, id: \.id) { Text($0.title).tag($0.id) } } }
        }
        Section {
            if isManual { TextField("Address", text: $custom, prompt: Text(verbatim: "rtsp://user:password@host:554/path")).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() } else {
                TextField("Address, such as 192.168.1.50", text: $host).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                if method == "onvif" { LabeledContent("ONVIF port") { TextField("80", value: $port, format: .number.grouping(.never)).keyboardType(.numberPad).multilineTextAlignment(.trailing) } }
                TextField("Username", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password)
                if method == "onvif" { Toggle("Use digest sign-in", isOn: $digest) }
            }
        } footer: { if method == "onvif" { Text("ONVIF often needs its own user, which you create in the camera's settings.") } }
    }

    @ViewBuilder private var check: some View {
        if let maker = device["manufacturer"].string, maker != String(localized: "Unknown") {
            Section {
                DetailRow(title: String(localized: "Camera"), value: "\(maker) \(device["model"].string ?? "")")
                if device["ptz_supported"].bool == true { DetailRow(title: String(localized: "Moves"), value: String(localized: "Yes")) }
            }
        }
        ForEach($streams) { $stream in
            Section {
                TextField("Address", text: $stream.url, axis: .vertical).font(.callout.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                if !candidates.isEmpty { RowMenu("Choose Another Stream") { ForEach(candidates, id: \.self) { url in Button(Self.masked(url)) { stream.url = url; stream.result = nil; stream.isGood = nil } } } }
                ForEach(["detect", "record", "audio"], id: \.self) { role in
                    Toggle(["detect": "Detect objects", "record": "Record", "audio": "Listen for sounds"][role]!, isOn: Binding { stream.roles.contains(role) } set: { on in if on { stream.roles.insert(role) } else { stream.roles.remove(role) } })
                }
                Toggle("Share through go2rtc", isOn: $stream.restreams)
                Toggle("Compatibility mode", isOn: $stream.usesFFmpeg)
                if let result = stream.result { Label(result, systemImage: stream.isGood == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(stream.isGood == true ? Color.starboard : .port) }
                Button("Test Stream") { Task { await test(stream.id) } }
            }
        }
        .onDelete { streams.remove(atOffsets: $0) }
        Section {
            Button("Add Stream", systemImage: "plus") { streams.append(WizardStream(url: "", roles: [])) }
        } footer: { Text(streams.count { $0.roles.contains("detect") } == 1 ? "Use a small stream to detect and the full-quality stream to record. go2rtc keeps the number of connections to the camera low." : "Choose exactly one stream to detect objects.") }
    }

    private static func masked(_ url: String) -> String { url.replacing(/:\/\/[^@\/]+@/, with: "://") }
    private func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? text }

    private func search() async {
        isWorking = true
        candidates = []
        device = .null
        if method == "onvif" {
            let found = await model.perform {
                device = try await session.client.call(.get, "onvif/probe", ["host": host, "port": "\(Int(port))", "username": user, "password": password, "auth_type": digest ? "digest" : "basic"], timeout: 60)
                candidates = (device["rtsp_candidates"].array ?? []).compactMap { $0["uri"].string }
                if candidates.isEmpty { throw APIError.unexpected(String(localized: "The camera answered but didn't list any streams. Try a known address instead.")) }
            }
            guard found else { isWorking = false; return }
        } else if isManual { candidates = [custom] } else if let known = Self.brands.first(where: { $0.id == brand }) {
            candidates = [known.main, known.sub].compactMap(\.self).map { $0.replacingOccurrences(of: "{u}", with: encode(user)).replacingOccurrences(of: "{p}", with: encode(password)).replacingOccurrences(of: "{h}", with: host) }
        }
        streams = candidates.count > 1 ? [WizardStream(url: candidates[0], roles: ["record"]), WizardStream(url: candidates[1], roles: ["detect"])] : [WizardStream(url: candidates[0], roles: ["detect", "record"])]
        step = 1
        isWorking = false
        for stream in streams { await test(stream.id) }
    }

    private func test(_ id: UUID) async {
        guard let index = streams.firstIndex(where: { $0.id == id }) else { return }
        streams[index].result = String(localized: "Testing")
        streams[index].isGood = nil
        let answer = try? await session.client.get("ffprobe", ["paths": streams[index].url, "detailed": "true"], as: [JSONValue].self).first
        guard let index = streams.firstIndex(where: { $0.id == id }) else { return }
        let tracks = answer?["stdout"]["streams"].array ?? []
        if answer?["return_code"].int == 0, let video = tracks.first(where: { $0["width"].double ?? 0 > 0 }) {
            let width = video["width"].double ?? 0, height = video["height"].double ?? 0
            streams[index].size = CGSize(width: width, height: height)
            streams[index].isGood = true
            let format = "\(Int(width)) × \(Int(height)), \(video["codec_name"].string ?? video["codec_long_name"].string ?? "video")"
            streams[index].result = tracks.count > 1 ? String(localized: "\(format), with sound") : format
        } else {
            streams[index].isGood = false
            streams[index].result = answer?["stderr"].strings.last(where: { !$0.isEmpty }) ?? String(localized: "The stream didn't answer.")
        }
    }

    /// Keeps the shape of the picture and stays near 720 lines, like Frigate's own wizard.
    private static func detectSize(_ size: CGSize) -> JSONValue {
        let scale = min(720 / min(size.width, size.height), 1)
        func even(_ value: Double) -> JSONValue { .number((value * scale / 4).rounded() * 4) }
        return ["width": even(size.width), "height": even(size.height), "enabled": true]
    }

    private func save() async {
        isWorking = true
        let name = key
        let done = await model.perform(String(localized: "Camera added. Restart Frigate to start it.")) {
            let isSingle = streams.count == 1
            func restream(_ index: Int) -> String { isSingle ? name : "\(name)_\(index + 1)" }
            var live: JSONValue = [:]
            var go2rtc: JSONValue = [:]
            let inputs: [JSONValue] = streams.enumerated().map { index, stream in
                let roles = JSONValue.array(stream.roles.sorted().map(JSONValue.string))
                guard stream.restreams else { return ["path": .string(stream.url), "roles": roles] }
                live[String(localized: "Stream \(index + 1)")] = .string(restream(index))
                go2rtc[restream(index)] = [.string((stream.usesFFmpeg ? "ffmpeg:" : "") + stream.url)]
                return ["path": .string("rtsp://127.0.0.1:8554/\(restream(index))"), "input_args": "preset-rtsp-restream", "roles": roles]
            }
            var camera: JSONValue = ["enabled": true, "ffmpeg": ["inputs": .array(inputs)]]
            if self.name != name { camera["friendly_name"] = .string(self.name) }
            if let size = streams.first(where: { $0.roles.contains("detect") })?.size { camera["detect"] = Self.detectSize(size) }
            if live.object?.isEmpty == false { camera["live"] = ["streams": live] }
            if device["ptz_supported"].bool == true { camera["onvif"] = ["host": .string(host), "port": .number(port), "user": .string(user), "password": .string(password)] }
            // Frigate checks that restreamed inputs exist, so the streams go in first.
            if let entries = go2rtc.object, !entries.isEmpty {
                try await session.save(["go2rtc": ["streams": go2rtc]])
                for (stream, sources) in entries { _ = try? await session.client.call(.put, "go2rtc/streams/\(stream)", ["src": sources.array?.first?.string]) }
            }
            try await session.save(["cameras": [name: camera]], topic: "config/cameras/\(name)/add", restart: true)
        }
        isWorking = false
        if done { dismiss() }
    }
}

struct DeleteCameraSheet: View {
    let name: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var removesExports = false

    var body: some View {
        SheetScaffold(title: String(localized: "Delete camera"), confirm: String(localized: "Delete"), canConfirm: typed == name, onConfirm: delete) {
            Form {
                Section { Text("This permanently deletes \(session.title(name)) with all its recordings, objects and settings.").foregroundStyle(Color.port) }
                Section { Toggle("Also delete its exports", isOn: $removesExports) }
                Section { TextField(name, text: $typed).textInputAutocapitalization(.never).autocorrectionDisabled() } footer: { Text("Type \(name) to confirm.") }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func delete() async -> Bool {
        let done = await model.perform(String(localized: "Camera deleted")) {
            try await turnOff()
            try await session.client.call(.delete, "cameras/\(name)", ["delete_exports": removesExports ? "true" : "false"])
        }
        if done {
            await session.reloadConfig()
            model.paths[.more] = [.setting(.cameraManagement)]
        }
        return done
    }

    /// Frigate 0.18 stops detecting on every camera when one is deleted while it follows an object. A camera that is off has none.
    private func turnOff() async throws {
        guard session.config.camera(name)?.isEnabled == true else { return }
        session.socket.set(.enabled, false, camera: name)
        for _ in 0..<10 {
            try await Task.sleep(for: .seconds(1))
            await session.reloadConfig()
            guard session.config.camera(name)?.isEnabled != true else { continue }
            // Time for the server to close what it was following.
            try await Task.sleep(for: .seconds(3))
            return
        }
        throw APIError.unexpected(String(localized: "The camera didn't turn off, so it wasn't deleted. Try again."))
    }
}

struct CloneSheet: View {
    let source: String
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var targets: Set<String> = []
    @State private var sections: Set<String> = []

    private var options: [SettingsSection] { SettingsSection.shared + SettingsSection.cameraOnly.filter { !["onvif", "ui"].contains($0.key) } }

    var body: some View {
        SheetScaffold(title: String(localized: "Copy settings"), confirm: String(localized: "Copy"), canConfirm: !targets.isEmpty && !sections.isEmpty, onConfirm: copy) {
            Form {
                SelectionSection(title: String(localized: "To"), options: session.cameras.map(\.name).filter { $0 != source }, selection: $targets, name: session.title)
                SelectionSection(title: String(localized: "What to copy"), options: options.map(\.key), selection: $sections, name: { SettingsSection.title($0, camera: true) })
                Section {} footer: { Text("Camera addresses, masks and zones aren't copied.") }
            }
        }
    }

    private func copy() async -> Bool {
        await model.perform(String(localized: "Settings copied")) {
            let schema = try await SchemaStore.shared.schema(session)
            for target in targets.sorted() {
                for section in sections.sorted() {
                    guard let node = schema.cameraSection(section) else { continue }
                    let layout = SettingsLayout(section: section, scope: .camera)
                    let from = Self.visible(session.config.raw["cameras"][source][section], node, layout, []), to = Self.visible(session.config.raw["cameras"][target][section], node, layout, [])
                    guard var change = from.changes(from: to) else { continue }
                    // Tied to one camera's own streams, resolution and zones.
                    if section == "ffmpeg" { change.remove(path: ["inputs"]) }
                    if section == "live" { change.remove(path: ["streams"]) }
                    if section == "detect" { change.remove(path: ["width"]); change.remove(path: ["height"]) }
                    if section == "review" { change.remove(path: ["alerts", "required_zones"]); change.remove(path: ["detections", "required_zones"]) }
                    if ["snapshots", "mqtt"].contains(section) { change.remove(path: ["required_zones"]) }
                    if change.object?.isEmpty != false { continue }
                    try await session.save(.nested(["cameras", target, section], change), topic: "config/cameras/\(target)/\(section)", restart: layout.restarts(for: change))
                }
            }
        }
    }

    /// Drops values the form hides, such as masks and runtime flags.
    private static func visible(_ value: JSONValue, _ node: SchemaNode, _ layout: SettingsLayout, _ path: [String]) -> JSONValue {
        guard let object = value.object else { return value }
        return .object(object.reduce(into: [:]) { result, entry in
            let next = path + [entry.key]
            if layout.isHidden(next) || entry.key == "mask" { return }
            result[entry.key] = visible(entry.value, node, layout, next)
        })
    }
}

struct StreamsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var streams: [(name: String, sources: [String])] = []
    @State private var isLoaded = false
    @State private var edited: Draft?
    private struct Draft: Identifiable { let id = UUID(); var original: String?; var name: String; var sources: [String] }

    var body: some View {
        List {
            Section {
                ForEach(streams, id: \.name) { stream in
                    Button { edited = Draft(original: stream.name, name: stream.name, sources: stream.sources) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(stream.name).font(.headline)
                            ForEach(stream.sources, id: \.self) { Text($0.replacing(/:\/\/[^@\/]+@/, with: "://•••@")).font(.footnote.monospaced()).foregroundStyle(.secondary).lineLimit(1) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { Task { await remove(stream.name) } } }
                }
                Button("Add Stream", systemImage: "plus") { edited = Draft(name: "", sources: [""]) }
            } footer: { Text("go2rtc connects to each camera once and shares the video with Frigate and its apps. Cameras need a stream here for smooth live video.") }
        }
        .overlay { if !isLoaded { ProgressView() } }
        .navigationTitle("Streams")
        .sheet(item: $edited) { draft in StreamEditor(name: draft.name, sources: draft.sources, taken: Set(streams.map(\.name)).subtracting([draft.original ?? ""])) { name, sources in await save(draft.original, name, sources) } }
        .task { await load() }
    }

    private func load() async {
        let raw = (try? await session.client.get("config/raw_paths", as: JSONValue.self))?["go2rtc"]["streams"] ?? session.config.raw["go2rtc"]["streams"]
        streams = raw.keys.map { ($0, raw[$0].strings) }
        isLoaded = true
    }

    private func save(_ original: String?, _ name: String, _ sources: [String]) async -> Bool {
        let done = await model.perform(String(localized: "Stream saved")) {
            var change: JSONValue = [name: .array(sources.map(JSONValue.string))]
            if let original, original != name { change[original] = "" }
            try await session.save(["go2rtc": ["streams": change]])
            // The running go2rtc process has its own copy.
            try await session.client.call(.put, "go2rtc/streams/\(name)", ["src": sources.first])
            if let original, original != name { _ = try? await session.client.call(.delete, "go2rtc/streams/\(original)") }
        }
        await load()
        return done
    }

    private func remove(_ name: String) async {
        await model.perform(String(localized: "Stream deleted")) {
            try await session.removeConfig(["go2rtc", "streams", name])
            _ = try? await session.client.call(.delete, "go2rtc/streams/\(name)")
        }
        await load()
    }
}

private struct StreamEditor: View {
    @State var name: String
    @State var sources: [String]
    let taken: Set<String>
    let save: (String, [String]) async -> Bool
    private var filled: [String] { sources.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    var body: some View {
        SheetScaffold(title: String(localized: "Stream"), confirm: String(localized: "Save"), canConfirm: !name.isEmpty && !filled.isEmpty && !taken.contains(name) && !name.contains(" "), onConfirm: { await save(name, filled) }) {
            Form {
                Section { TextField("Name", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled() } footer: { if taken.contains(name) { Text("Another stream has this name.").foregroundStyle(Color.port) } }
                Section {
                    ForEach(sources.indices, id: \.self) { index in TextField("Address", text: $sources[index], prompt: Text(verbatim: "rtsp://user:password@host:554/path"), axis: .vertical).font(.callout.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled() }
                        .onDelete { sources.remove(atOffsets: $0) }
                    Button("Add Source", systemImage: "plus") { sources.append("") }
                } header: { Text("Sources") } footer: { Text("Add “ffmpeg:\(name.isEmpty ? "name" : name)#audio=opus” as a second source if a camera's sound doesn't play.") }
            }
        }
    }
}
