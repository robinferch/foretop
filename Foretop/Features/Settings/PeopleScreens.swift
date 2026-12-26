import SwiftUI

struct UsersScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var state = Loadable<[FrigateUser]>.loading
    @State private var isAdding = false
    @State private var changing: FrigateUser?
    @State private var removing: FrigateUser?

    var body: some View {
        List {
            if let users = state.value {
                Section {
                    ForEach(users) { user in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(user.username).font(.headline)
                                Text((user.role ?? "viewer").labelName).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Menu("Options for \(user.username)", systemImage: "ellipsis") {
                                if user.username != "admin" {
                                    Picker("Role", selection: Binding { user.role ?? "viewer" } set: { role in Task { await change(user, role) } }) { ForEach(RolesScreen.names(session), id: \.self) { Text($0.labelName).tag($0) } }.pickerStyle(.menu)
                                }
                                Button("Change Password", systemImage: "key") { changing = user }
                                if user.username != "admin" { Button("Delete", systemImage: "trash", role: .destructive) { removing = user } }
                            }
                            .labelStyle(.iconOnly)
                        }
                    }
                    Button("Add User", systemImage: "person.badge.plus") { isAdding = true }
                } footer: { Text("Admins can change everything. Viewers can watch, review and export.") }
            } else { LoadView(state: state, retry: load) { _ in EmptyView() } }
        }
        .navigationTitle("Users")
        .sheet(isPresented: $isAdding) { NewUserSheet(taken: Set((state.value ?? []).map(\.username))) { await load() } }
        .sheet(item: $changing) { PasswordSheet(username: $0.username, needsOld: false) }
        .confirmationDialog("Delete \(removing?.username ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { user in
            Button("Delete", role: .destructive) { Task { await model.perform(String(localized: "User deleted")) { try await session.client.call(.delete, "users/\(user.username.pathSegment)") }; await load() } }
        }
        .task { await load() }
    }

    private func load() async { await $state.load { try await session.client.get("users", as: [FrigateUser].self).sorted { $0.username < $1.username } } }
    private func change(_ user: FrigateUser, _ role: String) async {
        await model.perform(String(localized: "\(user.username) is now \(role.labelName)")) { try await session.client.call(.put, "users/\(user.username.pathSegment)/role", body: ["role": .string(role)]) }
        await load()
    }
}

private struct NewUserSheet: View {
    let taken: Set<String>
    let saved: () async -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var name = ""
    @State private var password = ""
    @State private var again = ""
    @State private var role = "viewer"

    var body: some View {
        SheetScaffold(title: String(localized: "New user"), confirm: String(localized: "Add"), canConfirm: !name.isEmpty && !taken.contains(name) && !password.isEmpty && password == again, onConfirm: save) {
            Form {
                Section { TextField("Username", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.username) } footer: { if taken.contains(name) { Text("This name is taken.").foregroundStyle(Color.port) } }
                Section {
                    SecureField("Password", text: $password).textContentType(.suggestedPassword)
                    SecureField("Password again", text: $again).textContentType(.suggestedPassword)
                } footer: { if !again.isEmpty, password != again { Text("The passwords don't match.").foregroundStyle(Color.port) } }
                Picker("Role", selection: $role) { ForEach(RolesScreen.names(session), id: \.self) { Text($0.labelName).tag($0) } }
            }
        }
    }

    private func save() async -> Bool {
        let done = await model.perform(String(localized: "User added")) { try await session.client.call(.post, "users", body: ["username": .string(name), "password": .string(password), "role": .string(role)]) }
        if done { await saved() }
        return done
    }
}

struct PasswordSheet: View {
    let username: String
    let needsOld: Bool
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var old = ""
    @State private var password = ""
    @State private var again = ""

    var body: some View {
        SheetScaffold(title: String(localized: "Change password"), confirm: String(localized: "Save"), canConfirm: !password.isEmpty && password == again && (!needsOld || !old.isEmpty), onConfirm: save) {
            Form {
                if needsOld { Section { SecureField("Current password", text: $old).textContentType(.password) } }
                Section {
                    SecureField("New password", text: $password).textContentType(.suggestedPassword)
                    SecureField("New password again", text: $again).textContentType(.suggestedPassword)
                } header: { Text(username) } footer: { Text(!again.isEmpty && password != again ? "The passwords don't match." : "Signs this user out everywhere.").foregroundStyle(!again.isEmpty && password != again ? Color.port : .secondary) }
            }
        }
    }

    private func save() async -> Bool {
        let done = await model.perform(String(localized: "Password changed")) {
            var body: JSONValue = ["password": .string(password)]
            if needsOld { body["old_password"] = .string(old) }
            try await session.client.call(.put, "users/\(username.pathSegment)/password", body: body)
        }
        // Keep this device signed in when the user changed their own password.
        if done, username == session.profile.username {
            var secrets = ProfileStore.secrets(for: session.id)
            secrets.password = password
            model.save(session.profile, secrets: secrets)
        }
        return done
    }
}

struct PasswordScreen: View {
    @Environment(ServerSession.self) private var session
    @State private var isChanging = false
    var body: some View {
        List {
            DetailRow(title: String(localized: "Signed in as"), value: session.user.username ?? session.profile.username)
            Button("Change Password", systemImage: "key") { isChanging = true }
        }
        .navigationTitle("Password")
        .sheet(isPresented: $isChanging) { PasswordSheet(username: session.user.username ?? session.profile.username, needsOld: true) }
    }
}

struct RolesScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var edited: Draft?
    private struct Draft: Identifiable { let id = UUID(); var name: String; var cameras: Set<String>; var isNew: Bool }

    static func names(_ session: ServerSession) -> [String] {
        let own = session.config.raw["auth"]["roles"].keys.filter { !["admin", "viewer"].contains($0) }
        return ["admin", "viewer"] + own
    }

    var body: some View {
        List {
            Section {
                ForEach(Self.names(session), id: \.self) { name in
                    let cameras = session.config.raw["auth"]["roles"][name].strings
                    if ["admin", "viewer"].contains(name) { DetailRow(title: name.labelName, value: String(localized: "All cameras")) } else {
                        Button { edited = Draft(name: name, cameras: Set(cameras), isNew: false) } label: {
                            LabeledContent(name.plainName) { Text(cameras.map(session.title).joined(separator: ", ")).multilineTextAlignment(.trailing) }
                        }
                        .foregroundStyle(.primary)
                        .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { Task { await delete(name) } } }
                    }
                }
                Button("Add Role", systemImage: "plus") { edited = Draft(name: "", cameras: [], isNew: true) }
            } footer: { Text("People with your own roles see only the cameras you choose, and can't change settings.") }
        }
        .navigationTitle("Roles")
        .sheet(item: $edited) { draft in RoleEditor(name: draft.name, cameras: draft.cameras, isNew: draft.isNew) }
    }

    private func delete(_ name: String) async {
        await model.perform(String(localized: "Role deleted. Its users are viewers now.")) {
            for user in try await session.client.get("users", as: [FrigateUser].self) where user.role == name { try await session.client.call(.put, "users/\(user.username.pathSegment)/role", body: ["role": "viewer"]) }
            try await session.removeConfig(["auth", "roles", name], topic: "config/auth")
        }
    }
}

private struct RoleEditor: View {
    @State var name: String
    @State var cameras: Set<String>
    let isNew: Bool
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    private var isValid: Bool { !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } && (!isNew || !RolesScreen.names(session).contains(name)) }

    var body: some View {
        SheetScaffold(title: isNew ? String(localized: "New role") : name.plainName, confirm: String(localized: "Save"), canConfirm: isValid && !cameras.isEmpty, onConfirm: save) {
            Form {
                if isNew { Section { TextField("Name", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled() } footer: { Text("Use letters, numbers and underscores.") } }
                SelectionSection(title: String(localized: "Cameras"), options: session.config.cameras.map(\.name), selection: $cameras, name: session.title)
            }
        }
    }

    private func save() async -> Bool {
        await model.perform(String(localized: "Role saved")) { try await session.save(["auth": ["roles": [name: .array(cameras.sorted().map(JSONValue.string))]]], topic: "config/auth") }
    }
}

// MARK: Triggers

struct TriggerDraft: Identifiable {
    let id = UUID()
    var camera: String
    var type: String
    var data: String
    /// Set when an existing trigger is edited.
    var name: String?
}

struct TriggersScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var status: [String: JSONValue] = [:]
    @State private var edited: TriggerDraft?

    var body: some View {
        List {
            if !session.config.semanticSearch {
                Section { NavigationLink(value: Route.setting(.section("semantic_search"))) { Label("Triggers need semantic search. Turn it on in settings.", systemImage: "exclamationmark.triangle") } }
            } else {
                ForEach(session.cameras) { camera in
                    let triggers = camera.raw["semantic_search"]["triggers"]
                    Section(camera.title) {
                        ForEach(triggers.keys, id: \.self) { name in row(camera.name, name, triggers[name]) }
                        Button("Add Trigger", systemImage: "plus") { edited = TriggerDraft(camera: camera.name, type: "description", data: "") }.accessibilityIdentifier("add-trigger-\(camera.name)")
                    }
                }
            }
        }
        .navigationTitle("Triggers")
        .sheet(item: $edited) { TriggerEditor(draft: $0) { Task { await load() } } }
        .task { await load() }
        .onChange(of: session.socket.latestTrigger) { Task { await load() } }
    }

    private func row(_ camera: String, _ name: String, _ value: JSONValue) -> some View {
        Button { edited = TriggerDraft(camera: camera, type: value["type"].string ?? "description", data: value["data"].string ?? "", name: name) } label: {
            HStack(spacing: 12) {
                if value["type"].string == "thumbnail" { RemoteImage(path: "clips/triggers/\(camera)/\(value["data"].string ?? "").webp", maxPixels: 160).frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 8)) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(value["friendly_name"].string ?? name.plainName).font(.headline)
                    if value["type"].string == "description" { Text(value["data"].string ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                    let last = status[camera]?[name]["last_triggered"].double
                    Text(last.map { "Last matched \(Date($0).formatted(.relative(presentation: .named)))" } ?? "Hasn't matched yet").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                if value["enabled"].bool == false { Text("Off").foregroundStyle(.secondary) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) {
                Task {
                    await model.perform(String(localized: "Trigger deleted")) {
                        try await session.client.call(.delete, "trigger/embedding/\(camera)/\(name.pathSegment)")
                        try await session.removeConfig(["cameras", camera, "semantic_search", "triggers", name], topic: "config/cameras/\(camera)/semantic_search")
                    }
                }
            }
        }
    }

    private func load() async {
        for camera in session.cameras where !camera.raw["semantic_search"]["triggers"].keys.isEmpty {
            if let value = try? await session.client.get("triggers/status/\(camera.name)", as: JSONValue.self) { status[camera.name] = value["triggers"] }
        }
    }
}

struct TriggerEditor: View {
    let draft: TriggerDraft
    let saved: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var name = ""
    @State private var type = "description"
    @State private var data = ""
    @State private var threshold = 0.7
    @State private var isEnabled = true
    @State private var actions: Set<String> = ["notification"]
    @State private var picks = false

    private var key: String { draft.name ?? String(name.lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "_" }) }
    private var isTaken: Bool { draft.name == nil && !session.config.raw["cameras"][draft.camera]["semantic_search"]["triggers"][key].isNull }

    var body: some View {
        SheetScaffold(title: draft.name == nil ? String(localized: "New trigger") : String(localized: "Edit trigger"), confirm: String(localized: "Save"), canConfirm: !name.isEmpty && !data.isEmpty && !isTaken, onConfirm: save) {
            Form {
                Section { TextField("Name", text: $name); Toggle("Active", isOn: $isEnabled) } footer: { if isTaken { Text("This camera already has a trigger with this name.").foregroundStyle(Color.port) } }
                Section {
                    Picker("Match", selection: $type) { Text("A description").tag("description"); Text("A picture").tag("thumbnail") }.pickerStyle(.segmented)
                    if type == "description" { TextField("A person carrying a ladder", text: $data, axis: .vertical).lineLimit(2...5) } else {
                        if !data.isEmpty { RemoteImage(path: "api/events/\(data)/thumbnail.webp", maxPixels: 400).frame(width: 140, height: 140).clipShape(.rect(cornerRadius: 12)) }
                        Button(data.isEmpty ? "Choose Object" : "Choose Another Object") { picks = true }
                    }
                } footer: { Text(type == "description" ? "Compared with the AI description of each object on \(session.title(draft.camera))." : "Compared with how each object on \(session.title(draft.camera)) looks.") }
                Section {
                    LabeledContent("Similarity needed", value: percentText(threshold))
                    Slider(value: $threshold, in: 0.1...1, step: 0.01) { Text("Similarity needed") }
                }
                SelectionSection(title: String(localized: "When it matches"), options: ["notification", "sub_label", "attribute"], selection: $actions, name: { ["notification": String(localized: "Send a notification"), "sub_label": String(localized: "Add the trigger's name to the object"), "attribute": String(localized: "Add it as an attribute")][$0] ?? $0 })
            }
        }
        .sheet(isPresented: $picks) { ObjectPicker { data = $0.id } }
        .onAppear {
            type = draft.type
            data = draft.data
            guard let existing = draft.name.map({ session.config.raw["cameras"][draft.camera]["semantic_search"]["triggers"][$0] }) else { return }
            name = existing["friendly_name"].string ?? draft.name?.plainName ?? ""
            threshold = existing["threshold"].double ?? 0.7
            isEnabled = existing["enabled"].bool ?? true
            actions = Set(existing["actions"].strings)
        }
        .onChange(of: type) { old, new in if new != draft.type || old != draft.type { data = new == draft.type ? draft.data : "" } }
    }

    private func save() async -> Bool {
        let done = await model.perform(String(localized: "Trigger saved")) {
            let body: JSONValue = ["type": .string(type), "data": .string(data), "threshold": .number(threshold)]
            if draft.name == nil {
                try await session.client.call(.post, "trigger/embedding", ["camera_name": draft.camera, "name": key], body: body)
            } else {
                try await session.client.call(.put, "trigger/embedding/\(draft.camera)/\(key.pathSegment)", body: body)
            }
            let value: JSONValue = ["enabled": .bool(isEnabled), "type": .string(type), "data": .string(data), "threshold": .number(threshold), "actions": .array(actions.sorted().map(JSONValue.string)), "friendly_name": .string(name)]
            try await session.save(.nested(["cameras", draft.camera, "semantic_search", "triggers", key], value), topic: "config/cameras/\(draft.camera)/semantic_search")
        }
        if done { saved() }
        return done
    }
}
