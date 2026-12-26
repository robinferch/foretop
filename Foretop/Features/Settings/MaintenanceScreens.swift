import SwiftUI

struct PlusScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var models: [JSONValue] = []
    @State private var chosen: JSONValue?

    private var current: JSONValue { session.config.raw["model"]["plus"] }

    var body: some View {
        List {
            if session.config.plus {
                Section("Model in use") {
                    if current.object != nil {
                        DetailRow(title: String(localized: "Name"), value: current["name"].string ?? String(localized: "Unknown"))
                        DetailRow(title: String(localized: "Based on"), value: current["baseModel"].string ?? String(localized: "Unknown"))
                        if let date = current["trainDate"].string { DetailRow(title: String(localized: "Trained"), value: String(date.prefix(10))) }
                        DetailRow(title: String(localized: "Size"), value: "\(current["width"].string ?? "?") × \(current["height"].string ?? "?")")
                        DetailRow(title: String(localized: "Detectors"), value: current["supportedDetectors"].strings.joined(separator: ", "))
                    } else { Text("Frigate uses its own model, not one from Frigate+.").foregroundStyle(.secondary) }
                }
                Section("Your models") {
                    ForEach(models, id: \.self) { item in
                        Button { chosen = item } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(item["name"].string ?? String(localized: "Model")).font(.headline)
                                    Text("\(item["baseModel"].string ?? "") · \(item["width"].string ?? "") × \(item["height"].string ?? "") · \(item["supportedDetectors"].strings.joined(separator: ", "))").font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if item["id"] == current["id"] { Image(systemName: "checkmark").foregroundStyle(Color.starboard) }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                    if models.isEmpty { Text("No models yet. Request one at frigate.video after you send enough pictures.").foregroundStyle(.secondary) }
                }
            } else {
                ContentUnavailableView {
                    Label("Frigate+ isn't connected", systemImage: "plus.viewfinder")
                } description: { Text("Add your API key to the server as the environment variable PLUS_API_KEY, then restart Frigate.") } actions: {
                    Link("About Frigate+", destination: URL(string: "https://docs.frigate.video/plus/")!)
                }
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Frigate+")
        .confirmationDialog("Use \(chosen?["name"].string ?? String(localized: "this model"))?", isPresented: Binding { chosen != nil } set: { if !$0 { chosen = nil } }, titleVisibility: .visible, presenting: chosen) { item in
            Button("Use This Model") {
                Task {
                    await model.perform(String(localized: "Model saved. Restart Frigate to load it.")) {
                        // Leftover size and format keys would contradict the new model.
                        try await session.save(["model": .null])
                        try await session.save(["model": ["path": .string("plus://\(item["id"].string ?? "")")]], restart: true)
                    }
                }
            }
        }
        .task {
            guard session.config.plus else { return }
            let value = (try? await session.client.get("plus/models", ["filterByCurrentModelDetector": "false"], as: JSONValue.self)) ?? .null
            models = value.array ?? value.object.map { Array($0.values) } ?? []
        }
    }
}

/// Named sets of camera overrides that can be switched on together, such as "Away".
struct ProfilesScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var value: JSONValue = .null
    @State private var isNaming = false
    @State private var renamed: String?
    @State private var name = ""
    @State private var removing: String?

    private var profiles: [(id: String, title: String)] { session.config.raw["profiles"].keys.map { ($0, session.config.raw["profiles"][$0]["friendly_name"].string ?? $0.plainName) } }
    private var active: String { value["active_profile"].string ?? "" }

    var body: some View {
        List {
            Section {
                row("", String(localized: "None"))
                ForEach(profiles, id: \.id) { profile in
                    row(profile.id, profile.title).swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { removing = profile.id }
                        Button("Rename", systemImage: "pencil") { name = profile.title; renamed = profile.id }.tint(.gray)
                    }
                }
            } header: { Text("Active profile") } footer: { Text("A profile changes camera settings while it's active, for example more alerts while you're away. Choose what it changes on a camera's settings page, under Editing.") }
            Button("Add Profile", systemImage: "plus") { name = ""; isNaming = true }
            if !profiles.isEmpty {
                Section("Changes by camera") {
                    ForEach(session.cameras) { camera in
                        ForEach(camera.raw["profiles"].keys, id: \.self) { id in
                            NavigationLink(value: Route.setting(.camera(camera.name))) {
                                LabeledContent("\(camera.title), \(profiles.first { $0.id == id }?.title ?? id)") { Text(camera.raw["profiles"][id].keys.map { SettingsSection.title($0, camera: true) }.joined(separator: ", ")) }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Profiles")
        .alert("New profile", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Add") { Task { await rename(String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }), name, String(localized: "Profile added")) } }
        }
        .alert("Rename profile", isPresented: Binding { renamed != nil } set: { if !$0 { renamed = nil } }) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let id = renamed { Task { await rename(id, name, String(localized: "Renamed")) } } }
        }
        .confirmationDialog("Delete this profile?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { id in Button("Delete", role: .destructive) { Task { await delete(id) } } }
        .task { await load() }
    }

    private func row(_ id: String, _ title: String) -> some View {
        Button { Task { await activate(id) } } label: {
            HStack {
                Text(title)
                Spacer()
                if active == id || (id.isEmpty && active == "none") { Image(systemName: "checkmark").foregroundStyle(Color.starboard) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func load() async { value = (try? await session.client.get("profiles", as: JSONValue.self)) ?? .null }

    private func activate(_ id: String) async {
        await model.perform(id.isEmpty ? String(localized: "Profile turned off") : String(localized: "Profile turned on")) { try await session.client.call(.put, "camera/*/set/profile", body: ["value": .string(id.isEmpty ? "none" : id)]) }
        try? await Task.sleep(for: .milliseconds(400))
        await load()
        await session.reloadConfig()
    }

    private func rename(_ id: String, _ title: String, _ success: String) async {
        guard !id.isEmpty else { return }
        await model.perform(success) { try await session.save(["profiles": [id: ["friendly_name": .string(title)]]]) }
        await load()
    }

    private func delete(_ id: String) async {
        if active == id { await activate("") }
        await model.perform(String(localized: "Profile deleted")) {
            var change: JSONValue = ["profiles": [id: ""]]
            for camera in session.config.cameras where !camera.raw["profiles"][id].isNull { change[path: ["cameras", camera.name, "profiles", id]] = "" }
            try await session.save(change)
        }
        await load()
    }
}

struct MediaSyncScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var types: Set<String> = []
    @State private var isDryRun = true
    @State private var force = false
    @State private var verbose = false
    @State private var job: JSONValue = .null
    @State private var confirms = false

    private static let names = ["event_snapshots": String(localized: "Object snapshots"), "event_thumbnails": String(localized: "Object thumbnails"), "review_thumbnails": String(localized: "Review thumbnails"), "previews": String(localized: "Previews"), "exports": String(localized: "Exports"), "recordings": String(localized: "Recordings")]
    private var isRunning: Bool { ["queued", "running"].contains(job["status"].string ?? "") }

    var body: some View {
        Form {
            Section { Text("Finds files on the server that Frigate no longer knows about, for example after a crash, and can delete them.").foregroundStyle(.secondary) }
            SelectionSection(title: String(localized: "Check"), options: Self.names.keys.sorted(), selection: $types, name: { Self.names[$0] ?? $0 })
            Section {
                Toggle("Only report, delete nothing", isOn: $isDryRun)
                Toggle("Save a list of files on the server", isOn: $verbose)
                Toggle("Skip the safety limit", isOn: $force)
            } footer: { Text(types.isEmpty ? "Everything is checked. Without the safety limit, Frigate deletes files even when most of them look unknown." : "Without the safety limit, Frigate deletes files even when most of them look unknown.") }
            Section { if isRunning { HStack { ProgressView(); Text("Checking files") } } else { Button(isDryRun ? "Check Files" : "Delete Unknown Files", role: isDryRun ? nil : .destructive) { if isDryRun { Task { await start() } } else { confirms = true } } } }
            if let results = job["results"].object, !results.isEmpty {
                Section("Result") {
                    ForEach(results.keys.filter { $0 != "totals" }.sorted(), id: \.self) { key in
                        let entry = results[key] ?? .null
                        LabeledContent(Self.names[key] ?? key.labelName) { Text(entry["error"].string ?? String(localized: "\(entry["orphans_found"].string ?? "0") unknown, \(entry["orphans_deleted"].string ?? "0") deleted")) }
                    }
                }
            }
            if let error = job["error_message"].string { Text(error).foregroundStyle(Color.port) }
        }
        .navigationTitle("Clean up media")
        .confirmationDialog("Delete unknown files?", isPresented: $confirms, titleVisibility: .visible) { Button("Delete Files", role: .destructive) { Task { await start() } } } message: { Text("This can't be undone. Run a report first to see what would go.") }
        .onAppear { session.socket.requestJobs() }
        .onChange(of: session.socket.jobs["media_sync"], initial: true) { _, new in if !new.isNull { job = new } }
    }

    private func start() async {
        await model.perform {
            let body: JSONValue = ["dry_run": .bool(isDryRun), "media_types": .array(types.isEmpty ? ["all"] : types.sorted().map(JSONValue.string)), "force": .bool(force), "verbose": .bool(verbose)]
            job = try await session.client.call(.post, "media/sync", body: body)["job"]
            // Results arrive over the socket; ask again in case the job finished first.
            for _ in 0..<30 where isRunning {
                try await Task.sleep(for: .seconds(2))
                session.socket.requestJobs()
            }
        }
    }
}
