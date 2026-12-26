import SwiftUI

struct ChatScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    /// The exact chain Frigate returned, replayed with every request.
    @State private var chain: [JSONValue] = []
    @State private var draft = ""
    @State private var answer = ""
    @State private var reasoning = ""
    @State private var steps: [String] = []
    @State private var statistics = ""
    @State private var problem: String?
    @State private var task: Task<Void, Never>?
    @State private var attached: TrackedObject?
    @State private var picks = false
    @State private var canThink = false
    @AppStorage("chatThinking") private var thinks = false
    @FocusState private var isFocused: Bool

    private static let starters = [String(localized: "What happened today?"), String(localized: "Did anyone come to the door this morning?"), String(localized: "Which cars were here yesterday?"), String(localized: "Is anything unusual right now?")]

    private var bubbles: [(id: Int, isUser: Bool, text: String, reasoning: String)] {
        chain.enumerated().compactMap { index, message in
            let role = message["role"].string
            let text = message["content"].string ?? (message["content"].array ?? []).compactMap { $0["text"].string }.joined(separator: "\n")
            guard role == "user" || role == "assistant", !text.isEmpty else { return nil }
            return (index, role == "user", text, message["reasoning"].string ?? "")
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if chain.isEmpty { intro }
                ForEach(bubbles, id: \.id) { bubble in MessageBubble(isUser: bubble.isUser, text: bubble.text, reasoning: bubble.reasoning) }
                if task != nil {
                    ForEach(steps, id: \.self) { Label($0, systemImage: "magnifyingglass").font(.footnote).foregroundStyle(.secondary) }
                    if answer.isEmpty { HStack { ProgressView(); Text(reasoning.isEmpty ? "Working on it" : "Thinking").foregroundStyle(.secondary) } } else { MessageBubble(isUser: false, text: answer, reasoning: reasoning) }
                } else if !statistics.isEmpty { Text(statistics).font(.caption).foregroundStyle(.tertiary) }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Color.port) }
            }
            .padding()
        }
        .defaultScrollAnchor(chain.isEmpty ? .top : .bottom)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { if session.config.chatEnabled { composer } }
        .navigationTitle("Ask Frigate")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canThink { ToolbarItem(placement: .topBarTrailing) { Toggle("Think longer", systemImage: "brain", isOn: $thinks) } }
            ToolbarItem(placement: .topBarTrailing) { Button("New Chat", systemImage: "square.and.pencil") { reset() }.disabled(chain.isEmpty) }
        }
        .sheet(isPresented: $picks) { ObjectPicker { attached = $0 } }
        .task {
            if let providers = try? await session.client.get("genai/models", as: JSONValue.self) {
                canThink = (providers.object ?? [:]).values.contains { $0["roles"].strings.contains("chat") && $0["supports_toggleable_thinking"].bool == true }
            }
        }
        .onDisappear { task?.cancel() }
    }

    @ViewBuilder private var intro: some View {
        if session.config.chatEnabled {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ask about your cameras").font(.title2.weight(.semibold))
                Text("Answers come from the AI provider set up in Frigate, using what your cameras recorded.").foregroundStyle(.secondary)
                ForEach(Self.starters, id: \.self) { text in Button(text) { send(text) }.buttonStyle(.bordered).buttonBorderShape(.capsule) }
            }
            .padding(.top, 24)
        } else {
            ContentUnavailableView {
                Label("Chat isn't set up", systemImage: "bubble.left.and.text.bubble.right")
            } description: { Text("Add an AI provider with the chat role to Frigate first.") } actions: {
                NavigationLink("Set Up AI Provider", value: Route.setting(.section("genai"))).buttonStyle(.glassProminent)
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let attached {
                HStack {
                    RemoteImage(path: attached.thumbnailPath, maxPixels: 120).frame(width: 40, height: 40).clipShape(.rect(cornerRadius: 8))
                    Text(attached.title).font(.subheadline)
                    Button("Remove", systemImage: "xmark.circle.fill") { self.attached = nil }.labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button("Attach Object", systemImage: "paperclip") { picks = true }.labelStyle(.iconOnly).frame(width: 36, height: 36)
                TextField("Ask a question", text: $draft, axis: .vertical).lineLimit(1...6).focused($isFocused).padding(.vertical, 8)
                Button(task == nil ? "Send" : "Stop", systemImage: task == nil ? "arrow.up" : "stop.fill") { task == nil ? send(draft) : stop() }
                    .labelStyle(.iconOnly).font(.body.weight(.semibold)).foregroundStyle(.white).frame(width: 36, height: 36).background(Color.starboard, in: .circle)
                    .disabled(task == nil && draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(8)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func reset() {
        stop()
        chain = []
        steps = []
        statistics = ""
        problem = nil
    }

    private func stop() {
        task?.cancel()
        task = nil
        if !answer.isEmpty { chain.append(["role": "assistant", "content": .string(answer)]) }
        answer = ""
    }

    private func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, task == nil else { return }
        // Frigate's web app marks an attached object the same way.
        chain.append(["role": "user", "content": .string((attached.map { "[attached_event:\($0.id)]\n\n" } ?? "") + text)])
        draft = ""
        attached = nil
        answer = ""
        reasoning = ""
        steps = []
        statistics = ""
        problem = nil
        var body: JSONValue = ["messages": .array(chain), "stream": true]
        if canThink { body["enable_thinking"] = .bool(thinks) }
        task = Task {
            do {
                for try await line in session.client.lines(.post, "chat/completion", body: body) { if let chunk = JSONValue.parse(line) { receive(chunk) } }
            } catch is CancellationError {} catch { problem = error.localizedDescription }
            guard !Task.isCancelled else { return }
            if !answer.isEmpty, chain.last?["role"].string != "assistant" { chain.append(["role": "assistant", "content": .string(answer)]) }
            answer = ""
            task = nil
        }
    }

    private func receive(_ chunk: JSONValue) {
        switch chunk["type"].string {
        case "content": answer += chunk["delta"].string ?? ""
        case "reasoning": reasoning += chunk["delta"].string ?? ""
        case "messages":
            chain = chunk["messages"].array ?? chain
            steps = chain.reversed().prefix { $0["role"].string != "user" }.reversed().flatMap { ($0["tool_calls"].array ?? []).compactMap { $0["function"]["name"].string?.labelName } }
        case "error": problem = chunk["error"].string
        case "stats": if let speed = chunk["tokens_per_second"].double { statistics = String(localized: "\(chunk["completion_tokens"].string ?? "?") tokens, \(decimalText(speed, 0)) per second") }
        default: break
        }
    }
}

private struct MessageBubble: View {
    let isUser: Bool
    let text: String
    let reasoning: String
    @Environment(ServerSession.self) private var session

    private var event: String? { text.firstMatch(of: /\[attached_event:([^\]]+)\]/).map { String($0.1) } }
    private var plain: String { text.replacing(/\[attached_event:[^\]]+\]\s*/, with: "") }
    /// Object IDs the answer mentions, shown as pictures.
    private var mentioned: [String] {
        guard !isUser else { return [] }
        var seen: Set<String> = []
        return text.matches(of: /\d{10}\.\d+-[a-z0-9]{6}/).map { String($0.0) }.filter { seen.insert($0).inserted }
    }

    var body: some View {
        VStack(alignment: isUser ? .trailing : .leading, spacing: 8) {
            if !reasoning.isEmpty { DisclosureGroup("Thinking") { Text(reasoning).font(.footnote).foregroundStyle(.secondary) }.font(.subheadline) }
            if let event { thumbnail(event) }
            MarkdownText(text: plain)
                .padding(isUser ? 14 : 0)
                .background(isUser ? AnyShapeStyle(Color.starboard.opacity(0.16)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 20))
            if !mentioned.isEmpty {
                ScrollView(.horizontal) { HStack { ForEach(mentioned, id: \.self) { thumbnail($0) } } }.scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = plain } }
    }

    private func thumbnail(_ id: String) -> some View {
        NavigationLink(value: Route.object(id)) { RemoteImage(path: "api/events/\(id)/thumbnail.webp", maxPixels: 240).frame(width: 84, height: 84).clipShape(.rect(cornerRadius: 12)) }.accessibilityLabel("Object")
    }
}

struct ObjectPicker: View {
    let pick: (TrackedObject) -> Void
    @Environment(ServerSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var state = Loadable<[TrackedObject]>.loading

    var body: some View {
        SheetScaffold(title: String(localized: "Choose an object")) {
            ScrollView {
                LoadView(state: state, empty: (String(localized: "Nothing tracked yet"), "viewfinder", String(localized: "Objects appear after Frigate detects them.")), isEmpty: \.isEmpty, retry: load) { items in
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                        ForEach(items) { item in
                            Button { pick(item); dismiss() } label: { ObjectThumbnail(item: item).aspectRatio(1, contentMode: .fit) }.buttonStyle(.plain).accessibilityIdentifier("pick-\(item.id)")
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .task { await load() }
    }

    private func load() async { await $state.load { try await session.client.get("events", ["limit": "90", "has_snapshot": "1", "in_progress": "0"], as: [TrackedObject].self) } }
}

/// Asks the AI provider to watch a camera until something happens.
struct WatchScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(ServerSession.self) private var session
    @State private var camera = ""
    @State private var condition = ""
    @State private var minutes = 60.0
    @State private var labels: Set<String> = []
    @State private var zones: Set<String> = []
    @State private var job: JSONValue = .null

    private var isRunning: Bool { ["queued", "running"].contains(job["status"].string ?? "") }

    var body: some View {
        Form {
            if !job.isNull, job["active"].bool == true {
                Section(isRunning ? "Watching now" : "Last watch") {
                    DetailRow(title: String(localized: "Camera"), value: session.title(job["camera"].string ?? ""))
                    DetailRow(title: String(localized: "Waiting for"), value: job["condition"].string ?? "")
                    if let text = job["last_reasoning"].string, !text.isEmpty { Text(text).foregroundStyle(.secondary) }
                    if let text = job["notification_message"].string, !text.isEmpty { Label(text, systemImage: "bell.fill").foregroundStyle(Color.starboard) }
                    if isRunning {
                        Button("Stop Watching", role: .destructive) { Task { await model.perform(String(localized: "Stopped")) { try await session.client.call(.delete, "vlm/monitor") }; await load() } }
                    } else { DetailRow(title: String(localized: "Status"), value: (job["status"].string ?? "").labelName) }
                }
            }
            if !isRunning {
                Section {
                    Picker("Camera", selection: $camera) { ForEach(session.cameras) { Text($0.title).tag($0.name) } }
                    TextField("Tell me when the courier arrives", text: $condition, axis: .vertical).lineLimit(2...5)
                    Picker("Watch for", selection: $minutes) { ForEach([15.0, 30, 60, 120, 240, 480], id: \.self) { Text(durationText($0 * 60)).tag($0) } }
                } footer: { Text("Frigate sends a notification as soon as it happens. This needs an AI provider that can read pictures.") }
                SelectionSection(title: String(localized: "Only when it sees"), options: session.config.trackedLabels, selection: $labels, symbol: LabelSymbol.name)
                SelectionSection(title: String(localized: "Only in"), options: session.config.camera(camera)?.raw["zones"].keys ?? [], selection: $zones, name: { session.config.zoneTitle($0, camera: camera) })
                Button("Start Watching") { Task { await start() } }.disabled(condition.trimmingCharacters(in: .whitespaces).isEmpty || camera.isEmpty)
            }
        }
        .navigationTitle("Watch")
        .onAppear { if camera.isEmpty { camera = session.cameras.first?.name ?? "" } }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func load() async { if let value = try? await session.client.get("vlm/monitor", as: JSONValue.self) { job = value } }

    private func start() async {
        await model.perform(String(localized: "Watching \(session.title(camera))")) {
            try await session.client.call(.post, "vlm/monitor", body: ["camera": .string(camera), "condition": .string(condition), "max_duration_minutes": .number(minutes),
                                                                      "labels": .array(labels.sorted().map(JSONValue.string)), "zones": .array(zones.sorted().map(JSONValue.string))])
        }
        await load()
    }
}
