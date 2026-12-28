import SwiftUI

enum Tool: String, Hashable, CaseIterable, Identifiable {
    case system, logs, messages, faces, classification, chat, watch, motionSearch, debugReplay, configFile, servers, app, about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .logs: String(localized: "Logs")
        case .messages: String(localized: "Live Messages")
        case .faces: String(localized: "Faces")
        case .classification: String(localized: "Classification")
        case .chat: String(localized: "Ask Frigate")
        case .watch: String(localized: "Watch for Something")
        case .motionSearch: String(localized: "Motion Search")
        case .debugReplay: String(localized: "Debug Replay")
        case .configFile: String(localized: "Configuration File")
        case .servers: String(localized: "Servers")
        case .app: String(localized: "App Settings")
        case .about: String(localized: "About Foretop")
        }
    }

    var symbol: String {
        switch self {
        case .system: "gauge.with.dots.needle.50percent"
        case .logs: "text.alignleft"
        case .messages: "antenna.radiowaves.left.and.right"
        case .faces: "face.smiling"
        case .classification: "square.grid.3x3.square"
        case .chat: "bubble.left.and.text.bubble.right"
        case .watch: "binoculars"
        case .motionSearch: "wind"
        case .debugReplay: "ladybug"
        case .configFile: "curlybraces"
        case .servers: "server.rack"
        case .app: "iphone"
        case .about: "info.circle"
        }
    }
}

struct ToolView: View {
    let tool: Tool
    var body: some View {
        switch tool {
        case .system: SystemScreen()
        case .logs: LogsScreen()
        case .messages: MessagesScreen()
        case .faces: FacesScreen()
        case .classification: ClassificationScreen()
        case .chat: ChatScreen()
        case .watch: WatchScreen()
        case .motionSearch: MotionSearchScreen()
        case .debugReplay: DebugReplayScreen()
        case .configFile: ConfigFileScreen()
        case .servers: ServersScreen()
        case .app: AppSettingsScreen()
        case .about: AboutScreen()
        }
    }
}

struct MoreScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var confirmsRestart = false

    var body: some View {
        List {
            Section {
                NavigationLink(value: Route.tool(.servers)) {
                    HStack(spacing: 14) {
                        BrandMark().frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.profile.name).font(.headline)
                            Text("\(session.user.username.map { $0 == "anonymous" ? String(localized: "No sign-in") : $0 } ?? String(localized: "Signed in")) · Frigate \(session.version.split(separator: "-").first ?? "")").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                if session.restartNeeded, session.isAdmin {
                    Button("Restart to apply your changes", systemImage: "arrow.triangle.2.circlepath") { confirmsRestart = true }.foregroundStyle(Color.amber)
                }
            }
            Section("Tools") {
                if session.isAdmin || session.config.chatEnabled { link(.chat) }
                if session.config.chatEnabled { link(.watch) }
                link(.motionSearch)
                if session.isAdmin {
                    link(.faces)
                    link(.classification)
                    link(.debugReplay)
                }
            }
            Section("Server") {
                link(.system)
                if session.isAdmin {
                    link(.logs)
                    link(.messages)
                    NavigationLink(value: Route.setting(.index)) { Label("Frigate Settings", systemImage: "gearshape") }
                    link(.configFile)
                } else {
                    NavigationLink(value: Route.setting(.password)) { Label("Change Password", systemImage: "key") }
                }
                NavigationLink(value: Route.setting(.notifications)) { Label("Notifications", systemImage: "bell.badge") }
                if session.isAdmin { Button("Restart Frigate", systemImage: "power", role: .destructive) { confirmsRestart = true }.foregroundStyle(Color.port) }
            }
            Section("Foretop") {
                link(.app)
                link(.about)
            }
        }
        .navigationTitle("More")
        .confirmationDialog("Restart Frigate?", isPresented: $confirmsRestart, titleVisibility: .visible) {
            Button("Restart", role: .destructive) {
                session.socket.restart()
                session.restartNeeded = false
            }
        } message: { Text("Recording and detection stop for about a minute.") }
    }

    private func link(_ tool: Tool) -> some View {
        NavigationLink(value: Route.tool(tool)) { Label(tool.title, systemImage: tool.symbol) }.accessibilityIdentifier("tool-\(tool.rawValue)")
    }
}

struct ServersScreen: View {
    @Environment(AppModel.self) private var model
    @State private var removing: ServerProfile?

    var body: some View {
        List {
            Section {
                ForEach(model.servers) { server in
                    Button { if server.id != model.session?.id { model.open(server) } } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(server.name).font(.headline)
                                Text(server.url.host() ?? server.url.absoluteString).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if server.id == model.session?.id { Image(systemName: "checkmark").foregroundStyle(Color.starboard) }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = server }
                        Button("Edit", systemImage: "pencil") { model.editingServer = server }.tint(.gray)
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { model.editingServer = server }
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = server }
                    }
                }
            } footer: { Text("Touch and hold a server to edit or remove it.") }
            Button("Add Server", systemImage: "plus") { model.isAddingServer = true }
        }
        .navigationTitle("Servers")
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { server in
            Button("Remove", role: .destructive) { model.remove(server) }
        } message: { _ in Text("Its address, sign-in, headers and certificate are deleted from this device. Nothing changes on the server.") }
    }
}

struct AppSettingsScreen: View {
    @Environment(AppLock.self) private var lock
    private let preferences = LivePreferences.shared
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        @Bindable var lock = lock
        @Bindable var preferences = preferences
        Form {
            Section {
                Toggle("App Lock", isOn: $lock.isEnabled)
            } footer: { Text("Asks for Face ID, Touch ID or your passcode when you open Foretop.") }
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
            }
            Section {
                Picker("Play on dashboard", selection: $preferences.mode) { ForEach(StreamingMode.allCases) { Text($0.title).tag($0) } }
                Toggle("Show recent alerts", isOn: $preferences.showsAlerts)
                Toggle("Show Birdseye", isOn: $preferences.showsBirdseye)
                Toggle("Keep playing in background", isOn: $preferences.playsInBackground)
                Toggle("Show stream statistics", isOn: $preferences.showsStatistics)
            } header: { Text("Live video") } footer: { Text("Turn dashboard video off to save data and battery. Cameras then show pictures that refresh.") }
            Section { Button("Clear Image Cache") { ImageLoader.shared.clear() } }
        }
        .navigationTitle("App settings")
    }
}

struct AboutScreen: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }
    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    BrandMark().frame(width: 72, height: 72)
                    Text("Foretop").font(.title.weight(.semibold))
                    Text("Version \(version)").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            Section {
                Text("Foretop is an independent client for Frigate NVR servers. It isn't made or endorsed by Frigate, Inc. Frigate is a trademark of Frigate, Inc.")
                Text("Foretop connects to the servers you add. It has no analytics and no account.")
            }
            Section("Links") {
                Link("Help", destination: URL(string: "https://robinferch.github.io/foretop/support.html")!)
                Link("Source code", destination: URL(string: "https://github.com/robinferch/foretop")!)
                Link("Frigate documentation", destination: URL(string: "https://docs.frigate.video")!)
                NavigationLink("Privacy") { LegalText(file: "Privacy".localizedFile) }
                NavigationLink("Licences") { LegalText(file: "Licences") }
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LegalText: View {
    let file: String
    var body: some View {
        ScrollView {
            MarkdownText(text: Bundle.main.url(forResource: file, withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
                .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle(file)
        .navigationBarTitleDisplayMode(.inline)
    }
}
